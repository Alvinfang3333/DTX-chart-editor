# v0.6.6: parse + source-level guards for the new auto-create-references button and the restyled BGM lock button.
param([switch]$Pause)
$ErrorActionPreference='Stop'
if(-not (Get-Command T -CommandType Function -ErrorAction SilentlyContinue)){function T([string]$s,[string]$lang){$s}} # v0.9: UI text lookup stub (identity) for isolated tests
$root=Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$source=Join-Path $root $(if($env:DTX_EDITOR_FILE){$env:DTX_EDITOR_FILE}else{'App\DTXChartEditor.ps1'})
$tokens=$null;$errs=$null
$ast=[System.Management.Automation.Language.Parser]::ParseFile($source,[ref]$tokens,[ref]$errs)
if($errs.Count -gt 0){throw ('Syntax errors: '+($errs | ForEach-Object {$_.Message+' @'+$_.Extent.StartLineNumber} | Out-String))}
$script:total=0
function Check([bool]$c,[string]$t){if(-not $c){throw ('FAIL: '+$t)};$script:total++;Write-Host ('PASS: '+$t)}
$fn=@($ast.FindAll({param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Invoke-AutoCreateReferences'},$true))
Check ($fn.Count -eq 1) 'Invoke-AutoCreateReferences defined exactly once'
$txt=[IO.File]::ReadAllText($source)
Check ($txt.Contains('x:Name="RefAutoBtn"')) 'RefAutoBtn present in XAML'
Check ($txt.Contains('$RefAutoBtn.Add_Click({UiSafe {Invoke-AutoCreateReferences}})')) 'RefAutoBtn wired through UiSafe'
Check ($txt.Contains('$CleanBgmBtn,$RefAutoBtn,$FolderBtn')) 'RefAutoBtn disabled during playback edit-lock'
Check ($txt.Contains("'CleanBgmBtn','RefAutoBtn',")) 'RefAutoBtn bound by FindName'
Check ($fn[0].Extent.Text.Contains('Save-UndoState') -and $fn[0].Extent.Text.Contains('Complete-UndoState')) 'auto-create is one undo step'
Check ($fn[0].Extent.Text.Contains("'Yes'")) 'auto-create asks for confirmation'
Check ($txt.Contains('<Style TargetType="ToggleButton">')) 'ToggleButton has explicit style (no white disabled state)'
Check ($txt.Contains('🔒 BGM 已鎖定') -and $txt.Contains('#C2571A')) 'locked state is orange with clear text'
Write-Host ('PASS TOTAL: '+$script:total) -ForegroundColor Green
if($Pause){Read-Host '按 Enter 關閉'}
