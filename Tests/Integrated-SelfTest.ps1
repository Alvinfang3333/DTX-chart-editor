# Windows PowerShell 5.1 / .NET 4.7+; static integrity validation of full distribution.
# Does not run the GUI, modify existing DTX or require NAudio.
param([switch]$Pause)
$ErrorActionPreference='Stop'
if(-not (Get-Command T -CommandType Function -ErrorAction SilentlyContinue)){function T([string]$s,[string]$lang){$s}} # v0.9: UI text lookup stub (identity) for isolated tests
$root=Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$passed=0
function Assert-Test([bool]$ok,[string]$description){
    if(-not $ok){throw ('FAILED: '+$description)}
    $script:passed++
    Write-Host ('PASS '+$script:passed+' - '+$description)
}
try {
    $paths=@($(if($env:DTX_EDITOR_FILE){$env:DTX_EDITOR_FILE}else{'App\DTXChartEditor.ps1'}),'Modules/DtxResourceSafety.ps1','Modules/DtxPlaybackEngine.cs','Modules/DtxSmoothRenderer.cs','App/Start-Editor.ps1','Start_Editor.cmd')
    foreach($item in $paths){Assert-Test (Test-Path -LiteralPath (Join-Path $root $item)) ('Included '+$item)}
    $psFiles=@($(if($env:DTX_EDITOR_FILE){$env:DTX_EDITOR_FILE}else{'App\DTXChartEditor.ps1'}),'Modules/DtxResourceSafety.ps1','App/Start-Editor.ps1')
    foreach($f in $psFiles){
        $tokens=$null;$errors=$null
        $ast=[System.Management.Automation.Language.Parser]::ParseFile((Join-Path $root $f),[ref]$tokens,[ref]$errors)
        if($errors.Count -gt 0){throw ($f+' parser: '+($errors | ForEach-Object {$_.Message+' at '+$_.Extent.StartLineNumber} | Out-String))}
        Assert-Test ($null -ne $ast) ($f+' PowerShell parser')
    }
    $source=[IO.File]::ReadAllText((Join-Path $root $(if($env:DTX_EDITOR_FILE){$env:DTX_EDITOR_FILE}else{'App\DTXChartEditor.ps1'})))
    $x=[regex]::Match($source,'(?s)<Window\s+.*?</Window>')
    Assert-Test $x.Success 'WPF XAML exists'
    $xml=[xml]$x.Value
    Assert-Test ($null -ne $xml.DocumentElement) 'WPF XAML XML parses'
    foreach($token in @('SaveCurrentBtn','soundList','RefList','RefMatchBtn','BgmLockBtn','ChartScroll')){
        Assert-Test ($source.Contains('x:Name="'+$token+'"')) ('GUI control '+$token)
    }
    foreach($function in @('Add-AudioLibraryFile','Remove-LibrarySound','Import-Sound','Browse-OtherSounds','Match-SelectedSound','Save-Current','Save-As','Commit-EditorSave','Get-EditorSnapshot','Undo-LastEdit')){
        Assert-Test ($source -match ('(?m)^function\s+'+[regex]::Escape($function)+'\s*[\(\{]')) ('Function '+$function)
    }
    Assert-Test ($source.Contains('$script:undoLimit=10')) 'Undo limit 10'
    Assert-Test ($source.Contains('function Get-ActiveBgmId')) 'Dynamic BGM ID detection'
    Assert-Test ($source.Contains('function Get-BgmProtectedWavIds')) 'Dynamic BGM lock'
    Assert-Test ($source.Contains("Get-BgmTrackRuleViolation $script:events")) 'BGM validation still enabled'
    Assert-Test ($source.Contains('return ,$created')) 'Copy/paste single-element ArrayList stability'
    Assert-Test ($source.Contains('ScrollViewer.VerticalScrollBarVisibility="Auto"')) 'Scroll bars for source and reference panels'
    Write-Host ('Completed: '+$passed+' checks passed. Playback/GUI interaction still requires manual Windows testing.') -ForegroundColor Green
} catch {
    Write-Host $_.Exception.Message -ForegroundColor Red
    if($Pause){Read-Host 'Press Enter to close'}
    exit 1
}
if($Pause){Read-Host 'Press Enter to close'}
