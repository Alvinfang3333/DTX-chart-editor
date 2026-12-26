# v0.9.5: (1) the "unused sounds" check before saving looks only at the chart's own sounds - a chart at the root of a
# folder with ~30,000 audio files of other songs (the Desktop) used to list them all and freeze the save for 90 s;
# (2) the BGM file never keeps a second reference (folder import + ♫ 添加BGM made WAV01 and WAVZZ for the same file).
# Real editor functions on temp files only.
$ErrorActionPreference='Stop'
Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase,System.Windows.Forms
$root=Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$appText=[IO.File]::ReadAllText((Join-Path $root 'App/DTXChartEditor.ps1'));$modText=[IO.File]::ReadAllText((Join-Path $root 'Modules/DtxResourceSafety.ps1'))
$box='[System.Windows.MessageBox]::Show(';$appText2=$appText.Replace($box,'[BdBox]::Show(');$modText=$modText.Replace($box,'[BdBox]::Show(')
if(-not ('BdBox' -as [type])){Add-Type 'public static class BdBox{public static string Answer="Yes";public static int Count=0;public static string Show(params object[] a){Count++;return Answer;}}'}
$astA=[Management.Automation.Language.Parser]::ParseInput($appText2,[ref]$null,[ref]$null);$astM=[Management.Automation.Language.Parser]::ParseInput($modText,[ref]$null,[ref]$null)
$isFn={param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst]}
$fnText=@{};$all=New-Object Text.StringBuilder
foreach($f in @($astA.FindAll($isFn,$false))+@($astM.FindAll($isFn,$false))){[void]$all.AppendLine($f.Extent.Text);$fnText[$f.Name]=$f.Extent.Text}
. ([scriptblock]::Create($all.ToString()))
foreach($st in $astA.EndBlock.Statements){
 if($st -isnot [Management.Automation.Language.AssignmentStatementAst] -or $st.Left.Extent.Text -notmatch '^\$script:\w+$' -or $st.Left.Extent.Text -match 'uiText|appDir|logFile|cacheDir'){continue}
 $r=$st.Right.Extent.Text;if($r.Length -gt 4000){continue}
 $cmds=@($st.Right.FindAll({param($n) $n -is [Management.Automation.Language.CommandAst]},$true)|ForEach-Object {$_.GetCommandName()})
 if(@($cmds|Where-Object {$_ -notin 'New-Object','T'}).Count -or $r -match 'New-Object (System\.Windows|System\.Diagnostics)|\[IO\.|\[System\.IO'){continue}
 try{. ([scriptblock]::Create($st.Extent.Text))}catch{}
}
function T([string]$s,[string]$lang){$s}
$script:logs=New-Object System.Collections.ArrayList
function Log([string]$m){[void]$script:logs.Add($m);if($env:BD_DEBUG){Write-Host "LOG $m"}}
foreach($n in 'Draw-Chart','Draw-Lanes','Refresh-Sounds','Refresh-References','Update-EditHistoryUI','Stop-SoundPreview','Update-BgmLockUI','Write-OperationHistory','Request-BgmAutoAlign','Show-ResourceJournalWarning','Update-AnchorWindow','Stop-DtxPlayback','Update-WaveformData','Sync-WaveRefChart'){. ([scriptblock]::Create("function $n {}"))}
function Prompt([string]$s){}
$script:recycled=New-Object System.Collections.ArrayList
function Remove-ToRecycleBin([string]$path){[void]$script:recycled.Add($path);[IO.File]::Delete($path)}
function New-Box {[pscustomobject]@{Text='';IsEnabled=$true;IsChecked=$false;SelectedItem=$null;SelectedIndex=-1}}
foreach($n in 'status','fileLabel','InfoName','SelectedSound','RefIdBox','RefPathBox','UndoBtn','HistoryRedoBtn','ReplaceBtn'){Set-Variable -Name $n -Value (New-Box)}
$soundList=$null;$window=$null;$HistoryList=$null
$script:playbackEditLocked=$false;$script:bgmRefLocked=$false;$script:waveEnabled=$false;$script:quickSlots=@{};$script:waveRefChart=$null
$script:selection=New-Object System.Collections.ArrayList;$script:anchors=New-Object System.Collections.ArrayList;$script:marks=New-Object System.Collections.ArrayList
$tmp=Join-Path ([IO.Path]::GetTempPath()) ('DtxBgmDup_'+[Guid]::NewGuid().ToString('N'));[void][IO.Directory]::CreateDirectory($tmp);$script:appDir=$tmp
$script:cacheDir=Join-Path $tmp 'cache';[void][IO.Directory]::CreateDirectory($script:cacheDir)
$script:checks=0
function Check([bool]$ok,[string]$what){$script:checks++;if(-not $ok){throw "FAIL $what"};Write-Host ('PASS: '+$what)}
$rnd=New-Object Random 7
function New-Bytes([string]$p,[int]$n){$b=New-Object byte[] $n;$rnd.NextBytes($b);[void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($p));[IO.File]::WriteAllBytes($p,$b)}
function Open-TestChart([string]$path){
 $script:file=$path;$script:lines=[string[]]@([IO.File]::ReadAllLines($path,[Text.Encoding]::GetEncoding(932)))
 $script:sounds=@{};$script:sourcePaths=@{};$script:events=New-Object System.Collections.ArrayList;$script:audioLibrary=@{}
 $script:undoStack=New-Object System.Collections.ArrayList;$script:redoStack=New-Object System.Collections.ArrayList;$script:edited=@{}
 $script:pendingBgmId=$null;$script:fxCreated=New-Object System.Collections.ArrayList;$script:dirty=$false
 $dir=[IO.Path]::GetDirectoryName($path)
 foreach($l in $script:lines){$m=$script:regexWav.Match($l);if($m.Success){$id=$m.Groups['id'].Value.ToUpperInvariant();$script:sounds[$id]=$m.Groups['file'].Value.Trim();$script:sourcePaths[$id]=[IO.Path]::GetFullPath((Join-Path $dir $script:sounds[$id]))}}
}
try{
 # ---- 1. a chart at the root of a folder with 30,000 audio files of other songs
 $desk=Join-Path $tmp 'Desktop'
 Write-Host 'making 30,000 audio files...'
 for($s=0;$s -lt 300;$s++){$d=Join-Path $desk ('song{0:D3}\sub' -f $s);[void][IO.Directory]::CreateDirectory($d);for($i=0;$i -lt 100;$i++){[IO.File]::WriteAllBytes((Join-Path $d ('s{0:D3}.ogg' -f $i)),[byte[]](1,2,3))}}
 New-Bytes (Join-Path $desk 'bd.wav') 300;New-Bytes (Join-Path $desk 'kit\sn.wav') 400;New-Bytes (Join-Path $desk 'kit\left.wav') 500;New-Bytes (Join-Path $desk 'stray.wav') 200;New-Bytes (Join-Path $desk 'song-BGM.ogg') 900
 $chart=Join-Path $desk 'test.dtx'
 [IO.File]::WriteAllText($chart,"#TITLE: t`r`n#BPM: 120`r`n#WAV01: bd.wav`r`n#WAV02: kit\sn.wav`r`n#WAV03: kit\left.wav`r`n#00112: 01`r`n#00113: 02`r`n",[Text.Encoding]::GetEncoding(932))
 Open-TestChart $chart
 [void]$script:events.Add((MakeNote 1 '12' 0 1 '01'));[void]$script:events.Add((MakeNote 1 '13' 0 1 '02'))
 # the chart referred to kit\left.wav when saved; it was removed in the editor this session
 [void]$script:sounds.Remove('03');[void]$script:sourcePaths.Remove('03');Sync-WavReferenceLines '03' $null '03'
 $sw=[Diagnostics.Stopwatch]::StartNew();$old=@([IO.Directory]::EnumerateFiles($desk,'*.ogg',[IO.SearchOption]::AllDirectories)).Count;$oldMs=$sw.ElapsedMilliseconds
 $sw=[Diagnostics.Stopwatch]::StartNew();$scan=Get-FxUnusedScan;$ms=$sw.ElapsedMilliseconds
 $rel=@($scan.Files | ForEach-Object {$_.Rel})
 Check ($ms -lt 1000) ("30,000-file folder: the check takes under 1 s ($ms ms)")
 Check ($rel.Count -eq 1 -and $rel[0] -eq 'kit\left.wav') ('only the chart''s own leftover file is listed ('+($rel -join ', ')+')')
 Check (-not ($rel -match '^song\d')) 'no file of another song is ever listed'
 Check ($rel -notcontains 'stray.wav') 'a file this chart never used is not listed'
 function Show-FxUnusedDialog($scan){$script:shown=$scan;return $script:answer}
 $script:answer=[pscustomobject]@{Ids=@();Files=@((Join-Path $desk 'kit\left.wav'),(Join-Path $desk 'song000\sub\s000.ogg'),(Join-Path $desk 'stray.wav'),(Join-Path $tmp 'outside.wav'))}
 New-Bytes (Join-Path $tmp 'outside.wav') 100
 $sw=[Diagnostics.Stopwatch]::StartNew();$picked=@(Invoke-FxUnusedBeforeSave $chart);$ms2=$sw.ElapsedMilliseconds
 Check ($ms2 -lt 1000 -and $null -ne $script:shown) ("the question before saving comes up in under 1 s ($ms2 ms)")
 # the saved chart no longer refers to kit\left.wav
 [IO.File]::WriteAllLines($chart,$script:lines,[Text.Encoding]::GetEncoding(932))
 $script:recycled.Clear()
 $n=Remove-FxUnusedFiles $picked
 Check ($n -eq 1 -and -not [IO.File]::Exists((Join-Path $desk 'kit\left.wav'))) 'the offered leftover goes to the Recycle Bin'
 Check ([IO.File]::Exists((Join-Path $desk 'song000\sub\s000.ogg')) -and [IO.File]::Exists((Join-Path $desk 'stray.wav')) -and [IO.File]::Exists((Join-Path $tmp 'outside.wav'))) 'files that were never offered are refused even if passed in (other songs, strays, outside the folder)'
 Check (@($script:logs | Where-Object {$_ -like 'SOUNDFX_UNUSED_FILE_REFUSED_NOT_OFFERED*'}).Count -eq 3) 'each refusal is logged'
 # a file another chart in the folder uses is never offered
 New-Bytes (Join-Path $desk 'kit\hh.wav') 333
 [IO.File]::WriteAllText((Join-Path $desk 'other.dtx'),"#WAV01: kit\hh.wav`r`n",[Text.Encoding]::GetEncoding(932))
 [IO.File]::AppendAllText($chart,"#WAV04: kit\hh.wav`r`n",[Text.Encoding]::GetEncoding(932))
 Check (@((Get-FxUnusedScan).Files | Where-Object {$_.Rel -eq 'kit\hh.wav'}).Count -eq 0) 'a file another chart in the folder uses is not listed'
 # ---- 2. BGM duplicate references
 $song=Join-Path $tmp 'song';$bgm=Join-Path $song 'song-BGM.ogg';New-Bytes $bgm 5000
 $copy=Join-Path $tmp 'import\song-BGM.ogg';[void][IO.Directory]::CreateDirectory((Split-Path $copy));[IO.File]::Copy($bgm,$copy)
 $other=Join-Path $tmp 'import\other.ogg';New-Bytes $other 5000
 $c2=Join-Path $song 'mstr.dtx';[IO.File]::WriteAllText($c2,"#TITLE: t`r`n#BPM: 120`r`n",[Text.Encoding]::GetEncoding(932))
 Open-TestChart $c2
 # what "📁 匯入資料夾" + auto references did: WAV01 = the BGM file, WAV02 = a copy of it elsewhere, WAV03 = another sound
 foreach($x in @(@('01',$bgm),@('02',$copy),@('03',$other))){$script:sounds[$x[0]]=[IO.Path]::GetFileName($x[1]);$script:sourcePaths[$x[0]]=$x[1];Sync-WavReferenceLines $x[0] ([IO.Path]::GetFileName($x[1])) $x[0];Add-AudioLibraryFile $x[1]}
 $script:lines=[string[]]@($script:lines)+'#VOLUME02: 80'
 $u0=$script:undoStack.Count
 $ok=Set-BgmSource $bgm -1 $null '設為 BGM' $false
 Check ($ok -and $script:sounds.ContainsKey('ZZ')) 'BGM added as WAVZZ'
 Check (-not $script:sounds.ContainsKey('01') -and -not $script:sounds.ContainsKey('02') -and $script:sounds.ContainsKey('03')) 'the same file (same path, or a copy with the same content) loses its extra reference; other sounds stay'
 Check (@($script:lines | Where-Object {$_ -match '^#(WAV|VOLUME)0[12]'}).Count -eq 0) 'their #WAV and #VOLUME lines are gone'
 Check ($script:undoStack.Count -eq $u0+1) 'one undo step'
 Check ($status.Text.Contains('WAV01') -and $status.Text.Contains('WAV02')) ('a short status message: '+$status.Text)
 Undo-LastEdit
 Check ($script:sounds.ContainsKey('01') -and $script:sounds.ContainsKey('02') -and -not $script:sounds.ContainsKey('ZZ')) 'Ctrl+Z brings everything back'
 # a duplicate used on a drum lane is kept and the user is told; a BGM Note with the duplicate moves to WAVZZ
 [void]$script:events.Add((MakeNote 2 '12' 0 1 '02'));[void]$script:events.Add((MakeNote 1 '01' 0 1 '01'))
 $ok=Set-BgmSource $bgm -1 $null '設為 BGM' $false
 $bid=Get-ActiveBgmId
 $ch01=@($script:events | Where-Object {$_.Channel -eq '01'})
 Check ($bid -eq '01' -and $ch01.Count -eq 1 -and $ch01[0].Id -eq '01' -and -not $script:sounds.ContainsKey('ZZ')) 'an older chart whose BGM is WAV01 keeps WAV01 as its BGM (no ZZ added)'
 $r=Resolve-BgmDuplicateRefs '01'
 Check ($script:sounds.ContainsKey('02') -and @($r.Kept) -contains '02' -and (Format-BgmDuplicateNote $r).Contains('WAV02')) 'a duplicate that a drum Note uses is kept, and the message says so'
 $script:events.Clear();Open-TestChart $c2
 # a BGM Note that uses the duplicate moves to the BGM reference
 $script:sounds['ZZ']='song-BGM.ogg';$script:sourcePaths['ZZ']=$bgm;$script:sounds['01']='song-BGM.ogg';$script:sourcePaths['01']=$bgm;[void]$script:events.Add((MakeNote 1 '01' 0 1 '01'))
 $r=Resolve-BgmDuplicateRefs 'ZZ'
 Check ($r.Remapped -eq 1 -and @($script:events | Where-Object {$_.Channel -eq '01' -and $_.Id -eq 'ZZ'}).Count -eq 1 -and -not $script:sounds.ContainsKey('01')) 'a BGM Note on the duplicate is moved to WAVZZ and the duplicate removed'
 $script:events.Clear()
 # ---- 3. BGM first, then the folder import: no second reference
 Open-TestChart $c2
 $ok=Set-BgmSource $bgm -1 $null '設為 BGM' $false
 Add-AudioLibraryFile $copy;Add-AudioLibraryFile $other
 Invoke-AutoCreateReferences -Quiet
 $ids=@($script:sounds.Keys | Sort-Object)
 Check ($script:lastAutoRefCount -eq 1 -and $ids.Count -eq 2 -and $ids -contains 'ZZ') ('auto references skip a copy of the BGM file ('+($ids -join ',')+')')
 # ---- 4. wiring: every path, and nothing on merely opening a chart
 Check ($fnText['Add-BgmSound'].Contains('$dup=Resolve-BgmDuplicateRefs $id') -and $fnText['Set-BgmSource'].Contains('$dup=Resolve-BgmDuplicateRefs $id')) '"♫ 添加BGM" (also in the XML import dialog) and "設為 BGM" both clean up'
 $callers=@($fnText.Keys | Where-Object {$_ -ne 'Resolve-BgmDuplicateRefs' -and $fnText[$_].Contains('Resolve-BgmDuplicateRefs')} | Sort-Object)
 Check (($callers -join ',') -eq 'Add-BgmSound,Set-BgmSource') ('only the two BGM actions call it, never opening a chart ('+($callers -join ',')+')')
 Check (-not $appText.Contains('Get-FxFolderAudio')) 'the folder walk is gone from the editor'
 $lits=@('；已移除和 BGM 重複的引用 WAV{0}','；WAV{0} 也是這個 BGM 檔，但其他軌道上有 Note 使用，所以保留')
 Check (@($lits | Where-Object {-not ([regex]::IsMatch($appText,'(?m)^'+[regex]::Escape($_)+'\t[^\t]+\t[^\t]+\t[^\t]+$'))}).Count -eq 0) 'new messages have EN / JA / KO'
 Write-Host ("ALL PASSED: $($script:checks) checks (unused-sound check on a 30,000-file folder, refusals, BGM duplicate references, undo)") -ForegroundColor Green
}catch{
 Write-Host $_.Exception.Message -ForegroundColor Red;Write-Host $_.ScriptStackTrace;exit 1
}finally{
 try{[IO.Directory]::Delete($tmp,$true)}catch{}
}
