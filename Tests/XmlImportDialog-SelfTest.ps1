# 2026-12-08 (2): MusicXML import dialog: BPM filled from the score, "♫ 添加BGM" / "🔊 匯入音效檔" / "📁 匯入音效資料夾" buttons that call the
# same functions as the left side, automatic BGM alignment after "匯入", the existing-BGM question, rollback on cancel.
# Also guards against an orphan "elseif" / "else" (PowerShell runs it as a command -> CommandNotFoundException).
# Executes the REAL functions from DTXChartEditor.ps1 where they do not need the WPF window.
param([switch]$Pause)
$ErrorActionPreference='Stop'
if(-not (Get-Command T -CommandType Function -ErrorAction SilentlyContinue)){function T([string]$s,[string]$lang){$s}}
$root=Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$source=Join-Path $root $(if($env:DTX_EDITOR_FILE){$env:DTX_EDITOR_FILE}else{'App\DTXChartEditor.ps1'})
$tokens=$null;$errs=$null
$ast=[System.Management.Automation.Language.Parser]::ParseFile($source,[ref]$tokens,[ref]$errs)
if($errs.Count -gt 0){throw 'editor has syntax errors'}
function Fn([string]$name){$m=@($ast.FindAll({param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name},$true));if($m.Count -ne 1){throw ('Expected exactly one: '+$name)};return $m[0].Extent.Text}
$script:total=0
function Check([bool]$c,[string]$t){if(-not $c){throw ('FAIL: '+$t)};$script:total++;Write-Host ('PASS: '+$t)}
$src=[IO.File]::ReadAllText($source,[Text.Encoding]::UTF8)
$tmp=Join-Path ([IO.Path]::GetTempPath()) ('dtx_xmldlg_'+[Guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($tmp)
try{
# ---------------- A. orphan elseif / else
function Get-OrphanElse([System.Management.Automation.Language.Ast]$a){
 @($a.FindAll({param($x) $x -is [System.Management.Automation.Language.CommandAst] -and $x.GetCommandName() -in 'elseif','else'},$true))
}
$probe=[System.Management.Automation.Language.Parser]::ParseInput("if(`$a){1}else{2}`nelseif(`$b){3}",[ref]$null,[ref]$null)
Check ((Get-OrphanElse $probe).Count -eq 1) 'detector finds an elseif that sits on its own line after a finished if/else'
$okProbe=[System.Management.Automation.Language.Parser]::ParseInput("if(`$a){1}`nelseif(`$b){3}`nelse{4}",[ref]$null,[ref]$null)
Check ((Get-OrphanElse $okProbe).Count -eq 0) 'detector accepts elseif / else on the next line of an if'
$scripts=@(Get-ChildItem (Join-Path $root 'App'),(Join-Path $root 'Modules') -Filter *.ps1 -File)
$bad=@()
foreach($f in $scripts){$t=$null;$e=$null;$fa=[System.Management.Automation.Language.Parser]::ParseFile($f.FullName,[ref]$t,[ref]$e);foreach($o in (Get-OrphanElse $fa)){$bad+=($f.Name+':'+$o.Extent.StartLineNumber)}}
Check ($bad.Count -eq 0) ('no orphan elseif / else in '+$scripts.Count+' scripts (App, Modules)'+$(if($bad){': '+($bad -join ', ')}else{''}))
$bos=Fn 'Browse-OtherSounds'
Check ($bos.Contains('elseif(-not (Set-DialogProjectDir $dlg) -and $script:file)')) '"匯入資料夾" starts in: last sound folder, else the project folder, else the chart folder'

# ---------------- B. BPM from the MusicXML
foreach($n in 'Read-MusicXmlDrums','Get-MusicXmlTempos','Get-XmlDrumKind','Get-XmlDialogBpm'){Invoke-Expression (Fn $n)}
foreach($v in 'xmlKindOrder','xmlMidiKind'){Invoke-Expression ([regex]::Match($src,'(?m)^\$script:'+$v+'=.*$').Value)}
function New-Xml([string]$name,[string]$dir1,[string]$dir2){
 $x=@"
<?xml version="1.0" encoding="UTF-8"?>
<score-partwise version="3.1"><work><work-title>t</work-title></work>
<part-list><score-part id="P1"><part-name>Drums</part-name><score-instrument id="P1-I36"><instrument-name>Bass Drum 1</instrument-name></score-instrument><midi-instrument id="P1-I36"><midi-unpitched>36</midi-unpitched></midi-instrument></score-part></part-list>
<part id="P1">
<measure number="1"><attributes><divisions>1</divisions><time><beats>4</beats><beat-type>4</beat-type></time></attributes>$dir1
<note><unpitched><display-step>F</display-step><display-octave>4</display-octave></unpitched><duration>4</duration><instrument id="P1-I36"/></note></measure>
<measure number="2">$dir2<note><unpitched><display-step>F</display-step><display-octave>4</display-octave></unpitched><duration>4</duration><instrument id="P1-I36"/></note></measure>
</part></score-partwise>
"@
 $p=Join-Path $tmp $name;[IO.File]::WriteAllText($p,$x,(New-Object Text.UTF8Encoding($false)));return $p
}
$one=Read-MusicXmlDrums (New-Xml 'one.musicxml' '<direction><sound tempo="124"/></direction>' '')
$b1=Get-XmlDialogBpm $one 120
Check ($one.Tempo -eq 124 -and @($one.Tempos).Count -eq 1 -and $b1.Text -eq '124' -and $b1.Filled -and -not $b1.Warn -and $b1.Hint.Contains('120')) 'one tempo: BPM box gets 124 (the chart had 120, shown in the hint), no warning'
$multi=Read-MusicXmlDrums (New-Xml 'multi.musicxml' '<direction><sound tempo="124"/></direction>' '<direction><sound tempo="140.5"/></direction>')
$b2=Get-XmlDialogBpm $multi 120
Check (@($multi.Tempos).Count -eq 2 -and $b2.Text -eq '124' -and $b2.Warn.Contains('140.5') -and $b2.Warn.Contains('124')) 'tempo change: first tempo filled, warning names the tempos'
$same=Read-MusicXmlDrums (New-Xml 'same.musicxml' '<direction><sound tempo="124"/></direction>' '<direction><sound tempo="124.000"/></direction>')
Check (@($same.Tempos).Count -eq 1 -and -not (Get-XmlDialogBpm $same 120).Warn) 'the same tempo written twice is not a tempo change'
$none=Read-MusicXmlDrums (New-Xml 'none.musicxml' '' '')
$b3=Get-XmlDialogBpm $none 123.456
Check ($none.Tempo -eq 0 -and $b3.Text -eq '123.456' -and -not $b3.Filled -and -not $b3.Warn) 'no tempo: the chart BPM stays in the box'
$met=Read-MusicXmlDrums (New-Xml 'met.musicxml' '<direction><direction-type><metronome><beat-unit>half</beat-unit><per-minute>62</per-minute></metronome></direction-type></direction>' '')
Check ($met.Tempo -eq 124) 'metronome mark only (half = 62) -> 124 quarter-note BPM'
$dot=Read-MusicXmlDrums (New-Xml 'dot.musicxml' '<direction><direction-type><metronome><beat-unit>quarter</beat-unit><beat-unit-dot/><per-minute>80</per-minute></metronome></direction-type></direction>' '')
Check ($dot.Tempo -eq 120) 'dotted quarter = 80 -> 120'
$ld=Fn 'Load-MusicXmlIntoDialog'
Check ($ld.Contains('Get-XmlDialogBpm $data (Get-ChartBaseBpm)') -and $ld.Contains('$ui.BpmBox.Text=$bp.Text') -and $ld.Contains('Update-XmlMapRows')) 'picking a MusicXML fills the BPM box and the lane rows'
# optional: DTX_TEST_SONG_DIR = a song folder with a real .musicxml (only read)
$songDir=[string]$env:DTX_TEST_SONG_DIR
$realXml=@(if($songDir -and [IO.Directory]::Exists($songDir)){Get-ChildItem $songDir -Filter *.musicxml -File})
if($realXml.Count -gt 0){$r=Read-MusicXmlDrums $realXml[0].FullName;Check ($r.Tempo -gt 0 -and (Get-XmlDialogBpm $r 120).Filled) ('real MusicXML: tempo '+$r.Tempo+' is filled in (read only)')}else{Write-Host 'INFO: real MusicXML check skipped (set DTX_TEST_SONG_DIR to a song folder to run it)'}

# ---------------- C. the dialog's buttons = the left side's functions
$x=[regex]::Match($src,'(?s)Title="匯入 XML".*?</Window>').Value
Check ($x.Contains('x:Name="XmlAddBgmBtn"') -and $x.Contains('x:Name="XmlImportSoundBtn"')) 'dialog has "♫ 添加BGM" and "🔊 匯入音效"'
Check ($x.Contains('x:Name="XmlImportFolderBtn"') -and $x.Contains('📁 匯入音效資料夾') -and $x.Contains('🔊 匯入音效檔')) 'sounds: one button for files (one or several), one for a whole folder'
Check (([regex]::Matches($x,'Background="#2E8B57"')).Count -eq 3) 'the three new buttons are green'
$ok=[regex]::Match($x,'<Button x:Name="OkBtn"[^>]*>').Value
Check ($ok.Contains('Background="#22A45D"') -and -not $ok.Contains('IsEnabled="False"') -and $ok.Contains('匯入 XML 到譜面')) 'bottom "匯入" button is green, always enabled (no grey-white disabled look), with a clear label'
$im=Fn 'Invoke-MusicXmlImport'
Check ($im.Contains('請先按「📂 選擇 MusicXML…」選擇鼓譜檔。')) 'pressing "匯入" before picking a file explains what to do'
$sh=Fn 'Show-MusicXmlImportDialog'
Check ($sh.Contains('XmlAddBgmBtn.Add_Click({UiSafe {Invoke-XmlDialogAddBgm}})') -and $sh.Contains('XmlImportSoundBtn.Add_Click({UiSafe {Invoke-XmlDialogImportSound}})') -and $sh.Contains('XmlImportFolderBtn.Add_Click({UiSafe {Invoke-XmlDialogImportSound -Folder}})') -and $sh.Contains("'XmlImportFolderBtn'")) 'buttons are wired'
$ab=Fn 'Invoke-XmlDialogAddBgm';$is=Fn 'Invoke-XmlDialogImportSound'
Check ($ab.Contains('Add-BgmSound') -and -not $ab.Contains('OpenFileDialog') -and $src.Contains('$AddBgmBtn.Add_Click({UiSafe {Add-BgmSound}})')) '"♫ 添加BGM" calls Add-BgmSound, the same function as the left "添加BGM" (no copied logic)'
Check ($is.Contains('Import-Sound') -and $is.Contains('Invoke-AutoCreateReferences -Quiet') -and -not $is.Contains('OpenFileDialog') -and $src.Contains('$ImportBtn.Add_Click({UiSafe {Import-Sound}})')) '"🔊 匯入音效" calls Import-Sound (same as the left) and then creates the references'
$isrc=Fn 'Import-Sound'
Check ($isrc.Contains('$pick.Multiselect=$true') -and $isrc.Contains('foreach($src in $fresh){Add-AudioLibraryFile $src}') -and ([regex]::Matches($isrc,'Save-UndoState')).Count -eq 1) 'Import-Sound takes several files at once as ONE undo step'

# ---------------- D. existing BGM: ask first
function Log([string]$s){$script:logs+=,$s};$script:logs=@()
function Set-XmlDlgStatus([string]$t){$script:dlgStatus=$t}
function Update-XmlDialogBgmText{}
foreach($n in 'Invoke-XmlDialogAddBgm','Get-LastUndoOpId','Get-XmlImportBgmLine','Confirm-XmlDialogClose','Undo-XmlDialogChanges','Request-BgmAutoAlign','Invoke-XmlDialogImportSound'){Invoke-Expression (Fn $n)}
$script:undoStack=New-Object System.Collections.ArrayList;$script:redoStack=New-Object System.Collections.ArrayList
$script:sounds=@{'ZZ'='old-BGM.ogg'};$script:bgmId='ZZ'
function Get-ActiveBgmId{$script:bgmId}
function Add-BgmSound{$script:addBgmCalls++;[void]$script:undoStack.Add([pscustomobject]@{OpId=[long]50})}
$script:xmlDlg=@{Changed=$false}
$script:addBgmCalls=0;$script:asked=0
function Confirm-UseExistingBgm($id,$name){$script:asked++;return $true}
Invoke-XmlDialogAddBgm
Check ($script:asked -eq 1 -and $script:addBgmCalls -eq 0 -and -not $script:xmlDlg.Changed -and $script:dlgStatus.Contains('old-BGM.ogg')) 'BGM already there, "是" = keep it, nothing is added'
function Confirm-UseExistingBgm($id,$name){$script:asked++;return $false}
Invoke-XmlDialogAddBgm
Check ($script:asked -eq 2 -and $script:addBgmCalls -eq 1 -and $script:xmlDlg.Changed) '"否" = the normal replace flow of Add-BgmSound runs'
$script:bgmId=$null;$script:asked=0;$script:addBgmCalls=0
Invoke-XmlDialogAddBgm
Check ($script:asked -eq 0 -and $script:addBgmCalls -eq 1) 'no BGM yet: no question, Add-BgmSound runs'
$script:bgmId='ZZ'
Check ((Get-XmlImportBgmLine).Contains('old-BGM.ogg') -and (Get-XmlImportBgmLine).Contains('自動對齊')) 'import confirmation names the BGM the alignment will use'
$script:bgmId=$null
Check ((Get-XmlImportBgmLine).Contains('不會自動對齊')) 'import confirmation says there is no alignment without a BGM'
# sound import in the dialog
function Import-Sound{$script:lastImportCount=2}
function Invoke-AutoCreateReferences([switch]$Quiet){$script:quietSeen=[bool]$Quiet;$script:lastAutoRefCount=2}
function Update-XmlMapRows{$script:rowsRebuilt=$true}
$script:xmlData=[pscustomobject]@{Notes=@(1)};$script:rowsRebuilt=$false;$script:xmlDlg=@{Changed=$false}
Invoke-XmlDialogImportSound
Check ($script:quietSeen -and $script:rowsRebuilt -and $script:xmlDlg.Changed -and $script:dlgStatus.Contains('2')) '"🔊 匯入音效": references made without extra questions, lane rows rebuilt'
function Import-Sound{$script:lastImportCount=0}
$script:quietSeen=$false;$script:xmlDlg=@{Changed=$false}
Invoke-XmlDialogImportSound
Check (-not $script:quietSeen -and -not $script:xmlDlg.Changed) 'file picker cancelled: nothing else happens'
# folder import = the left "📁 匯入資料夾" (Browse-OtherSounds), then the same reference step
function Browse-OtherSounds{$script:folderCalls++;$script:lastImportCount=11}
function Import-Sound{$script:fileCalls++;$script:lastImportCount=1}
$script:folderCalls=0;$script:fileCalls=0;$script:quietSeen=$false;$script:rowsRebuilt=$false;$script:xmlDlg=@{Changed=$false}
Invoke-XmlDialogImportSound -Folder
Check ($script:folderCalls -eq 1 -and $script:fileCalls -eq 0 -and $script:quietSeen -and $script:rowsRebuilt -and $script:xmlDlg.Changed -and $script:dlgStatus.Contains('11')) '"📁 匯入音效資料夾": whole folder via Browse-OtherSounds, references made, lane rows rebuilt'
function Browse-OtherSounds{$script:folderCalls++}
$script:quietSeen=$false;$script:xmlDlg=@{Changed=$false}
Invoke-XmlDialogImportSound -Folder
Check (-not $script:quietSeen -and -not $script:xmlDlg.Changed) 'folder picker cancelled / no new sounds: nothing else happens'
Check ($is.Contains('if($Folder){Browse-OtherSounds}else{Import-Sound}') -and -not $is.Contains('FolderBrowserDialog') -and $src.Contains('$FolderBtn.Add_Click({UiSafe {Browse-OtherSounds}})')) 'folder import reuses the left-side function (no copied logic)'
Check ($bos.Contains('$script:lastImportCount=$fresh.Count')) 'Browse-OtherSounds reports how many sounds it added'

# ---------------- E. auto-align after "匯入" / deferred while the dialog is open
$script:file='x.dtx'
Add-Type -AssemblyName WindowsBase   # DispatcherPriority
function Test-PlaybackEditLocked{$false}
$script:events=@(1..10 | ForEach-Object {[pscustomobject]@{Channel='13'}})
$script:begin=0
$disp=[pscustomobject]@{};$disp|Add-Member ScriptMethod BeginInvoke {param($p,$a) $script:begin++}
$window=[pscustomobject]@{Dispatcher=$disp}
$script:bgmId='ZZ';$script:xmlWin=[pscustomobject]@{};$script:xmlDlgAlignPending=$false
Request-BgmAutoAlign
Check ($script:begin -eq 0 -and $script:xmlDlgAlignPending) 'BGM added inside the open dialog with drums already in the chart: alignment waits (no double run)'
$script:xmlWin=$null
Request-BgmAutoAlign
Check ($script:begin -eq 1) 'outside the dialog the BGM alignment starts as before'
# the real import, mocked UI
foreach($n in 'Invoke-MusicXmlImport','Gcd','MakeNote','Get-DtxTempoMap','Get-BarRatioText','Set-HeaderLine','Get-ChartBaseBpm'){try{Invoke-Expression (Fn $n)}catch{Write-Host ('INFO: '+$n+' '+$_.Exception.Message)}}
function Prompt([string]$s){$script:prompt=$s};function Save-UndoState{};function Complete-UndoState{};function Write-OperationHistory{};function Draw-Chart{}
function Confirm-XmlImport([string]$m){$script:confirmMsg=$m;return $true}
$status=[pscustomobject]@{Text=''}
function New-Ui{
 $script:xmlUi=@{StartBarBox=[pscustomobject]@{Text='1'};BpmBox=[pscustomobject]@{Text='124'};ClearBox=[pscustomobject]@{IsChecked=$false}}
 $script:xmlRows=@([pscustomobject]@{Kind='BD';Ch=[pscustomobject]@{SelectedItem='13 BD'};Wav=[pscustomobject]@{SelectedItem='01  kick.wav'}})
 $script:closed=0;$script:xmlWin=[pscustomobject]@{};$script:xmlWin|Add-Member ScriptMethod Close {$script:closed++}
 $script:xmlDlg=@{Changed=$true;Imported=$false;AlignAfterClose=$false}
}
$script:xmlKindName=@{BD='Bass Drum'}
$script:xmlData=[pscustomobject]@{Measures=2;Meters=@(4.0,4.0);Notes=@([pscustomobject]@{Measure=0;Beat=0.0;Kind='BD'},[pscustomobject]@{Measure=1;Beat=1.0;Kind='BD'})}
function Reset-Chart{$script:events=New-Object System.Collections.ArrayList;$script:lines=[string[]]@('#BPM: 124','#WAV01: kick.wav','#WAVZZ: old-BGM.ogg');$script:edited=@{};$script:sounds=@{'01'='kick.wav';'ZZ'='old-BGM.ogg'};$script:dirty=$false}
Reset-Chart;New-Ui;$script:begin=0;$script:bgmId='ZZ'
Invoke-MusicXmlImport
Check ($script:events.Count -eq 2 -and $script:closed -eq 1 -and $script:xmlDlg.Imported) ('import puts the notes in and closes the dialog'+$(if($script:prompt){' / '+$script:prompt}else{''}))
Check ($script:begin -eq 1 -and $script:confirmMsg.Contains('old-BGM.ogg')) 'with a BGM: the automatic BGM alignment starts right after "匯入"'
Reset-Chart;New-Ui;$script:begin=0;$script:bgmId=$null;$script:sounds.Remove('ZZ')
Invoke-MusicXmlImport
Check ($script:begin -eq 0 -and $status.Text.Contains('沒有 BGM') -and $script:events.Count -eq 2) 'without a BGM: imported, no alignment, the status bar says why'
$script:prompt=''
Reset-Chart;New-Ui;$script:xmlData2=$script:xmlData;$script:xmlData=$null
Invoke-MusicXmlImport
Check ($script:prompt.Contains('選擇 MusicXML') -and $script:events.Count -eq 0) 'nothing picked yet: a hint, nothing changes'
$script:xmlData=$script:xmlData2

# ---------------- F. closing without importing: keep or roll back the dialog's additions
foreach($n in 'Get-EditorSnapshot','Restore-EditorSnapshot','Get-SoundListSignature','Assert-EditorSnapshotValid'){Invoke-Expression (Fn $n)}
function Stop-SoundPreview{};function Clear-Selection{};function Refresh-Sounds{};function Refresh-References{};function Update-EditHistoryUI{}
$RefIdBox=[pscustomobject]@{Text=''};$RefPathBox=[pscustomobject]@{Text=''}
Reset-Chart;$script:sourcePaths=@{};$script:pendingSoundCopies=@{};$script:audioLibrary=@{};$script:selectedWav='';$script:selectedRefId='';$script:pendingBgmId=''
$script:undoStack.Clear();[void]$script:undoStack.Add([pscustomobject]@{OpId=[long]7});$script:redoStack.Clear()
$start=Get-EditorSnapshot 'open'
$script:xmlDlg=@{Start=$start;LastOp=(Get-LastUndoOpId);Changed=$false;Imported=$false;AlignAfterClose=$false}
Check (Confirm-XmlDialogClose) 'nothing added in the dialog: closes without a question'
# the dialog adds a BGM + a sound (two undo steps)
$script:sounds['YY']='new-BGM.ogg';$script:sounds['02']='snare.wav';$script:lines+='#WAVYY: new-BGM.ogg';$script:dirty=$true
[void]$script:events.Add((MakeNote 1 '01' 0 1 'YY'))
[void]$script:undoStack.Add([pscustomobject]@{OpId=[long]8});[void]$script:undoStack.Add([pscustomobject]@{OpId=[long]9})
$script:xmlDlg.Changed=$true
function Show-XmlDialogCloseQuestion($m){'Cancel'}
Check (-not (Confirm-XmlDialogClose) -and $script:sounds.ContainsKey('YY')) '"取消" keeps the dialog open, nothing undone'
function Show-XmlDialogCloseQuestion($m){'No'}
Check ((Confirm-XmlDialogClose) -and -not $script:sounds.ContainsKey('YY') -and -not $script:sounds.ContainsKey('02') -and $script:events.Count -eq 0 -and -not $script:dirty -and $script:undoStack.Count -eq 1 -and [long]$script:undoStack[0].OpId -eq 7) '"否" rolls back everything the dialog added (BGM, sound, their undo steps); older history stays'
$script:sounds['YY']='new-BGM.ogg';$script:xmlDlg.Changed=$true;$script:xmlDlgAlignPending=$true;$script:xmlDlg.AlignAfterClose=$false
function Show-XmlDialogCloseQuestion($m){'Yes'}
Check ((Confirm-XmlDialogClose) -and $script:sounds.ContainsKey('YY') -and $script:xmlDlg.AlignAfterClose) '"是" keeps them; a kept BGM is aligned after the dialog closes'
$script:xmlDlg.Imported=$true;$script:xmlDlg.Changed=$true
Check (Confirm-XmlDialogClose) 'after "匯入" closing asks nothing'
Check ($sh.Contains('Add_Closing') -and $sh.Contains('Confirm-XmlDialogClose') -and $sh.Contains('if($script:xmlDlg -and $script:xmlDlg.AlignAfterClose){Request-BgmAutoAlign}')) 'the window X / 取消 go through the same keep-or-roll-back question'

Write-Host ('ALL PASSED: '+$script:total+' checks') -ForegroundColor Green
}catch{
 Write-Host $_.Exception.Message -ForegroundColor Red
 Write-Host $_.ScriptStackTrace
 if($Pause){Read-Host 'Press Enter to close'}
 exit 1
}finally{Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue}
if($Pause){Read-Host 'Press Enter to close'}
