# DTX Chart Editor - WAV ID source bindings and safe resource packaging.
# Windows PowerShell 5.1 / .NET Framework; no third party packages.
# No file copies/moves happen in the Undo/Redo or Match-Sound paths.

function Assert-DtxLoadPreflight([string]$path) {
    if(-not [IO.File]::Exists($path)){throw ('找不到 DTX 檔案：'+$path)}
    $data=[IO.File]::ReadAllBytes($path)
    # Oversized or truncated external files can exhaust the WPF host. Reject before mutating current session.
    if($data.Length -gt 67108864){throw 'DTX 檔案超過 64 MB；為避免記憶體不足，已取消載入。原譜面未修改。'}
    $enc=[Text.Encoding]::GetEncoding(932)
    if($data.Length -ge 3 -and $data[0] -eq 239 -and $data[1] -eq 187 -and $data[2] -eq 191){$enc=[Text.UTF8Encoding]::new($false)}
    elseif($data.Length -ge 2 -and $data[0] -eq 255 -and $data[1] -eq 254){$enc=[Text.Encoding]::Unicode}
    elseif($data.Length -ge 2 -and $data[0] -eq 254 -and $data[1] -eq 255){$enc=[Text.Encoding]::BigEndianUnicode}
    $body=$enc.GetString($data).TrimStart([char]0xFEFF)
    $noteChannels=@($script:channels)+@('18','19','1C')
    $seen=@{}
    foreach($line in [regex]::Split($body,'\r\n|\n')){
        # Editable lane event rows must be well formed. Otherwise editing a matching measure
        # could replace an unparsed original line, silently dropping its notes.
        $event=[regex]::Match($line,'(?i)^\s*#(?<bar>\d{3})(?<ch>[0-9a-f]{2})(?:\s*:\s*|\s+)(?<data>.*)$')
        if($event.Success -and ($noteChannels -contains $event.Groups['ch'].Value.ToUpperInvariant())){
            $noteData=$event.Groups['data'].Value.Trim()
            if(($noteData.Length % 2) -ne 0 -or $noteData.Length -gt 32768 -or
               ($noteData.Length -gt 0 -and $noteData -notmatch '^[0-9A-Za-z]+$')){
                throw ('匯入前檢查失敗：第 '+$event.Groups['bar'].Value+' 小節、通道 '+$event.Groups['ch'].Value+' 的 Note 編碼不完整。已保留目前譜面。')
            }
        }
        $match=[regex]::Match($line,'(?i)^\s*#WAV(?<id>[0-9A-Za-z]{2})(?:\s*:|\s+\S)')
        if(-not $match.Success){continue}
        $id=$match.Groups['id'].Value.ToUpperInvariant()
        if($seen.ContainsKey($id)){throw ('匯入前檢查失敗：WAV'+$id+' 重複定義。已保留目前開啟的譜面。')}
        $seen[$id]=$true
    }
}

function Resolve-ReferenceSource([string]$id) {
    if([string]::IsNullOrWhiteSpace($id) -or -not $script:sounds.ContainsKey($id)){return $null}
    if($script:sourcePaths.ContainsKey($id)){
        $bound=[string]$script:sourcePaths[$id]
        if([IO.File]::Exists($bound)){return [IO.Path]::GetFullPath($bound)}
        Log ('BOUND_SOURCE_MISSING WAV'+$id+' '+$bound)
        return $null
    }
    return Get-SoundFilePath ([string]$script:sounds[$id])
}
function Get-FileSha256([string]$path) {
    $sha=[System.Security.Cryptography.SHA256]::Create()
    try {
        $stream=[IO.File]::OpenRead($path)
        try {return [BitConverter]::ToString($sha.ComputeHash($stream)).Replace('-','')}
        finally {$stream.Dispose()}
    } finally {$sha.Dispose()}
}
function Test-FileContentEqual([string]$pathA,[string]$pathB) {
    if([string]::Equals([IO.Path]::GetFullPath($pathA),[IO.Path]::GetFullPath($pathB),[StringComparison]::OrdinalIgnoreCase)){return $true}
    if(-not [IO.File]::Exists($pathA) -or -not [IO.File]::Exists($pathB)){return $false}
    if((Get-Item -LiteralPath $pathA).Length -ne (Get-Item -LiteralPath $pathB).Length){return $false}
    return (Get-FileSha256 $pathA) -eq (Get-FileSha256 $pathB)
}
function Test-DtxRoundTrip([string]$value) {
    $clone=[Text.Encoding]$script:encoding.Clone()
    $clone.EncoderFallback=[Text.EncoderFallback]::ExceptionFallback
    $clone.DecoderFallback=[Text.DecoderFallback]::ExceptionFallback
    try{return [string]::Equals($value,$clone.GetString($clone.GetBytes($value)),[StringComparison]::Ordinal)}
    catch{return $false}
}
function Show-ResourceJournalWarning([string]$folder) {
    if(-not $folder -or -not [IO.Directory]::Exists($folder)){return}
    $old=@([IO.Directory]::EnumerateFiles($folder,'._dtx_txn_*.json'))
    if($old.Count -gt 0){
        Log ('RESOURCE_JOURNAL_RECOVERY_REQUIRED '+($old -join '; '))
        [System.Windows.MessageBox]::Show(('偵測到上次音效整理未完成的交易紀錄：'+"`n"+($old -join "`n")+"`n`n"+'為避免誤刪使用中的音效，程式不會自動刪除；請先備份並檢查。'),'偵測到未完成儲存','OK','Warning') | Out-Null
    }
}
# Reparse the would-be DTX output (IN MEMORY ONLY) before any file is installed.
# This checks semantic note equality, not merely XML/DTX syntax: it protects timing,
# channels and WAV IDs against accidental loss by the save serializer.
function Assert-DtxExportNotesEquivalent([string[]]$exportLines) {
    $expected=@{}
    foreach($note in $script:events){
        if([string]$note.Channel -eq '02'){continue}
        $g=Gcd ([int]$note.Numer) ([int]$note.Denom)
        $key=Get-NoteHistorySignature $(if($g -gt 1){MakeNote ([int]$note.Bar) ([string]$note.Channel) ([int]($note.Numer/$g)) ([int]($note.Denom/$g)) ([string]$note.Id)}else{$note})
        if(-not $expected.ContainsKey($key)){$expected[$key]=0}
        $expected[$key]++
    }
    $actual=@{}
    foreach($line in $exportLines){
        $m=$script:regexEvent.Match([string]$line)
        if(-not $m.Success){continue}
        $data=$m.Groups['data'].Value
        if(($data.Length % 2) -ne 0 -or $data.Length -gt 32768){continue}
        $bar=[int]::Parse($m.Groups['bar'].Value)
        $ch=$m.Groups['ch'].Value.ToUpperInvariant()
        if($ch -eq '02'){continue}
        $total=[int]($data.Length/2)
        for($i=0;$i -lt $total;$i++){
            $id=$data.Substring($i*2,2).ToUpperInvariant()
            if($id -eq '00'){continue}
            $g=Gcd $i $total
            $key=Get-NoteHistorySignature (MakeNote $bar $ch ([int]($i/$g)) ([int]($total/$g)) $id)
            if(-not $actual.ContainsKey($key)){$actual[$key]=0}
            $actual[$key]++
        }
    }
    $diff=@(foreach($key in @(@($expected.Keys)+@($actual.Keys) | Sort-Object -Unique)){
        $d=[int]$actual[$key]-[int]$expected[$key]
        if($d -ne 0){$f=([string]$key).Split('|');'{0:D3} [{1}] {2} WAV{3} {4:+0;-0}' -f [int]$f[0],$f[1],$f[2],$f[3],$d}
    })
    if($diff.Count -gt 0){
        $where=(@($diff | Select-Object -First 8) -join ', ')+$(if($diff.Count -gt 8){' …'}else{''})
        throw ((T '安全存檔檢查失敗：Note 分布不一致（編輯 {0} 種／輸出 {1} 種；小節 {2}）。已取消存檔。') -f $expected.Count,$actual.Count,$where)
    }
}
# Everything that is not a note: one #WAV line per sound with the planned name, all other lines (title, BPM, bar lengths,
# BGM offset, volumes, comments) unchanged and in order, and the encoded bytes read back as the same text.
function Assert-DtxExportLinesComplete([string[]]$exportLines,$wavNames,[byte[]]$bytes) {
    $seen=@{};$bad=New-Object System.Collections.ArrayList
    foreach($line in $exportLines){$w=$script:regexWav.Match([string]$line);if($w.Success){$id=$w.Groups['id'].Value.ToUpperInvariant();if($seen.ContainsKey($id)){[void]$bad.Add('WAV'+$id+' x2')};$seen[$id]=$w.Groups['file'].Value}}
    foreach($id in @(@($seen.Keys)+@($wavNames.Keys) | Sort-Object -Unique)){if([string]$seen[$id] -cne [string]$wavNames[$id]){[void]$bad.Add('WAV'+$id)}}
    if($bad.Count -gt 0){throw ((T '安全存檔檢查失敗：音效引用不一致（{0}）。已取消存檔。') -f (@($bad | Select-Object -First 8) -join ', '))}
    $keep={param($all) @(foreach($l in $all){$l=[string]$l;if($script:regexWav.IsMatch($l)){continue};$m=$script:regexEvent.Match($l);if($m.Success -and $m.Groups['ch'].Value -ne '02' -and ($m.Groups['data'].Value.Length % 2) -eq 0){continue};$l})}
    $a=@(& $keep $script:lines);$b=@(& $keep $exportLines);$at=-1
    for($i=0;$i -lt [math]::Max($a.Count,$b.Count);$i++){if([string]$a[$i] -cne [string]$b[$i]){$at=$i;break}}
    $back=[regex]::Split($script:encoding.GetString($bytes).TrimStart([char]0xFEFF),'\r\n|\n')
    if($at -lt 0){for($i=0;$i -lt [math]::Max($back.Count,$exportLines.Count);$i++){if([string]$back[$i] -cne [string]$exportLines[$i]){$at=$i;$a=$exportLines;break}}}
    if($at -ge 0){throw ((T '安全存檔檢查失敗：標頭或小節設定不一致（{0}）。已取消存檔。') -f ([string]$a[$at]))}
}
function Get-DtxSafeSavePlan([string]$destination) {
    if(-not $script:file){throw '請先開啟 DTX'}
    $destination=[IO.Path]::GetFullPath($destination)
    $dir=[IO.Path]::GetDirectoryName($destination)
    if(-not [IO.Directory]::Exists($dir)){throw ('目的資料夾不存在：'+$dir)}
    if(-not [string]::Equals([IO.Path]::GetExtension($destination),'.dtx',[StringComparison]::OrdinalIgnoreCase)){throw '輸出格式必須是 .dtx'}
    # Fail closed if the note contains a reference not in the table, except BPM/metre system channels.
    foreach($n in $script:events){
        if($script:channels -contains [string]$n.Channel){
            if(-not $script:sounds.ContainsKey([string]$n.Id)){throw ('Note 找不到 WAV 引用：小節 '+$n.Bar+' WAV'+$n.Id)}
        }
    }
    $idNames=@{}; $newSounds=@{}; $newSources=@{}
    $assets=New-Object System.Collections.ArrayList
    $bySource=New-Object 'System.Collections.Generic.Dictionary[string,object]' ([StringComparer]::OrdinalIgnoreCase)
    $claimed=New-Object 'System.Collections.Generic.Dictionary[string,object]' ([StringComparer]::OrdinalIgnoreCase)
    # Sounds whose file is missing: the reference stays as it is (the caller asks the user first, see $plan.Missing).
    # A file copied for ANOTHER sound must not take such a name, or the reference would start to play the wrong sound.
    $missing=New-Object System.Collections.ArrayList;$reserved=@{}
    foreach($id in @($script:sounds.Keys | Sort-Object)){
        $src=Resolve-ReferenceSource $id
        if($src -and [IO.File]::Exists($src)){continue}
        $raw0=[string]$script:sounds[$id]
        # the file chosen for it is gone, but another file with that name lies in the folder: keeping the name would swap the sound
        if($script:sourcePaths.ContainsKey($id) -and (Get-SoundFilePath $raw0)){throw ('WAV'+$id+' 音效檔案不存在，請重新匹配：'+$raw0)}
        $there=$false;try{$there=[IO.File]::Exists((Join-Path $dir $raw0.Trim('"')))}catch{}
        [void]$missing.Add([pscustomobject]@{Id=[string]$id;Name=$raw0;InTarget=$there})
        $reserved[($raw0.Trim().Trim('"').Replace('/','\') -replace '\.[^.\\]*$','').ToLowerInvariant()]=$true
    }
    foreach($id in @($script:sounds.Keys | Sort-Object)){
        if($id -eq '00'){throw 'WAV00 不可指定音效'}
        if($id -notmatch '^[0-9A-Z]{2}$'){throw ('WAV ID 不合法：'+$id)}
        if(@($missing | Where-Object {$_.Id -eq $id}).Count -gt 0){$idNames[$id]=[string]$script:sounds[$id];$newSounds[$id]=[string]$script:sounds[$id];continue}
        $src=Resolve-ReferenceSource $id
        if(-not $src -or -not [IO.File]::Exists($src)){throw ('WAV'+$id+' 音效檔案不存在，請重新匹配：'+$script:sounds[$id])}
        $src=[IO.Path]::GetFullPath($src)
        $ext=[IO.Path]::GetExtension($src).ToLowerInvariant()
        if($ext -notin @('.wav','.ogg','.mp3','.xa')){throw ('不支援音效格式 WAV'+$id+': '+$ext)}
        if($bySource.ContainsKey($src)){
            $record=$bySource[$src]
            $idNames[$id]=[string]$record.Name
            $newSounds[$id]=[string]$record.Name
            $newSources[$id]=[string]$record.Target
            continue
        }
        $name=[IO.Path]::GetFileName($src)
        if(-not (Test-DtxRoundTrip $name)){$name=('WAV'+$id+$ext)}
        $stem=[IO.Path]::GetFileNameWithoutExtension($name)
        $suffix=[IO.Path]::GetExtension($name)
        $seed=0
        $selected=$null
        # If a name is already used for a different content source, never overwrite.
        while($seed -lt 9999){
            $trial=if($seed -eq 0){$name}else{('{0}_import{1:D2}{2}' -f $stem,$seed,$suffix)}
            $target=Join-Path $dir $trial
            if($reserved.Count -gt 0 -and $reserved.ContainsKey([IO.Path]::GetFileNameWithoutExtension($trial).ToLowerInvariant())){$seed++;continue}
            if($claimed.ContainsKey($trial)){
                $already=$claimed[$trial]
                if((Test-FileContentEqual $src ([string]$already.Source))){
                    $selected=[pscustomobject]@{Name=$trial;Source=$src;Target=$target;Action='reuse-planned';Renamed=($seed -gt 0);Hash=(Get-FileSha256 $src)}
                    break
                }
                $seed++;continue
            }
            if([IO.File]::Exists($target)){
                if(Test-FileContentEqual $src $target){
                    $selected=[pscustomobject]@{Name=$trial;Source=$src;Target=$target;Action='reuse';Renamed=($seed -gt 0);Hash=(Get-FileSha256 $src)}
                    break
                }
                $seed++;continue
            }
            $selected=[pscustomobject]@{Name=$trial;Source=$src;Target=$target;Action='copy';Renamed=($seed -gt 0);Hash=(Get-FileSha256 $src)}
            break
        }
        if(-not $selected){throw ('找不到可用的安全音效檔名：'+$name)}
        $bySource.Add($src,$selected)
        if(-not $claimed.ContainsKey($selected.Name)){$claimed.Add($selected.Name,$selected)}
        [void]$assets.Add($selected)
        $idNames[$id]=$selected.Name
        $newSounds[$id]=$selected.Name
        $newSources[$id]=$selected.Target
    }
    # Verify there is no duplicate #WAV ID in the original content. Never silently choose one.
    $seen=@{}
    foreach($line in $script:lines){
        $w=$script:regexWav.Match([string]$line)
        if($w.Success){$id=$w.Groups['id'].Value.ToUpperInvariant();if($seen.ContainsKey($id)){throw ('重複定義 WAV'+$id)};$seen[$id]=$true}
    }
    # Generate the final note streams without mutating live editor state.
    $out=New-Object System.Collections.ArrayList
    $completed=@{}
    # v0.9.5: notes grouped once (see New-EventLineIndex); without it Build-EventLines filters all notes per bar
    $evIndex=$null;if(Get-Command New-EventLineIndex -CommandType Function -ErrorAction SilentlyContinue){$evIndex=New-EventLineIndex}
    foreach($line in $script:lines){
        $w=$script:regexWav.Match([string]$line)
        if($w.Success){
            $id=$w.Groups['id'].Value.ToUpperInvariant()
            if(-not $idNames.ContainsKey($id)){throw ('找不到引用 WAV'+$id+' 的整理結果')}
            [void]$out.Add(('#WAV'+$id+': '+$idNames[$id]+$w.Groups['note'].Value))
            continue
        }
        $m=$script:regexEvent.Match([string]$line)
        if(-not $m.Success){[void]$out.Add([string]$line);continue}
        $bar=[int]::Parse($m.Groups['bar'].Value)
        $ch=$m.Groups['ch'].Value.ToUpperInvariant()
        $key=('{0:D3}_{1}' -f $bar,$ch)
        if(-not $script:edited.ContainsKey($key)){[void]$out.Add([string]$line);continue}
        if($completed.ContainsKey($key)){continue}
        $completed[$key]=$true
        foreach($replacement in @(Build-EventLines $bar $ch $evIndex)){if($replacement){[void]$out.Add([string]$replacement)}}
    }
    # New event lines (bar/channel had no line before) are inserted in bar order, not appended at the end.
    $newLines=New-Object System.Collections.ArrayList
    foreach($key in @($script:edited.Keys | Sort-Object)){
        if($completed.ContainsKey($key)){continue}
        $parts=$key.Split('_')
        foreach($replacement in @(Build-EventLines ([int]$parts[0]) $parts[1] $evIndex)){if($replacement){[void]$newLines.Add([pscustomobject]@{Bar=[int]$parts[0];Text=[string]$replacement})}}
    }
    foreach($nl in $newLines){
        $at=$out.Count
        for($oi=0;$oi -lt $out.Count;$oi++){
            $em=$script:regexEvent.Match([string]$out[$oi])
            if($em.Success -and [int]::Parse($em.Groups['bar'].Value) -gt $nl.Bar){$at=$oi;break}
        }
        $out.Insert($at,$nl.Text)
    }
    $export=[string[]]@($out.ToArray())
    Assert-DtxExportNotesEquivalent $export
    $body=[string]::Join($script:newline,$export)
    if(-not (Test-DtxRoundTrip $body)){throw (T '這個譜面的文字編碼存不下某些字（音效檔名或標題等），已阻止儲存；請改用這個編碼有的字。')}
    $raw=$script:encoding.GetBytes($body)
    if($script:hasBom){
        $prefix=$script:encoding.GetPreamble()
        if($prefix.Length -gt 0){
            $joined=New-Object 'byte[]' ($prefix.Length+$raw.Length)
            [Array]::Copy($prefix,$joined,$prefix.Length)
            [Array]::Copy($raw,0,$joined,$prefix.Length,$raw.Length)
            $raw=$joined
        }
    }
    Assert-DtxExportLinesComplete $export $idNames $raw
    $expectedDtxHash=if([IO.File]::Exists($destination)){Get-FileSha256 $destination}else{$null}
    return [pscustomobject]@{Destination=$destination;Folder=$dir;ExpectedDtxHash=$expectedDtxHash;ExportLines=$export;Bytes=$raw;Assets=@($assets.ToArray());NewSounds=$newSounds;NewSourcePaths=$newSources;Missing=@($missing.ToArray())}
}
function Confirm-DtxSafeSavePlan($plan) {
    $copy=@($plan.Assets | Where-Object {$_.Action -eq 'copy'})
    $reuse=@($plan.Assets | Where-Object {$_.Action -ne 'copy'})
    $renamed=@($plan.Assets | Where-Object {$_.Renamed})
    $sample=@($copy | Select-Object -First 8 | ForEach-Object {([IO.Path]::GetFileName($_.Source)+' → '+$_.Name)})
    $detail=if($sample.Count -gt 0){"`n"+($sample -join "`n")}else{"`n（沒有需要複製的外部音效）"}
    $msg=('目的資料夾：'+$plan.Folder+"`n`n"+
        '待複製音效：'+$copy.Count+' 個' +"`n"+
        '可沿用音效：'+$reuse.Count+' 個' +"`n"+
        '避開同名衝突重新命名：'+$renamed.Count+' 個'+"`n"+
        '引用總數：'+$script:sounds.Count+' 筆'+"`n"+$detail+"`n`n"+
        '來源音效永不移動或刪除。完成儲存後 Ctrl+Z 不會復原磁碟檔案。' +"`n"+
        '確定複製並儲存？')
    return ([System.Windows.MessageBox]::Show($msg,'DTX 音效整理預覽','YesNo','Question') -eq 'Yes')
}
function Get-DtxSaveBackupPath([string]$dtxPath) {
    $full=[IO.Path]::GetFullPath($dtxPath)
    return [IO.Path]::Combine([IO.Path]::GetDirectoryName($full),'_editor',[IO.Path]::GetFileName($full)+'.bak')
}
function Move-DtxSaveBackup([string]$dtxPath,[string]$tempBackup) {
    if(-not [IO.File]::Exists($tempBackup)){return $null}
    $dest=Get-DtxSaveBackupPath $dtxPath
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($dest))
    if([IO.File]::Exists($dest)){[IO.File]::Copy($tempBackup,$dest,$true);[IO.File]::Delete($tempBackup)}else{[IO.File]::Move($tempBackup,$dest)}
    return $dest
}
function Invoke-DtxSafeSave($plan) {
    $guid=[Guid]::NewGuid().ToString('N')
    $journal=Join-Path $plan.Folder ('._dtx_txn_'+$guid+'.json')
    $tempDtx=$plan.Destination+'._dtx_writing_'+$guid+'.tmp'
    $stage=New-Object System.Collections.ArrayList
    $created=New-Object System.Collections.ArrayList
    $committed=$false; $cleanSuccess=$true
    try {
        # A crash journal is intentionally not trusted for automatic destructive recovery.
        $metadata=[pscustomobject]@{
            Destination=$plan.Destination
            SourceProject=$script:file
            NewTargets=@($plan.Assets | Where-Object {$_.Action -eq 'copy'} | ForEach-Object {$_.Target})
            UTC=[DateTime]::UtcNow.ToString('o')
            State='Preparing'
        }
        [IO.File]::WriteAllText($journal,($metadata | ConvertTo-Json -Depth 5),[Text.Encoding]::UTF8)
        # The preview/confirmation dialog can be open for minutes: revalidate ALL sources,
        # including planned "reuse" files, before installing any asset.
        foreach($a in $plan.Assets){
            if(-not [IO.File]::Exists($a.Source)){throw ('音效來源在確認後消失：'+$a.Source)}
            if((Get-FileSha256 $a.Source) -ne [string]$a.Hash){throw ('音效來源在確認後被修改，請重新執行儲存預覽：'+$a.Source)}
        }
        foreach($a in $plan.Assets){
            if($a.Action -ne 'copy'){continue}
            if(-not [IO.File]::Exists($a.Source)){throw ('來源音效在儲存前消失：'+$a.Source)}
            $tmp=Join-Path $plan.Folder ('._dtx_stage_'+$guid+'_'+$stage.Count+'.tmp')
            [IO.File]::Copy($a.Source,$tmp,$false)
            [void]$stage.Add($tmp)
            if((Get-FileSha256 $tmp) -ne [string]$a.Hash){throw ('音效複製校驗失敗：'+$a.Source)}
        }
        $metadata.State='InstallingAssets'
        [IO.File]::WriteAllText($journal,($metadata | ConvertTo-Json -Depth 5),[Text.Encoding]::UTF8)
        $index=0
        foreach($a in $plan.Assets){
            if($a.Action -ne 'copy'){continue}
            $tmp=[string]$stage[$index];$index++
            if([IO.File]::Exists($a.Target)){
                # Another process may have created the target after preview.
                if((Get-FileSha256 $a.Target) -ne [string]$a.Hash){throw ('目的檔案在儲存期間發生衝突：'+$a.Target)}
                [IO.File]::Delete($tmp)
            } else {
                [IO.File]::Move($tmp,[string]$a.Target)
                [void]$created.Add([string]$a.Target)
            }
        }
        # Recheck every final reference, including files that were already present.
        foreach($a in $plan.Assets){
            if(-not [IO.File]::Exists($a.Target)){throw ('音效在提交前消失：'+$a.Target)}
            if((Get-FileSha256 $a.Target) -ne [string]$a.Hash){throw ('音效在提交前被其他程式變更：'+$a.Target)}
        }
        if($plan.ExpectedDtxHash){
            if(-not [IO.File]::Exists($plan.Destination) -or (Get-FileSha256 $plan.Destination) -ne [string]$plan.ExpectedDtxHash){
                throw 'DTX 目的檔案在儲存預覽後被其他程式修改，為避免覆蓋已取消儲存'
            }
        }elseif([IO.File]::Exists($plan.Destination)){throw 'DTX 目的檔案在儲存期間出現，為避免覆蓋已取消儲存'}
        [IO.File]::WriteAllBytes($tempDtx,[byte[]]$plan.Bytes)
        $metadata.State='CommittingDTX'
        [IO.File]::WriteAllText($journal,($metadata | ConvertTo-Json -Depth 5),[Text.Encoding]::UTF8)
        $backup=$null
        if([IO.File]::Exists($plan.Destination)){
            $backup=$plan.Destination+'.previous_'+$guid+'.bak'
            [IO.File]::Replace($tempDtx,$plan.Destination,$backup)
        }else{[IO.File]::Move($tempDtx,$plan.Destination)}
        $committed=$true
        # v0.9.2: keep only the newest backup, as <song folder>\_editor\<chart>.dtx.bak (overwritten on every save).
        if($backup){try{[void](Move-DtxSaveBackup $plan.Destination $backup)}catch{try{Log ('SAVE_BACKUP_MOVE_FAILED '+$_.Exception.Message)}catch{}}}
        try{Log ('RESOURCE_COMMIT_OK dtx='+$plan.Destination+' copies='+$created.Count+' assets='+$plan.Assets.Count)}catch{}
    } catch {
        Log ('RESOURCE_COMMIT_FAILED '+$_.Exception.ToString())
        if(-not $committed){
            # Roll back ONLY files that this transaction created. NEVER touch existing assets or sources.
            foreach($f in $created){
                try{
                    if([IO.File]::Exists($f)){
                        $expected=@($plan.Assets | Where-Object {$_.Target -eq $f} | Select-Object -First 1)
                        if($expected.Count -gt 0 -and (Get-FileSha256 $f) -eq [string]$expected[0].Hash){[IO.File]::Delete($f)}
                        else {$cleanSuccess=$false;Log ('ROLLBACK_UNSAFE_CHANGED_TARGET '+$f)}
                    }
                }catch{$cleanSuccess=$false;Log ('ROLLBACK_FAILED '+$f+' '+$_.Exception.Message)}
            }
        }
        throw
    } finally {
        foreach($tmp in $stage){try{if([IO.File]::Exists($tmp)){[IO.File]::Delete($tmp)}}catch{$cleanSuccess=$false;Log ('STAGE_CLEANUP_FAILED '+$tmp)}}
        try{if([IO.File]::Exists($tempDtx)){[IO.File]::Delete($tempDtx)}}catch{$cleanSuccess=$false}
        # Leave a journal if any cleanup was unsuccessful, requiring manual review.
        if($cleanSuccess){try{if([IO.File]::Exists($journal)){[IO.File]::Delete($journal)}}catch{Log ('JOURNAL_CLEANUP_FAILED '+$journal)}}
    }
}
