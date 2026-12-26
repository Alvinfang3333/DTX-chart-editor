# v0.7.1: paste anchor (bottom-on-screen, extends upward), fine scrolling and drawing-speed guards.
param([switch]$Pause)
$ErrorActionPreference='Stop'
if(-not (Get-Command T -CommandType Function -ErrorAction SilentlyContinue)){function T([string]$s,[string]$lang){$s}} # v0.9: UI text lookup stub (identity) for isolated tests
$root=Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$script:total=0
function Check([bool]$c,[string]$t){if(-not $c){throw ('FAIL: '+$t)};$script:total++;Write-Host ('PASS: '+$t)}
try {
$tokens=$null;$perr=$null
$srcPath=Join-Path $root $(if($env:DTX_EDITOR_FILE){$env:DTX_EDITOR_FILE}else{'App\DTXChartEditor.ps1'})
$ast=[System.Management.Automation.Language.Parser]::ParseFile($srcPath,[ref]$tokens,[ref]$perr)
Check ($perr.Count -eq 0) 'editor script parses without syntax errors'
function Fn([string]$name){
    $m=@($ast.FindAll({param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name},$true))
    if($m.Count -ne 1){throw ('Expected exactly one: '+$name)}
    return $m[0].Extent.Text
}
function Log([string]$s){}
Invoke-Expression (Fn 'Copy-Selection')
$status=[pscustomobject]@{Text=''}
$script:channels=@('1A','11','12','13','14','15','16','17','18','19','1B');$script:laneCount=$script:channels.Count
$script:laneByChannel=@{};for($li=0;$li -lt $script:channels.Count;$li++){$script:laneByChannel[[string]$script:channels[$li]]=$li}
Invoke-Expression (Fn 'Get-LaneIndex')   # Copy-Selection stores the lane via Get-LaneIndex
function N($bar,$num,$den,$ch){[pscustomobject]@{Bar=$bar;Channel=$ch;Numer=$num;Denom=$den;Id='02'}}
$script:selection=New-Object System.Collections.ArrayList
[void]$script:selection.Add((N 5 0 1 '11'))
[void]$script:selection.Add((N 3 8 16 '12'))   # earliest: bar 3 + 1/2
[void]$script:selection.Add((N 4 4 16 '13'))
Copy-Selection
$d=@($script:clipboard | ForEach-Object {[double]$_.Delta})
Check ($script:clipboard.Count -eq 3) 'three notes copied'
Check ((($d | Measure-Object -Minimum).Minimum) -eq 0.0) 'earliest (lowest on screen) note has delta 0'
Check (@($d | Where-Object {$_ -lt 0}).Count -eq 0) 'no negative deltas: paste extends upward (later bars), never downward'
Check ([math]::Abs((($d | Measure-Object -Maximum).Maximum)-1.5) -lt 1e-9) 'latest note sits 1.5 bars above the anchor'
$ps=[IO.File]::ReadAllText($srcPath)
Check ($ps.Contains('Shift') -and $ps.Contains('$step=0.25') -and $ps.Contains('1.0/16.0')) 'wheel scroll is 1/4 bar, Shift = 1/16, Ctrl = 1 bar'
$draw=Fn 'Draw-ChartCore'
Check ($draw.Contains('Add-HLines') -and $draw.Contains('gridCacheKey')) 'Draw-Chart uses batched grid lines and a grid cache'
Check (-not $draw.Contains('Rect $left $gy')) 'Draw-Chart no longer creates one Rectangle per grid line'
Check ((Fn 'Add-BgmSound').Contains('PlaceBar') -and (Fn 'Add-BgmSound').Contains('MakeNote $PlaceBar')) 'Add-BgmSound can place the BGM note at a bar'
Check ($ps.Contains('BgmAddBtn') -and $ps.Contains('DRAW_SLOW')) 'BPM window has add-BGM button; slow draws are logged'
Check ($draw.Contains('HashSet[object]')) 'Draw-Chart uses a selection set (no O(n*m) -contains)'
$stop=Fn 'Stop-DtxPlayback'
Check ($stop.Contains('stoppedExact') -and $stop.Contains('resumeSeconds') -and -not $stop.Contains('[int]$stoppedBar\n        $script:topBar')) 'Stop keeps the exact position (not rounded down to a whole bar)'
Check ((Fn 'Get-DtxPlaybackTimeline').Contains('PLAYBACK_RESUME_EXACT') -and (Fn 'Get-DtxPlaybackTimeline').Contains('Floor($tb)')) 'Resume starts at the exact stopped time / fractional bar'
Check ((Fn 'Replace-Sound').Contains('REPLACE_GROUP_NOOP')) 'Group replace with no change returns before using an Undo step'
$safety=[IO.File]::ReadAllText((Join-Path $root 'Modules/DtxResourceSafety.ps1'))
Check ($safety.Contains('inserted in bar order') -and $safety.Contains('$out.Insert($at')) 'New note lines are inserted in bar order on save'
# Same insertion rule on plain data
$out=New-Object System.Collections.ArrayList
foreach($l in '#TITLE: x','#00112: 03','#00312: 03','#00512: 03'){[void]$out.Add($l)}
$regexEvent=[regex]'^\s*#(?<bar>\d{3})(?<ch>[0-9A-Za-z]{2})\s*:'
foreach($nl in @([pscustomobject]@{Bar=4;Text='#00411: 02'},[pscustomobject]@{Bar=4;Text='#00413: 04'},[pscustomobject]@{Bar=9;Text='#00911: 02'})){
    $at=$out.Count
    for($oi=0;$oi -lt $out.Count;$oi++){$em=$regexEvent.Match([string]$out[$oi]);if($em.Success -and [int]::Parse($em.Groups['bar'].Value) -gt $nl.Bar){$at=$oi;break}}
    $out.Insert($at,$nl.Text)
}
Check (($out -join ' | ') -eq '#TITLE: x | #00112: 03 | #00312: 03 | #00411: 02 | #00413: 04 | #00512: 03 | #00911: 02') 'insertion rule gives bar order and keeps same-bar order'
$startFn=Fn 'Start-DtxPlayback'
$iBuild=$startFn.IndexOf('Start-SmoothRender -DeferStart'); $iPlay=$startFn.IndexOf('$engine.Play()')
Check ($iBuild -ge 0 -and $iPlay -gt $iBuild) 'renderer is built before audio starts (no first-frame jump after resume)'
Check ($startFn.LastIndexOf('$script:smoothRenderer.Start()') -gt $iPlay) 'drawing starts right after audio Play()'
Check ($stop.Contains('$script:topBar=[math]::Min(999.0,[double]$stoppedExact)')) 'stopped view uses the exact bar (no 1/16 rounding jump)'
# Informational timing (not a pass/fail): object creation cost on this machine.
try {
    Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase
    $sw=[Diagnostics.Stopwatch]::StartNew()
    $list=New-Object System.Collections.ArrayList
    for($i=0;$i -lt 300;$i++){[void]$list.Add((New-Object System.Windows.Shapes.Rectangle))}
    $a=$sw.ElapsedMilliseconds;$sw.Restart()
    for($i=0;$i -lt 300;$i++){[void]$list.Add([System.Windows.Shapes.Rectangle]::new())}
    $b=$sw.ElapsedMilliseconds
    Write-Host ('INFO: 300 x New-Object Rectangle = '+$a+' ms; 300 x ::new() = '+$b+' ms')
} catch { Write-Host ('INFO: timing skipped: '+$_.Exception.Message) }
# ---- MARK / F3 guards
$mainSrc=[IO.File]::ReadAllText((Join-Path $root $(if($env:DTX_EDITOR_FILE){$env:DTX_EDITOR_FILE}else{'App\DTXChartEditor.ps1'})))
$rendSrc=[IO.File]::ReadAllText((Join-Path $root 'Modules/DtxSmoothRenderer.cs'))
$kd=$mainSrc.IndexOf('$window.Add_PreviewKeyDown')
$lockAt=$mainSrc.IndexOf('if(Test-PlaybackEditLocked){$e.Handled=$true;return}',$kd)
Check ($kd -ge 0 -and $lockAt -gt $kd) 'key handler found'
$seg=$mainSrc.Substring($kd,$lockAt-$kd)
Check ($seg.Contains('Key]::F3') -and $seg.Contains('Toggle-Mark') -and $seg.Contains('$typing')) 'F3/G/Space handled before the playback edit lock, skipped while typing'
Check ($mainSrc.Contains('Sync-RendererMarks') -and $rendSrc.Contains('public void SetMarks') -and $rendSrc.Contains('class DtxMark')) 'renderer receives marks'
Check ($mainSrc.Contains('foreach($mk in $script:marks)') -and $mainSrc.Contains('Load-Marks')) 'edit view draws marks; marks load with the chart'
$fnT=[Management.Automation.Language.Parser]::ParseInput($mainSrc,[ref]$null,[ref]$null).FindAll({param($n)$n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Toggle-Mark'},$true)[0].Extent.Text
Check (-not ($fnT.Contains('Save-UndoState') -or $fnT.Contains('Mark-Edited') -or $fnT.Contains('$script:events'))) 'marks never touch Undo / dirty flag / notes'
# ---- LOOP guards
$ast2=[Management.Automation.Language.Parser]::ParseInput($mainSrc,[ref]$null,[ref]$null)
$fnSec=$ast2.FindAll({param($n)$n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Get-PlaybackSecondsAtBar'},$true)[0].Extent.Text
Invoke-Expression $fnSec
$tl=[pscustomobject]@{BarBeats=[double[]](0,4,8,12,16,20);Segments=@([pscustomobject]@{Beat=0.0;Sec=0.0;Bpm=120.0},[pscustomobject]@{Beat=8.0;Sec=4.0;Bpm=60.0})}
Check ([math]::Abs((Get-PlaybackSecondsAtBar $tl 2.0)-4.0) -lt 1e-9) 'bar->seconds at tempo boundary'
Check ([math]::Abs((Get-PlaybackSecondsAtBar $tl 1.5)-3.0) -lt 1e-9) 'bar->seconds mid-bar, 120 BPM'
Check ([math]::Abs((Get-PlaybackSecondsAtBar $tl 3.0)-8.0) -lt 1e-9) 'bar->seconds after tempo change, 60 BPM'
Check ($mainSrc.Contains('$script:loopTimer.Add_Tick') -and $mainSrc.Contains('function Restart-Loop') -and $mainSrc.Contains('LoopBtn.Add_Click')) 'loop timer / restart / button wired'
$stopFn=$ast2.FindAll({param($n)$n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Stop-DtxPlayback'},$true)[0].Extent.Text
Check ($stopFn.Contains('$script:loopTimer.Stop()') -and $stopFn.Contains('loopActive=$false') -and $stopFn.Contains('$script:loopHold')) 'Stop ends the loop unless restarting; restart keeps edit lock'
Check ($mainSrc.Contains('within 8 px of the mouse')) 'stopped mark removal tolerates 8 px around the line'
$engSrc=[IO.File]::ReadAllText((Join-Path $root 'Modules/DtxPlaybackEngine.cs'))
Check ($engSrc.Contains('sampleCache') -and $engSrc.Contains('ReadFileUncached') -and $engSrc.Contains('LastWriteTimeUtc')) 'decoded sample cache is keyed by path+size+write time'
Check ($mainSrc.Contains('LOOP_TIMELINE_CACHED') -and $mainSrc.Contains('$script:loopTimelineCache=$null')) 'loop restart reuses the timeline; new loop resets it'
# All C# modules are compiled into ONE PowerShell session (Add-Type), so type names must be unique across files.
$seen=@{};$dups=@()
foreach($f in Get-ChildItem (Join-Path $root 'Modules') -Filter *.cs){
 foreach($m in [regex]::Matches([IO.File]::ReadAllText($f.FullName),'(?m)^\s*(?:public\s+|internal\s+)?(?:sealed\s+|static\s+|abstract\s+)*(?:class|struct|enum|interface)\s+(\w+)')){
  $n=$m.Groups[1].Value
  if($seen.ContainsKey($n)){$dups+=($n+' ('+$seen[$n]+' / '+$f.Name+')')}else{$seen[$n]=$f.Name}
 }
}
Check ($dups.Count -eq 0) ('C# type names are unique across Modules/*.cs '+($dups -join ', '))
# ---- tempo map (shared by playback and waveform strip)
$fnMap=$ast2.FindAll({param($n)$n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Get-DtxTempoMap'},$true)[0].Extent.Text
Invoke-Expression $fnMap
$script:lines=@('#BPM: 120','#00102: 0.5','#00208: 01')
$script:events=@([pscustomobject]@{Bar=2;Channel='08';Numer=0;Denom=1;Id='01'},[pscustomobject]@{Bar=3;Channel='11';Numer=0;Denom=1;Id='02'})
$script:lines=@('#BPM: 120','#BPM01: 60','#00102: 0.5')
$tm=Get-DtxTempoMap
Check ($tm.BarBeats[0] -eq 0 -and $tm.BarBeats[1] -eq 4 -and $tm.BarBeats[2] -eq 6 -and $tm.BarBeats[3] -eq 8) 'tempo map: #xxx02 ratio carries over to the next bars (DTX rule)'
Check ($tm.Segments.Count -eq 2 -and $tm.Segments[0].Bpm -eq 120 -and $tm.Segments[1].Bpm -eq 60 -and [math]::Abs($tm.Segments[1].Sec-3.0) -lt 1e-9 -and $tm.Segments[1].Beat -eq 6) 'tempo map: BPM change at bar 2 starts at 3.0 s'
Check ($tm.ChartLastBar -eq 3) 'tempo map: chart last bar'
Check ((Get-PlaybackSecondsAtBar $tm 3.0) -eq 3.0+2*60.0/60.0) 'bar->seconds across a tempo change via the shared map'
$script:lines=@('#BPM: 120','#00102: 0.5','#00302: 1','#00502: 2.25')
$tm2=Get-DtxTempoMap
Check ($tm2.BarBeats[2]-$tm2.BarBeats[1] -eq 2 -and $tm2.BarBeats[3]-$tm2.BarBeats[2] -eq 2 -and $tm2.BarBeats[4]-$tm2.BarBeats[3] -eq 4 -and $tm2.BarBeats[7]-$tm2.BarBeats[6] -eq 9) 'tempo map: ratios hold until the next #xxx02 line (0.5,0.5,1,...,2.25,2.25)'
# ---- 補丁 20: red ! on bars with a BPM change
foreach($fname in 'Get-BpmChangeMarks','Format-BpmMarkTip','Get-BpmMarkKey'){Invoke-Expression ($ast2.FindAll({param($n)$n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $fname},$true)[0].Extent.Text)}
$script:lines=@('#BPM: 140','#BPM01: 140','#BPM02: 280','#BPM03: 140.05','#00002: 2.25','#00802: 0.75')
$script:events=@([pscustomobject]@{Bar=0;Channel='08';Numer=0;Denom=1;Id='02'},[pscustomobject]@{Bar=8;Channel='08';Numer=0;Denom=1;Id='01'},[pscustomobject]@{Bar=9;Channel='08';Numer=0;Denom=1;Id='01'},[pscustomobject]@{Bar=12;Channel='08';Numer=1;Denom=3;Id='03'})
$bm=Get-BpmChangeMarks
Check ($bm.ContainsKey(0) -and $bm.ContainsKey(8) -and $bm.ContainsKey(12) -and -not $bm.ContainsKey(9) -and $bm.Count -eq 3) 'BPM marks: real changes only (a repeat of the same BPM is not marked)'
Check ([math]::Abs([double]$bm[12][0].Beat-2.0) -lt 1e-9 -and [double]$bm[12][0].To -eq 140.05) 'BPM marks: tiny drift 140 -> 140.05 marked, at beat 2 of a 3/4 bar'
$tip=Format-BpmMarkTip 12 $bm[12]
Check ($tip.Contains('小節 012') -and $tip.Contains('140 → 140.05') -and $tip.Contains('+0.05')) 'BPM marks: tooltip shows from -> to and the difference'
$k1=Get-BpmMarkKey;$script:events[3].Id='02';$k2=Get-BpmMarkKey
Check ($k1 -ne $k2) 'BPM marks: editing a 08 Note refreshes the marks'
Check ($mainSrc.Contains('$bpmMarks.ContainsKey($bar)') -and $mainSrc.Contains("'#FF3B3B'")) 'BPM marks: drawn next to the bar number'
# ---- 補丁 21: 依拍切格
foreach($fname in 'Get-BpmMarksCached','Get-BarLengthRatio','Get-WholeCells','Get-BarGridSlots'){Invoke-Expression ($ast2.FindAll({param($n)$n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $fname},$true)[0].Extent.Text)}
$script:lines=@('#BPM: 140','#00002: 2.25','#00802: 0.75','#01002: 0.5625','#01102: 1')
$script:events=@();$script:bpmMarkKey=$null;$script:bpmMarks=$null;$script:gridSlots=16
$script:beatGrid=$false
Check ((Get-BarGridSlots 0) -eq 16 -and (Get-BarGridSlots 8) -eq 16) 'beat grid off: every bar keeps 16 cells (classic)'
$script:beatGrid=$true
Check ((Get-BarGridSlots 0) -eq 36 -and (Get-BarGridSlots 7) -eq 36 -and (Get-BarGridSlots 8) -eq 12 -and (Get-BarGridSlots 11) -eq 16) 'beat grid on, 1/16: 2.25 bar = 36 cells (carries over), 0.75 bar = 12, back to 16'
$script:gridSlots=4
Check ((Get-BarGridSlots 0) -eq 9 -and (Get-BarGridSlots 8) -eq 3) 'beat grid on, 1/4: 9 beats / 3 beats'
Check ((Get-BarGridSlots 10) -eq 9) 'beat grid on, 1/4 with a 9/16 bar: falls back to 1/16 cells (9)'
$script:gridSlots=16
Check ((Get-BarGridSlots 10 16 $true) -eq 9) 'beat grid: 9/16 bar at 1/16 = 9 cells'
$script:gridSlots=32
Check ((Get-BarGridSlots 8) -eq 24 -and (Get-BarGridSlots 0) -eq 72 -and (Get-BarGridSlots 34) -eq 32) 'beat grid on, 1/32: 3-beat bar = 24 cells, 9-beat bar = 72'
$script:gridSlots=16
Check ($mainSrc.Contains('<ComboBoxItem Content="1/32"/>')) 'grid menu offers 1/32'
$script:gridSlots=192
Check ((Get-BarGridSlots 8) -eq 144 -and (Get-BarGridSlots 0) -eq 432) 'beat grid on, 1/192: 3-beat bar = 144 ticks (original DrumMania resolution)'
$script:gridSlots=64
Check ((Get-BarGridSlots 8) -eq 48 -and (Get-BarGridSlots 10) -eq 36) 'beat grid on, 1/64: 3-beat bar = 48, 9/16 bar = 36'
$script:gridSlots=16
Check ($mainSrc.Contains('<ComboBoxItem Content="1/192"/>') -and $mainSrc.Contains('[math]::Min(32,[math]::Max(16,[int]$script:gridSlots))')) 'grid menu offers 1/64 and 1/192; lines stop at 1/32'
Check ($mainSrc.Contains('x:Name="BeatGridBox"') -and $mainSrc.Contains('$gs=Get-BarGridSlots $bar') -and $mainSrc.Contains('$gsClick=Get-BarGridSlots $bar')) 'beat grid: switch in the toolbar, used by drawing and placement'
# ---- 補丁 22: vertical zoom
Invoke-Expression (Fn 'Set-ChartZoom')
function Draw-Chart{$script:zoomDraws++}
$script:zoomDraws=0;$script:baseBarHeight=288.0;$script:barHeight=288.0;$script:gridCache=@(1);$script:gridCacheKey='k'
Set-ChartZoom 4
Check ($script:barHeight -eq 1152 -and $null -eq $script:gridCache -and $script:zoomDraws -eq 1) 'zoom 4x: bar is 1152 px, grid cache dropped, redrawn'
Set-ChartZoom 4
Check ($script:zoomDraws -eq 1) 'zoom: same factor does not redraw'
Set-ChartZoom 1
Check ($script:barHeight -eq 288) 'zoom back to 1x'
Check ($mainSrc.Contains('x:Name="ZoomCombo"') -and $mainSrc.Contains('<ComboBoxItem Content="8×"/>') -and $mainSrc.Contains('[double]$playBarHeight,')) 'zoom menu 1x-8x; playback capped at 2x'
# ---- 補丁 22c: drag-move follows the current grid, exact shift
foreach($fname in 'MakeNote','Get-GcdL','Get-SnappedDragShift','Build-ExactShiftedNotes'){Invoke-Expression (Fn $fname)}
$script:lines=@('#BPM: 140','#00002: 2.25','#00802: 0.75','#01002: 0.5625','#01102: 1');$script:events=@();$script:bpmMarkKey=$null;$script:bpmMarks=$null
$script:beatGrid=$false;$script:gridSlots=16
$ref=MakeNote 12 '13' 1 6 '01';$nb=MakeNote 12 '12' 7 72 '1J'
$pq=Get-SnappedDragShift $ref (-0.07)
Check ($pq -and $pq.P -eq -1 -and $pq.Q -eq 24) 'drag 1/16: off-grid 1/6 snaps to 1/8 (shift -1/24 bar)'
$mv=Build-ExactShiftedNotes @($ref,$nb) $pq.P $pq.Q
Check ($mv[0].Bar -eq 12 -and $mv[0].Numer -eq 1 -and $mv[0].Denom -eq 8 -and $mv[1].Numer -eq 1 -and $mv[1].Denom -eq 18) 'drag: every selected Note moves by the same exact amount (7/72 -> 1/18)'
Check ($null -eq (Get-SnappedDragShift $ref 0.01)) 'drag: less than half a cell does not move'
Check ($null -eq (Get-SnappedDragShift (MakeNote 12 '13' 4 16 '01') 0.059) -and $null -eq (Get-SnappedDragShift (MakeNote 12 '13' 4 16 '01') (-0.059))) 'drag: up to just under one 1/16 cell (up or down) is a click, nothing moves'
$pq1=Get-SnappedDragShift (MakeNote 12 '13' 4 16 '01') 0.0625
Check ($pq1 -and $pq1.P -eq 1 -and $pq1.Q -eq 16) 'drag: one whole cell moves exactly one cell'
$script:gridSlots=32
Check ($null -eq (Get-SnappedDragShift (MakeNote 12 '13' 4 16 '01') 0.03) -and (Get-SnappedDragShift (MakeNote 12 '13' 4 16 '01') 0.032)) 'drag on the 1/32 grid: the threshold is one 1/32 cell'
$script:gridSlots=16
$pq2=Get-SnappedDragShift (MakeNote 12 '13' 15 16 '01') 0.07
$mv2=Build-ExactShiftedNotes @((MakeNote 12 '13' 15 16 '01')) $pq2.P $pq2.Q
Check ($mv2[0].Bar -eq 13 -and $mv2[0].Numer -eq 0) 'drag: snapping past the bar end carries into the next bar'
$script:beatGrid=$true;$script:gridSlots=192
$pq3=Get-SnappedDragShift (MakeNote 10 '13' 0 1 '01') 0.1
Check ($pq3 -and $pq3.P -eq 11 -and $pq3.Q -eq 108) 'drag 1/192 + 依拍切格: a 9/16 bar has 108 ticks, snaps to 11/108'
$script:beatGrid=$false;$script:gridSlots=16
Check ($mainSrc.Contains('Move-SelectionExact $pq') -and $mainSrc.Contains('$script:dragRefNote=$hit')) 'drag-move uses the snapped exact shift of the grabbed Note'
# click snaps to the NEAREST grid point (cells are drawn centred on Note positions)
$cellFn=Fn 'Get-CellFromPoint'
Check ($cellFn.Contains('[math]::Round($rel*16') -and $cellFn.Contains('if($slot -ge 16){$bar++;$slot=0}')) 'select-mode cell = nearest 1/16 line, carries into the next bar'
Check ($mainSrc.Contains('$pos=[int][math]::Round(($total-[math]::Floor($total))*$gsClick') -and $mainSrc.Contains('Set-Note $placeBar $ch $pos $right') -and $mainSrc.Contains('$halfCell=$barHeight/(2.0*$lineCells)')) 'placement snaps to the nearest grid point; lines drawn half a cell below each point'
$script:beatGrid=$false
$rendSrc2=[IO.File]::ReadAllText((Join-Path $root 'Modules/DtxSmoothRenderer.cs'))
Check ($rendSrc2.Contains('class DtxWaveStrip') -and $rendSrc2.Contains('Strip.SetOrigin(bar, true, barHeight)') -and $engSrc.Contains('class DtxWavePeaks')) 'waveform strip + peaks classes present and wired to the renderer frame'
Check ($mainSrc.Contains('Set-WaveformVisible') -and $mainSrc.Contains('$script:smoothRenderer.Strip=$script:waveStrip') -and $mainSrc.Contains('$script:waveStrip.SetOrigin($origin,$false')) 'waveform strip toggle, playback hookup and edit-view update'
# ---- BGM trim helpers
foreach($fnName in 'Test-TrimRange','Get-TrimOutputPath','Get-TrimOut','Get-TrimFfmpegArgs'){
 $f=$ast2.FindAll({param($n)$n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $fnName},$true)[0].Extent.Text
 Invoke-Expression $f
}
Check ((Test-TrimRange -1 5 10) -and (Test-TrimRange 5 5 10) -and (Test-TrimRange 0 10.5 10) -and (Test-TrimRange 1 1.01 10)) 'trim range: negative, empty, past the end and too-short ranges are rejected'
Check ($null -eq (Test-TrimRange 0.5 9.9 10)) 'trim range: valid range accepted'
$a=Get-TrimFfmpegArgs 'C:\m\bgm.ogg' 'C:\m\bgm_trim.ogg' 1.5 11.5 0.005 0.005
Check (($a -join ' ') -eq '-y -i "C:\m\bgm.ogg" -af "atrim=start=1.5000:end=11.5050,asetpts=PTS-STARTPTS,afade=t=in:st=0:d=0.0050,afade=t=out:st=10.0000:d=0.0050" -c:a libvorbis -q:a 6 "C:\m\bgm_trim.ogg"') 'ffmpeg args: cut inside the filter chain, fade out starts at the tail line, libvorbis for .ogg'
$b=Get-TrimFfmpegArgs 'in.wav' 'out.wav' 0 2 0 0
Check (($b -join ' ') -eq '-y -i "in.wav" -af "atrim=start=0.0000:end=2.0000,asetpts=PTS-STARTPTS" -c:a pcm_s16le "out.wav"') 'ffmpeg args: wav output without fade'
$tmp=Join-Path ([IO.Path]::GetTempPath()) ('trimtest'+[guid]::NewGuid().ToString('N'));New-Item -ItemType Directory $tmp|Out-Null
[IO.File]::WriteAllText((Join-Path $tmp 'bgm.ogg'),'x');[IO.File]::WriteAllText((Join-Path $tmp 'bgm_trim.ogg'),'x')
Check ((Get-TrimOutputPath (Join-Path $tmp 'bgm.ogg')) -eq (Join-Path $tmp 'bgm_trim2.ogg')) 'output name never collides with existing files'
Remove-Item $tmp -Recurse -Force
$mainTrim=$mainSrc
Check ($mainTrim.Contains('不可覆蓋原始 BGM 檔案') -and -not $mainTrim.Contains('GetNewClosure')) 'trim never overwrites the source; handlers use no closures (script functions must stay reachable)'
Check ($mainTrim.Contains('NAudio.Wave.SampleProviders.SampleToWaveProvider($sp)') -and -not $mainTrim.Contains('$w.Init($o)')) 'trim preview feeds WaveOutEvent.Init an IWaveProvider (regression: Init overload error)'
Check ($mainTrim.Contains('Add_MouseRightButtonDown') -and $mainTrim.Contains('Play-TrimPreview $from $len') -and $mainTrim.Contains('Switch-TrimPreviewAt (Get-TrimTimeAtX $x) $x') -and $mainTrim.Contains('function Update-TrimPlayhead')) 'trim dialog: right-click plays from the mouse, playhead updates'
# ---- bar-line snapping for head trim
foreach($fnName in 'Get-TimelineSecondsAtBeat','Get-TimelineBeatAtSeconds','Get-TimelineSecondsAtBar','Get-TimelineBarAtSeconds','Get-TrimGrid','Get-TrimSnapTime','Get-TrimPlacement'){
 $f=$ast2.FindAll({param($n)$n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $fnName},$true)[0].Extent.Text
 Invoke-Expression $f
}
# tm: bar times 0, 2, 3, 5, 7 s (bars 0..4; the #00102 ratio carries over, grid runs past the chart end)
$g=Get-TrimGrid $tm 2.003 6.0
Check ($g.Count -eq 3 -and [math]::Abs($g[0].T-0.997) -lt 1e-9 -and $g[0].Bar -eq 2 -and [math]::Abs($g[1].T-2.997) -lt 1e-9 -and $g[1].Bar -eq 3 -and [math]::Abs($g[2].T-4.997) -lt 1e-9 -and $g[2].Bar -eq 4) 'trim grid: bar lines expressed in file time (BGM adjust included), line before the file start dropped'
Check ((Get-TrimSnapTime 1.1 $g 6.0) -eq $g[0].T -and (Get-TrimSnapTime 0.2 $g 6.0) -eq 0.0 -and (Get-TrimSnapTime 5.9 $g 6.0) -eq 6.0 -and (Get-TrimSnapTime 4.5 $g 6.0) -eq $g[2].T) 'snap: nearest of file start, bar lines, file end'
$pl=Get-TrimPlacement $tm 2.003 $g[0].T 1.0 1.0
Check ($pl.Bar -eq 2 -and $pl.AdjMs -eq 0) 'head cut exactly on bar line: new BGM goes on that bar, #BGMADJUST becomes 0'
$pl=Get-TrimPlacement $tm 2.003 1.5 1.0 1.0
Check ($pl.Bar -eq 2 -and $pl.AdjMs -eq 503) 'head cut off the grid: bar rounded down, remainder in ms'
$pl=Get-TrimPlacement $tm 2.003 1.5 1.0 -1.0
Check ($pl.AdjMs -eq -503) 'adjust sign convention respected'
$pl=Get-TrimPlacement $tm 2.003 0.0 1.0 1.0
Check ($pl.Bar -eq 1 -and $pl.AdjMs -eq 3) 'tail-only trim: note stays, #BGMADJUST unchanged'
Check ($mainTrim.Contains('x:Name="SnapCombo"') -and $mainTrim.Contains('Get-TrimLinePoint (Get-TrimTimeAtX $x)') -and $mainTrim.Contains('Get-TrimPlacement $map ([double]$script:trEff)')) 'trim dialog snaps to the chosen grid, grid lines and placement message'
$fnToggle=$ast2.FindAll({param($n)$n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -in @('Show-BgmTrimDialog','Invoke-TrimExport','Export-TrimmedBgm')},$true)
Check (-not (($fnToggle | ForEach-Object {$_.Extent.Text}) -match 'Save-UndoState|Complete-UndoState|\$script:events\b|\$script:lines\b')) 'trim dialog/export never touch Undo, notes or DTX lines'
# ---- one BGM only: "set as BGM" swaps the reference (v0.7.2)
foreach($fnName in 'Set-BgmSource','Get-ActiveBgmId','Get-BgmNoteIds','Sync-WavReferenceLines','Set-HeaderLine','Get-BgmAdjustMs','MakeNote','Mark-Edited','Add-AudioLibraryFile','Resolve-BgmDuplicateRefs','Test-SameAudioFile','Get-WavSourceForDedupe','Format-BgmDuplicateNote'){
 $f=$ast2.FindAll({param($n)$n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $fnName},$true)[0].Extent.Text
 Invoke-Expression $f
}
$bt=Join-Path ([IO.Path]::GetTempPath()) ('bgmswap_'+[guid]::NewGuid().ToString('N'));[void][IO.Directory]::CreateDirectory($bt)
foreach($n in 'a.ogg','b.ogg','c.wav','x.mp3'){[IO.File]::WriteAllBytes((Join-Path $bt $n),[byte[]](1,2,3,4))}
$script:file=Join-Path $bt 'c.dtx';$script:dirty=$false;$script:bgmRefLocked=$false;$script:pendingBgmId=''
$script:events=New-Object System.Collections.ArrayList;$script:sounds=@{};$script:sourcePaths=@{};$script:audioLibrary=@{};$script:edited=@{}
$script:lines=@('#TITLE: t','#BPM: 120','#BGMADJUST: 12','#WAV01: kick.wav');$script:sounds['01']='kick.wav'
$script:regexWav=[regex]::new('^\s*#WAV(?<id>[0-9A-Za-z]{2})(?:\s*:\s*|\s+)(?<file>.+?)\s*$',[System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
$script:undoSaves=@();$script:cancelled=0;$script:prompts=@()
function Prompt([string]$s){$script:prompts+=$s}
function Test-PlaybackEditLocked{$false}
function Sync-BpmFromBgm([string]$source){$null}
function Stop-SoundPreview{}
function Save-UndoState([string]$r){$script:undoSaves+=$r}
function Complete-UndoState{}
function Cancel-PendingEdit{$script:cancelled++}
function Resolve-ReferenceSource([string]$id){if($script:sourcePaths.ContainsKey($id)){return [string]$script:sourcePaths[$id]};return $null}
function Next-WavId{'0A'}
function Refresh-Sounds{};function Refresh-References{};function Draw-Chart{}
function Write-OperationHistory{param($k,$i,$r,$res,$d)}
$status=[pscustomobject]@{Text=''};$RefIdBox=[pscustomobject]@{Text=''};$RefPathBox=[pscustomobject]@{Text=''};$SelectedSound=[pscustomobject]@{Text=''}
$a=Join-Path $bt 'a.ogg';$b=Join-Path $bt 'b.ogg'
# 1) no BGM yet: creates the reference and the note, leaves #BGMADJUST alone
$ok=Set-BgmSource $a 1 $null '設為 BGM'
$n1=@($script:events | Where-Object {$_.Channel -eq '01'})
Check ($ok -and $script:sounds['ZZ'] -eq 'a.ogg' -and $n1.Count -eq 1 -and $n1[0].Bar -eq 1 -and $n1[0].Id -eq 'ZZ' -and (Get-BgmAdjustMs) -eq 12.0) 'set as BGM with none present: WAVZZ created, note on bar 1, #BGMADJUST untouched'
# 2) duplicate designation = replace: same ID re-pointed, old file stays unreferenced, note back to bar 1, offset 0
$n1[0].Bar=5   # user had moved it
$ok=Set-BgmSource $b -1 $null '設為 BGM'
$n2=@($script:events | Where-Object {$_.Channel -eq '01'})
$refsToA=@($script:sounds.Keys | Where-Object {$script:sounds[$_] -eq 'a.ogg'})
Check ($ok -and $script:sounds['ZZ'] -eq 'b.ogg' -and $n2.Count -eq 1 -and $n2[0].Id -eq 'ZZ' -and $n2[0].Bar -eq 5) 'second designation replaces: same WAVZZ now points to the new file, still exactly one BGM note, stays on the bar it was moved to'
Check ((Get-BgmAdjustMs) -eq 12.0 -and @($script:lines | Where-Object {$_ -match 'BGMADJUST'}).Count -eq 1) 'replacing keeps #BGMADJUST (resetting it would shift every note)'
Check ($refsToA.Count -eq 0 -and $script:audioLibrary.ContainsKey([IO.Path]::GetFullPath($a))) 'replaced sound keeps no reference but stays in the sound list (shown as ?)'
Check (@($script:lines | Where-Object {$_ -match '^#WAVZZ'}).Count -eq 1 -and @($script:lines | Where-Object {$_ -match '^#WAVZZ: b.ogg'}).Count -eq 1) 'DTX header: one #WAVZZ line, pointing at the new file'
Check ($script:undoSaves.Count -eq 2) 'each set/replace is ONE undo step'
# 3) same file again is a no-op
$before=$script:undoSaves.Count
$ok=Set-BgmSource $b -1 $null '設為 BGM'
Check (-not $ok -and $script:undoSaves.Count -eq $before) 'designating the current BGM again changes nothing and costs no undo step'
# 4) keep-position mode (trim apply on a tail-only cut): note untouched, offset explicit
$n2[0].Bar=4
$ok=Set-BgmSource (Join-Path $bt 'c.wav') -2 45 '套用 BGM 裁切'
$n3=@($script:events | Where-Object {$_.Channel -eq '01'})
Check ($ok -and $n3.Count -eq 1 -and $n3[0].Bar -eq 4 -and (Get-BgmAdjustMs) -eq 45.0 -and $script:sounds['ZZ'] -eq 'c.wav') 'keep-position mode leaves the note where it was and writes the given #BGMADJUST'
# 5) explicit bar + offset (head trim snapped to bar 6)
$ok=Set-BgmSource $a 6 0 '套用 BGM 裁切'
$n4=@($script:events | Where-Object {$_.Channel -eq '01'})
Check ($ok -and $n4.Count -eq 1 -and $n4[0].Bar -eq 6 -and (Get-BgmAdjustMs) -eq 0.0) 'trim apply: note on the suggested bar, offset as computed'
# 6) guards
$script:bgmRefLocked=$true;$u=$script:undoSaves.Count
$ok=Set-BgmSource $b -1 $null '設為 BGM'
Check (-not $ok -and $script:undoSaves.Count -eq $u) 'BGM lock blocks replacing'
$script:bgmRefLocked=$false
$threw=$false;try{[void](Set-BgmSource (Join-Path $bt 'x.mp3') -1 $null '設為 BGM')}catch{$threw=$true}
Check $threw 'only WAV / OGG can be BGM'
[void]$script:events.Add((MakeNote 9 '01' 0 1 'ZZ'));$ok=Set-BgmSource $b -1 $null '設為 BGM'
Check (-not $ok -and $script:prompts.Count -ge 1) 'two BGM notes: refuse and ask to clean up first'
# ---- v0.7.6 whole-bar copy / paste
foreach($fnName in 'Copy-BarRange','Get-BarClipboardSpan','Copy-WholeBar','Paste-WholeBar','Get-BarCopyChannels','Get-NoteTime','Clear-Selection'){
 $f=$ast2.FindAll({param($n)$n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $fnName},$true)[0].Extent.Text
 Invoke-Expression $f
}
$script:channels=@('1A','11','1B','12','13','14','15','17','16','19','01','66');$script:laneCount=$script:channels.Count;$script:displayChannels=@($script:channels)
$script:selection=New-Object System.Collections.ArrayList;$script:dragSelectionOriginal=@()
$script:sounds=@{'01'='kick.wav';'02'='snare.wav';'ZZ'='bgm.ogg'};$script:barClipboard=$null;$script:testChoice=-1
function Show-ChoiceDialog([string]$t,[string]$m,[string[]]$l){return [int]$script:testChoice}
$status.Text=''
$script:events=New-Object System.Collections.ArrayList
foreach($n in @((MakeNote 4 '13' 0 1 '01'),(MakeNote 4 '12' 1 2 '02'),(MakeNote 4 '01' 0 1 'ZZ'),(MakeNote 4 '66' 1 4 '01'),(MakeNote 5 '13' 0 1 '01'),(MakeNote 5 '13' 1 2 '01'),(MakeNote 5 '14' 1 4 '02'))){[void]$script:events.Add($n)}
$script:undoSaves=@()
Copy-WholeBar 4
Check ($script:barClipboard -and $script:barClipboard.Notes.Count -eq 3 -and @($script:barClipboard.Notes | Where-Object {$_.Channel -eq '01'}).Count -eq 0) 'copy bar: 3 notes, BGM lane (01) never copied'
Copy-WholeBar 9
Check ($script:barClipboard.Bar -eq 4) 'copying an empty bar keeps the previous clipboard'
# empty target: no dialog, pasted directly
Paste-WholeBar 8
$b8=@($script:events | Where-Object {$_.Bar -eq 8})
Check ($b8.Count -eq 3 -and $script:undoSaves.Count -eq 1) 'paste into an empty bar: no question, one undo step'
Check (@($script:events | Where-Object {[string]$_.Channel -eq '01'}).Count -eq 1) 'paste never creates or moves BGM notes'
# conflict, choice 1: clear target bar then paste
$script:testChoice=0
Paste-WholeBar 5
$b5=@($script:events | Where-Object {$_.Bar -eq 5})
Check ($b5.Count -eq 3 -and @($b5 | Where-Object {$_.Channel -eq '14'}).Count -eq 0) 'option 1: old notes of the target bar are removed, only the pasted ones remain'
# conflict, choice 2: every note of the pasted lanes inside the bar is replaced, other lanes stay
$script:events.Clear()
foreach($n in @((MakeNote 4 '13' 0 1 '01'),(MakeNote 4 '12' 1 2 '02'),(MakeNote 6 '13' 0 1 '02'),(MakeNote 6 '13' 1 4 '02'),(MakeNote 6 '14' 1 4 '02'))){[void]$script:events.Add($n)}
Copy-WholeBar 4
$script:testChoice=1
Paste-WholeBar 6
$b6=@($script:events | Where-Object {$_.Bar -eq 6})
Check ($b6.Count -eq 3 -and @($b6 | Where-Object {$_.Channel -eq '13'}).Count -eq 1 -and @($b6 | Where-Object {$_.Channel -eq '13'})[0].Id -eq '01' -and @($b6 | Where-Object {$_.Channel -eq '14'}).Count -eq 1) 'option 2: all old notes on the pasted lanes are replaced; lanes not pasted keep their notes'
# cancel changes nothing
$before=$script:events.Count;$u=$script:undoSaves.Count;$script:testChoice=2
Paste-WholeBar 6
Check ($script:events.Count -eq $before -and $script:undoSaves.Count -eq $u) 'cancel: nothing changes, no undo step'
# missing sound id is refused before any change
$script:barClipboard.Notes[0].Id='QQ';$script:testChoice=1;$before=$script:events.Count;$script:prompts=@()
Paste-WholeBar 7
Check ($script:events.Count -eq $before -and $script:prompts.Count -ge 1) 'clipboard note with a missing WAV is refused, nothing changes'
# ---- v0.9.2 bar range copy / paste: exact positions, several bars, per-bar lane replace, no selection left behind
$script:events.Clear();$script:undoSaves=@();$script:selection.Clear()
$src=@((MakeNote 10 '13' 0 1 '01'),(MakeNote 10 '12' 37 192 '02'),(MakeNote 10 '11' 1 3 '02'),(MakeNote 11 '13' 5 32 '01'),(MakeNote 11 '14' 2 3 '02'),(MakeNote 12 '12' 15 16 '02'),(MakeNote 11 '01' 0 1 'ZZ'))
foreach($n in $src){[void]$script:events.Add($n)}
foreach($n in @((MakeNote 21 '13' 1 4 '02'),(MakeNote 21 '15' 1 2 '01'),(MakeNote 22 '17' 0 1 '01'))){[void]$script:events.Add($n)}
Check ((Copy-BarRange 12 10) -and $script:barClipboard.Bar -eq 10 -and (Get-BarClipboardSpan) -eq 3 -and $script:barClipboard.Notes.Count -eq 6) 'range copy 10-12 (typed backwards): 6 notes, BGM left out'
$script:testChoice=1
Paste-WholeBar 20
$sig={param($bar0,$list) @($list | ForEach-Object {'{0}|{1}|{2}/{3}|{4}' -f ([int]$_.Bar-$bar0),$_.Channel,$_.Numer,$_.Denom,$_.Id} | Sort-Object) -join ';'}
$want=& $sig 10 @($src | Where-Object {$_.Channel -ne '01'})
$got=& $sig 20 @($script:events | Where-Object {$_.Bar -ge 20 -and $_.Bar -le 22 -and -not (($_.Bar -eq 21 -and $_.Channel -eq '15') -or ($_.Bar -eq 22 -and $_.Channel -eq '17'))})
Check ($got -eq $want) 'range paste: every note lands in the same bar offset, lane and exact position (1/192, 1/32, triplets)'
Check (@($script:events | Where-Object {$_.Bar -eq 21 -and $_.Channel -eq '13'}).Count -eq 1 -and @($script:events | Where-Object {$_.Bar -eq 21 -and $_.Channel -eq '13'})[0].Numer -eq 5) 'option 2 on a range: the old note on a pasted lane of that bar is replaced'
Check (@($script:events | Where-Object {$_.Bar -eq 21 -and $_.Channel -eq '15'}).Count -eq 1 -and @($script:events | Where-Object {$_.Bar -eq 22 -and $_.Channel -eq '17'}).Count -eq 1) 'option 2 on a range: lanes with nothing pasted in that bar keep their notes'
Check ($script:selection.Count -eq 0 -and $script:undoSaves.Count -eq 1) 'range paste is one undo step and leaves nothing selected (a click right after cannot drag it away)'
$c0=$script:events.Count;$script:prompts=@()
Paste-WholeBar 998
Check ($script:events.Count -eq $c0 -and $script:prompts.Count -ge 1) 'a range that would pass bar 999 is refused, nothing changes'
function Get-BarLengthRatio([int]$bar,[bool]$n=$false){if($bar -eq 31){return 0.75};return 1.0}
$script:testChoice=1;$c0=$script:events.Count
Paste-WholeBar 30
Check ($script:events.Count -eq $c0) 'different bar length (#xxx02): asks first, cancel changes nothing'
$script:testChoice=0
Paste-WholeBar 30
Check (@($script:events | Where-Object {$_.Bar -ge 30 -and $_.Bar -le 32}).Count -eq 6) 'different bar length: "paste anyway" pastes all notes'
Remove-Item Function:\Get-BarLengthRatio
$dupNames=@([regex]::Matches([IO.File]::ReadAllText($srcPath),'(?m)^function\s+([\w-]+)')|ForEach-Object{$_.Groups[1].Value}|Group-Object|Where-Object{$_.Count -gt 1}|ForEach-Object{$_.Name})
Check ($dupNames.Count -eq 0) ('no two functions share a name (a later one would silently replace the earlier): '+($dupNames -join ','))
$libSrc=[IO.File]::ReadAllText($srcPath)
Check ($libSrc.Contains('$fxi.Header=((T ''🎚 音效調整…（WAV{0}）'') -f $oneId)') -and $libSrc.Contains('if($fxBgm.ContainsKey(([string]$oneId).ToUpperInvariant())') -and $libSrc.Contains('$fxi.IsEnabled=[bool]$src') -and $libSrc.Contains('if($script:fxWantId){$w=[string]$script:fxWantId;$script:fxWantId=$null;return $w}')) 'sound list right-click: 音效調整 opens with that sound chosen; not for BGM; off when the file is missing'
Check ($libSrc.Contains('$bgmMark=[bool]($bgmNow -and ($ids -contains $bgmNow))') -and $libSrc.Contains('$tt.Text=''BGM''') -and $libSrc.Contains('$item.BorderBrush=(Brush ''#FFD34D'')')) 'the current BGM sound has a yellow frame and a BGM tag in the sound list'
$mainBar=[IO.File]::ReadAllText($srcPath)
$hdrXaml=$mainBar.Substring($mainBar.IndexOf('<Border Grid.Row="0"'),$mainBar.IndexOf('<Border Grid.Row="1"')-$mainBar.IndexOf('<Border Grid.Row="0"'))
Check ($hdrXaml.Contains('x:Name="NewBtn"') -and $hdrXaml.Contains('x:Name="SaveCurrentBtn"') -and $hdrXaml.Contains('x:Name="TrimBtn"') -and $hdrXaml.Contains('x:Name="BpmDiagBtn"')) 'file buttons, Trim BGM and BPM diagnosis live in the header'
Check ($mainBar.Contains('<ScrollViewer VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled" Margin="0,6,0,0"><StackPanel Margin="3,4,8,4">') -and $mainBar.Contains('快捷鍵') -and $mainBar.Contains('複製整段小節')) 'help box scrolls and lists shortcuts + whole-bar copy/paste'
Remove-Item -Recurse -Force $bt
# ---- v0.7.4: BGM added to a blank chart syncs the chart BPM (real function, stubbed environment)
Remove-Item Function:\Sync-BpmFromBgm
foreach($fnName in 'Sync-BpmFromBgm','Get-ChartBaseBpm'){
 $f=$ast2.FindAll({param($n)$n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $fnName},$true)[0].Extent.Text
 Invoke-Expression $f
}
function Log([string]$m){if($m -match "BPM_SYNC"){Write-Host "  log: $m"}}
$script:lines=@('#TITLE: t','#BPM: 120');$script:dirty=$false
$script:events=New-Object System.Collections.ArrayList
[void]$script:events.Add((MakeNote 1 '11' 0 1 '06'))
Check ($null -eq (Sync-BpmFromBgm 'x.ogg') -and (Get-ChartBaseBpm) -eq 120.0) 'chart that already has notes: BPM is never auto-changed'
$script:events.Clear();[void]$script:events.Add((MakeNote 1 '01' 0 1 'ZZ'))
Check ([regex]::IsMatch([IO.File]::ReadAllText($srcPath),'Content="✎ 放置模式 F1"/><ComboBoxItem Content="▣ 框選模式 F2"') -and [IO.File]::ReadAllText($srcPath).Contains('Key]::F1){$ToolCombo.SelectedIndex=0') -and [IO.File]::ReadAllText($srcPath).Contains('Key]::F2){$ToolCombo.SelectedIndex=1')) 'mode box shows F1 / F2 and the keys do the same'
$mainSw=[IO.File]::ReadAllText($srcPath)
Check ($mainSw.Contains('$script:bpmUi.BgmAddBtn.IsEnabled=$false;$script:bpmUi.LibBgmBtn.IsEnabled=$true') -and $mainSw.Contains('$script:bpmUi.BgmAddBtn.IsEnabled=$true;$script:bpmUi.LibBgmBtn.IsEnabled=$false')) 'diagnosis window: choosing a sound-manager sound disables adding a new file as BGM, and back'
Check ($mainSw.Contains('加入 BGM 的方式：上方三個欄位只用來分析')) 'diagnosis window explains the two ways to add a BGM'
Check ($mainSw.Contains('$setBgm.Header') -and ($mainSw.Contains("Set-BgmSource `$path -1 `$null '設為 BGM'") -or $mainSw.Contains("Set-BgmSource `$path -1 `$null (T '設為 BGM')")) -and $mainSw.Contains('$replaceMode') -and $mainSw.Contains('Invoke-TrimFinish') -and $mainSw.Contains('LibBgmCombo')) 'UI wiring: right-click Set as BGM, Add-BGM replaces, trim Finish button, diagnostic window picks from the sound manager'
Write-Host ('ALL PASSED: '+$script:total+' checks') -ForegroundColor Green
} catch { Write-Host $_.Exception.Message -ForegroundColor Red; if($Pause){Read-Host 'Enter'};exit 1 }
if($Pause){Read-Host 'Enter'}
