# v0.7.9 patch 12: click-to-overwrite, whole-lane sound replacement, placement quick slots. Executes the REAL helpers.
param([switch]$Pause)
$ErrorActionPreference='Stop'
if(-not (Get-Command T -CommandType Function -ErrorAction SilentlyContinue)){function T([string]$s,[string]$lang){$s}} # v0.9: UI text lookup stub (identity) for isolated tests
Add-Type -AssemblyName WindowsBase,PresentationCore
$root=Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$source=Join-Path $root $(if($env:DTX_EDITOR_FILE){$env:DTX_EDITOR_FILE}else{'App\DTXChartEditor.ps1'})
$tokens=$null;$errs=$null
$ast=[System.Management.Automation.Language.Parser]::ParseFile($source,[ref]$tokens,[ref]$errs)
if($errs.Count -gt 0){throw ('Syntax errors: '+($errs | ForEach-Object {$_.Message+' @'+$_.Extent.StartLineNumber} | Out-String))}
function Fn([string]$name){
    $m=@($ast.FindAll({param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name},$true))
    if($m.Count -ne 1){throw ('Expected exactly one: '+$name)}
    return $m[0].Extent.Text
}
foreach($name in 'Invoke-OverwriteNoteSound','Get-LaneReplaceNotes','Format-LaneRange','Start-LaneReplace','Get-SelectionLaneGroups','Start-SelectionReplace','Stop-LaneReplace','Clear-Selection',
    'ConvertFrom-QuickSlotLines','Get-QuickKeyName','Test-QuickBgmId','Rename-QuickSlotId','Get-LaneIndex','MakeNote','Mark-Edited'){Invoke-Expression (Fn $name)}
$script:quickKeys=@('Q','W','E','R','T','A','S','D','F');$script:quickLanes=@('LC','HH','LP','SN','BD','HT','MT','FT','CY')
$script:total=0
function Check([bool]$c,[string]$t){if(-not $c){throw ('FAIL: '+$t)};$script:total++;Write-Host ('PASS: '+$t)}
# stubs for UI / history
function Log([string]$s){}
function Write-OperationHistory{}
function Draw-Chart{}
function Prompt([string]$s){$script:prompts+=$s}
function Save-UndoState([string]$r){$script:undo+=$r}
function Complete-UndoState{$script:commits++}
function Test-PlaybackEditLocked{return $false}
function Save-QuickSlots{$script:quickSaves++}
function Update-QuickPanel{}
function Get-ActiveBgmId{return 'ZZ'}
$status=[pscustomobject]@{Text=''}
$soundList=$null
$script:prompts=@();$script:undo=@();$script:commits=0;$script:quickSaves=0
$script:file='C:\x\a.dtx'
$script:lanes=@('LC','HH','LP','SN','BD','HT','MT','FT','CY','BGM','伴奏')
$script:channels=@('1A','11','1B','12','13','14','15','17','16','01','66')
$script:channelAlias=@{'1C'='1B';'18'='11';'19'='16'}
$script:laneByChannel=@{}
for($li=0;$li -lt $script:channels.Count;$li++){$script:laneByChannel[[string]$script:channels[$li]]=$li}
foreach($ak in @($script:channelAlias.Keys)){$script:laneByChannel[[string]$ak]=$script:laneByChannel[[string]$script:channelAlias[$ak]]}
$script:selection=New-Object System.Collections.ArrayList;$script:dragSelectionOriginal=@()
$script:sounds=@{'01'='kick.wav';'02'='snare.wav';'03'='hh.wav';'04'='hho.wav';'ZZ'='bgm.ogg'}
$script:pendingBgmId='ZZ'
$script:edited=@{};$script:dirty=$false
$script:events=New-Object System.Collections.ArrayList
$hh1=MakeNote 2 '11' 0 1 '03';$hho=MakeNote 3 '18' 1 2 '04';$hh2=MakeNote 7 '11' 1 4 '03';$kick=MakeNote 2 '13' 0 1 '01';$bgm=MakeNote 1 '01' 0 1 'ZZ'
foreach($n in @($hh1,$hho,$hh2,$kick,$bgm)){[void]$script:events.Add($n)}

# ---- (1) click on a Note in placement mode
$script:selectedWav='02'
Invoke-OverwriteNoteSound $kick
Check ($kick.Id -eq '02' -and $script:undo.Count -eq 1 -and $script:commits -eq 1 -and $script:edited.ContainsKey('002_13')) 'different sound: the Note is rewritten to the current sound, one undo step'
Check ($script:selectedWav -eq '02') 'clicking a Note never changes the current sound'
Invoke-OverwriteNoteSound $kick
Check ($script:undo.Count -eq 1 -and $status.Text.Contains('沒有變更')) 'same sound: nothing happens, no undo step used'
Invoke-OverwriteNoteSound $bgm
Check ($bgm.Id -eq 'ZZ' -and $script:undo.Count -eq 1) 'BGM Note is never overwritten by a click'
$script:selectedWav='ZZ'
Invoke-OverwriteNoteSound $hh1
Check ($hh1.Id -eq '03' -and $script:prompts.Count -eq 1) 'the BGM sound cannot be put on a drum Note'
$script:selectedWav='9Q'
Invoke-OverwriteNoteSound $hh1
Check ($hh1.Id -eq '03' -and $script:prompts.Count -eq 2) 'a sound without a reference cannot be used'
$soundList=[pscustomobject]@{SelectedItems=@(1,2)};$script:selectedWav='02'
Invoke-OverwriteNoteSound $hh1
Check ($hh1.Id -eq '03') 'several sounds selected in the list: no overwrite'
$soundList=$null
Check ((Fn 'Invoke-OverwriteNoteSound').IndexOf('Save-UndoState') -gt (Fn 'Invoke-OverwriteNoteSound').IndexOf('Get-ActiveBgmId')) 'all checks happen before the undo step'

# ---- (2) whole-lane replacement
$n=@(Get-LaneReplaceNotes 1 0 999)
Check ($n.Count -eq 3 -and $n -contains $hho) 'HH lane = channel 11 and the open-HH channel 18 that is drawn on it'
$n=@(Get-LaneReplaceNotes 1 3 7)
Check ($n.Count -eq 2 -and -not ($n -contains $hh1)) 'bar range 003-007 is inclusive and leaves bar 002 alone'
Check (@(Get-LaneReplaceNotes 9 0 999).Count -eq 0) 'BGM lane never returns Notes'
Start-LaneReplace 1 0 999 $true
Check ($script:laneReplace -and $script:selection.Count -eq 3) 'start: lane Notes highlighted (selected) and replacement armed'
Clear-Selection
Check ($null -eq $script:laneReplace) 'any selection reset (mode switch, undo, playback, open file) cancels the replacement'
Start-LaneReplace 9 0 999 $true
Check ($null -eq $script:laneReplace -and $script:prompts.Count -eq 3) 'BGM lane refused'
Start-LaneReplace 5 0 999 $true
Check ($null -eq $script:laneReplace -and $status.Text.Contains('沒有 Note')) 'empty lane: nothing armed'
Start-LaneReplace 1 3 7 $false
Stop-LaneReplace 'x'
Check ($null -eq $script:laneReplace -and $script:selection.Count -eq 0 -and $status.Text -eq 'x') 'Esc / chart click cancels and clears the highlight'
$cf=Fn 'Confirm-LaneReplace'
Check ($cf.IndexOf('MessageBox') -lt $cf.IndexOf('Save-UndoState') -and $cf.Contains('Get-LaneReplaceNotes') -and $cf.Contains('Complete-UndoState')) 'confirm asks first, recomputes the lane Notes, one undo step'
Check ($cf.Contains('Get-ActiveBgmId') -and $cf.Contains('pendingBgmId')) 'confirm refuses the BGM sound'

# ---- (2b) patch 18: replace the sound of BOXED Notes (one lane at a time)
$hh3=MakeNote 9 '11' 0 1 '03';[void]$script:events.Add($hh3)
Clear-Selection
foreach($n in @($hh1,$hho,$kick,$bgm)){[void]$script:selection.Add($n)}
$g=Get-SelectionLaneGroups
Check ($g.Count -eq 2 -and $g[1].Count -eq 2 -and $g[4].Count -eq 1 -and -not $g.ContainsKey(9)) 'box over HH + BD (+ BGM): grouped per lane, BGM left out'
Start-SelectionReplace 1
Check ($script:laneReplace -and @($script:laneReplace.Notes).Count -eq 2 -and $script:selection.Count -eq 2 -and -not (@($script:laneReplace.Notes) -contains $hh3) -and -not (@($script:laneReplace.Notes) -contains $kick)) 'HH chosen: only the boxed HH Notes are armed (other HH Notes of the lane and the boxed BD Note are left alone)'
Check ((Format-LaneRange $script:laneReplace) -eq '框選的 Note' -and (Format-LaneRange ([pscustomobject]@{All=$true})) -eq '整條') 'messages say "boxed Notes", whole-lane replace unchanged'
Clear-Selection
Start-SelectionReplace 1
Check ($null -eq $script:laneReplace -and $status.Text.Contains('沒有')) 'nothing boxed on that lane: nothing armed'
Check ($cf.Contains('$lr.Notes') -and $cf.Contains('$script:events.Contains($_)')) 'confirm uses only the boxed Notes that still exist'
$sm=Fn 'Show-SelectionMenu'
Check ($sm.Contains('Get-SelectionLaneGroups') -and $sm.Contains('Start-SelectionReplace') -and $sm.Contains('一次只能換一條')) 'right-click menu: one lane = direct item, several lanes = pick one lane'
[void]$script:events.Remove($hh3)

# ---- (3) quick slots
$q=ConvertFrom-QuickSlotLines @("Q`t03`tHH","w`t01`tbd","Z`t01`tBD","E`t00`tSN","R`t02`tXX","T`t02`tSN")
Check ($q.Count -eq 3 -and $q['Q'].Id -eq '03' -and $q['W'].Lane -eq 'BD' -and $q['T'].Lane -eq 'SN') 'slot file: QWERTASDF only, valid id and lane only'
Check ((Get-QuickKeyName ([System.Windows.Input.Key]::Q)) -eq 'Q' -and (Get-QuickKeyName ([System.Windows.Input.Key]::F)) -eq 'F' -and $null -eq (Get-QuickKeyName ([System.Windows.Input.Key]::G)) -and $null -eq (Get-QuickKeyName ([System.Windows.Input.Key]::F1))) 'only the nine letter keys are quick keys (G, F1.. untouched)'
Check ((Test-QuickBgmId 'ZZ') -and -not (Test-QuickBgmId '01')) 'BGM id detected'
$script:quickSlots=@{Q=[pscustomobject]@{Id='03';Lane='HH'};W=[pscustomobject]@{Id='01';Lane='BD'}}
Rename-QuickSlotId '03' '3A'
Check ($script:quickSlots['Q'].Id -eq '3A' -and $script:quickSlots['W'].Id -eq '01' -and $script:quickSaves -eq 1) 'renaming a WAV id keeps its quick slot'
$txt=[IO.File]::ReadAllText($source)
Check ($txt.Contains('x:Name="MuteAccompBox"') -and $txt.Contains("'MuteAccompBox',") -and (Fn 'Get-DtxPlaybackTimeline').Contains("[string]`$n.Channel -eq '66' -and `$MuteAccompBox -and [bool]`$MuteAccompBox.IsChecked") -and (Fn 'Set-AccompMute').Contains('Start-DtxPlayback')) '伴奏 mute: Channel 66 skipped in editor playback, toggling while playing resumes at the same spot'
$kd=$txt.IndexOf('$window.Add_PreviewKeyDown');$lk=$txt.IndexOf('if(Test-PlaybackEditLocked){$e.Handled=$true;return}',$kd)
$after=$txt.Substring($lk,2400)
Check ($after.Contains('Get-QuickKeyName') -and $after.Contains("toolMode -eq 'Place'") -and $after.Contains('ModifierKeys]::None') -and $after.Contains('-not $typing')) 'quick keys: after the playback lock, placement mode only, no modifiers, not while typing'
$uq=Fn 'Use-QuickSlot'
Check ($uq.Contains("toolMode -ne 'Place'") -and $uq.Contains('soundList.SelectedIndex')) 'using a slot = selecting that sound in the sound list'
# 2026-12-17: the keys x lanes submenu is built when it is first opened (hundreds of WAV IDs made every list refresh take 30 s)
Add-Type -AssemblyName PresentationFramework
$qa=[System.Management.Automation.Language.Parser]::ParseInput($txt,[ref]$null,[ref]$null).FindAll({param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -in 'New-QuickAssignMenu','Add-QuickAssignItems'},$true)
foreach($d in $qa){Invoke-Expression $d.Extent.Text}
function UiSafe([scriptblock]$b){& $b}
function Get-QuickSlotLabel([string]$k){'-'}
$script:quickKeys=@('Q','W');$script:quickLanes=@('LC','SN','BD')
$qm=New-QuickAssignMenu '0A' $false
Check ($qm.Items.Count -eq 1 -and $qm.Items[0] -is [string]) 'shortcut submenu is empty until opened'
$qm.RaiseEvent((New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.MenuItem]::SubmenuOpenedEvent,$qm)))
Check ($qm.Items.Count -eq 2 -and $qm.Items[1].Items.Count -eq 3 -and [string]$qm.Items[1].Items[2].Tag -eq 'W|0A|BD') 'opening it fills in every key and lane'
$qm.RaiseEvent((New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.MenuItem]::SubmenuOpenedEvent,$qm)))
Check ($qm.Items.Count -eq 2 -and -not (New-QuickAssignMenu 'ZZ' $true).IsEnabled) 'opening again does not double it; the BGM stays blocked'
Check ($txt.Contains('New-QuickAssignMenu $oneId') -and $txt.Contains('Load-QuickSlots') -and $txt.Contains('Save-QuickSlots')) 'slots assigned from the sound list menu and stored with the chart'
Check ($txt.Contains('Add_SubmenuOpened') -and $txt.Contains('function Get-QuickSlotLabel')) 'quick-assign submenu refreshes slot labels each time it opens'
Check ($txt.Contains('x:Name="QuickPanel"') -and (Fn 'Update-QuickPanel').Contains("toolMode -eq 'Place'")) 'quick panel shown only in placement mode'
Write-Host ('PASS total '+$script:total) -ForegroundColor Green
if($Pause){Read-Host 'Press Enter to close'}
