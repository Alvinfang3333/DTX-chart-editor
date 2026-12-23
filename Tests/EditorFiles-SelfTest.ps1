# v0.9.2 editor files: one save backup (_editor\<chart>.dtx.bak), side files in _editor (old place still read and moved
# on open, nothing lost), and the old .previous_*.bak cleanup that only works after a yes. Real editor functions, temp files only.
$ErrorActionPreference='Stop'
Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase,System.Windows.Forms
if(-not ('EfBox' -as [type])){Add-Type 'public static class EfBox{public static string Answer="Yes";public static int Count=0;public static string Show(params object[] a){Count++;return Answer;}}'}
$root=Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$appText=[IO.File]::ReadAllText((Join-Path $root 'App/DTXChartEditor.ps1'));$modText=[IO.File]::ReadAllText((Join-Path $root 'Modules/DtxResourceSafety.ps1'))
$box='[System.Windows.MessageBox]::Show(';$appText=$appText.Replace($box,'[EfBox]::Show(');$modText=$modText.Replace($box,'[EfBox]::Show(')
$astA=[Management.Automation.Language.Parser]::ParseInput($appText,[ref]$null,[ref]$null);$astM=[Management.Automation.Language.Parser]::ParseInput($modText,[ref]$null,[ref]$null)
$isFn={param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst]}
$all=New-Object Text.StringBuilder;foreach($f in @($astA.FindAll($isFn,$false))+@($astM.FindAll($isFn,$false))){[void]$all.AppendLine($f.Extent.Text)}
. ([scriptblock]::Create($all.ToString()))
foreach($st in $astA.EndBlock.Statements){
 if($st -isnot [Management.Automation.Language.AssignmentStatementAst] -or $st.Left.Extent.Text -notmatch '^\$script:\w+$' -or $st.Left.Extent.Text -match 'uiText|appDir|logFile'){continue}
 $r=$st.Right.Extent.Text;if($r.Length -gt 1500){continue}
 $cmds=@($st.Right.FindAll({param($n) $n -is [Management.Automation.Language.CommandAst]},$true)|ForEach-Object {$_.GetCommandName()})
 if(@($cmds|Where-Object {$_ -notin 'New-Object','T'}).Count -or $r -match 'New-Object (System\.Windows|System\.Diagnostics)|\[IO\.|\[System\.IO'){continue}
 try{. ([scriptblock]::Create($st.Extent.Text))}catch{}
}
function T([string]$s,[string]$lang){$s}
$script:prompts=New-Object System.Collections.ArrayList
function Log([string]$m){if($env:EF_DEBUG){Write-Host "LOG $m"}};foreach($n in 'Draw-Chart','Draw-Lanes','Refresh-Sounds','Refresh-References','Update-EditHistoryUI','Stop-SoundPreview','Update-BgmLockUI','Set-VolStatus','Build-VolRows','Write-OperationHistory','Request-BgmAutoAlign','Show-ResourceJournalWarning','Update-AnchorWindow','Stop-DtxPlayback','Update-WaveformData'){. ([scriptblock]::Create("function $n {}"))}
function Prompt([string]$s){[void]$script:prompts.Add($s)}
function Get-PreviewFFmpeg {$null}
function Show-ChoiceDialog([string]$title,[string]$message){0}
function Confirm-XmlImport {$true}
function Get-XmlImportBgmLine {''}
$script:recycled=New-Object System.Collections.ArrayList
function Remove-ToRecycleBin([string]$path){[void]$script:recycled.Add($path);[IO.File]::Delete($path)}
function New-Box {[pscustomobject]@{Text='';IsEnabled=$true;IsChecked=$false;SelectedItem=$null;SelectedIndex=-1}}
foreach($n in 'status','fileLabel','InfoName','SelectedSound','RefIdBox','RefPathBox','UndoBtn','HistoryRedoBtn','ReplaceBtn'){Set-Variable -Name $n -Value (New-Box)}
$soundList=$null;$window=$null;$HistoryList=$null
$script:playbackEditLocked=$false;$script:bgmRefLocked=$false;$script:waveEnabled=$false;$script:quickSlots=@{}
$script:selection=New-Object System.Collections.ArrayList;$script:anchors=New-Object System.Collections.ArrayList;$script:marks=New-Object System.Collections.ArrayList
$tmp=Join-Path ([IO.Path]::GetTempPath()) ('DtxEditorFiles_'+[Guid]::NewGuid().ToString('N'));[void][IO.Directory]::CreateDirectory($tmp);$script:appDir=$tmp
$script:checks=0
function Check([bool]$ok,[string]$what){$script:checks++;if(-not $ok){throw "FAIL $what"}}
function New-Song([string]$name){$d=Join-Path $tmp $name;[void][IO.Directory]::CreateDirectory($d);[IO.File]::WriteAllBytes((Join-Path $d 's01.wav'),[Text.Encoding]::ASCII.GetBytes('sound'));$p=Join-Path $d 'mstr.dtx';[IO.File]::WriteAllText($p,("#TITLE: t`r`n#BPM: 120`r`n#WAV01: s01.wav`r`n#00112: 01`r`n"),[Text.Encoding]::GetEncoding(932));$p}
$utf=New-Object Text.UTF8Encoding($false)
$old=@{
 '.marks.txt'="3`t4`tverse`r`n7`t0`t`r`n"
 '.anchors.txt'="# a`r`n#BGM`tbgm.ogg`r`n2`t0`t1.5`r`n5`t1`t4.25`r`n"
 '.bgmcut.txt'="Head`t1.5`r`nTail`t9`r`nFadeIn`t2`r`nFadeOut`t1`r`n"
 '.quickslots.txt'="Q`t01`tBD`r`nW`t01`tSN`r`n"
}
try{
 # ---- 1. an old chart: side files beside the chart move into _editor on open, nothing is lost
 $p=New-Song 'old';$d=Split-Path $p;foreach($k in $old.Keys){[IO.File]::WriteAllText((Join-Path $d ('mstr'+$k)),$old[$k],$utf)}
 Read-Dtx $p
 foreach($k in $old.Keys){
  Check (-not (Test-Path (Join-Path $d ('mstr'+$k)))) "old $k is no longer beside the chart"
  Check ([IO.File]::ReadAllText((Join-Path $d ('_editor\mstr'+$k))) -ceq $old[$k]) "$k moved into _editor with the same content"
 }
 Check ($script:marks.Count -eq 2 -and $script:marks[0].Label -eq 'verse') 'marks loaded after the move'
 Check ($script:anchors.Count -eq 2 -and $script:anchorBgm -eq 'bgm.ogg') 'anchors loaded after the move'
 Check ($script:bgmCut.Head -eq 1.5 -and $script:bgmCut.Tail -eq 9 -and $script:bgmCut.FadeIn -eq 2) 'trim lines loaded after the move'
 Check ($script:quickSlots.Count -eq 2 -and $script:quickSlots['W'].Lane -eq 'SN') 'quick slots loaded after the move'
 # ---- 2. new place first; old place still read when the move did not happen
 $p=New-Song 'both';$d=Split-Path $p;[void][IO.Directory]::CreateDirectory((Join-Path $d '_editor'))
 [IO.File]::WriteAllText((Join-Path $d 'mstr.marks.txt'),"1`t0`told`r`n",$utf);[IO.File]::WriteAllText((Join-Path $d '_editor\mstr.marks.txt'),"2`t0`tnew`r`n",$utf)
 Read-Dtx $p
 Check ($script:marks.Count -eq 1 -and $script:marks[0].Label -eq 'new') 'when both exist the _editor file wins'
 Check ([IO.File]::ReadAllText((Join-Path $d 'mstr.marks.txt')) -ceq "1`t0`told`r`n") 'and the old one is left untouched'
 $p=New-Song 'oldonly';$d=Split-Path $p;[IO.File]::WriteAllText((Join-Path $d 'mstr.marks.txt'),"6`t2`tkept`r`n",$utf);$script:file=$p
 Check ((Get-SidecarReadPath '.marks.txt') -eq (Join-Path $d 'mstr.marks.txt')) 'old place is read when there is no _editor file'
 Load-Marks;Check ($script:marks.Count -eq 1 -and $script:marks[0].Bar -eq 6) 'marks load from the old place'
 # ---- 3. saving writes into _editor; clearing removes both places
 [void]$script:marks.Add([pscustomobject]@{Bar=9;Slot=1;Label='x'});Save-Marks
 Check ([IO.File]::ReadAllText((Join-Path $d '_editor\mstr.marks.txt')).Contains("9`t1`tx")) 'marks are saved into _editor'
 $script:marks.Clear();Save-Marks
 Check (-not (Test-Path (Join-Path $d '_editor\mstr.marks.txt')) -and -not (Test-Path (Join-Path $d 'mstr.marks.txt'))) 'no marks: no file in either place'
 $script:anchors.Clear();[void]$script:anchors.Add([pscustomobject]@{Bar=1;Beat=0.0;Sec=0.5});$script:anchorBgm='b.ogg';Save-Anchors
 Check (Test-Path (Join-Path $d '_editor\mstr.anchors.txt')) 'anchors are saved into _editor'
 $script:quickSlots=@{Q=[pscustomobject]@{Id='01';Lane='BD'}};Save-QuickSlots;Check (Test-Path (Join-Path $d '_editor\mstr.quickslots.txt')) 'quick slots are saved into _editor'
 $script:bgmCut=@{Head=1.0;Tail=$null;FadeIn=$script:fadeInDefault;FadeOut=$script:fadeOutDefault};Save-BgmCut;Check (Test-Path (Join-Path $d '_editor\mstr.bgmcut.txt')) 'trim lines are saved into _editor'
 # ---- 4. saving the chart keeps exactly one backup, the newest
 $p=New-Song 'save';$d=Split-Path $p;Read-Dtx $p;$first=[IO.File]::ReadAllBytes($p)
 [void]$script:events.Add((MakeNote 2 '12' 0 1 '01'));$script:edited['002_12']=$true;$script:dirty=$true;Commit-EditorSave $p 'save'
 $bak=Join-Path $d '_editor\mstr.dtx.bak'
 Check ([IO.File]::Exists($bak) -and [Convert]::ToBase64String([IO.File]::ReadAllBytes($bak)) -eq [Convert]::ToBase64String($first)) 'first save: _editor\mstr.dtx.bak holds the file before the save'
 $second=[IO.File]::ReadAllBytes($p)
 [void]$script:events.Add((MakeNote 3 '12' 0 1 '01'));$script:edited['003_12']=$true;$script:dirty=$true;Commit-EditorSave $p 'save'
 if($env:EF_DEBUG){Get-ChildItem $d -Recurse -File|%{$_.FullName.Substring($d.Length)+' '+$_.Length};'file changed: '+([Convert]::ToBase64String([IO.File]::ReadAllBytes($p)) -ne [Convert]::ToBase64String($second))}
 Check ([Convert]::ToBase64String([IO.File]::ReadAllBytes($bak)) -eq [Convert]::ToBase64String($second)) 'second save: the backup is overwritten with the newer version'
 $left=@(Get-ChildItem $d -Recurse -File | Where-Object {$_.Name -like '*.bak' -or $_.Name -like '._dtx_*'})
 Check ($left.Count -eq 1 -and $left[0].FullName -eq $bak) ('only one .bak and no temp files are left: '+(@($left|ForEach-Object {$_.Name}) -join ', '))
 Check (@(Get-ChildItem $d -Filter '*.previous_*').Count -eq 0) 'no .previous_ files are created any more'
 # ---- 5. set.def backup goes to _editor\set.def.bak (one file)
 Check ((Get-Command Write-SetDef).Definition.Contains("'set.def.bak'") -and -not (Get-Command Write-SetDef).Definition.Contains('.previous_')) 'set.def keeps one backup in _editor'
 # ---- 6. old .bak cleanup: lists, asks, and does nothing without a yes
 $p=New-Song 'clean';$d=Split-Path $p;$script:file=$p
 foreach($g in 'a1','b2','c3'){[IO.File]::WriteAllText((Join-Path $d ("mstr.dtx.previous_$g.bak")),'x',$utf)};[IO.File]::WriteAllText((Join-Path $d 'set.def.previous_d4.bak'),'x',$utf);[IO.File]::WriteAllText((Join-Path $d 'keep.bak'),'x',$utf)
 [void][IO.Directory]::CreateDirectory((Join-Path $d '_editor'));[IO.File]::WriteAllText((Join-Path $d '_editor\mstr.dtx.bak'),'x',$utf)
 Check (@(Get-OldBakFiles $d).Count -eq 4) 'the four old .previous_*.bak files are listed'
 [EfBox]::Answer='No';[EfBox]::Count=0;$script:recycled.Clear();Invoke-OldBakCleanup
 Check ([EfBox]::Count -eq 1 -and $script:recycled.Count -eq 0 -and @(Get-OldBakFiles $d).Count -eq 4) 'answering No removes nothing'
 [EfBox]::Answer='Yes';Invoke-OldBakCleanup
 Check ($script:recycled.Count -eq 4 -and @(Get-OldBakFiles $d).Count -eq 0) 'after Yes the old files go to the recycle bin'
 Check ((Test-Path (Join-Path $d 'keep.bak')) -and (Test-Path (Join-Path $d '_editor\mstr.dtx.bak')) -and (Test-Path $p)) 'other .bak files, the newest backup and the chart stay'
 [EfBox]::Count=0;$script:prompts.Clear();Invoke-OldBakCleanup;Check ([EfBox]::Count -eq 0 -and $script:prompts.Count -eq 1) 'nothing to clean: only a short note, no question'
 Check ($appText.Contains('Invoke-OldBakCleanup}') -and (Get-Command Show-ProjectMenu).Definition.Contains('清理舊 .bak 備份…')) 'the cleanup is in the project menu'
 Check (-not (Get-Command Read-Dtx).Definition.Contains('Invoke-OldBakCleanup')) 'opening a chart never cleans up by itself'
 # ---- 7. DTXMania preview: temp chart beside the song, bar argument, cleanup (DTXMania itself is replaced by a harmless process)
 Check ((Get-DtxmBarArg 0) -eq '-N-1' -and (Get-DtxmBarArg 20) -eq '-N20') 'bar 0 plays from the start, other bars use -N<bar>'
 $script:file=$null;$script:prompts.Clear();Start-DtxmPreview;Check ($script:prompts.Count -eq 1 -and -not $script:dtxmProc) 'no saved chart: asks to save first, starts nothing'
 $p=New-Song 'preview';$d=Split-Path $p;Read-Dtx $p;[void]$script:events.Add((MakeNote 4 '12' 0 1 '01'));$script:edited['004_12']=$true;$script:dirty=$true;$script:topBar=4.5
 $script:dtxmConfig=Join-Path $tmp 'DTXMania_Path.txt';$fake=Join-Path $env:SystemRoot 'System32\PING.EXE';[IO.File]::WriteAllText($script:dtxmConfig,$fake,$utf)
 $script:sent=New-Object System.Collections.ArrayList
 function Send-DtxmCommand([string]$exe,[string]$argText){[void]$script:sent.Add($argText);$si=New-Object System.Diagnostics.ProcessStartInfo($exe,'-n 30 127.0.0.1');$si.CreateNoWindow=$true;$si.UseShellExecute=$false;[System.Diagnostics.Process]::Start($si)}
 $msg=[Text.Encoding]::Unicode.GetString((ConvertTo-DtxmViewerMessage 'C:\a b\it''s.dtx' 12 $true))
 Check ($msg.Contains("ドラム音を発声する: true`n") -and $msg.Contains("再生開始小節番号: 12`n") -and $msg.Contains("Filename: 'C:\a b\it''s.dtx'`n") -and $msg.Contains("再生開始: true`n")) 'the viewer message turns the drum sounds on and names the bar and file'
 $script:piped=New-Object System.Collections.ArrayList;$script:pipeOk=$true
 function Send-DtxmPipe([byte[]]$body){if(-not $script:pipeOk){throw 'no pipe'};[void]$script:piped.Add([Text.Encoding]::Unicode.GetString($body))}
 Send-DtxmPlay 'x.dtx' 0;Check ($script:piped.Count -eq 2 -and $script:piped[0] -eq 'ping' -and $script:piped[1].Contains("再生開始小節番号: -1`n")) 'bar 0 is sent as -1 (from the start), after a ping'
 $script:pipeOk=$false
 $script:playbackEngine=$null;$before=[IO.File]::ReadAllBytes($p)
 Start-DtxmPreview;$tp=Join-Path $d '._dtx_preview.dtx'
 Check ([IO.File]::Exists($tp) -and [IO.File]::ReadAllText($tp,$script:encoding).Contains('#00412:')) 'the preview file holds the unsaved edit'
 Check ([Convert]::ToBase64String([IO.File]::ReadAllBytes($p)) -eq [Convert]::ToBase64String($before)) 'the chart itself is not saved by a preview'
 $script:dtxmWatch=[pscustomobject]@{ElapsedMilliseconds=9000};Step-DtxmPreview
 Check ($script:sent.Count -eq 2 -and $script:sent[0].StartsWith('-N-1 ') -and $script:sent[1] -eq ('-N4 "'+$tp+'"')) ('start, then (no pipe) the command line plays from bar 4: '+($script:sent -join ' | '))
 $first=$script:dtxmProc;Start-DtxmPreview;Check ($first.HasExited -and $script:dtxmProc -ne $first -and [IO.File]::Exists($tp)) 'a new preview closes the old one'
 $script:dtxmProc.Kill();[void]$script:dtxmProc.WaitForExit(3000);Step-DtxmPreview
 Check (-not $script:dtxmProc -and -not [IO.File]::Exists($tp)) 'when DTXMania is closed the preview file is removed'
 Start-DtxmPreview;Stop-DtxmPreview;Check (-not [IO.File]::Exists($tp) -and -not $script:dtxmProc) 'stop removes the preview file'
 $script:pipeOk=$true;$script:piped.Clear();$script:sent.Clear();Start-DtxmPreview;$script:dtxmWatch=[pscustomobject]@{ElapsedMilliseconds=9000};Step-DtxmPreview
 Check ($script:sent.Count -eq 1 -and $script:piped.Count -eq 2 -and $script:piped[1].Contains("再生開始小節番号: 4`n") -and $script:piped[1].Contains('ドラム音を発声する: true')) 'with the pipe: plays from bar 4 with drum sounds, no second command'
 Stop-DtxmPreview
 Check ((Get-Command Stop-DtxmPreview).Definition -notmatch 'Configuration\.yaml' -and $appText.Contains('try{Stop-DtxmPreview -Quiet}catch{}')) 'closing the editor stops the preview; DTXMania settings are never touched'
 Write-Host ("ALL PASSED: $($script:checks) checks (editor files in _editor, one save backup, cleanup only after Yes, DTXMania preview)") -ForegroundColor Green
}catch{
 Write-Host $_.Exception.Message -ForegroundColor Red;exit 1
}finally{
 try{[IO.Directory]::Delete($tmp,$true)}catch{}
}
