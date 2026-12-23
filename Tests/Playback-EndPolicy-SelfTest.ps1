# Windows PowerShell 5.1, no NAudio required. Verifies the policy *from the actual editor source*.
param()
$ErrorActionPreference='Stop'
$script:appDir=Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$scriptPath=Join-Path $script:appDir 'App\DTXChartEditor.ps1'
$enginePath=Join-Path $script:appDir 'Modules/DtxPlaybackEngine.cs'
if(-not (Test-Path -LiteralPath $scriptPath)){throw '缺少完整編輯器主程式'}
if(-not (Test-Path -LiteralPath $enginePath)){throw '缺少播放引擎程式'}
$tokens=$null;$parseErrors=$null
$ast=[System.Management.Automation.Language.Parser]::ParseFile($scriptPath,[ref]$tokens,[ref]$parseErrors)
if($parseErrors.Count -gt 0){
    foreach($e in $parseErrors){Write-Host ('語法錯誤：'+$e.Message+' at '+$e.Extent.StartLineNumber) -ForegroundColor Red}
    exit 1
}
Write-Host '主程式 PowerShell 5.1 語法：通過' -ForegroundColor Green
$names=@('Get-TimelineBeatAtSeconds','Get-TimelineSecondsAtBeat','Get-TimelineBarAtSeconds','Get-TimelineSecondsAtBar','Get-BgmCutTailPlan','Get-PlaybackEndPlan')
function Get-TrimPending{return $null} # Get-PlaybackEndPlan asks for a pending BGM trim; none in this test
$functions=@{}
foreach($n in $ast.FindAll({param($x) $x -is [System.Management.Automation.Language.FunctionDefinitionAst]},$true)){$functions[$n.Name]=$n}
foreach($name in $names){
    if(-not $functions.ContainsKey($name)){throw ('缺少播放終點函式：'+$name)}
    Invoke-Expression $functions[$name].Extent.Text
}
$cs=[IO.File]::ReadAllText($enginePath)
foreach($signature in @('public double BgmEndSeconds','public void ConfigureEndSeconds','internal void SetEndSeconds')){
    if(-not $cs.Contains($signature)){throw ('C# 引擎缺少：'+$signature)}
}
function Log([string]$x){Write-Host ('[診斷] '+$x)}
function Check([bool]$ok,[string]$description){
    if(-not $ok){throw ('測試失敗：'+$description)}
    Write-Host ('PASS '+$description) -ForegroundColor Green
}
$bars=New-Object 'double[]' 1002
for($i=0;$i -le 1000;$i++){$bars[$i+1]=$bars[$i]+4.0}
$seg=@([pscustomobject]@{Beat=0.0;Sec=0.0;Bpm=120.0})
$timeline=[pscustomobject]@{BarBeats=$bars;Segments=$seg;ChartLastBar=12;Start=0.0}
$script:createdBlankProject=$true
$engine=[pscustomobject]@{EndSeconds=136.9;BgmEndSeconds=136.9}
$plan=Get-PlaybackEndPlan $timeline $engine
Check ($plan.Mode -eq 'NEW_BGM_END_PLUS_2_BARS') '新建 BGM 專用尾段模式'
Check ([math]::Abs($plan.EndSeconds-140.9) -lt 0.0001) '120 BPM：BGM 136.9 秒後再播 2 小節，共 140.9 秒'
Check ([math]::Abs($plan.LastBar-70.45) -lt 0.0001) '播放小節可超過最後一個 Note（無顯示凍結）'
$script:createdBlankProject=$false
$engine=[pscustomobject]@{EndSeconds=200.0;BgmEndSeconds=200.0}
$plan=Get-PlaybackEndPlan $timeline $engine
Check ($plan.Mode -eq 'OPEN_DTX_LAST_MEASURE') '既有 DTX 使用譜面小節終點'
Check ([math]::Abs($plan.EndSeconds-26.0) -lt 0.0001) '最後事件在第 12 小節：播放完整第 12 小節後結束'
$script:createdBlankProject=$true
$engine=[pscustomobject]@{EndSeconds=11.8;BgmEndSeconds=0.0}
$plan=Get-PlaybackEndPlan $timeline $engine
Check ([math]::Abs($plan.EndSeconds-11.8) -lt 0.0001) '新建譜面無 BGM：保留原來的音訊結束時間'
# BPM change at beat 32 / second 16. Verify extra bars use the actual tempo map.
$tempo=@([pscustomobject]@{Beat=0.0;Sec=0.0;Bpm=120.0},[pscustomobject]@{Beat=32.0;Sec=16.0;Bpm=60.0})
$timeline=[pscustomobject]@{BarBeats=$bars;Segments=$tempo;ChartLastBar=20;Start=0.0}
$engine=[pscustomobject]@{EndSeconds=20.5;BgmEndSeconds=20.5}
$plan=Get-PlaybackEndPlan $timeline $engine
Check ([math]::Abs($plan.EndSeconds-28.5) -lt 0.0001) 'BPM 120→60：尾端兩小節換算正確'
# 3/4 measure followed by a 5/4 measure. Convert fractional bar to sec and back.
$bars2=New-Object 'double[]' 1002
for($i=0;$i -le 1000;$i++){$bars2[$i+1]=$bars2[$i]+$(if($i -eq 10){3.0}elseif($i -eq 11){5.0}else{4.0})}
$timeline=[pscustomobject]@{BarBeats=$bars2;Segments=$seg;ChartLastBar=20;Start=0.0}
$bgmSec=Get-TimelineSecondsAtBar $timeline 9.5
$engine=[pscustomobject]@{EndSeconds=$bgmSec;BgmEndSeconds=$bgmSec}
$plan=Get-PlaybackEndPlan $timeline $engine
$target=Get-TimelineSecondsAtBar $timeline 11.5
Check ([math]::Abs($plan.EndSeconds-$target) -lt 0.0001) '3/4、5/4 拍號：按小節座標增加兩小節'
$timeline.Start=28.0
$engine=[pscustomobject]@{EndSeconds=20.0;BgmEndSeconds=0.0}
$raised=$false
try{$null=Get-PlaybackEndPlan $timeline $engine}catch{$raised=$true}
Check $raised '播放起點超過結束時間時，不會卡在無法播出的狀態'
Write-Host '全部播放終點規則測試通過（未包含 Windows NAudio 播放測試）' -ForegroundColor Cyan
