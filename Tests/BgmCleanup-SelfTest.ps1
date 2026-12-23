# v0.6.4: Windows PowerShell 5.1 AST parse and isolated execution of the actual duplicate-BGM cleanup functions.
# Does not launch WPF, call NAudio or touch any song file.
param([switch]$Pause)
$ErrorActionPreference='Stop'
if(-not (Get-Command T -CommandType Function -ErrorAction SilentlyContinue)){function T([string]$s,[string]$lang){$s}} # v0.9: UI text lookup stub (identity) for isolated tests
$root=Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$source=Join-Path $root $(if($env:DTX_EDITOR_FILE){$env:DTX_EDITOR_FILE}else{'App\DTXChartEditor.ps1'})
$tokens=$null;$parseErrors=$null
$ast=[System.Management.Automation.Language.Parser]::ParseFile($source,[ref]$tokens,[ref]$parseErrors)
if($parseErrors.Count -gt 0){throw ('Syntax errors: '+($parseErrors | ForEach-Object {$_.Message+' @'+$_.Extent.StartLineNumber} | Out-String))}
$required=@('Get-BgmNoteIds','Get-ActiveBgmId','Get-BgmTrackRuleViolation','Get-NoteHistorySignature','Get-BgmNotesInTimeOrder','Test-DuplicateBgmNotes','Get-BgmCleanupPlan','Format-BgmNoteLabel','Invoke-BgmCleanupPlan')
foreach($name in $required){
    $match=@($ast.FindAll({param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name},$true))
    if($match.Count -ne 1){throw ('Expected exactly one implementation: '+$name)}
    Invoke-Expression $match[0].Extent.Text
}
$script:total=0
function Check([bool]$condition,[string]$title){if(-not $condition){throw ('FAIL: '+$title)};$script:total++;Write-Host ('PASS: '+$title)}
function Log([string]$s){}
function Write-OperationHistory([string]$kind,[long]$operationId,[string]$reason,[string]$result,$details){}
function Save-UndoState([string]$reason){$script:undoCalls++}
function Complete-UndoState{$script:commitCalls++}
function Draw-Chart{}
function Update-BgmLockUI{}
function Clear-Selection{}
$status=[pscustomobject]@{Text=''}
function Note([string]$channel,[string]$id,[int]$bar=0,[int]$numer=0,[int]$denom=1){return [pscustomobject]@{Bar=$bar;Channel=$channel;Numer=$numer;Denom=$denom;Id=$id}}
function New-Events($items){$l=New-Object System.Collections.ArrayList;foreach($i in $items){[void]$l.Add($i)};return ,$l}
$script:bgmCleanupReason='清理重複 BGM Note'
$script:sounds=@{'01'='bgm.wav';'02'='hh_closed.wav';'ZZ'='bgm2.wav'}

# Case 1: a real case - two identical BGM chips 1/192 bar apart, plus drum notes.
$script:undoCalls=0;$script:commitCalls=0;$script:edited=@{};$script:dirty=$false;$script:pendingBgmId=$null
$script:events=New-Events @((Note '01' '01' 1 0 1),(Note '01' '01' 1 1 192),(Note '13' '02' 1 0 1),(Note '1A' '02' 2 1 4))
Check (Test-DuplicateBgmNotes) 'Two-chip case: duplicate BGM detected'
Check ([bool](Get-BgmTrackRuleViolation $script:events)) 'Two-chip case: rule violation reported before cleanup'
$plan=Get-BgmCleanupPlan
Check ($plan.Total -eq 2 -and $plan.Drop.Count -eq 1 -and $plan.Mixed.Count -eq 0) 'Plan: 2 notes, drop 1, no mixed IDs'
Check ([int]$plan.Keep.Numer -eq 0 -and [int]$plan.Keep.Denom -eq 1) 'Plan keeps the earlier note (slot 0)'
Invoke-BgmCleanupPlan $plan
Check ((@($script:events | Where-Object {$_.Channel -eq '01'})).Count -eq 1) 'Exactly one BGM note remains'
Check ((@($script:events | Where-Object {$_.Channel -ne '01'})).Count -eq 2) 'Drum notes untouched'
Check (-not (Get-BgmTrackRuleViolation $script:events)) 'Rule violation cleared'
Check ($script:edited.ContainsKey('001_01') -and $script:edited.Count -eq 1) 'Only bar 001 / channel 01 marked edited'
Check ($script:dirty -and $script:pendingBgmId -eq '01') 'Dirty flag set and BGM id retained'
Check ($script:undoCalls -eq 1 -and $script:commitCalls -eq 1) 'Exactly one Undo step used'
Check (-not (Test-DuplicateBgmNotes) -and $null -eq (Get-BgmCleanupPlan)) 'Second cleanup finds nothing to do'

# Case 2: duplicates in different bars with different WAV IDs - earliest kept, mixed IDs reported.
$script:undoCalls=0;$script:commitCalls=0;$script:edited=@{}
$script:events=New-Events @((Note '01' 'ZZ' 5 0 1),(Note '01' '01' 0 0 1),(Note '01' '01' 9 3 4),(Note '12' '02' 0 0 1))
$plan=Get-BgmCleanupPlan
Check ($plan.Total -eq 3 -and $plan.Drop.Count -eq 2) 'Three BGM notes: drop two'
Check ([int]$plan.Keep.Bar -eq 0 -and $plan.KeepId -eq '01') 'Keeps the earliest note regardless of list order'
Check ($plan.Mixed.Count -eq 1) 'Different WAV ID among removed notes is reported'
Invoke-BgmCleanupPlan $plan
Check ($script:edited.ContainsKey('000_01') -and $script:edited.ContainsKey('005_01') -and $script:edited.ContainsKey('009_01')) 'All touched bars marked so their old lines are rewritten or dropped'
Check ((@($script:events | Where-Object {$_.Channel -eq '12'})).Count -eq 1) 'Non-BGM channel untouched'

# Case 3: nothing to clean.
$script:events=New-Events @((Note '01' '01' 0 0 1),(Note '13' '02' 1 0 1))
Check (-not (Test-DuplicateBgmNotes) -and $null -eq (Get-BgmCleanupPlan)) 'Single BGM note: no plan'
$script:events=New-Events @((Note '13' '02' 1 0 1))
Check (-not (Test-DuplicateBgmNotes) -and $null -eq (Get-BgmCleanupPlan)) 'No BGM note: no plan'

# Source-level guards
$text=[IO.File]::ReadAllText($source)
Check ($text.Contains("([string]`$state.Reason -ne `$script:bgmCleanupReason)")) 'Undo/Redo exempt only the cleanup step from the BGM rule check'
Check ($text.Contains('CleanBgmBtn.Add_Click')) 'Cleanup button wired to a handler'
Write-Host ('ALL PASS: '+$script:total)
if($Pause){Read-Host 'Press Enter'}
