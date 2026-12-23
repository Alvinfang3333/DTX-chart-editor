# Optional no-dependency Windows PowerShell 5.1 resource safety self-test.
# Uses temp files ONLY. Never modifies the user's DTX collection or sound library.
$ErrorActionPreference='Stop'
if(-not (Get-Command T -CommandType Function -ErrorAction SilentlyContinue)){function T([string]$s,[string]$lang){$s}} # v0.9: UI text lookup stub (identity) for isolated tests
$script:appDir=Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$script:tests=0
$script:root=Join-Path ([IO.Path]::GetTempPath()) ('DtxSafeTest_'+[Guid]::NewGuid().ToString('N'))
[IO.Directory]::CreateDirectory($script:root) | Out-Null
$script:logFile=Join-Path $script:root 'test.log'
function Log([string]$s){[IO.File]::AppendAllText($script:logFile,($s+"`r`n"),[Text.Encoding]::UTF8)}
function Assert-OK([bool]$truth,[string]$description) {
    if(-not $truth){throw ('FAIL '+$description)}
    $script:tests++
    Write-Host ('PASS '+$description)
}
function Get-SoundFilePath([string]$relative) {
    $path=Join-Path ([IO.Path]::GetDirectoryName($script:file)) $relative
    if([IO.File]::Exists($path)){return [IO.Path]::GetFullPath($path)}
    return $null
}
function Build-EventLines([int]$bar,[string]$ch){throw 'This test does not modify event channels'}
. (Join-Path $script:appDir 'Modules/DtxResourceSafety.ps1')
try {
    # Real PowerShell 5.1 AST parse, not a naive bracket-counter.
    foreach($srcName in @($(if($env:DTX_EDITOR_FILE){$env:DTX_EDITOR_FILE}else{'App\DTXChartEditor.ps1'}),'Modules/DtxResourceSafety.ps1','Tests/Safety-SelfTest.ps1')){
        $srcPath=Join-Path $script:appDir $srcName
        $tokens=$null; $parseErrors=$null
        $null=[System.Management.Automation.Language.Parser]::ParseFile($srcPath,[ref]$tokens,[ref]$parseErrors)
        if(@($parseErrors).Count -gt 0){foreach($err in $parseErrors){Write-Host ($err.ToString())}}
        Assert-OK (@($parseErrors).Count -eq 0) ('PowerShell AST parse: '+$srcName)
    }
    $editorText=[IO.File]::ReadAllText((Join-Path $script:appDir $(if($env:DTX_EDITOR_FILE){$env:DTX_EDITOR_FILE}else{'App\DTXChartEditor.ps1'})))
    Assert-OK ($editorText.Contains('$script:undoLimit=10')) 'Editor Undo history limited to ten'
    Assert-OK ($editorText.Contains('$script:previewTimer=New-Object System.Windows.Threading.DispatcherTimer')) 'WPF preview timer initialized'
    Assert-OK ($editorText.Contains("Write-OperationHistory 'UNDO'")) 'Editor logs Undo operation IDs'
    Assert-OK ($editorText.Contains('Assert-EditorSnapshotValid $state')) 'Snapshot is verified before restoration'
    $origin=Join-Path $script:root 'origin'
    $other=Join-Path $script:root 'other'
    $dest=Join-Path $script:root 'dest'
    foreach($dir in @($origin,$other,$dest)){[IO.Directory]::CreateDirectory($dir) | Out-Null}
    $sn=Join-Path $origin 'snare.wav';$kick=Join-Path $origin 'kick.wav'
    $sn2=Join-Path $other 'snare.wav'
    [IO.File]::WriteAllBytes($sn,[byte[]](1,2,3,4))
    [IO.File]::WriteAllBytes($kick,[byte[]](8,8,8))
    [IO.File]::WriteAllBytes($sn2,[byte[]](9,9,9))
    $script:file=Join-Path $origin 'chart.dtx'
    $script:lines=@('#TITLE: SelfTest','#WAV02: snare.wav','#WAV03: kick.wav','#WAV0C: kick.wav')
    [IO.File]::WriteAllText($script:file,([string]::Join("`r`n",$script:lines)),[Text.Encoding]::UTF8)
    $script:sounds=@{'02'='snare.wav';'03'='kick.wav';'0C'='kick.wav'}
    $script:sourcePaths=@{'02'=$sn;'03'=$kick;'0C'=$kick}
    $script:events=New-Object System.Collections.ArrayList
    $script:channels=@('12','13','01')
    $script:edited=@{}
    $script:encoding=New-Object System.Text.UTF8Encoding($false)
    $script:hasBom=$false;$script:newline="`r`n"
    $script:regexWav=[regex]::new('^\s*#WAV(?<id>[0-9A-Za-z]{2})\s*:\s*(?<file>.+?)\s*$',[Text.RegularExpressions.RegexOptions]::IgnoreCase)
    $script:regexEvent=[regex]::new('^\s*#(?<bar>\d{3})(?<ch>[0-9A-Fa-f]{2})\s*:\s*(?<data>[0-9A-Za-z]+)\s*$',[Text.RegularExpressions.RegexOptions]::IgnoreCase)
    $project=Join-Path $dest 'chart_edited.dtx'
    $plan=Get-DtxSafeSavePlan $project
    Assert-OK ($plan.Assets.Count -eq 2) 'A single source shared by multiple IDs is only copied once'
    Assert-OK (-not [IO.File]::Exists((Join-Path $dest 'snare.wav'))) 'Planning has no disk side effects'
    Invoke-DtxSafeSave $plan
    Assert-OK ([IO.File]::Exists($project)) 'DTX committed after audio files'
    Assert-OK ([IO.File]::Exists((Join-Path $dest 'snare.wav'))) 'Audio copied to target folder'
    Assert-OK ([IO.File]::ReadAllBytes($sn).Length -eq 4) 'Original source retained'
    $data=[IO.File]::ReadAllText($project)
    Assert-OK ($data.Contains('#WAV02: snare.wav')) 'Export contains correct WAV reference'
    Assert-OK ($data.Contains('#WAV0C: kick.wav')) 'Two references to one kick file are preserved'
    Assert-OK ((@([IO.Directory]::EnumerateFiles($dest,'._dtx_txn_*.json')).Count) -eq 0) 'Journal removed on clean commit'
    $new=Join-Path $dest 'chart_rematched.dtx'
    $script:sourcePaths['02']=$sn2
    $plan2=Get-DtxSafeSavePlan $new
    Assert-OK ($plan2.NewSounds['02'] -ne 'snare.wav') 'Same filename with different bytes is renamed'
    Assert-OK ($plan2.NewSounds['03'] -eq 'kick.wav') 'Unrelated reference unchanged'
    Assert-OK (-not [IO.File]::Exists($new)) 'No DTX written before confirmation'
    Invoke-DtxSafeSave $plan2
    Assert-OK ((Get-FileSha256 (Join-Path $dest $plan2.NewSounds['02'])) -eq (Get-FileSha256 $sn2)) 'Copied bytes verified'
    Assert-OK ((Get-FileSha256 (Join-Path $dest 'snare.wav')) -eq (Get-FileSha256 $sn)) 'Previously committed sound unchanged'
    $script:sourcePaths['02']=Join-Path $other 'not_existing.wav'
    $missingDest=Join-Path $dest 'should_not_exist.dtx'
    $failed=$false
    try{$null=Get-DtxSafeSavePlan $missingDest}catch{$failed=$true}
    Assert-OK $failed 'Missing source blocks save'
    Assert-OK (-not [IO.File]::Exists($missingDest)) 'Failed preflight writes no DTX'
    $script:sourcePaths['02']=$sn
    $bad=Join-Path $origin 'duplicate.dtx'
    [IO.File]::WriteAllText($bad,"#WAV02: snare.wav`r`n#WAV02: kick.wav",[Text.Encoding]::UTF8)
    $failed=$false
    try{Assert-DtxLoadPreflight $bad}catch{$failed=$true}
    Assert-OK $failed 'Duplicate WAV ID rejected before opening'
    # Source modified AFTER Save preview: even a reuse-only action must fail closed.
    $reusePlan=Get-DtxSafeSavePlan (Join-Path $dest 'late_source_change.dtx')
    [IO.File]::WriteAllBytes($sn,[byte[]](21,22,23))
    $failed=$false
    try{Invoke-DtxSafeSave $reusePlan}catch{$failed=$true}
    Assert-OK $failed 'Source changed after preview blocks commit'
    Assert-OK (-not [IO.File]::Exists((Join-Path $dest 'late_source_change.dtx'))) 'No partial DTX after changed source'
    [IO.File]::WriteAllBytes($sn,[byte[]](1,2,3,4))
    # New file appears after preview: must not overwrite it.
    $collisionDest=Join-Path $dest 'late_target.dtx'
    $collisionPlan=Get-DtxSafeSavePlan $collisionDest
    [IO.File]::WriteAllText($collisionDest,'ANOTHER PROCESS WROTE THIS',[Text.Encoding]::UTF8)
    $failed=$false
    try{Invoke-DtxSafeSave $collisionPlan}catch{$failed=$true}
    Assert-OK $failed 'DTX appeared after preview blocks commit'
    Assert-OK ([IO.File]::ReadAllText($collisionDest) -eq 'ANOTHER PROCESS WROTE THIS') 'Externally created DTX remains unchanged'
    Write-Host ('TOTAL PASS '+$script:tests) -ForegroundColor Green
} catch {
    Write-Host ('TEST ERROR '+$_.Exception.ToString()) -ForegroundColor Red
    exit 1
} finally {
    try{if([IO.Directory]::Exists($script:root)){[IO.Directory]::Delete($script:root,$true)}}catch{}
}
