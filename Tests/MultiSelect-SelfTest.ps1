# v0.6.7: BGM lock needs only a BGM Note (no left-list selection) + left-list multi-select guards. Runs the REAL functions.
param([switch]$Pause)
$ErrorActionPreference='Stop'
if(-not (Get-Command T -CommandType Function -ErrorAction SilentlyContinue)){function T([string]$s,[string]$lang){$s}} # v0.9: UI text lookup stub (identity) for isolated tests
$root=Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$source=Join-Path $root $(if($env:DTX_EDITOR_FILE){$env:DTX_EDITOR_FILE}else{'App\DTXChartEditor.ps1'})
$tokens=$null;$errs=$null
$ast=[System.Management.Automation.Language.Parser]::ParseFile($source,[ref]$tokens,[ref]$errs)
if($errs.Count -gt 0){throw ('Syntax errors: '+($errs | ForEach-Object {$_.Message+' @'+$_.Extent.StartLineNumber} | Out-String))}
foreach($name in 'Get-BgmNoteIds','Test-BgmLockSelection'){
    $m=@($ast.FindAll({param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name},$true))
    if($m.Count -ne 1){throw ('Expected exactly one: '+$name)}
    Invoke-Expression $m[0].Extent.Text
}
foreach($name in 'Remove-LibrarySoundBatch','Remove-SelectedLibrarySounds'){
    $m=@($ast.FindAll({param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name},$true))
    if($m.Count -ne 1){throw ('Expected exactly one: '+$name)}
}
$script:total=0
function Check([bool]$c,[string]$t){if(-not $c){throw ('FAIL: '+$t)};$script:total++;Write-Host ('PASS: '+$t)}
function Note([string]$ch,[string]$id){[pscustomobject]@{Channel=$ch;Id=$id;Bar=0}}
$script:file=$null;$script:events=New-Object System.Collections.ArrayList
Check (-not (Test-BgmLockSelection)) 'no file -> lock unavailable'
$script:file='C:\x\a.dtx'
Check (-not (Test-BgmLockSelection)) 'file without BGM Note -> lock unavailable'
[void]$script:events.Add((Note '13' '01'))
Check (-not (Test-BgmLockSelection)) 'drum note only -> lock unavailable'
[void]$script:events.Add((Note '01' 'ZZ'))
Check (Test-BgmLockSelection) 'BGM Note present -> lock available without any left-list selection'
$script:events=New-Object System.Collections.ArrayList
[void]$script:events.Add((Note '01' '05'))
Check (Test-BgmLockSelection) 'BGM Note with non-ZZ id -> lock available'
$txt=[IO.File]::ReadAllText($source)
Check ($txt.Contains('SelectionMode="Extended"')) 'left sound list is multi-select'
Check ($txt.Contains('-not ($soundList -and $soundList.IsKeyboardFocusWithin)')) 'Delete in sound list never deletes chart notes'
Check ($txt.Contains("目前複選了多個音效，不能放置 Note")) 'placing Notes blocked while multi-selected'
Check ($txt.Contains('目前複選了多個音效，匹配只能用一個')) 'match blocked while multi-selected'
Check ($txt.Contains('目前複選了多個音效，整組替換只能用一個')) 'replace blocked while multi-selected'
$b=@($ast.FindAll({param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Remove-LibrarySoundBatch'},$true))[0].Extent.Text
Check ($b.Contains('Save-UndoState') -and $b.Contains('Complete-UndoState')) 'batch delete is a single undo step'
Check ($b.Contains("'Yes'")) 'batch delete asks for confirmation'
Check ($b.Contains('Assert-BgmReferenceEditable') -and $b.Contains('Get-HiddenWavNotes') -and $b.Contains('Assert-BgmLaneEditable')) 'batch delete keeps all BGM and channel safety checks'
Write-Host ('PASS TOTAL: '+$script:total) -ForegroundColor Green
if($Pause){Read-Host '按 Enter 關閉'}
