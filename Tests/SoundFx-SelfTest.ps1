# v0.9.2: sound adjust (🎚 音效調整). Real editor functions + real FFmpeg on temp files only.
# Filter chain / limits, tail shortening (decay / cut), rendering (pitch changes length, reverb tail is capped), a / b / c references and Notes,
# BGM and missing files refused, overwrite only after Yes, unused adjusted files removed only after Yes, presets.
$ErrorActionPreference='Stop'
Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase,System.Windows.Forms
if(-not ('FxBox' -as [type])){Add-Type 'public static class FxBox{public static string Answer="Yes";public static int Count=0;public static string Show(params object[] a){Count++;return Answer;}}'}
$root=Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$ffmpeg=Join-Path $root 'ffmpeg.exe'
if(-not (Test-Path $ffmpeg)){Write-Host 'SKIP: ffmpeg.exe not in the editor folder (sound adjust needs it)' -ForegroundColor Yellow;exit 0}
$appText=[IO.File]::ReadAllText((Join-Path $root 'App/DTXChartEditor.ps1'));$modText=[IO.File]::ReadAllText((Join-Path $root 'Modules/DtxResourceSafety.ps1'))
$box='[System.Windows.MessageBox]::Show(';$appText2=$appText.Replace($box,'[FxBox]::Show(');$modText=$modText.Replace($box,'[FxBox]::Show(')
$astA=[Management.Automation.Language.Parser]::ParseInput($appText2,[ref]$null,[ref]$null);$astM=[Management.Automation.Language.Parser]::ParseInput($modText,[ref]$null,[ref]$null)
$isFn={param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst]}
$all=New-Object Text.StringBuilder;foreach($f in @($astA.FindAll($isFn,$false))+@($astM.FindAll($isFn,$false))){[void]$all.AppendLine($f.Extent.Text)}
. ([scriptblock]::Create($all.ToString()))
foreach($st in $astA.EndBlock.Statements){
 if($st -isnot [Management.Automation.Language.AssignmentStatementAst] -or $st.Left.Extent.Text -notmatch '^\$script:\w+$' -or $st.Left.Extent.Text -match 'uiText|appDir|logFile|cacheDir'){continue}
 $r=$st.Right.Extent.Text;if($r.Length -gt 4000){continue}
 $cmds=@($st.Right.FindAll({param($n) $n -is [Management.Automation.Language.CommandAst]},$true)|ForEach-Object {$_.GetCommandName()})
 if(@($cmds|Where-Object {$_ -notin 'New-Object','T'}).Count -or $r -match 'New-Object (System\.Windows|System\.Diagnostics)|\[IO\.|\[System\.IO'){continue}
 try{. ([scriptblock]::Create($st.Extent.Text))}catch{}
}
function T([string]$s,[string]$lang){$s}
function Log([string]$m){if($env:FX_DEBUG){Write-Host "LOG $m"}}
foreach($n in 'Draw-Chart','Draw-Lanes','Refresh-Sounds','Refresh-References','Update-EditHistoryUI','Stop-SoundPreview','Update-BgmLockUI','Write-OperationHistory','Request-BgmAutoAlign','Show-ResourceJournalWarning','Update-AnchorWindow','Stop-DtxPlayback','Update-WaveformData'){. ([scriptblock]::Create("function $n {}"))}
$script:prompts=New-Object System.Collections.ArrayList
function Prompt([string]$s){[void]$script:prompts.Add($s)}
function Get-PreviewFFmpeg {$ffmpeg}
$script:recycled=New-Object System.Collections.ArrayList
function Remove-ToRecycleBin([string]$path){[void]$script:recycled.Add($path);[IO.File]::Delete($path)}
function New-Box {[pscustomobject]@{Text='';IsEnabled=$true;IsChecked=$false;SelectedItem=$null;SelectedIndex=-1}}
foreach($n in 'status','fileLabel','InfoName','SelectedSound','RefIdBox','RefPathBox','UndoBtn','HistoryRedoBtn','ReplaceBtn'){Set-Variable -Name $n -Value (New-Box)}
$soundList=$null;$window=$null;$HistoryList=$null
$script:playbackEditLocked=$false;$script:bgmRefLocked=$false;$script:waveEnabled=$false;$script:quickSlots=@{}
$script:selection=New-Object System.Collections.ArrayList;$script:anchors=New-Object System.Collections.ArrayList;$script:marks=New-Object System.Collections.ArrayList
$tmp=Join-Path ([IO.Path]::GetTempPath()) ('DtxSoundFx_'+[Guid]::NewGuid().ToString('N'));[void][IO.Directory]::CreateDirectory($tmp);$script:appDir=$tmp
$script:cacheDir=Join-Path $tmp 'cache';[void][IO.Directory]::CreateDirectory($script:cacheDir)
$script:checks=0
function Check([bool]$ok,[string]$what){$script:checks++;if(-not $ok){throw "FAIL $what"};Write-Host ('PASS: '+$what)}
function Throws([scriptblock]$b){try{& $b;return $false}catch{return $true}}
function New-Tone([string]$path,[double]$sec,[string]$extra=''){
 $p=New-Object Diagnostics.ProcessStartInfo $ffmpeg,('-hide_banner -loglevel error -nostdin -y -f lavfi -i "sine=frequency=440:duration='+$sec.ToString([Globalization.CultureInfo]::InvariantCulture)+'" -ar 44100 -ac 1 '+$extra+' "'+$path+'"')
 $p.UseShellExecute=$false;$p.CreateNoWindow=$true;$pr=[Diagnostics.Process]::Start($p);$pr.WaitForExit();if($pr.ExitCode -ne 0){throw 'tone'}
}
function Get-Len([string]$path){Get-FxPcmDuration (Convert-ToPreviewWav $path)}
function Get-Sha([string]$p){(Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash}
function New-Song([string]$name){
 $d=Join-Path $tmp $name;[void][IO.Directory]::CreateDirectory($d)
 New-Tone (Join-Path $d 'bd.wav') 0.25;New-Tone (Join-Path $d 'sn.ogg') 0.3 '-c:a libvorbis';New-Tone (Join-Path $d 'bgm.ogg') 1 '-c:a libvorbis'
 $p=Join-Path $d 'mstr.dtx'
 [IO.File]::WriteAllText($p,("#TITLE: t`r`n#BPM: 120`r`n#WAV01: bd.wav`r`n#WAV02: sn.ogg`r`n#WAV03: bgm.ogg`r`n#VOLUME02: 80`r`n#00101: 03`r`n#00112: 0202`r`n#00212: 02`r`n#00213: 01`r`n"),[Text.Encoding]::GetEncoding(932))
 return $p
}
try{
 # ---- 1. filter chain and limits
 $p0=Get-FxDefaultParams
 Check (Test-FxIsNeutral $p0) 'default values = no adjustment'
 Check ((Get-FxFilterChain $p0 0.5) -eq 'aformat=sample_fmts=fltp:sample_rates=44100:channel_layouts=stereo') 'no adjustment = format only'
 $p=Get-FxDefaultParams;$p.Pitch=12.0
 Check ((Get-FxFilterChain $p 0.5).Contains('asetrate=88200,aresample=44100')) '+12 semitones = double rate'
 $p=Get-FxDefaultParams;$p.Low=3;$p.Mid=-2.5;$p.High=6;$p.Gain=-3
 $c=Get-FxFilterChain $p 0.5
 Check ($c.Contains('bass=g=3:f=120') -and $c.Contains('equalizer=f=1000:t=o:w=1.2:g=-2.5') -and $c.Contains('treble=g=6:f=4000') -and $c.Contains('volume=-3dB') -and -not $c.Contains('aecho')) 'EQ and gain filters, no reverb'
 $p=Get-FxDefaultParams;$p.Reverb=50;$p.Tail=400
 $c=Get-FxFilterChain $p 0.5
 Check ($c.Contains('apad=pad_dur=0.4') -and $c.Contains('aecho=') -and $c.Contains('atrim=end=0.9') -and $c.Contains('afade=t=out:st=0.6:d=0.3')) 'reverb: tail padded, then cut at length + tail with a fade'
 Check ((Limit-FxValue 'Pitch' '99') -eq 12 -and (Limit-FxValue 'Pitch' '-3.14') -eq -3.1 -and (Limit-FxValue 'Tail' 'abc') -eq 400 -and (Limit-FxValue 'Reverb' '-5') -eq 0) 'values are clamped, rounded to the step; bad text = default'
 Check (Throws {Limit-FxValue 'Nope' 1}) 'unknown setting refused'
 # ---- 1b. shorten the sound's own tail (Decay / Cut)
 $p=Get-FxDefaultParams;$p.Decay=50
 Check (-not (Test-FxIsNeutral $p)) 'tail decay alone counts as an adjustment'
 $c=Get-FxFilterChain $p 0.5 0.1
 Check ($c.Contains('afade=t=out:st=0.12:d=1.6667:curve=exp') -and -not $c.Contains('atrim')) 'decay: exponential fade starts 20 ms after the loudest hit; nothing trimmed when the sound is shorter'
 $p=Get-FxDefaultParams;$p.Decay=100
 Check ((Get-FxFilterChain $p 3 0.1).Contains('curve=exp,atrim=end=0.9533')) 'decay 100%: silent rest is trimmed (hit + 20 ms + 0.833 s)'
 $p=Get-FxDefaultParams;$p.Decay=50;$p.Pitch=12
 Check ((Get-FxFilterChain $p 2 0.2).Contains('afade=t=out:st=0.12:')) 'decay start follows the pitch change (hit moves earlier)'
 $p=Get-FxDefaultParams;$p.Cut=300
 Check (-not (Test-FxIsNeutral $p)) 'cut alone counts as an adjustment'
 Check ((Get-FxFilterChain $p 0.5).Contains('atrim=end=0.3,afade=t=out:st=0.225:d=0.075')) 'cut: kept 300 ms with a 75 ms fade-out'
 Check (-not (Get-FxFilterChain $p 0.2).Contains('atrim')) 'cut longer than the sound: nothing cut'
 $p.Reverb=50;$p.Tail=400
 Check ((Get-FxFilterChain $p 0.5).Contains('atrim=end=0.7,afade=t=out:st=0.4:d=0.3')) 'cut then reverb: added reverb tail counts from the cut length'
 Check ((Limit-FxValue 'Cut' '5000') -eq 3000 -and (Limit-FxValue 'Decay' '-1') -eq 0 -and (Limit-FxValue 'Decay' '37.6') -eq 38) 'cut and decay values are clamped'
 # real sound: a ringing tone (hit at 50 ms, long natural fade) -> decay keeps the hit, shortens the ring
 $ring=Join-Path $tmp 'ring.wav'
 New-Tone $ring 2 '-af "afade=t=in:d=0.05,afade=t=out:st=0.05:d=1.95:curve=qsin"'
 function Get-Env([string]$wav){
  $b=[IO.File]::ReadAllBytes($wav);$n=[int](($b.Length-44)/2);$s=New-Object 'int16[]' $n;[Buffer]::BlockCopy($b,44,$s,0,$n*2)
  $c=[int16[]]$s.Clone();[Array]::Sort($c);$peak=[math]::Max([math]::Abs([int]$c[0]),[int]$c[$n-1])
  $last=0;$w=882;for($i=0;$i+$w -le $n;$i+=$w){$m=0;for($j=$i;$j -lt $i+$w;$j+=7){$v=[math]::Abs([int]$s[$j]);if($v -gt $m){$m=$v}};if($m -ge $peak*0.01){$last=$i+$w}}
  [pscustomobject]@{PeakDb=20*[math]::Log10([math]::Max(1,$peak)/32768.0);Minus40=$last/2/44100.0;Peak=([double]([Array]::IndexOf($s,[int16]$c[$n-1]))/2/44100.0)}
 }
 $e0=Get-Env (Convert-ToPreviewWav $ring)
 Check ([math]::Abs((Get-FxPeakTime (Convert-ToPreviewWav $ring))-0.05) -lt 0.06) 'loudest hit found near 50 ms'
 $p=Get-FxDefaultParams;$p.Decay=60;$outD=Join-Path $tmp 'ring_decay.wav';Invoke-FxRender $ring $p $outD
 $e1=Get-Env (Convert-ToPreviewWav $outD)
 Write-Host ('  ring: -40 dB point {0:0.00}s -> {1:0.00}s, peak {2:0.0} -> {3:0.0} dB' -f $e0.Minus40,$e1.Minus40,$e0.PeakDb,$e1.PeakDb)
 Check ($e1.Minus40 -lt $e0.Minus40*0.6 -and [math]::Abs($e1.PeakDb-$e0.PeakDb) -lt 0.5) 'decay 60%: ring dies much sooner, the hit keeps its level'
 $p=Get-FxDefaultParams;$p.Cut=300;$outC=Join-Path $tmp 'ring_cut.wav';Invoke-FxRender $ring $p $outC
 Check ([math]::Abs((Get-Len $outC)-0.3) -lt 0.02) 'cut 300 ms: new sound is 0.3 s long'
 $pf2=Join-Path $tmp 'tail.sfx.json';$p=Get-FxDefaultParams;$p.Decay=40;$p.Cut=500;Save-FxPreset $p $pf2;$back=Read-FxPreset $pf2
 Check ($back.Decay -eq 40 -and $back.Cut -eq 500) 'settings file keeps decay and cut'
 [IO.File]::WriteAllText($pf2,'{"Type":"DTXChartEditor.SoundFx","Pitch":1}');$back=Read-FxPreset $pf2
 Check ($back.Decay -eq 0 -and $back.Cut -eq 0 -and $back.Pitch -eq 1) 'older settings file without them: decay and cut stay off'
 foreach($k in '收尾速度 %','尾音長度 ms（0＝不剪）','音高與音色','縮短尾音（減少原本的回音、餘音）','加殘響（讓聲音更有空間感，尾巴會變長）'){if(-not $appText.Contains("`n"+$k+"`t")){throw "FAIL no translation row: $k"}}
 Check $true 'new labels and group titles have EN/JA/KO rows'
 # ---- 2. load a chart (copy in temp)
 $chart=New-Song 'song';$dir=Split-Path $chart
 Read-Dtx $chart
 $rows=@(Get-FxSoundRows)
 Check ($rows.Count -eq 2 -and ($rows.Id -join ',') -eq '01,02') 'list has the two drum sounds, not the BGM (WAV03)'
 Check (($rows | Where-Object Id -eq '02').Volume -eq 80 -and ($rows | Where-Object Id -eq '02').Notes -eq 3) 'list shows volume 80 and 3 Notes for WAV02'
 # ---- 3. real rendering
 $o1=Join-Path $tmp 'r1.wav';$p=Get-FxDefaultParams;$p.Pitch=12.0;Invoke-FxRender (Join-Path $dir 'bd.wav') $p $o1
 $l1=Get-Len $o1;Check ([math]::Abs($l1-0.125) -lt 0.02) ('+12 semitones halves the length (0.25 s -> '+[math]::Round($l1,3)+' s)')
 $o2=Join-Path $tmp 'r2.ogg';$p=Get-FxDefaultParams;$p.Reverb=60;$p.Tail=400;Invoke-FxRender (Join-Path $dir 'sn.ogg') $p $o2
 $l2=Get-Len $o2;Check ([math]::Abs($l2-0.7) -lt 0.03) ('reverb tail capped: 0.3 s + 0.4 s -> '+[math]::Round($l2,3)+' s (OGG output)')
 $o3=Join-Path $tmp 'r3.wav';$p=Get-FxDefaultParams;$p.Low=6;$p.High=-6;$p.Gain=-6;Invoke-FxRender (Join-Path $dir 'bd.wav') $p $o3
 Check ([math]::Abs((Get-Len $o3)-0.25) -lt 0.02) 'EQ / gain keep the length'
 # ---- 4. refusals
 $p=Get-FxDefaultParams
 Check (Throws {Invoke-FxCreate 'a' '02' $p}) 'nothing adjusted: nothing saved'
 $p.Low=4
 Check (Throws {Invoke-FxCreate 'a' '03' $p}) 'BGM refused'
 Check (Throws {Invoke-FxCreate 'c' '02' $p}) 'c without selected Notes refused'
 Check (@(Get-ChildItem $dir -Filter '*_fx*').Count -eq 0) 'refusals leave no file behind'
 # ---- 5. a: new file + reference, Notes unchanged
 $undo0=$script:undoStack.Count
 $ra=Invoke-FxCreate 'a' '02' $p
 $fa=Join-Path $dir 'sn_fx01.ogg'
 Check ([IO.File]::Exists($fa) -and $ra.File -eq 'sn_fx01.ogg') 'a: sn_fx01.ogg made in the chart folder, same format'
 Check ($script:sounds[$ra.Id] -eq 'sn_fx01.ogg' -and @($script:lines | Where-Object {$_ -eq ('#WAV'+$ra.Id+': sn_fx01.ogg')}).Count -eq 1) ('a: new reference #WAV'+$ra.Id)
 Check (@($script:lines | Where-Object {$_ -match ('^#VOLUME'+$ra.Id+': 80$')}).Count -eq 1) 'a: new reference keeps volume 80'
 Check (@($script:events | Where-Object {$_.Id -eq '02'}).Count -eq 3 -and $ra.Notes -eq 0) 'a: Notes unchanged'
 Check ($script:audioLibrary.ContainsKey($fa) -and $script:selectedWav -eq $ra.Id) 'a: in the sound list and chosen for new Notes'
 Check ($script:undoStack.Count -eq $undo0+1 -and $script:dirty) 'a: one undo step, chart marked changed'
 # ---- 6. b: every Note of the sound
 $rb=Invoke-FxCreate 'b' '02' $p
 Check ($rb.File -eq 'sn_fx02.ogg' -and $rb.Notes -eq 3 -and @($script:events | Where-Object {$_.Id -eq '02'}).Count -eq 0 -and @($script:events | Where-Object {$_.Id -eq $rb.Id}).Count -eq 3) 'b: sn_fx02.ogg, all 3 Notes moved to it'
 Check (@($script:events | Where-Object {$_.Id -eq '03' -and $_.Channel -eq '01'}).Count -eq 1) 'b: BGM Note untouched'
 Undo-LastEdit
 Check (@($script:events | Where-Object {$_.Id -eq '02'}).Count -eq 3 -and -not $script:sounds.ContainsKey($rb.Id)) 'Ctrl+Z undoes b (Notes back, reference gone)'
 # ---- 7. c: only the selected Notes
 $sel=@($script:events | Where-Object {$_.Id -eq '02' -and $_.Bar -eq 2})
 $script:selection.Clear();foreach($n in $sel){[void]$script:selection.Add($n)}
 $rc=Invoke-FxCreate 'c' '02' $p
 Check ($rc.Notes -eq 1 -and @($script:events | Where-Object {$_.Id -eq '02'}).Count -eq 2 -and @($script:events | Where-Object {$_.Id -eq $rc.Id -and $_.Bar -eq 2}).Count -eq 1) 'c: only the selected Note moved'
 Check ($rc.File -eq 'sn_fx03.ogg') 'c: next free name (sn_fx02.ogg still on disk after Ctrl+Z)'
 $script:selection.Clear()
 # ---- 8. at save: unused sounds found by real use (any name, any maker), nothing removed unless ticked
 function Show-FxUnusedDialog($scan){$script:shown=$scan;return $script:answer}
 $script:answer=$null
 $s8=Get-FxUnusedScan
 $rel=@($s8.Files | ForEach-Object {$_.Rel})
 Check ((@($s8.Refs.Id) -contains $ra.Id) -and (@($s8.Refs.Id) -notcontains '03') -and (@($s8.Refs.Id) -notcontains '02') -and (@($s8.Refs.Id) -notcontains $rc.Id)) ('① only references without Notes (WAV'+$ra.Id+'), never the BGM')
 Check (($rel -contains 'sn_fx02.ogg') -and ($rel -notcontains 'sn.ogg') -and ($rel -notcontains 'bd.wav') -and ($rel -notcontains 'bgm.ogg') -and ($rel -notcontains 'sn_fx03.ogg')) '② unreferenced file listed; used ones (BGM too) not'
 $only=@($s8.Files | Where-Object {$_.Rel -eq 'sn_fx01.ogg'})
 Check ($only.Count -eq 1 -and @($only[0].OnlyIds) -contains $ra.Id) '② a file used only by a Note-less reference is marked as such'
 [IO.File]::Copy((Join-Path $dir 'sn.ogg'),(Join-Path $dir 'renamed by me.ogg'))
 [void][IO.Directory]::CreateDirectory((Join-Path $dir 'kit'));[IO.File]::Copy((Join-Path $dir 'bd.wav'),(Join-Path $dir 'kit\x.wav'))
 foreach($d2 in '_editor','_backup_old'){[void][IO.Directory]::CreateDirectory((Join-Path $dir $d2));[IO.File]::Copy((Join-Path $dir 'bd.wav'),(Join-Path $dir ($d2+'\y.wav')))}
 [IO.File]::Copy((Join-Path $dir 'bd.wav'),(Join-Path $dir 'pre.wav'));[IO.File]::Copy((Join-Path $dir 'bd.wav'),(Join-Path $dir 'ghost.wav'));[IO.File]::Copy((Join-Path $dir 'bd.wav'),(Join-Path $dir 'other.wav'))
 $script:lines=[string[]]@($script:lines)+'#PREVIEW: pre.wav'
 $other=Join-Path $dir 'bsc.dtx';[IO.File]::WriteAllText($other,"#WAV01: other.wav`r`n#WAV02: ghost.ogg ; missing, played from ghost.wav`r`n#00112: 0102`r`n",[Text.Encoding]::GetEncoding(932))
 $rel=@((Get-FxUnusedScan).Files | ForEach-Object {$_.Rel})
 Check (($rel -notcontains 'renamed by me.ogg') -and ($rel -notcontains 'kit\x.wav')) 'v0.9.5: files this chart never used are not listed (the folder is not walked)'
 [IO.File]::Copy((Join-Path $dir 'bd.wav'),(Join-Path $dir 'kit\old.wav'));[IO.File]::AppendAllText($chart,"#WAV0Z: kit\old.wav`r`n",[Text.Encoding]::GetEncoding(932))
 $rel=@((Get-FxUnusedScan).Files | ForEach-Object {$_.Rel})
 Check ($rel -contains 'kit\old.wav') 'a file the saved chart referred to (now removed in the editor) is listed, subfolder too'
 Check (-not ($rel -match '^_editor\\|^_backup')) '_editor and _backup folders are left alone'
 Check (($rel -notcontains 'pre.wav') -and ($rel -notcontains 'other.wav') -and ($rel -notcontains 'ghost.wav')) '#PREVIEW, other difficulties and the .ogg->.wav fallback count as used'
 Check ($null -eq (Invoke-FxUnusedBeforeSave (Join-Path $tmp 'elsewhere\x.dtx')) -and $null -eq $script:shown) 'Save As into another folder: no question'
 $refs0=$script:sounds.Count;$lines0=$script:lines.Count
 Check ($null -eq (Invoke-FxUnusedBeforeSave $chart) -and $null -ne $script:shown -and $script:sounds.Count -eq $refs0 -and $script:lines.Count -eq $lines0) 'keep all: nothing removed'
 $script:answer=[pscustomobject]@{Ids=@($ra.Id);Files=@((Join-Path $dir 'sn_fx01.ogg'),(Join-Path $dir 'sn_fx02.ogg'),(Join-Path $dir 'kit\old.wav'),(Join-Path $dir 'kit\x.wav'))}
 $picked=@(Invoke-FxUnusedBeforeSave $chart)
 Check ((-not $script:sounds.ContainsKey($ra.Id)) -and @($script:lines | Where-Object {$_ -match ('^#(WAV|VOLUME)'+$ra.Id)}).Count -eq 0 -and $picked.Count -eq 4) 'ticked reference removed from the chart (with its volume line)'
 Check ([IO.File]::Exists((Join-Path $dir 'sn_fx01.ogg'))) 'files are not touched before the save'
 $script:recycled.Clear()
 Check ((Remove-FxUnusedFiles $picked) -eq 3 -and [IO.File]::Exists((Join-Path $dir 'kit\x.wav')) -and -not [IO.File]::Exists((Join-Path $dir 'kit\old.wav')) -and -not [IO.File]::Exists((Join-Path $dir 'sn_fx01.ogg')) -and [IO.File]::Exists((Join-Path $dir 'renamed by me.ogg'))) 'after the save: only the ticked files that were offered go to the Recycle Bin (kit\x.wav was never offered)'
 $rd=Invoke-FxCreate 'a' '02' $p
 $fd=Join-Path $dir $rd.File
 Check ((Remove-FxUnusedFiles @($fd)) -eq 0 -and [IO.File]::Exists($fd)) 'a ticked file whose reference was kept is not deleted'
 Check ((Remove-FxUnusedFiles @((Join-Path $dir 'sn.ogg'))) -eq 0 -and [IO.File]::Exists((Join-Path $dir 'sn.ogg'))) 'a used file is never deleted'
 [IO.File]::Delete($other)
 # ---- 9. overwrite original
 $bd=Join-Path $dir 'bd.wav';$h0=Get-Sha $bd
 [IO.File]::WriteAllText((Join-Path $dir 'ext.dtx'),"#WAV01: bd.wav`r`n",[Text.Encoding]::GetEncoding(932))
 Check ((Get-FxOtherChartsUsing $bd) -contains 'ext.dtx') 'warning lists the other chart that uses the file'
 [FxBox]::Answer='No'
 Check (-not (Invoke-FxOverwrite '01' $p) -and (Get-Sha $bd) -eq $h0) 'overwrite: No = file unchanged'
 [FxBox]::Answer='Yes'
 Check ((Invoke-FxOverwrite '01' $p) -and (Get-Sha $bd) -ne $h0 -and [math]::Abs((Get-Len $bd)-0.25) -lt 0.02) 'overwrite: Yes = file replaced, still a 0.25 s WAV'
 Check (@(Get-ChildItem $dir -Filter '~fx_tmp_*').Count -eq 0 -and @(Get-ChildItem $dir -Filter 'bd*.bak').Count -eq 0) 'overwrite: no temp or backup file left'
 Check (Throws {Invoke-FxOverwrite '01' (Get-FxDefaultParams)}) 'overwrite with nothing adjusted refused'
 # ---- 10. missing file
 [IO.File]::Delete($bd);$script:sourcePaths.Remove('01')
 Check (Throws {Invoke-FxCreate 'a' '01' $p}) 'missing sound file refused'
 # ---- 11. presets
 $pp=Get-FxDefaultParams;$pp.Pitch=-2.5;$pp.Reverb=30;$pf=Join-Path $tmp 'x.sfx.json'
 Save-FxPreset $pp $pf;$back=Read-FxPreset $pf
 Check ($back.Pitch -eq -2.5 -and $back.Reverb -eq 30 -and $back.Tail -eq 400) 'settings file round trip'
 [IO.File]::WriteAllText($pf,'{"Type":"DTXChartEditor.SoundFx","Pitch":50,"Gain":"x"}')
 $back=Read-FxPreset $pf;Check ($back.Pitch -eq 12 -and $back.Gain -eq 0) 'settings file values clamped'
 [IO.File]::WriteAllText($pf,'{"Type":"other"}');Check (Throws {Read-FxPreset $pf}) 'other JSON refused'
 # ---- 12. wiring
 Check ($appText.Contains('x:Name="SoundFxBtn"') -and ($appText.Contains("'DtxmPlayBtn','SoundFxBtn',") -or $appText.Contains("'DtxmPlayBtn','DtxmPickBtn','SoundFxBtn',")) -and $appText.Contains('$SoundFxBtn.Add_Click({UiSafe {if($script:fxOpen){Close-FxPanel}else{Show-SoundFxWindow}}})')) 'top-right button wired (opens / closes the side panel)'
 Check ($appText.Contains('$fxUnusedFiles=Invoke-FxUnusedBeforeSave $dest') -and $appText.Contains('if($script:saveCommitted -and $fxUnusedFiles){try{[void](Remove-FxUnusedFiles $fxUnusedFiles)}')) 'asked before writing; files removed only after a successful save'
 $lits=@([regex]::Matches($appText.Substring($appText.IndexOf('# ===== v0.9.2: sound adjust'),$appText.IndexOf('function Get-BpmTagMode {')-$appText.IndexOf('# ===== v0.9.2: sound adjust')),"\(T '((?:[^']|'')*)'") | ForEach-Object {$_.Groups[1].Value.Replace("''","'")} | Select-Object -Unique)
 $miss=@($lits | Where-Object {-not $appText.Contains("`n"+$_+"`t")})
 Check ($miss.Count -eq 0) ('every new text has EN / JA / KO ('+$lits.Count+' texts)'+$(if($miss.Count){': missing '+($miss -join ' | ')}else{''}))
 Write-Host ("ALL PASSED: $($script:checks) checks (sound adjust: filters, rendering, a/b/c, BGM refused, overwrite only after Yes, unused files only after Yes, presets)") -ForegroundColor Green
}catch{
 Write-Host $_.Exception.Message -ForegroundColor Red;Write-Host $_.ScriptStackTrace;exit 1
}finally{
 try{[IO.Directory]::Delete($tmp,$true)}catch{}
}
