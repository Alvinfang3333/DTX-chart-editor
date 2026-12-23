# v0.7.9 patch 10: manual anchors. Executes the REAL helper functions from DTXChartEditor.ps1.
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
foreach($name in 'Format-Inv','ConvertFrom-AnchorLines','ConvertTo-Base36Id','Format-AnchorPlace','Get-AnchorPlan','Get-AnchorAbsBeat',
    'Get-TimelineSecondsAtBeat','Get-TimelineSecondsAtBar','Get-DtxTempoMap','Write-AnchorPlanToChart','Set-HeaderLine','Gcd','MakeNote',
    'Mark-Edited','Get-BgmNotesInTimeOrder','Get-CurrentAnchorPlan','Get-BgmAdjustMs','Assert-BgmChannelEditable','Get-AnchorMarkLines','Build-EventLine','Lcm'){Invoke-Expression (Fn $name)}
function Log([string]$s){}
function Write-OperationHistory{}
$script:total=0
function Check([bool]$c,[string]$t){if(-not $c){throw ('FAIL: '+$t)};$script:total++;Write-Host ('PASS: '+$t)}
function A([int]$bar,[double]$beat,[double]$sec){[pscustomobject]@{Bar=$bar;Beat=$beat;Sec=$sec}}
function Reset-Chart([string[]]$lines){
    $script:lines=$lines
    $script:events=New-Object System.Collections.ArrayList
    $script:edited=@{}
    $script:bgmRefLocked=$false
    $script:dirty=$false
}
function Bgm-Pos{$b=@(Get-BgmNotesInTimeOrder)[0];return ([double]$b.Bar+[double]$b.Numer/[double]$b.Denom)}
function Audio-Zero($map){return ((Get-TimelineSecondsAtBar $map (Bgm-Pos))+(Get-BgmAdjustMs)/1000.0)}
function Heard($map,$a){return ((Get-TimelineSecondsAtBeat $map ([double]$map.BarBeats[[int]$a.Bar]+[double]$a.Beat))-(Audio-Zero $map))}

function Plan-Now($anchors){
    $tempo=@($script:events | Where-Object {$_.Channel -eq '03' -or $_.Channel -eq '08'})
    return (Get-AnchorPlan $anchors (Get-DtxTempoMap) (Bgm-Pos) 1.0 (Get-BgmAdjustMs) $tempo)
}
# ---- 1a) constant-tempo chart, three anchors: 120 BPM, then 128 BPM; BGM at bar 1 must move to bar 0 (no negative delay)
Reset-Chart @('#TITLE: t','#BPM: 100','#WAVZZ: bgm.wav','#00101: ZZ')
[void]$script:events.Add((MakeNote 1 '01' 0 1 'ZZ'))
[void]$script:events.Add((MakeNote 2 '13' 1 4 '01'))
$anchors=@((A 1 0 1.6),(A 5 0 9.6),(A 9 0 17.1))
$plan=Plan-Now $anchors
Check ([math]::Abs($plan.BaseBpm-120) -lt 0.001 -and [math]::Abs($plan.OldBaseBpm-100) -lt 0.001) 'segment 1 -> base BPM 100 -> 120'
Check ($plan.Points.Count -eq 1 -and [int]$plan.Points[0].Bar -eq 5 -and [math]::Abs([double]$plan.Points[0].Bpm-128) -lt 0.001) 'segment 2 -> one tempo change at bar 5 = 128 BPM'
Check ($plan.MoveBgmBar -eq 0 -and $plan.AdjMs -eq 400) 'BGM would need a negative delay -> moved to bar 000 with +400 ms'
Check ([math]::Abs($plan.MaxErrMs) -lt 1.0) 'planned residual < 1 ms'
Check ([math]::Abs([double]$plan.Rows[2].OldSec-19.2) -lt 0.001 -and [math]::Abs([double]$plan.Rows[2].PredSec-17.1) -lt 0.001) 'before/after rows: A3 was heard at 19.2 s, after = 17.1 s'
Check ($plan.SegmentRows.Count -eq 2 -and [math]::Abs([double]$plan.SegmentRows[1].OldBpm-100) -lt 0.001 -and [math]::Abs([double]$plan.SegmentRows[1].NewBpm-128) -lt 0.001) 'segment rows show 100 -> 128 BPM'
$removed=Write-AnchorPlanToChart $plan
Check ($removed -eq 0) 'no old tempo notes'
Check (@($script:lines | Where-Object {$_ -match '^#BPM: 120$'}).Count -eq 1 -and @($script:lines | Where-Object {$_ -match '^#BPM01: 128$'}).Count -eq 1) '#BPM 120 and #BPM01 128 written'
$t=@($script:events | Where-Object {$_.Channel -eq '08'})
Check ($t.Count -eq 1 -and $t[0].Bar -eq 5 -and $t[0].Numer -eq 0 -and $t[0].Denom -eq 1 -and $t[0].Id -eq '01') 'new tempo note at bar 005 position 0'
$b=@(Get-BgmNotesInTimeOrder)
Check ($b.Count -eq 1 -and $b[0].Bar -eq 0) 'exactly one BGM Note, now at bar 000'
Check ($script:edited.ContainsKey('005_08') -and $script:edited.ContainsKey('001_01') -and $script:edited.ContainsKey('000_01')) 'changed lines are marked for save'
Check ((Build-EventLine 5 '08') -match '^#00508: 01') 'save output: bar 5 tempo line'
Check ((Get-BgmAdjustMs) -eq 400) '#BGMADJUST 400'
$m=Get-DtxTempoMap
foreach($a in $anchors){Check ([math]::Abs((Heard $m $a)-$a.Sec) -lt 0.001) ('after apply: '+(Format-AnchorPlace $a)+' heard at '+$a.Sec+' s')}
$drum=@($script:events | Where-Object {$_.Channel -eq '13'})
Check ($drum.Count -eq 1 -and $drum[0].Bar -eq 2 -and $drum[0].Numer -eq 1 -and $drum[0].Denom -eq 4) 'drum notes keep their beat position'

# ---- 1b) chart that already has tempo changes: their shape is kept and only scaled
Reset-Chart @('#BPM: 100','#BPM01: 150','#WAVZZ: bgm.wav')
[void]$script:events.Add((MakeNote 1 '01' 0 1 'ZZ'))
[void]$script:events.Add((MakeNote 3 '08' 0 1 '01'))
$anchors=@((A 1 0 2.0),(A 5 0 10.0),(A 9 0 17.5))
$plan=Plan-Now $anchors
Check ([math]::Abs($plan.BaseBpm-100) -lt 0.001) 'first segment already right: base BPM stays 100'
Check ($plan.Points.Count -eq 2 -and [int]$plan.Points[0].Bar -eq 3 -and [math]::Abs([double]$plan.Points[0].Bpm-150) -lt 0.001 -and [int]$plan.Points[1].Bar -eq 5 -and [math]::Abs([double]$plan.Points[1].Bpm-128) -lt 0.001) 'existing change at bar 3 kept (150), bar 5 scaled to 128'
Check ($plan.OldTempoCount -eq 1) 'old tempo count reported'
$removed=Write-AnchorPlanToChart $plan
Check ($removed -eq 1) 'old tempo note rewritten'
$t=@($script:events | Where-Object {$_.Channel -eq '08'} | Sort-Object Bar)
Check ($t.Count -eq 2 -and $t[0].Bar -eq 3 -and $t[0].Numer -eq 0 -and $t[1].Bar -eq 5) 'tempo notes at bar 003 (original position) and 005'
Check (@($script:lines | Where-Object {$_ -match '^#BPM0[12]: (150|128)$'}).Count -eq 2) 'two #BPMxx lines'
$m=Get-DtxTempoMap
foreach($a in $anchors){Check ([math]::Abs((Heard $m $a)-$a.Sec) -lt 0.001) ('tempo-shaped chart: '+(Format-AnchorPlace $a)+' lines up')}
Reset-Chart @('#BPM: 100','#BPM01: 150','#BPM02: 200','#WAVZZ: bgm.wav')
[void]$script:events.Add((MakeNote 0 '01' 0 1 'ZZ'))
[void]$script:events.Add((MakeNote 2 '08' 0 1 '01'))
[void]$script:events.Add((MakeNote 3 '08' 1 2 '02'))
$old=Get-DtxTempoMap
$s1=(Get-TimelineSecondsAtBar $old 1.0);$s9=(Get-TimelineSecondsAtBar $old 9.0)
$plan=Plan-Now @((A 1 0 $s1),(A 9 0 ($s1+($s9-$s1)*1.1)))
$p=@($plan.Points)
Check ($p.Count -eq 2 -and [math]::Abs([double]$p[1].Bpm/[double]$p[0].Bpm-200.0/150.0) -lt 0.001 -and [math]::Abs($plan.BaseBpm/[double]$p[0].Bpm-100.0/150.0) -lt 0.001) 'two anchors on a 3-tempo chart: all BPMs scaled by the same factor (shape kept)'
Check ([math]::Abs([double]$p[1].Bpm-200/1.1) -lt 0.01) '10% longer -> every BPM / 1.1'

# ---- 2) one anchor: tempo kept, only the BGM delay changes
Reset-Chart @('#BPM: 120','#WAVZZ: bgm.wav')
[void]$script:events.Add((MakeNote 1 '01' 0 1 'ZZ'))
$p1=Plan-Now @((A 2 0 1.7))
Check ($p1.KeepTempo -and $p1.MoveBgmBar -eq -1 -and $p1.AdjMs -eq 300) 'single anchor: keep BPM, #BGMADJUST 300 ms'
$null=Write-AnchorPlanToChart $p1
Check (@($script:lines | Where-Object {$_ -eq '#BGMADJUST: 300'}).Count -eq 1 -and @($script:lines | Where-Object {$_ -eq '#BPM: 120'}).Count -eq 1) 'single anchor: header written, BPM untouched'
Check ([math]::Abs((Heard (Get-DtxTempoMap) (A 2 0 1.7))-1.7) -lt 0.001) 'single anchor lines up'
Reset-Chart @('#BPM: 120','#WAVZZ: bgm.wav')
[void]$script:events.Add((MakeNote 1 '01' 0 1 'ZZ'))
$p2=Plan-Now @((A 2 0 2.5))
Check ($p2.MoveBgmBar -eq 0 -and $p2.AdjMs -eq 1500) 'single anchor needing a negative delay: BGM to bar 000 + 1500 ms'

# ---- 3) non-4/4 bar and a mid-bar anchor
Reset-Chart @('#BPM: 120','#WAVZZ: bgm.wav','#00302: 0.75')
[void]$script:events.Add((MakeNote 0 '01' 0 1 'ZZ'))
$an=@((A 1 0 1.0),(A 3 2 6.0),(A 5 0 10.0))
$p3=Plan-Now $an
$null=Write-AnchorPlanToChart $p3
$t=@($script:events | Where-Object {$_.Channel -eq '08'})
Check ($t.Count -eq 1 -and $t[0].Bar -eq 3 -and $t[0].Numer -eq 2 -and $t[0].Denom -eq 3) 'tempo change at bar 003 beat 3 of a 3/4 bar = position 2/3'
$m=Get-DtxTempoMap
$script:anchors=$an
foreach($a in $an){Check ([math]::Abs((Heard $m $a)-$a.Sec) -lt 0.001) ('3/4 chart: '+(Format-AnchorPlace $a)+' lines up')}
Check ((Get-AnchorMarkLines $m.BarBeats)[1].Fraction -gt 0.66 -and (Get-AnchorMarkLines $m.BarBeats)[1].Label -eq 'A2') 'chart line for a 3/4 anchor drawn at 2/3 of the bar'

# ---- 4) mistakes are reported, nothing is written
Reset-Chart @('#BPM: 120','#WAVZZ: bgm.wav')
[void]$script:events.Add((MakeNote 1 '01' 0 1 'ZZ'))
$map=Get-DtxTempoMap
$e1=$null;try{$null=Plan-Now @((A 1 0 5.0),(A 2 0 4.0))}catch{$e1=$_.Exception.Message}
Check ($e1 -and $e1.Contains('沒有比前一個錨點晚')) 'later bar with earlier seconds is rejected'
$e2=$null;try{$null=Plan-Now @((A 1 0 1.0),(A 2 0 1.01))}catch{$e2=$_.Exception.Message}
Check ($e2 -and $e2.Contains('不合理')) 'absurd BPM is rejected'
$e3=$null;try{$null=Plan-Now @((A 1 4 1.0))}catch{$e3=$_.Exception.Message}
Check ($e3 -and $e3.Contains('超出這個小節')) 'beat past the end of the bar is rejected'
$e4=$null;try{$null=Plan-Now @((A 1 0 9.0),(A 2 0 11.0))}catch{$e4=$_.Exception.Message}
Check ($e4 -and $e4.Contains('往後移')) 'first anchor later in the audio than the chart allows -> tells how to fix'
$script:bgmRefLocked=$true
$p5=Plan-Now @((A 2 0 2.5))
$e5=$null;try{$null=Write-AnchorPlanToChart $p5}catch{$e5=$_.Exception.Message}
Check ($e5 -and $e5.Contains('上鎖')) 'locked BGM is never moved'

# ---- 5) sidecar file format and ids
$r=ConvertFrom-AnchorLines @('# comment',"#BGM`tsong.ogg","12`t0`t23.5","13`t1.5`t25.25","bad line","1000`t0`t1")
Check ($r.Bgm -eq 'song.ogg' -and $r.Anchors.Count -eq 2 -and $r.Anchors[1].Beat -eq 1.5 -and $r.Anchors[1].Sec -eq 25.25) 'anchors file parses, invalid rows ignored'
Check ((ConvertTo-Base36Id 1) -eq '01' -and (ConvertTo-Base36Id 36) -eq '10' -and (ConvertTo-Base36Id 1295) -eq 'ZZ') 'BPM ids 01..ZZ'
Check ((Format-AnchorPlace (A 7 0 0)) -eq '小節 007 第 1 拍') 'beats are shown 1-based'

$txt=[IO.File]::ReadAllText($source)
Check ($txt.Contains('Load-Anchors') -and $txt.Contains('Move-AnchorsForNewBgm $shift $cand') -and $txt.Contains('Move-AnchorsForNewBgm (-[double]$t.Start) $out')) 'anchors load with the chart and follow baked BGM files'
$kd=$txt.IndexOf('$window.Add_PreviewKeyDown');$lk=$txt.IndexOf('if(Test-PlaybackEditLocked){$e.Handled=$true;return}',$kd)
$seg=$txt.Substring($kd,$lk-$kd)
Check ($seg.Contains('Toggle-Anchor') -and $seg.Contains('Clear-AllAnchors') -and $seg.Contains('Toggle-DtxPlayback')) 'G = anchor, Shift+G = clear anchors, F3 = shared play/pause, all before the edit lock'
Check ($txt.Contains("Toggle-DtxPlayback 'BUTTON'") -and -not $txt.Contains('x:Name="StopBtn"')) 'play button toggles play/pause; separate stop button removed'
Check ((Fn 'Show-AnchorWindow').Contains('$win.Show()') -and -not (Fn 'Show-AnchorWindow').Contains('ShowDialog')) 'anchor window stays open beside the chart'
$ap=Fn 'Invoke-AnchorApply'
Check ($ap.IndexOf('MessageBox') -lt $ap.IndexOf('Save-UndoState') -and $ap.Contains('Complete-UndoState')) 'apply confirms first and is one undo step'
# D1: G snaps to the nearest beat (not the nearest 1/16 cell)
Invoke-Expression (Fn 'Get-NearestBeat')
$bb4=[double[]]@(0,4,8,11.5,15.5)   # bars 0,1 = 4/4, bar 2 = 7/8 (3.5 beats), bar 3 = 4/4
$c1=Get-NearestBeat $bb4 1.30;$c2=Get-NearestBeat $bb4 1.95;$c3=Get-NearestBeat $bb4 2.93;$c4=Get-NearestBeat $bb4 1.0
Check ($c1.Bar -eq 1 -and $c1.Beat -eq 1 -and $c2.Bar -eq 2 -and $c2.Beat -eq 0 -and $c3.Bar -eq 3 -and $c3.Beat -eq 0 -and $c4.Bar -eq 1 -and $c4.Beat -eq 0) 'anchor position = nearest beat (also across bar ends and a 7/8 bar)'
$ta=Fn 'Toggle-Anchor'
Check ($ta.Contains('Get-AnchorBeatCell') -and -not $ta.Contains('Get-MarkCell')) 'G (playing or stopped) uses the beat snap, not the 1/16 cell'
Write-Host ('PASS total '+$script:total) -ForegroundColor Green
if($Pause){Read-Host 'Press Enter to close'}
