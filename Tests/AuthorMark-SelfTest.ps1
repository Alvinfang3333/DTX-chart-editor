# v0.7.9 patch 23: author attribution (AuthorMark). Static checks only, does not start WPF.
param([switch]$Pause)
$ErrorActionPreference='Stop'
if(-not (Get-Command T -CommandType Function -ErrorAction SilentlyContinue)){function T([string]$s,[string]$lang){$s}} # v0.9: UI text lookup stub (identity) for isolated tests
$root=Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$source=Join-Path $root $(if($env:DTX_EDITOR_FILE){$env:DTX_EDITOR_FILE}else{'App\DTXChartEditor.ps1'})
$tokens=$null;$errs=$null
$ast=[System.Management.Automation.Language.Parser]::ParseFile($source,[ref]$tokens,[ref]$errs)
if($errs.Count -gt 0){throw ('Syntax errors: '+($errs | ForEach-Object {$_.Message+' @'+$_.Extent.StartLineNumber} | Out-String))}
$src=[IO.File]::ReadAllText($source)
$script:total=0
function Check([bool]$c,[string]$t){if(-not $c){throw ('FAIL: '+$t)};$script:total++;Write-Host ('PASS: '+$t)}
try{
 $png=[regex]::Match($src,'(?m)^\$script:authorMarkPng=''([A-Za-z0-9+/=]+)''').Groups[1].Value
 $tag=[regex]::Match($src,'(?m)^\$script:authorMarkTag=''([A-Za-z0-9+/=]+)''').Groups[1].Value
 $sum=[regex]::Match($src,'(?m)^\$script:authorMarkSum=''([0-9A-F]{64})''').Groups[1].Value
 Check ($png.Length -gt 1000 -and $tag.Length -gt 0 -and $sum.Length -eq 64) 'author mark data present'
 $sha=[System.Security.Cryptography.SHA256]::Create()
 $h=-join @($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($png+'|'+$tag)) | ForEach-Object {$_.ToString('X2')});$sha.Dispose()
 Check ($h -eq $sum) 'author mark checksum matches'
 $b=[Convert]::FromBase64String($png)
 Check ($b.Length -gt 8 -and $b[0] -eq 0x89 -and $b[1] -eq 0x50 -and $b[2] -eq 0x4E -and $b[3] -eq 0x47) 'author mark is a PNG image'
 Check ($src.Contains('x:Name="AuthorMark"')) 'AuthorMark image in main window'
 Check ($src -match '(?m)^\[void\]\(Initialize-AuthorMark \$window\)') 'Initialize-AuthorMark runs at startup'
 Check (@($ast.FindAll({param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Initialize-AuthorMark'},$true)).Count -eq 1) 'Initialize-AuthorMark defined once'
 Check ($src.Substring(0,[Math]::Min(3000,$src.Length)).Contains('AUTHOR ATTRIBUTION NOTICE')) 'attribution notice in file header'
 Check (Test-Path -LiteralPath (Join-Path $root 'LICENSE')) 'LICENSE file present'
 Write-Host ('Completed: '+$script:total+' checks passed.') -ForegroundColor Green
}catch{
 Write-Host $_.Exception.Message -ForegroundColor Red
 if($Pause){Read-Host 'Press Enter to close'}
 exit 1
}
if($Pause){Read-Host 'Press Enter to close'}
