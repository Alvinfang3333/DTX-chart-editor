# v0.9.5 fixes: automatic backup, preview cache clean-up, sound list right-click menu, exact XML round trip,
# 放置快捷 RD lane, "play past the end" hint, read-only sound overwrite message, new texts in four languages.
# Runs the REAL editor functions without the main window. Temp files only; no chart of the user is touched.
$ErrorActionPreference='Stop'
if([Threading.Thread]::CurrentThread.ApartmentState -ne 'STA'){& powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File $PSCommandPath;exit $LASTEXITCODE}
Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase
$root=Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$appText=[IO.File]::ReadAllText((Join-Path $root 'App/DTXChartEditor.ps1'))
$ast=[Management.Automation.Language.Parser]::ParseInput($appText,[ref]$null,[ref]$null)
$fns=New-Object Text.StringBuilder
foreach($f in $ast.FindAll({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst]},$false)){[void]$fns.AppendLine($f.Extent.Text)}
. ([scriptblock]::Create($fns.ToString()))
foreach($st in $ast.EndBlock.Statements){
 if($st -isnot [Management.Automation.Language.AssignmentStatementAst] -or $st.Left.Extent.Text -notmatch '^\$script:\w+$' -or $st.Left.Extent.Text -match 'appDir|logFile|fxPanelFile|autoBackupRoot|cacheDir'){continue}
 $r=$st.Right.Extent.Text;if($r.Length -gt 3000){continue}
 $cmds=@($st.Right.FindAll({param($n) $n -is [Management.Automation.Language.CommandAst]},$true)|ForEach-Object {$_.GetCommandName()})
 if(@($cmds|Where-Object {$_ -notin 'New-Object','T','Join-Path'}).Count -or $r -match 'New-Object (System\.Windows|System\.Diagnostics)|\[IO\.|\[System\.IO'){continue}
 try{. ([scriptblock]::Create($st.Extent.Text))}catch{}
}
function T([string]$s,[string]$lang){$s}
$script:logLines=New-Object System.Collections.ArrayList
function Log([string]$s){[void]$script:logLines.Add($s)}
$script:passed=0
function Check([bool]$ok,[string]$what){if(-not $ok){throw "FAIL $what"};$script:passed++;Write-Host "PASS $($script:passed) - $what"}
$script:laneByChannel=@{};for($i=0;$i -lt $script:channels.Count;$i++){$script:laneByChannel[[string]$script:channels[$i]]=$i};foreach($k in @($script:channelAlias.Keys)){$script:laneByChannel[[string]$k]=$script:laneByChannel[[string]$script:channelAlias[$k]]}
$tmp=Join-Path ([IO.Path]::GetTempPath()) ('DtxFix093_'+[Guid]::NewGuid().ToString('N'));[void][IO.Directory]::CreateDirectory($tmp)
$status=[pscustomobject]@{Text=''}
$window=$null
function Pump([scriptblock]$until,[int]$ms=20000){$sw=[Diagnostics.Stopwatch]::StartNew();while(-not (& $until) -and $sw.ElapsedMilliseconds -lt $ms){$fr=New-Object System.Windows.Threading.DispatcherFrame;$tm=New-Object System.Windows.Threading.DispatcherTimer;$tm.Interval=[TimeSpan]::FromMilliseconds(50);$tm.Add_Tick({param($s,$e) $s.Stop();$fr.Continue=$false}.GetNewClosure());$tm.Start();[System.Windows.Threading.Dispatcher]::PushFrame($fr)}}
function N([int]$bar,[string]$ch,[int]$num,[int]$den,[string]$id='01'){[pscustomobject]@{Bar=$bar;Channel=$ch;Numer=$num;Denom=$den;Id=$id}}
try{
 # ---------------------------------------------------------------- automatic backup
 $script:appDir=$tmp;$script:autoBackupRoot=Join-Path $tmp 'ab'
 $song=Join-Path $tmp 'song';[void][IO.Directory]::CreateDirectory($song);$dtx=Join-Path $song 'test.dtx';[IO.File]::WriteAllText($dtx,"#TITLE: t`r`n#BPM: 120`r`n#WAV01: a.wav`r`n")
 $script:file=$dtx;$script:lines=[string[]]@('#TITLE: t','#BPM: 120','#WAV01: a.wav');$script:sounds=@{'01'='a.wav'};$script:sourcePaths=@{};$script:pendingSoundCopies=@{};$script:audioLibrary=@{};$script:pendingBgmId=''
 $script:edited=@{};$script:events=New-Object System.Collections.ArrayList;$script:dirty=$false;$script:dragActive=$false
 Initialize-AutoBackup
 $s=$script:autoBackupSession
 Check ($s -and [IO.File]::Exists($s.Path) -and $script:autoBackupTimer.Interval.TotalMinutes -eq 3) 'start: a session file is written and the timer runs every 3 minutes'
 Check (-not (Invoke-AutoBackup 'timer')) 'no unsaved changes: no backup'
 $dir=Get-AutoBackupChartDir $dtx
 Check ($dir.StartsWith($script:autoBackupRoot) -and -not $dir.StartsWith($song)) 'backups go to their own folder, never next to the DTX'
 [void]$script:events.Add((N 1 '13' 0 4));$script:edited['001_13']=$true;$script:dirty=$true
 Check (Invoke-AutoBackup 'timer') 'unsaved changes: a backup is written'
 $j=[IO.File]::ReadAllText($s.Backup)|ConvertFrom-Json
 Check ($s.Pending -and [string]$j.Format -eq 'DTXEDITOR-RECOVERY-1' -and @($j.Events).Count -eq 1 -and [string]$j.SavedUtc -ne '' -and [string]$j.File -eq $dtx) 'the backup holds the editing state (recovery format, with time) and the session points at it'
 $sj=[IO.File]::ReadAllText($s.Path)|ConvertFrom-Json
 Check ($sj.Pending -eq $true -and [string]$sj.Backup -eq $s.Backup -and [int]$sj.Pid -eq $PID) 'session file on disk says a backup is pending'
 Check (-not (Invoke-AutoBackup 'timer')) 'nothing changed since the last backup: no new file'
 Check (@(Get-ChildItem -LiteralPath $dir -Filter *.tmp).Count -eq 0) 'no temp file left after writing'
 for($i=2;$i -le 13;$i++){[void]$script:events.Add((N $i '12' 0 4));[void](Invoke-AutoBackup 'timer');Start-Sleep -Milliseconds 15}
 Check (@(Get-ChildItem -LiteralPath $dir -Filter *.json).Count -eq 10) 'only the newest 10 backups of a chart are kept'
 $script:dragActive=$true;[void]$script:events.Add((N 20 '12' 0 4))
 Check ((-not (Invoke-AutoBackup 'timer')) -and $script:autoBackupTimer.Interval.TotalSeconds -eq 20) 'during a drag the backup waits and tries again in 20 seconds'
 $script:dragActive=$false
 Check ((Invoke-AutoBackup 'timer') -and $script:autoBackupTimer.Interval.TotalMinutes -eq 3) 'after the drag: written, normal interval again'
 # write failure: a file where the chart folder should be
 $oldFile=$script:file;$dtx2=Join-Path $song 'other.dtx';[IO.File]::WriteAllText($dtx2,'#TITLE: o');$script:file=$dtx2;$blk=Get-AutoBackupChartDir $dtx2;[IO.File]::WriteAllText($blk,'x')
 $status.Text='';[void](Invoke-AutoBackup 'timer');$t1=$status.Text;$status.Text='';[void]$script:events.Add((N 21 '12' 0 4));[void](Invoke-AutoBackup 'timer')
 Check ($t1 -like '⚠ 自動備份失敗*' -and $status.Text -eq '') 'a write failure is shown once in the status bar (no message box, no repeats)'
 [IO.File]::Delete($blk);[void](Invoke-AutoBackup 'timer')
 Check ($status.Text -eq '自動備份恢復正常。' -and $script:autoBackupSession.File -eq $dtx2) 'when writing works again the status bar says so'
 $script:file=$oldFile
 Clear-AutoBackupPending @('C:\nothing\else.dtx')
 Check ($script:autoBackupSession.Pending) 'saving another chart does not clear the pending backup'
 Clear-AutoBackupPending @($dtx2)
 Check (-not $script:autoBackupSession.Pending -and ([IO.File]::ReadAllText($s.Path)|ConvertFrom-Json).Pending -eq $false) 'saved / given up: the backup is no longer offered'
 Check ($appText.Contains("try{Clear-AutoBackupPending `$charts}") -and $appText -match 'function Remove-RecoveryFile\(\[string\[\]\]\$charts\) \{\s*# saved or given up[^\n]*\n\s*try\{Clear-AutoBackupPending') 'every save / give-up path (Remove-RecoveryFile) clears it'
 $script:dirty=$false;[void]$script:events.Add((N 30 '12' 0 4));$script:autoBackupSession.Pending=$true
 [void](Invoke-AutoBackup 'timer')
 Check (-not $script:autoBackupSession.Pending) 'changes undone back to the saved state: nothing pending'
 Close-AutoBackupSession
 Check (-not [IO.File]::Exists($s.Path)) 'clean exit removes the session file'
 # offers at the next start
 $sd=Join-Path $script:autoBackupRoot 'sessions'
 function New-DeadSession([string]$name,[string]$file,[string]$backup,[bool]$pending,[int]$procId=999999){$o=[ordered]@{Format='DTXEDITOR-AUTOBACKUP-SESSION-1';Pid=$procId;StartUtcTicks=1;File=$file;Backup=$backup;Pending=$pending};$p=Join-Path $sd $name;[IO.File]::WriteAllText($p,(ConvertTo-Json $o -Compress));return $p}
 $bk1=@(Get-ChildItem -LiteralPath $dir -Filter *.json|Sort-Object Name -Descending)[0].FullName
 $script:file=''
 $script:choices=New-Object System.Collections.ArrayList;$script:answer=2
 function Show-ChoiceDialog([string]$title,[string]$message,[string[]]$labels,$owner=$null){[void]$script:choices.Add([pscustomobject]@{Title=$title;Message=$message;Labels=$labels});return $script:answer}
 $p1=New-DeadSession 'dead1.json' $dtx $bk1 $true
 $me=[Diagnostics.Process]::GetCurrentProcess();$p2=New-DeadSession 'alive.json' $dtx $bk1 $true $PID;$o2=[IO.File]::ReadAllText($p2)|ConvertFrom-Json;$o2.StartUtcTicks=$me.StartTime.ToUniversalTime().Ticks;[IO.File]::WriteAllText($p2,(ConvertTo-Json $o2 -Compress))
 $p3=New-DeadSession 'done.json' $dtx $bk1 $false
 Show-AutoBackupOffer
 $c=$script:choices[0]
 Check ($script:choices.Count -eq 1 -and $c.Labels.Count -eq 3 -and $c.Labels[0] -eq '還原備份' -and $c.Labels[1] -eq '不用' -and $c.Labels[2] -eq '稍後再說') 'a killed editor''s backup is offered once with 還原備份 / 不用 / 稍後再說 (a running editor''s is not)'
 Check ($c.Message.Contains('test.dtx') -and $c.Message -match '備份時間：\d{4}-\d\d-\d\d \d\d:\d\d' -and $c.Message -match 'Note 數：\d+') 'the question names the chart, the time and the number of notes'
 Check ([IO.File]::Exists($p1) -and [IO.File]::Exists($p2) -and -not [IO.File]::Exists($p3)) '稍後再說 keeps it; a session with nothing pending is tidied away; a running editor''s session is left alone'
 $script:choices.Clear();$script:answer=1;Show-AutoBackupOffer
 Check ($script:choices.Count -eq 1 -and -not [IO.File]::Exists($p1) -and [IO.File]::Exists($bk1)) '不用: not asked again; the backup file itself stays for a while'
 $script:choices.Clear();Show-AutoBackupOffer
 Check ($script:choices.Count -eq 0) 'next start after 不用: no question'
 # chart folder gone
 $p4=New-DeadSession 'dead2.json' (Join-Path $tmp 'gone\x.dtx') $bk1 $true
 $gone=[IO.File]::ReadAllText($bk1)|ConvertFrom-Json;$gone.File=(Join-Path $tmp 'gone\x.dtx');$bkG=Join-Path $dir 'zz_gone.json';[IO.File]::WriteAllText($bkG,(ConvertTo-Json $gone -Depth 4 -Compress))
 $o4=[IO.File]::ReadAllText($p4)|ConvertFrom-Json;$o4.Backup=$bkG;[IO.File]::WriteAllText($p4,(ConvertTo-Json $o4 -Compress))
 $script:choices.Clear();Show-AutoBackupOffer
 Check ($script:choices.Count -eq 1 -and $script:choices[0].Labels.Count -eq 1 -and $script:choices[0].Message.Contains('不在原位置') -and -not [IO.File]::Exists($p4) -and [IO.File]::Exists($bkG)) 'chart folder gone: a clear message, the backup file is kept'
 # the recovery file of the console-close path already covers the chart: no second question
 $p5=New-DeadSession 'dead3.json' $dtx $bk1 $true;$script:recoveryOfferFile=$dtx
 $script:choices.Clear();Show-AutoBackupOffer
 Check ($script:choices.Count -eq 0 -and -not [IO.File]::Exists($p5)) 'no second question when the recovery file of the same chart was just offered'
 $script:recoveryOfferFile=''
 # a chart is already open (recovery restored one): others wait for the next start
 $p6=New-DeadSession 'dead4.json' $dtx $bk1 $true;$script:file=$dtx
 $script:choices.Clear();Show-AutoBackupOffer
 Check ($script:choices.Count -eq 0 -and [IO.File]::Exists($p6)) 'with a chart already open the offer waits for the next start'
 $script:file='';[IO.File]::Delete($p6)
 # old backups go after 30 days, except one a session still points at
 $old=Join-Path $dir '20000101_000000_000.json';[IO.File]::WriteAllText($old,'{}');[IO.File]::SetLastWriteTimeUtc($old,[DateTime]::UtcNow.AddDays(-40))
 $oldKeep=Join-Path $dir '20000101_000000_001.json';[IO.File]::WriteAllText($oldKeep,'{}');[IO.File]::SetLastWriteTimeUtc($oldKeep,[DateTime]::UtcNow.AddDays(-40))
 Remove-OldAutoBackups @{$oldKeep=$true}
 Check ((-not [IO.File]::Exists($old)) -and [IO.File]::Exists($oldKeep)) 'backups older than 30 days are removed, unless still pointed at'
 $settingsFile=Join-Path $tmp 'AutoBackup.txt';[IO.File]::WriteAllText($settingsFile,'0');Get-AutoBackupSettings
 Check ($script:autoBackupMinutes -eq 0) 'AutoBackup.txt = 0 turns it off'
 [IO.File]::WriteAllText($settingsFile,'5');Get-AutoBackupSettings
 Check ($script:autoBackupMinutes -eq 5) 'AutoBackup.txt sets the minutes'
 Check ($appText.Contains("Join-Path `$env:LOCALAPPDATA 'DTXChartEditor\AutoBackup'") -and $appText.Contains('[IO.File]::Replace($tmp,$s.Path,[NullString]::Value)') -and $appText.Contains("`$window.Add_Closed({") -and $appText.Contains("`nInitialize-AutoBackup`n")) 'backups live in the user''s data folder (never in the editor / release folder); the session file is replaced in one step; set up at start, closed on exit'
 # ---------------------------------------------------------------- preview cache clean-up
 $script:cacheDir=Join-Path $tmp 'cache';[void][IO.Directory]::CreateDirectory($script:cacheDir)
 function New-F([string]$name,[double]$mb,[double]$ageH){$p=Join-Path $script:cacheDir $name;$fs=[IO.File]::Create($p);$fs.SetLength([long]($mb*1MB));$fs.Close();[IO.File]::SetLastWriteTimeUtc($p,[DateTime]::UtcNow.AddHours(-$ageH));[IO.File]::SetLastAccessTimeUtc($p,[DateTime]::UtcNow.AddHours(-$ageH));return $p}
 $script:cacheMaxBytes=20MB
 $a1=New-F ('{0:X24}.wav' -f 1) 1 200;$a2=New-F ('{0:X24}.wav' -f 2) 8 30;$a3=New-F ('{0:X24}.wav' -f 3) 8 20;$a4=New-F ('{0:X24}.wav' -f 4) 8 10;$a5=New-F ('{0:X24}.wav' -f 5) 8 0.02
 $fx1=New-F 'fxprev_1.wav' 1 13;$fx2=New-F 'fxprev_2.wav' 1 1;$u1=New-F 'mine.wav' 1 900;$u2=New-F 'notes.txt' 1 900
 $lk=New-F ('{0:X24}.wav' -f 6) 1 300;$lfs=[IO.File]::Open($lk,'Open','Read','Read')
 try{Start-PreviewCacheCleanup;Pump {-not $script:cacheJob}}finally{$lfs.Close()}
 Check (-not (Test-Path $a1) -and -not (Test-Path $fx1) -and (Test-Path $fx2)) 'unused for 7 days goes; sound panel previews go after 12 hours'
 Check (-not (Test-Path $a2) -and -not (Test-Path $a3) -and (Test-Path $a4) -and (Test-Path $a5)) 'over the size limit: oldest first, recently used files stay'
 Check ((Test-Path $u1) -and (Test-Path $u2) -and (Test-Path $lk)) 'other file names and files in use are never touched'
 Check (@($script:logLines|Where-Object {$_ -like 'PREVIEW_CACHE_CLEANUP deleted=4 *'}).Count -eq 1) 'the clean-up runs in the background and logs what it did'
 $a7=New-F ('{0:X24}.wav' -f 7) 1 300;[IO.File]::SetLastAccessTimeUtc($a7,[DateTime]::UtcNow);$script:cacheMaxBytes=1GB;Start-PreviewCacheCleanup;Pump {-not $script:cacheJob}
 Check (Test-Path $a7) 'a file written long ago but played recently (access time) is kept'
 Check ($appText.Contains("try{[IO.File]::SetLastAccessTimeUtc(`$target,[DateTime]::UtcNow)}catch{}") -and -not $appText.Contains('SetLastWriteTimeUtc($target') -and $appText -match "Add_Closed\(\{[^}]*\r?\n[^\n]*\r?\n\s*try\{Remove-FxPreviewFiles\}") 'a cache hit marks the file as used (access time only, so other caches keyed on the file time stay valid); the sound panel previews go when the window closes'
 # ---------------------------------------------------------------- sound list menu (built when it opens)
 $script:events=New-Object System.Collections.ArrayList
 foreach($i in 0..5){[void]$script:events.Add((N $i '16' 0 4 '0A'))};foreach($i in 0..2){[void]$script:events.Add((N $i '19' 1 4 '0a'))};[void]$script:events.Add((N 1 '16' 0 4 '0B'))
 $script:sounds=@{'0A'='ride.wav';'0B'='crash.wav'};$script:quickSlots=@{};$script:bgmRefLocked=$false;$script:pendingBgmId=''
 $item=New-Object System.Windows.Controls.ListBoxItem;$item.Tag=[pscustomobject]@{Source=(Join-Path $tmp 'ride.wav');Ids=[string[]]@('0A')};$item.ContextMenu=New-Object System.Windows.Controls.ContextMenu
 Build-SoundRowMenu $item
 $heads=@($item.ContextMenu.Items|Where-Object {$_ -is [System.Windows.Controls.MenuItem]}|ForEach-Object {[string]$_.Header})
 Check ($heads -contains '↪ 把 WAV0A 在 CY 軌的 Note 移到 RD（Ride）軌（6 個）' -and $heads -contains '↩ 把 WAV0A 在 RD 軌的 Note 移回 CY 軌（3 個）') 'right-click menu: CY / RD counts are right (upper / lower case ids)'
 Build-SoundRowMenu $item
 Check (@($item.ContextMenu.Items|Where-Object {$_ -is [System.Windows.Controls.MenuItem] -and [string]$_.Header -like '使用 WAV*'}).Count -eq 1) 'opening it again rebuilds it (no doubled items)'
 Check ($appText.Contains('$item.Add_ContextMenuOpening({param($sender,$evt) UiSafe {Build-SoundRowMenu $sender}})') -and -not ($appText -match 'function Refresh-Sounds[\s\S]{0,9000}?Where-Object \{\[string\]\$_\.Channel -eq \$mv\.From')) 'the refresh no longer scans every note for every row'
 # ---------------------------------------------------------------- exact XML round trip
 $beats=New-Object 'double[]' 8;for($i=1;$i -lt 8;$i++){$beats[$i]=4.0*$i}
 $evs=@((N 0 '13' 7 384),(N 0 '13' 8 384),(N 0 '11' 1 7),(N 1 '12' 579600 691200),(N 1 '13' 5 96),(N 2 '19' 3 5),(N 2 '16' 3 5),(N 3 '1A' 0 1))
 $plan=Get-MusicXmlExportPlan @($evs) $beats @([pscustomobject]@{Beat=0.0;Sec=0.0;Bpm=120.0}) 'exact' @{}
 $xp=Join-Path $tmp 'own.musicxml';[IO.File]::WriteAllText($xp,(ConvertTo-MusicXmlText $plan 't'),(New-Object Text.UTF8Encoding($false)))
 $d=Read-MusicXmlDrums $xp
 $want=@{};foreach($e in $evs){$g=Gcd $e.Numer $e.Denom;$want[('{0}|{1}|{2}/{3}' -f $e.Bar,$script:xmlOwnChannelKind[$e.Channel],($e.Numer/$g),($e.Denom/$g))]=1}
 $got=@{};foreach($n in $d.Notes){$mf=[long]$d.MeasureFull[[int]$n.Measure];$g=Gcd ([int]$n.Pos) ([int]$mf);$got[('{0}|{1}|{2}/{3}' -f $n.Measure,$n.Kind,([int]$n.Pos/$g),([int]$mf/$g))]=1}
 $same=($want.Count -eq $got.Count);foreach($k in $want.Keys){if(-not $got.ContainsKey($k)){$same=$false}}
 Check ($d.Own -and $same -and $got.Count -eq 8) 'our own exact export reads back to the exact positions (finer than 1/48 beat, 5- and 7-tuplets, two notes 1/384 bar apart stay apart)'
 $foreign=[IO.File]::ReadAllText($xp).Replace('<software>DTX Chart Editor</software>','<software>Other</software>');$fp=Join-Path $tmp 'other.musicxml';[IO.File]::WriteAllText($fp,$foreign)
 Check (-not (Read-MusicXmlDrums $fp).Own) 'other apps'' files keep the old 1/48-beat import'
 Check ($appText -match '\$mf=0L;if\(\$data\.Own -and \$data\.MeasureFull' -and $appText.Contains('{$slot=[int]$n.Pos;$total=[int]$mf}')) 'the importer uses the exact positions only for our own files'
 # ---------------------------------------------------------------- small ones
 Check ($script:quickLanes -contains 'RD' -and $script:quickLanes -contains 'CY' -and $script:quickLanes.Count -eq 10) '放置快捷 can be labelled with the RD lane (old lanes still valid)'
 $status.Text=''
 $ex=New-Object System.InvalidOperationException('past');$ex.Data['DtxPastEnd']=$true
 $script:failed=$null;function Fail([string]$s){$script:failed=$s}
 UiSafe {throw $ex}
 Check ($status.Text -eq '▶ past' -and -not $script:failed) 'play from past the end: a hint in the status bar, no error box'
 UiSafe {throw 'real problem'}
 Check ([bool]$script:failed) 'other errors still show the error box'
 Check ($appText.Contains("`$pe.Data['DtxPastEnd']=`$true")) 'the past-the-end case is marked where it is detected'
 # read-only / locked sound overwrite
 $fxDir=Join-Path $tmp 'fx';[void][IO.Directory]::CreateDirectory($fxDir);$script:file=Join-Path $fxDir 'c.dtx';[IO.File]::WriteAllText($script:file,'#TITLE: c')
 $snd=Join-Path $fxDir 'hit.wav';[IO.File]::WriteAllBytes($snd,[byte[]](1..100))
 function Resolve-ReferenceSource([string]$id){$snd};function Get-FxBgmIds{@{}};function Test-FxIsNeutral($p){$false};function Get-FxOtherChartsUsing($s){@()};function Confirm-FxOverwrite($m){$true};function Stop-SoundPreview{};function Get-FxChartDir{$fxDir}
 function Invoke-FxRender($src,$p,$out){[IO.File]::WriteAllBytes($out,[byte[]](200..250))};function Write-OperationHistory{};$script:playbackEditLocked=$false
 [IO.File]::SetAttributes($snd,'ReadOnly');$msg='';try{[void](Invoke-FxOverwrite '01' @{})}catch{$msg=$_.Exception.Message}
 [IO.File]::SetAttributes($snd,'Normal')
 Check ($msg -eq '「hit.wav」是唯讀檔，不能覆蓋。請在檔案內容取消「唯讀」，或用 a／b／c 另存新音效。' -and ([IO.File]::ReadAllBytes($snd)).Length -eq 100) 'read-only sound: a short plain message, file unchanged'
 $lfs=[IO.File]::Open($snd,'Open','Read','Read');$msg='';try{[void](Invoke-FxOverwrite '01' @{})}catch{$msg=$_.Exception.Message}finally{$lfs.Close()}
 Check ($msg -eq '「hit.wav」目前不能寫入（可能是唯讀、沒有權限，或正被其他程式使用），原檔沒有改變。' -and ([IO.File]::ReadAllBytes($snd)).Length -eq 100 -and @(Get-ChildItem $fxDir -Filter '~fx_tmp_*').Count -eq 0) 'locked sound: a plain message, file unchanged, no temp file left'
 # ---------------------------------------------------------------- preview program chooser (DTXMania 4.19 / NX)
 function Prompt([string]$s){$script:lastPrompt=$s}
 $pd=Join-Path $tmp 'progs';[void][IO.Directory]::CreateDirectory("$pd\dm");[void][IO.Directory]::CreateDirectory("$pd\AppData\DTXManiaNX")
 $e419=Join-Path $pd 'dm\dtxmania.exe';$eNx=Join-Path $pd 'AppData\DTXManiaNX\DTXManiaNX.exe';[IO.File]::WriteAllBytes($e419,[byte[]](77,90));[IO.File]::WriteAllBytes($eNx,[byte[]](77,90))
 $script:dtxmConfig=Join-Path $tmp 'DTXMania_Path.txt';$script:dtxmListFile=Join-Path $tmp 'DTXMania_Programs.txt';$oldAppData=$env:APPDATA;$env:APPDATA=Join-Path $pd 'AppData'
 try{
  Check ((Get-DtxmKind $eNx) -eq 'NX' -and (Get-DtxmKind $e419) -eq 'DTXM') 'NX is recognised by its program name; anything else uses the 4.19 way'
  [IO.File]::WriteAllText($script:dtxmConfig,$e419)
  $ps=@(Get-DtxmPrograms)
  Check ($ps.Count -eq 2 -and $ps[0].Path -eq $e419 -and $ps[0].Current -and $ps[1].Path -eq $eNx -and $ps[1].Auto -and -not $ps[1].Current) 'an old one-line DTXMania_Path.txt still works; NX in %APPDATA%\DTXManiaNX is offered by itself'
  $script:dtxmProc=$null;$script:dtxmForeign=$null;$status.Text=''
  Check ((Select-DtxmProgram $eNx) -and (Get-DtxmCurrentPath) -eq $eNx -and ([IO.File]::ReadAllText($script:dtxmConfig)).Trim() -eq $eNx -and -not ([IO.File]::ReadAllText($script:dtxmConfig)).Contains("`n")) 'choosing NX: DTXMania_Path.txt keeps ONE line (older versions can still read it)'
  Check ((@([IO.File]::ReadAllLines($script:dtxmListFile)|Where-Object {$_}) -contains $e419) -and $status.Text -like '預覽程式：DTXMania NX*') 'the other program is remembered in DTXMania_Programs.txt'
  $ps=@(Get-DtxmPrograms);Check (@($ps|Where-Object {$_.Current}).Count -eq 1 -and @($ps|Where-Object {$_.Current})[0].Path -eq $eNx -and $ps.Count -eq 2) 'no duplicates; the one in use is marked'
  [IO.File]::Delete($e419);$ps=@(Get-DtxmPrograms);Check (-not @($ps|Where-Object {$_.Path -eq $e419})[0].Exists -and (Get-DtxmLabel @($ps|Where-Object {$_.Path -eq $e419})[0]) -like '*（找不到檔案）*') 'a program that is gone is shown as not found'
  Check (-not (Select-DtxmProgram (Join-Path $pd 'none.exe'))) 'a missing program cannot be chosen'
 }finally{$env:APPDATA=$oldAppData}
 Check ((Get-DtxmBarArg 0) -eq '-N-1' -and (Get-DtxmBarArg 12) -eq '-N12') 'NX / DTXCreator bar arguments: -N-1 from the start, -N<bar>'
 Check ($appText.Contains("if((Get-DtxmKind `$exe) -eq 'NX'){Start-DtxmPreviewNx `$exe;return}") -and $appText -match "function Start-DtxmPreviewNx[\s\S]*?Get-DtxSafeSavePlan[\s\S]*?SetLastWriteTime\(\`$temp" -and -not ($appText -match 'function Start-DtxmPreviewNx[\s\S]{0,6000}?Send-DtxmPipe')) 'NX path: no DTXMania2Viewer pipe; the temp chart is newer each time so NX reloads it'
 Check ($appText -match "\`$title -like 'DTXViewer\*'" -and $appText.Contains("Send-DtxmCommand `$script:dtxmExe '-S'")) 'an NX the editor did not open: always asked first; stopping only sends "-S" to it (a game-mode NX is closed only if the player says so)'
 Check ($appText.Contains('x:Name="DtxmPickBtn" Content="▾"') -and $appText.Contains('$DtxmPickBtn.Add_Click({UiSafe {Show-DtxmMenu $DtxmPickBtn}})')) '▾ next to 🎮 opens the program list'
 # ---------------------------------------------------------------- four languages
 $rows=@{};foreach($ln in ($appText -split "`n")){$cc=$ln.Split("`t");if($cc.Count -eq 4){$rows[$cc[0]]=$cc}}
 $texts=@([regex]::Matches(($appText.Substring($appText.IndexOf('# ---- v0.9.5 automatic backup'),$appText.IndexOf('function Initialize-ConsoleGuard')-$appText.IndexOf('# ---- v0.9.5 automatic backup'))),"\(T '([^']+)'\)")|ForEach-Object {$_.Groups[1].Value}|Select-Object -Unique)
 $ns=$appText.IndexOf('# v0.9.5: several preview programs.');$ne=$appText.IndexOf('$window.Add_Closing({param($s,$e)');$texts+=@([regex]::Matches($appText.Substring($ns,$ne-$ns),"T '([^']+)'")|ForEach-Object {$_.Groups[1].Value}|Select-Object -Unique)
 $texts+=@('選擇預覽用的程式（DTXMania 4.19／DTXMania NX），或新增、更換程式')
 $texts+=@('「{0}」是唯讀檔，不能覆蓋。請在檔案內容取消「唯讀」，或用 a／b／c 另存新音效。','「{0}」目前不能寫入（可能是唯讀、沒有權限，或正被其他程式使用），原檔沒有改變。')
 $missing=@($texts|Where-Object {$_ -ne '無法還原：' -and -not ($rows.ContainsKey($_) -and @($rows[$_]|Where-Object {-not $_.Trim()}).Count -eq 0)})
 Check ($texts.Count -ge 20 -and $missing.Count -eq 0) ("all new texts have English, Japanese and Korean ($($texts.Count) texts)"+$(if($missing.Count){' missing: '+($missing -join ' | ')}else{''}))
}finally{try{[IO.Directory]::Delete($tmp,$true)}catch{}}
Write-Host ("ALL PASSED: $($script:passed) checks (v0.9.5 fixes: automatic backup, preview cache, menus, exact XML, small fixes)") -ForegroundColor Green
