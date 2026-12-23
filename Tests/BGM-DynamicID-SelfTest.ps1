# v0.6.2: Windows PowerShell 5.1 AST parse and isolated execution of the actual rule functions.
# Does not launch WPF, call NAudio or modify user song files.
param([switch]$Pause)
$ErrorActionPreference='Stop'
if(-not (Get-Command T -CommandType Function -ErrorAction SilentlyContinue)){function T([string]$s,[string]$lang){$s}} # v0.9: UI text lookup stub (identity) for isolated tests
$root=Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$source=Join-Path $root $(if($env:DTX_EDITOR_FILE){$env:DTX_EDITOR_FILE}else{'App\DTXChartEditor.ps1'})
$tokens=$null;$parseErrors=$null
$ast=[System.Management.Automation.Language.Parser]::ParseFile($source,[ref]$tokens,[ref]$parseErrors)
if($parseErrors.Count -gt 0){throw ('Syntax errors: '+($parseErrors | ForEach-Object {$_.Message+' @'+$_.Extent.StartLineNumber} | Out-String))}
$required=@('Get-BgmNoteIds','Get-ActiveBgmId','Get-BgmProtectedWavIds','Get-BgmTrackRuleViolation','Assert-BgmTrackRule','Assert-BgmCandidateEdit','Get-NoteHistorySignature','Get-BgmLaneSignature','Assert-BgmReferenceEditable','Assert-BgmChannelEditable','Assert-BgmHistoryCandidateSafe','Next-WavId')
foreach($name in $required){
    $match=@($ast.FindAll({param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name},$true))
    if($match.Count -ne 1){throw ('Expected exactly one implementation: '+$name)}
    Invoke-Expression $match[0].Extent.Text
}
$script:total=0
function Check([bool]$condition,[string]$title){if(-not $condition){throw ('FAIL: '+$title)};$script:total++;Write-Host ('PASS: '+$title)}
function Is-Blocked([scriptblock]$call){try{& $call;return $false}catch{return $true}}
function Log([string]$s){}
function Write-OperationHistory([string]$kind,[long]$operationId,[string]$reason,[string]$result,$details){}
function Note([string]$channel,[string]$id,[int]$bar=0){return [pscustomobject]@{Bar=$bar;Channel=$channel;Numer=0;Denom=1;Id=$id}}
$script:channels=@('1A','11','1B','12','13','14','15','17','16','01','66')
$script:sounds=@{'01'='kick.wav';'ZZ'='bgm.ogg';'02'='snare.wav'}
$script:sourcePaths=@{'01'='C:\DTX\kick.wav';'ZZ'='C:\DTX\bgm.ogg';'02'='C:\DTX\snare.wav'}
$script:events=New-Object System.Collections.ArrayList
[void]$script:events.Add((Note '01' 'ZZ'))
[void]$script:events.Add((Note '13' '01'))
$script:pendingBgmId='ZZ'
$script:bgmRefLocked=$false
Check (-not (Get-BgmTrackRuleViolation $script:events)) 'Legacy DTX: Channel01=WAVZZ and WAV01=kick accepted'
Check ((Get-ActiveBgmId) -eq 'ZZ') 'BGM identity detected as WAVZZ'
$protected=[string[]]@(Get-BgmProtectedWavIds $script:events)
Check (($protected -contains 'ZZ') -and ($protected -notcontains '01')) 'Protection targets WAVZZ, not kick WAV01'
Check (Is-Blocked {Assert-BgmCandidateEdit @((Note '01' 'ZZ')) $null '貼上'}) 'Duplicate BGM Note blocked'
Check (Is-Blocked {Assert-BgmCandidateEdit @((Note '01' '01')) $null '貼上'}) 'Wrong BGM reference blocked'
$old=@($script:events | Where-Object {$_.Channel -eq '01'})
Check (-not (Is-Blocked {Assert-BgmCandidateEdit @((Note '01' 'ZZ' 3)) $old '移動'})) 'Moving existing WAVZZ BGM note allowed'
$script:bgmRefLocked=$true
Check (-not (Is-Blocked {Assert-BgmReferenceEditable -ids @('01') -operation '鼓聲'})) 'WAV01 kick editable even with BGM lock'
Check (Is-Blocked {Assert-BgmReferenceEditable -ids @('ZZ') -operation 'BGM'}) 'WAVZZ protected by lock'
Check (Is-Blocked {Assert-BgmChannelEditable '01' 'BGM Note'}) 'Entire BGM lane protected'
$baseline=[pscustomobject]@{Events=@($script:events.ToArray());Sounds=@{}+$script:sounds;SourcePaths=@{}+$script:sourcePaths;PendingBgmId='ZZ'}
Check (-not (Is-Blocked {Assert-BgmHistoryCandidateSafe $baseline 'Undo'})) 'Unchanged BGM history accepted'
$changedKick=[pscustomobject]@{Events=@($script:events.ToArray());Sounds=@{}+$script:sounds;SourcePaths=@{}+$script:sourcePaths;PendingBgmId='ZZ'}
$changedKick.SourcePaths['01']='C:\DTX\kick2.wav'
Check (-not (Is-Blocked {Assert-BgmHistoryCandidateSafe $changedKick 'Undo'})) 'Drum-only history restore allowed'
$changedBgm=[pscustomobject]@{Events=@($script:events.ToArray());Sounds=@{}+$script:sounds;SourcePaths=@{}+$script:sourcePaths;PendingBgmId='ZZ'}
$changedBgm.SourcePaths['ZZ']='C:\DTX\other.ogg'
Check (Is-Blocked {Assert-BgmHistoryCandidateSafe $changedBgm 'Undo'}) 'WAVZZ replacement blocked by BGM lock history'
$changedPending=[pscustomobject]@{Events=@($script:events.ToArray());Sounds=@{}+$script:sounds;SourcePaths=@{}+$script:sourcePaths;PendingBgmId='02'}
Check (Is-Blocked {Assert-BgmHistoryCandidateSafe $changedPending 'Undo'}) 'Pending BGM reassignment blocked by lock history'
$script:bgmRefLocked=$false
$script:events=New-Object System.Collections.ArrayList
[void]$script:events.Add((Note '01' '01'))
[void]$script:events.Add((Note '12' '02'))
$script:pendingBgmId='01'
Check (-not (Get-BgmTrackRuleViolation $script:events)) 'v0.6.1 WAV01 BGM remains supported'
Check ((Get-ActiveBgmId) -eq '01') 'Older WAV01 BGM recognized'
$script:events=New-Object System.Collections.ArrayList
[void]$script:events.Add((Note '13' '01'))
$script:pendingBgmId=$null
Check (-not (Get-ActiveBgmId)) 'WAV01 drums do not imply BGM'
Check ((Next-WavId) -ne '00') 'Auto ID allocation works without WAV01 reservation'
$script:pendingBgmId='ZZ'
Check ((Get-ActiveBgmId) -eq 'ZZ') 'Pending BGM chosen before Note is placed'
$script:events=New-Object System.Collections.ArrayList
[void]$script:events.Add((Note '01' 'ZZ'))
[void]$script:events.Add((Note '01' 'ZZ' 2))
Check ((Get-BgmTrackRuleViolation $script:events) -eq '僅能放置一個BGM') 'Two BGM events still prohibited'
Check ([IO.File]::ReadAllText($source).Contains('$script:undoLimit=10')) 'Ten-step undo limit preserved'
Check ([IO.File]::ReadAllText($source).Contains('Get-PlaybackEndPlan')) 'Playback end policy preserved'
Write-Host ('PASS TOTAL: '+$script:total+' (actual isolated PowerShell rules; live WPF/NAudio not tested)') -ForegroundColor Green
if($Pause){Read-Host '按 Enter 關閉'}
