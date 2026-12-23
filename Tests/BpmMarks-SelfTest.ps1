# BPM marks+: change lines on the exact beat with the new BPM, and the anchor-based "suspected tempo change" hint.
# Executes the REAL helpers; does not start WPF.
param([switch]$Pause)
$ErrorActionPreference='Stop'
if(-not (Get-Command T -CommandType Function -ErrorAction SilentlyContinue)){function T([string]$s,[string]$lang){$s}} # v0.9: UI text lookup stub (identity) for isolated tests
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
foreach($name in 'Get-BpmChangeMarks','Format-BpmValue','Get-BpmChangeLines','Get-AnchorTempoSuspects','Format-TempoSuspectTip','Get-TimelineSecondsAtBeat'){Invoke-Expression (Fn $name)}
$script:total=0
function Check([bool]$c,[string]$t){if(-not $c){throw ('FAIL: '+$t)};$script:total++;Write-Host ('PASS: '+$t)}
function Near([double]$a,[double]$b,[double]$tol=1e-6){return ([math]::Abs($a-$b) -lt $tol)}
function Bars([int]$n,[double]$len=4.0){$b=New-Object 'double[]' ($n+1);for($i=1;$i -le $n;$i++){$b[$i]=$b[$i-1]+$len};return ,$b}
function A([int]$bar,[double]$beat,[double]$sec){return [pscustomobject]@{Bar=$bar;Beat=$beat;Sec=$sec}}

# ---- (a)(b) change lines: exact beat + new BPM label
$bb=Bars 20
$map=[pscustomobject]@{BarBeats=$bb;Segments=@([pscustomobject]@{Beat=0.0;Sec=0.0;Bpm=120.0},[pscustomobject]@{Beat=10.0;Sec=5.0;Bpm=145.5},[pscustomobject]@{Beat=16.0;Sec=7.474;Bpm=90.0})}
$marks=Get-BpmChangeMarks $map
Check ($marks.ContainsKey(2) -and $marks.ContainsKey(4) -and $marks.Count -eq 2) 'marks: one entry per bar with a real change'
$l2=Get-BpmChangeLines 2 $marks[2] $bb
Check ($l2.Count -eq 1 -and (Near $l2[0].Fraction 0.5) -and $l2[0].Label -eq '145.5 BPM' -and $l2[0].From -eq 120) 'line: change on beat 3 of a 4/4 bar sits half way up the bar, label shows the new BPM'
$l4=Get-BpmChangeLines 4 $marks[4] $bb
Check ((Near $l4[0].Fraction 0.0) -and $l4[0].Label -eq '90 BPM') 'line: change on beat 1 sits on the bar line (next to the "!")'
$b34=[double[]]@(0,3,6,9)
$l34=Get-BpmChangeLines 1 @([pscustomobject]@{Beat=2.5;From=100;To=133.333}) $b34
Check ((Near $l34[0].Fraction 0.5) -and $l34[0].Label -eq '133.33 BPM') 'line: 3/4 bar uses its real length; label rounded to 2 decimals'
Check ((Get-BpmChangeLines 0 @() $bb).Count -eq 0) 'line: no changes = no lines'

# ---- (c) anchor hint. Chart: constant 120 BPM (2 s per bar), audio zero at 0 s.
$flat=[pscustomobject]@{BarBeats=(Bars 40);Segments=@([pscustomobject]@{Beat=0.0;Sec=0.0;Bpm=120.0})}
# song really 120 until bar 8, then 130 BPM
function SongSec([double]$bar){if($bar -le 8){return $bar*2.0};return 16.0+($bar-8)*4*60.0/130.0}
$anc=@((A 0 0 (SongSec 0)),(A 4 0 (SongSec 4)),(A 8 0 (SongSec 8)),(A 12 0 (SongSec 12)),(A 16 0 (SongSec 16)))
$s=Get-AnchorTempoSuspects $anc $flat 0.0
Check ($s.Count -eq 1 -and $s[0].Bar -eq 8 -and $s[0].Label -eq 'A3') 'hint: tempo change at bar 8 flagged at the anchor there (A3), nowhere else'
Check ((Near $s[0].BeforeBpm 120 1e-6) -and (Near $s[0].AfterBpm 130 1e-6) -and (Near $s[0].BeforeChartBpm 120 1e-6) -and (Near $s[0].Change (130.0/120.0-1.0) 1e-9)) 'hint: song BPM before / after and the chart BPM'
$tip=Format-TempoSuspectTip $s[0]
Check ($tip.Contains('A3') -and $tip.Contains('120') -and $tip.Contains('130') -and $tip.Contains('+8.3')) 'tooltip: anchor, both BPMs and the % difference'
# anchors stored out of order: same answer, label keeps the anchor's own number
$mixed=@($anc[3],$anc[0],$anc[2],$anc[4],$anc[1])
$sm=Get-AnchorTempoSuspects $mixed $flat 0.0
Check ($sm.Count -eq 1 -and $sm[0].Bar -eq 8 -and $sm[0].Label -eq 'A3') 'hint: anchors in any order; label = the anchor''s own number'
# whole song a bit faster (121 BPM) = steady ratio -> anchors fix it, no hint
$steady=@(foreach($b in 0,4,8,12,16){A $b 0 ($b*4*60.0/121.0)})
Check ((Get-AnchorTempoSuspects $steady $flat 0.0).Count -eq 0) 'hint: steady drift (BPM a bit off everywhere) is not a tempo change'
# constant offset only
$off=@(foreach($b in 0,4,8,12){A $b 0 ($b*2.0+0.35)})
Check ((Get-AnchorTempoSuspects $off $flat 0.0).Count -eq 0) 'hint: constant offset is not a tempo change'
# tapping jitter of +-20 ms
$jit=@((A 0 0 0.02),(A 4 0 7.98),(A 8 0 16.02),(A 12 0 23.98),(A 16 0 32.02))
Check ((Get-AnchorTempoSuspects $jit $flat 0.0).Count -eq 0) 'hint: +-20 ms tapping jitter is ignored'
# a chart that already has the right change (120 -> 130 at bar 8) = no hint
$right=[pscustomobject]@{BarBeats=(Bars 40);Segments=@([pscustomobject]@{Beat=0.0;Sec=0.0;Bpm=120.0},[pscustomobject]@{Beat=32.0;Sec=16.0;Bpm=130.0})}
Check ((Get-AnchorTempoSuspects $anc $right 0.0).Count -eq 0) 'hint: chart already changes BPM there = nothing suspicious'
# fewer than 3 anchors / no BGM
Check ((Get-AnchorTempoSuspects @($anc[0],$anc[2]) $flat 0.0).Count -eq 0) 'hint: needs at least 3 anchors'
Check ((Get-AnchorTempoSuspects $anc $flat $null).Count -eq 0) 'hint: no BGM zero = no hint'
# BGM starts later (audio zero 1.5 s): same result
$late=@(foreach($a in $anc){A $a.Bar $a.Beat ($a.Sec)})
Check ((Get-AnchorTempoSuspects $late $flat (-1.5)).Count -eq 1) 'hint: works with a BGM offset'

# ---- wiring in the real editor
$src=[IO.File]::ReadAllText($source)
$core=Fn 'Draw-ChartCore'
Check ($core.Contains('Get-BpmChangeLines $bar $bpmMarks[$bar]') -and $core.Contains('Draw-TempoSuspects') -and $core.Contains('Format-BpmMarkTip $bar $bpmMarks[$bar]')) 'Draw-ChartCore draws the change lines, keeps the "!" tooltip and draws the hints'
[void](Fn 'Draw-TempoSuspects')
Check ($src.Contains('$script:tempoSuspectRatio=0.02') -and $src.Contains('$script:tempoSuspectMs=50.0')) 'thresholds: 2 % and 50 ms'
Write-Host ('ALL PASSED: '+$script:total+' checks') -ForegroundColor Green
if($Pause){Read-Host 'Press Enter'}
