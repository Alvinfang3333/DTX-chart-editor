# 2026-12-17: audio-only section edit. Made-up audio with a known tempo -> beat grid, marks, snapping, corrections by hand, cut / repeat.
param([switch]$Pause)
$ErrorActionPreference='Stop'
if(-not (Get-Command T -CommandType Function -ErrorAction SilentlyContinue)){function T([string]$s,[string]$lang){$s}}
$root=Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$source=Join-Path $root $(if($env:DTX_EDITOR_FILE){$env:DTX_EDITOR_FILE}else{'App\DTXChartEditor.ps1'})
$errs=$null;$ast=[System.Management.Automation.Language.Parser]::ParseFile($source,[ref]$null,[ref]$errs)
if($errs.Count -gt 0){throw 'editor has syntax errors'}
$fns=@{};foreach($f in $ast.FindAll({param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst]},$true)){$fns[$f.Name]=$f.Extent.Text}
$script:total=0
function Check([bool]$c,[string]$t){if(-not $c){throw ('FAIL: '+$t)};$script:total++;Write-Host ('PASS: '+$t)}
function Near([double]$a,[double]$b,[double]$tol=1e-6){return ([math]::Abs($a-$b) -le $tol)}
function Log([string]$s){}
foreach($n in 'New-ArrSeg','Get-ArrSlice','Join-ArrSegs','Remove-ArrBars','Repeat-ArrBars','Get-ArrLayout','Get-ArrTotal','Get-ArrSecAtBar','Get-ArrBarAtSec','New-ArrPoint','Get-ArrGain','New-ArrSource','Get-TrimSnapTime','Get-TimelineSecondsAtBar','Get-TimelineSecondsAtBeat','Get-TimelineBeatAtSeconds','Get-TimelineBarAtSeconds',
 'New-ArrGridFrom','Copy-ArrGrid','Get-ArrPieces','Get-ArrBeatSec','Get-ArrGridMap','Get-ArrGridSeg','Get-ArrGridLevels','Get-ArrTempoMarks','Format-ArrBpm','Format-ArrGridTempo','Move-ArrGridBeat','Set-ArrGridDown','Merge-ArrGridAt','Remove-ArrGridKnot','Set-ArrGridScale','Get-ArrTimeAtX','Get-ArrSnapTime','Get-ArrCell','Update-ArrOnlyGrid','Get-ArrBpmAt'){if(-not $fns.ContainsKey($n)){throw "missing $n"};Invoke-Expression $fns[$n]}
$script:arrEnd=1001
try{
Add-Type -Path (Join-Path $root 'Modules\DtxBpmDiag.cs') -ReferencedAssemblies 'System.dll','System.Core.dll'
Add-Type -TypeDefinition @"
using System;
public static class GridSynth {
 // kick on 1 and 3 (1 is louder), snare on 2 and 4, hats on eighths; from quiet0 to quiet1 only a held chord
 public static float[] Make(double[] b, double len, double quiet0, double quiet1) {
  Random r = new Random(5); int R = 22050; float[] x = new float[(int)(len * R)];
  for (int i = 0; i < x.Length; i++) x[i] = (float)((r.NextDouble() - .5) * .004);
  for (int k = 0; k < b.Length; k++) {
   double t = b[k], p = k + 1 < b.Length ? b[k + 1] - t : .5;
   if (t >= quiet0 && t < quiet1) { for (int i = 0; i < p * R; i++) { int j = (int)(t * R) + i; if (j < x.Length) x[j] += (float)(.12 * Math.Sin(2 * Math.PI * 220 * j / R)); } continue; }
   for (int i = 0; i < 3000; i++) { int j = (int)(t * R) + i; if (j >= x.Length) break; double e = Math.Exp(-i / 900.0); x[j] += (float)(k % 2 == 0 ? (k % 4 == 0 ? .8 : .5) * e * Math.Sin(2 * Math.PI * 60 * i / R) : .5 * e * (r.NextDouble() - .5)); }
   for (int h = 0; h < 2; h++) for (int i = 0; i < 600; i++) { int j = (int)((t + h * p / 2) * R) + i; if (j < x.Length) x[j] += (float)(.15 * Math.Exp(-i / 120.0) * (r.NextDouble() - .5)); }
  }
  return x;
 }
}
"@
function Beats([double]$t0,[double]$len,[scriptblock]$bpm){$l=New-Object System.Collections.ArrayList;$t=$t0;while($t -lt $len){[void]$l.Add($t);$t+=60.0/(& $bpm $t)};return ,([double[]]$l.ToArray())}
function Grid([double[]]$beats,[double]$len,[double]$q0=-1,[double]$q1=-1){return (New-ArrGridFrom ([BeatGrid]::Analyse([GridSynth]::Make($beats,$len,$q0,$q1))) $len)}
# largest distance of the true beats from a grid line, in ms
function Worst($g,[double[]]$beats,[double]$len){$gm=Get-ArrGridMap $g $len;$w=0.0;foreach($t in $beats){if($t -gt $len-0.6){continue};$b=Get-TimelineBeatAtSeconds $gm.Map ($t+$gm.Eff);$d=[math]::Abs((Get-TimelineSecondsAtBeat $gm.Map ([math]::Round($b)))-$gm.Eff-$t)*1000;if($d -gt $w){$w=$d}};return $w}
# ---- A. finding the grid
$b1=Beats 0.37 60 {128};$g1=Grid $b1 60;$w=Worst $g1 $b1 60
Check ($g1.Knots.Count -eq 1 -and (Near $g1.EndBpm 128 0.02) -and $w -lt 5) ('steady 128 BPM: one tempo, worst line {0:0.0} ms off' -f $w)
$l1=Get-ArrGridLevels $g1 (Get-ArrGridMap $g1 60).Map (Get-ArrGridMap $g1 60).Eff 60
Check ((Near $l1.Bars[0].T 0.37 0.005) -and (Near ($l1.Bars[1].T-$l1.Bars[0].T) 1.875 0.001)) 'bar lines start on the loud first beat'
$b2=Beats 0.2 70 {param($t)if($t -lt 30){120}else{150}};$g2=Grid $b2 70;$w=Worst $g2 $b2 70;$m2=@(Get-ArrTempoMarks $g2 | ForEach-Object {$_})
$chg=@($m2 | Where-Object {$_.Kind -eq 'change'})
Check ($w -lt 8 -and $chg.Count -eq 1 -and (Near $chg[0].T 30.2 0.02) -and (Near $chg[0].Bpm 150 0.2) -and (Near $chg[0].Old 120 0.2)) ('120 -> 150: marked once, at the right beat; lines change their distance ({0:0.0} ms)' -f $w)
$b3=Beats 0.5 80 {param($t)120+8*$t/80};$g3=Grid $b3 80;$w=Worst $g3 $b3 80;$m3=@(Get-ArrTempoMarks $g3 | ForEach-Object {$_})
Check ($w -lt 20 -and @($m3 | Where-Object {$_.Kind -eq 'drift'}).Count -ge 3 -and @($m3 | Where-Object {$_.Kind -eq 'change'}).Count -eq 0) ('slow drift 120 -> 128: lines follow (worst {0:0.0} ms), marked as drift' -f $w)
$fixed=[pscustomobject]@{};$wf=0.0;foreach($t in $b3){$n=($t-$b3[0])*124/60;$d=[math]::Abs($n-[math]::Round($n))*60/124*1000;if($d -gt $wf){$wf=$d}}
Check ($wf -gt 150) ('the same song on an even 124 BPM grid would be up to {0:0} ms off' -f $wf)
$b4=Beats 0.3 80 {140};$g4=Grid $b4 80 30 50;$w=Worst $g4 $b4 80
$gm4=Get-ArrGridMap $g4 80;$l4=Get-ArrGridLevels $g4 $gm4.Map $gm4.Eff 80
Check ($w -lt 8 -and $g4.Low.Count -eq 1 -and $g4.Low[0].A -gt 29 -and $g4.Low[0].B -lt 51) ('20 s without drums: bridged ({0:0.0} ms), marked as unclear' -f $w)
Check (@($l4.Beats | Where-Object {$_.Low -and $_.T -gt 35 -and $_.T -lt 45}).Count -gt 10 -and @($l4.Beats | Where-Object {$_.Low -and ($_.T -lt 29 -or $_.T -gt 51)}).Count -eq 0) 'only the lines in there are dashed'
$u1=Beats 0.2 60 {128};$u2=Beats 60.35 120 {128};$bj=[double[]]($u1+$u2);$g5=Grid $bj 120;$w=Worst $g5 $bj 120;$m5=@(Get-ArrTempoMarks $g5 | ForEach-Object {$_})
Check ($w -lt 8 -and @($m5 | Where-Object {$_.Kind -eq 'break'}).Count -eq 1) 'same tempo but the beat jumps (edited song): marked with ?'
$sine=New-Object 'single[]' (22050*20);for($i=0;$i -lt $sine.Length;$i++){$sine[$i]=0.3*[math]::Sin(0.06*$i)}
$g6=New-ArrGridFrom ([BeatGrid]::Analyse($sine)) 20
Check ($g6.Low.Count -eq 1 -and $g6.Low[0].B-$g6.Low[0].A -gt 19) 'no rhythm at all: everything is marked as a guess'
$g7=New-ArrGridFrom ([BeatGrid]::Analyse((New-Object 'single[]' 3000))) 0.14
Check ($g7.Knots.Count -eq 1 -and (Get-ArrGridMap $g7 0.14).Map.BarBeats.Length -eq 1002) 'tiny file: still a usable grid'
# ---- B. corrections by hand
$g=Copy-ArrGrid $g1;Move-ArrGridBeat $g 0 0.40
Check ((Near (Get-ArrBeatSec $g 40) ((Get-ArrBeatSec $g1 40)+0.40-$g1.Knots[0].T)) -and $g1.Knots[0].T -ne 0.40) 'first line dragged: the whole grid moves along; the original is untouched'
$g=Copy-ArrGrid $g1;$t=Get-ArrBeatSec $g 20;Move-ArrGridBeat $g 20 ($t+0.1)
Check ((Near (Get-ArrBeatSec $g 20) ($t+0.1)) -and (Near (Get-ArrBeatSec $g 10) ((Get-ArrBeatSec $g1 10)+0.05)) -and (Near (Get-ArrBeatSec $g 60) ((Get-ArrBeatSec $g1 60)+0.1))) 'line dragged: earlier lines spread evenly, all later lines follow'
$g=Copy-ArrGrid $g2;$kb=[double]$g.Knots[1].B;$t=Get-ArrBeatSec $g 20;Move-ArrGridBeat $g 20 ($t+0.05)
Check ((Near (Get-ArrBeatSec $g $kb) $g2.Knots[1].T) -and (Near (Get-ArrBeatSec $g ($kb+30)) (Get-ArrBeatSec $g2 ($kb+30)))) 'lines after the next tempo change stay'
Check ((Remove-ArrGridKnot $g 20) -and (Near (Get-ArrBeatSec $g 20) $t 0.001)) 'correction removed again'
$g=Copy-ArrGrid $g1;Set-ArrGridDown $g 2;$gm=Get-ArrGridMap $g 60;$l=Get-ArrGridLevels $g $gm.Map $gm.Eff 60
Check ((Near $l.Bars[0].T (Get-ArrBeatSec $g 2)) -or (Near $l.Bars[1].T (Get-ArrBeatSec $g 2))) 'beat 1 set by hand: bars count from there'
Check (@($l.Bars).Count -gt 3 -and @($l.Bars | Where-Object {(($_.N-2)%4) -ne 0}).Count -eq 0) 'and every bar of the stretch follows'
$g=Copy-ArrGrid $g5;$ok=Merge-ArrGridAt $g 10
$e=0.0;foreach($n in 5,50,100,200){$x=(Get-ArrBeatSec $g $n)-(Get-ArrBeatSec $g5 0);$q=$x/(60/128);$e=[math]::Max($e,[math]::Abs($q-[math]::Round($q)))}
Check ($ok -and $e -lt 0.02 -and @(Get-ArrTempoMarks $g | ForEach-Object {$_} | Where-Object {$_.Kind -eq 'break'}).Count -eq 0) 'align the whole stretch: the beat jump is gone, one even grid'
$g=Copy-ArrGrid $g2;Set-ArrGridScale $g $true 0 ([double]::PositiveInfinity)
Check ((Near $g.EndBpm 300 0.4) -and (Near (Get-ArrBeatSec $g 40) (Get-ArrBeatSec $g2 20))) 'BPM x2: twice as many lines, same places'
Set-ArrGridScale $g $false 0 ([double]::PositiveInfinity);Check ((Near $g.EndBpm $g2.EndBpm) -and (Near (Get-ArrBeatSec $g 20) (Get-ArrBeatSec $g2 20))) 'BPM /2 brings it back'
$g=Copy-ArrGrid $g2;Set-ArrGridScale $g $true $kb ([double]::PositiveInfinity)
Check ((Near (Get-ArrBeatSec $g ($kb-5)) (Get-ArrBeatSec $g2 ($kb-5))) -and (Near (Get-ArrBeatSec $g ($kb+20)) (Get-ArrBeatSec $g2 ($kb+10))) -and (Near (Get-ArrPieces $g)[0].Bpm 120 0.2)) 'x2 for one tempo section only'
$g=Copy-ArrGrid $g2;Set-ArrGridScale $g $false 0 $kb
Check ((Near (Get-ArrBeatSec $g ([math]::Ceiling($kb/2))) $g2.Knots[1].T) -and (Near $g.EndBpm $g2.EndBpm)) '/2 for the first section: the next section starts where it did'
# ---- C. snapping, cut and repeat on the moving grid
$gm=Get-ArrGridMap $g2 70;$seg=Get-ArrGridSeg $gm.Map $gm.Eff 70
$one=New-Object System.Collections.ArrayList;[void]$one.Add($seg);$lay=Get-ArrLayout $one $gm.Map $gm.Eff 70
Check ((Near (Get-ArrTotal $lay) 70 1e-5) -and (Near $lay[0].F0 0 1e-5)) 'untouched: exactly the whole file'
$script:ar=@{Only=$true;Total=70.0;S=0.0;L=70.0;W=1030.0;H=190.0;Dur=70.0;Map=$gm.Map;Eff=$gm.Eff;Layout=$lay;BeatGrid=$g2;Marks=@();Lv=(Get-ArrGridLevels $g2 $gm.Map $gm.Eff 70);Ui=@{ArrSnap=@{SelectedIndex=0}}}
Update-ArrOnlyGrid
function X([double]$t){return $t/70*1030}
$c=Get-ArrCell (X 41);Check ((Near ($c[1]-$c[0]) 1.6 0.01) -and $c[0] -le 41 -and $c[1] -ge 41) 'bar snapping after the change: 1.6 s bars (150 BPM)'
$c0=Get-ArrCell (X 11);Check (Near ($c0[1]-$c0[0]) 2.0 0.01) 'before the change: 2 s bars (120 BPM)'
$script:ar.Ui.ArrSnap.SelectedIndex=1;$c=Get-ArrCell (X 41);Check (Near ($c[1]-$c[0]) 0.4 0.01) 'beat snapping: 0.4 s'
$q=Get-ArrSnapTime 41.0;Check ((Near $q $c[0]) -or (Near $q $c[1])) 'volume points snap to the same beats'
$script:ar.Ui.ArrSnap.SelectedIndex=2;$c=Get-ArrCell (X 41.23);Check ((Near $c[0] 41.23 0.001) -and $c[0] -eq $c[1]) 'snapping off: exactly there'
Check ((Near (Get-ArrBpmAt 10) 120 0.2) -and (Near (Get-ArrBpmAt 50) 150 0.2)) 'BPM shown for the place'
$a=Get-ArrBarAtSec $lay $gm.Map $gm.Eff 12.2;$b=Get-ArrBarAtSec $lay $gm.Map $gm.Eff 33.4
$cut=Get-ArrLayout (Remove-ArrBars $one $a $b) $gm.Map $gm.Eff 70
Check ($cut.Count -eq 2 -and (Near (Get-ArrTotal $cut) (70-21.2) 1e-5) -and (Near $cut[1].F0 33.4 1e-5) -and (Near $cut[1].D0 12.2 1e-5)) 'cut across the tempo change: length and join exact'
$rep=Get-ArrLayout (Repeat-ArrBars $one $a $b) $gm.Map $gm.Eff 70
Check ($rep.Count -eq 2 -and (Near (Get-ArrTotal $rep) 91.2 1e-5) -and (Near $rep[1].F0 12.2 1e-5)) 'repeat: longer by exactly that part'
$s0=Get-ArrBarAtSec $lay $gm.Map $gm.Eff 0;$he=Get-ArrLayout (Remove-ArrBars $one $s0 $a) $gm.Map $gm.Eff 70
Check ($he.Count -eq 1 -and (Near $he[0].F0 12.2 1e-5) -and (Near (Get-ArrTotal $he) 57.8 1e-5)) 'the beginning can be cut off'
$te=Get-ArrLayout (Remove-ArrBars $one $b ([double]$seg.B1-[double]$seg.B0)) $gm.Map $gm.Eff 70
Check ($te.Count -eq 1 -and (Near (Get-ArrTotal $te) 33.4 1e-5)) 'the end can be cut off'
$script:ar.Layout=$cut;$script:ar.Total=Get-ArrTotal $cut;$script:ar.Marks=@();Update-ArrOnlyGrid
Check ((Near (@($script:ar.Grid.Bars | Where-Object {$_.T -gt 14})[1].T-@($script:ar.Grid.Bars | Where-Object {$_.T -gt 14})[0].T) 1.6 0.01) -and (@($script:ar.Grid.Bars)[-1].Bar -eq @($script:ar.Grid.Bars).Count)) 'grid of the result: lines move with their music, bars numbered on'
$dll=Join-Path $root 'Lib\NAudio.dll'
if([IO.File]::Exists($dll)){
 Add-Type -Path $dll;Add-Type -Path (Join-Path $root 'Modules\DtxArrange.cs') -ReferencedAssemblies @($dll,'System.dll','System.Core.dll')
 $au=New-Object DtxArrangeAudio;$au.Rate=22050;$au.Channels=1;$au.Data=[GridSynth]::Make($b2,70,-1,-1);$au.Frames=$au.Data.Length
 $x=New-ArrSource $au $cut 20 @();$buf=New-Object 'single[]' ([int]$x.TotalFrames);$n=$x.Read($buf,0,$buf.Length)
 $g8=New-ArrGridFrom ([BeatGrid]::Analyse($buf)) ($buf.Length/22050);$kt=@(Get-ArrTempoMarks $g8 | ForEach-Object {$_} | Where-Object {$_.Kind -eq 'change'})
 Check ($n -eq $buf.Length -and $kt.Count -eq 1 -and [math]::Abs($kt[0].T-12.2) -lt 0.5 -and (Near $kt[0].Bpm 150 0.3)) 'the cut file analysed again: 120 until the join, 150 after it, beat unbroken'
}else{Write-Host 'INFO: renderer skipped (no NAudio)'}
# ---- D. the chart is never touched
$only='Invoke-ArrOnlyFinish','Edit-ArrGrid','Set-ArrGrid','Complete-ArrLineDrag','Initialize-ArrOnlyUI'
$bad=@($only | Where-Object {$fns[$_] -match 'Set-BgmSource|Set-ArrChart|Invoke-ArrApply|Save-UndoState|script:(lines|events|dirty|sounds)\s*='});Check ($bad.Count -eq 0) 'audio-only code has no way into the chart'
$fin=$fns['Invoke-ArrFinish'];Check ($fin.IndexOf('Invoke-ArrOnlyFinish;return') -gt 0 -and $fin.IndexOf('Invoke-ArrOnlyFinish;return') -lt $fin.IndexOf('Invoke-ArrApply') -and $fns['Save-ArrAudioOnly'].Contains('Test-ArrFileInUse')) 'finish leaves before the chart part; files of the open chart cannot be overwritten'
Check ($fns['Show-ArrangeDialog'].IndexOf('if($only){') -lt $fns['Show-ArrangeDialog'].IndexOf('if(-not $script:file)')) 'works without an open chart'
Invoke-Expression $fns['Test-ArrFileInUse']
$f1=[IO.Path]::GetTempFileName();$f2=[IO.Path]::GetTempFileName()
try{
 function Resolve-ReferenceSource([string]$id){if($id -eq '01'){return $f1};return $null}
 $script:file='C:\x\a.dtx';$script:audioLibrary=@{};$script:sounds=@{'01'='bgm.ogg';'02'='gone.ogg'}
 Check ((Test-ArrFileInUse $f1.ToUpper()) -and -not (Test-ArrFileInUse $f2) -and -not (Test-ArrFileInUse ($f2+'.new'))) 'a sound of the open chart is recognised, other files are free'
 $script:file=$null;Check (-not (Test-ArrFileInUse $f1)) 'no chart open: nothing is in use'
}finally{[IO.File]::Delete($f1);[IO.File]::Delete($f2)}
# ---- E. start / end lines with fades
foreach($n in 'Get-ArrOut','Set-ArrLine','Move-ArrLine','ConvertTo-FadeSec','New-ArrChartLines','ConvertTo-ArrEventLines','Get-ArrFreeName','Get-BgmTrimBlock','Get-ArrRefGrid','Get-DtxTempoMap','Gcd','Lcm'){if(-not $fns.ContainsKey($n)){throw "missing $n"};Invoke-Expression $fns[$n]}
$script:ar=@{Only=$true;Total=70.0;Head0=$null;Tail0=$null;FadeIn=1.0;FadeOut=3.0}
$o=Get-ArrOut;Check ($o.A -eq 0 -and $o.End -eq 70 -and $o.In -eq 0 -and $o.Out -eq 0) 'no lines: whole file, no fades'
Check ((Set-ArrLine 'head' 10.2) -and (Set-ArrLine 'tail' 40.2) -and -not (Set-ArrLine 'head' 40.15) -and -not (Set-ArrLine 'tail' 5)) 'lines keep their order'
$o=Get-ArrOut;Check ($o.A -eq 10.2 -and (Near $o.End 43.2) -and $o.In -eq 1 -and (Near $o.Out 3)) 'fade-in 1 s after the start line, fade-out 3 s AFTER the end line'
$script:ar.Tail0=69.0;$o=Get-ArrOut;Check ((Near $o.Out 1) -and $o.End -eq 70) 'little music left after the end line: shorter fade'
Check ((Near (Move-ArrLine 30 10 14 $true $true) 26) -and (Near (Move-ArrLine 12 10 14 $true $false) 10) -and (Move-ArrLine 8 10 14 $true $false) -eq 8) 'lines move along with a cut'
Check ((Near (Move-ArrLine 30 10 14 $false $true) 34) -and (Near (Move-ArrLine 14 10 14 $false $true) 18) -and (Move-ArrLine 14 10 14 $false $false) -eq 14 -and (Move-ArrLine 8 10 14 $false $true) -eq 8) 'and with a repeat (end line at the end: the copy is kept)'
if([IO.File]::Exists($dll)){
 $au=New-Object DtxArrangeAudio;$au.Rate=10000;$au.Channels=1;$au.Data=New-Object 'single[]' 200000;for($i=0;$i -lt 200000;$i++){$au.Data[$i]=0.5};$au.Frames=200000
 $x=New-Object DtxArrangeSource($au,[double[]]@(0.0),[double[]]@(20.0),0.0,[double[]]@(),[double[]]@());$x.SetTrim(2.0,12.0,1.0,3.0)
 $tmp=[IO.Path]::GetTempFileName()
 try{
  $x.WriteWav16($tmp,0.5);$r=[DtxArrangeAudio]::Load($tmp);$d=$r.Data
  Check ($r.Frames -eq 105000) 'written: exactly from the start line to the end of the fade, plus the silence in front'
  Check ($d[4999] -eq 0 -and (Near $d[10000] 0.25 0.002) -and (Near $d[16000] 0.5 0.001) -and (Near $d[74000] 0.5 0.001) -and (Near $d[90000] 0.25 0.002) -and $d[104999] -lt 0.001) 'silence, fade in, full, fade out'
  $x.Position=0;$b=New-Object 'single[]' 200000;[void]$x.Read($b,0,200000);$same=$true;for($i=0;$i -lt 100000;$i+=371){if([math]::Abs($b[20000+$i]-$d[5000+$i]) -gt 0.0001){$same=$false}};Check ($same -and $b[19999] -eq 0 -and $b[120001] -eq 0) 'preview = file'
 }finally{[IO.File]::Delete($tmp)}
}
# ---- F. new chart from the cut audio: read back with the editor's own timing
function Read-New($c){
 $script:lines=[string[]]$c.Lines;$script:events=New-Object System.Collections.ArrayList
 foreach($l in $c.Lines){if($l -match '^#(\d{3})(01|08): ([0-9A-Z]+)$'){$bar=[int]$matches[1];$ch=$matches[2];$d=$matches[3];$n=$d.Length/2;for($i=0;$i -lt $n;$i++){$id=$d.Substring($i*2,2);if($id -ne '00'){[void]$script:events.Add([pscustomobject]@{Bar=$bar;Channel=$ch;Numer=$i;Denom=$n;Id=$id})}}}}
 return (Get-DtxTempoMap)
}
# worst distance (ms) of the kept bar lines from the bar lines of the chart, and of the beats from its beats
function Off($c,$grid,[double]$from,[double]$to){
 $m=Read-New $c;$n=@($script:events | Where-Object {$_.Channel -eq '01'});if($n.Count -ne 1){throw 'BGM count'}
 $z=(Get-TimelineSecondsAtBar $m ([double]$n[0].Bar))+$c.Lead;$w=0.0
 foreach($q in $grid.Bars){if($q.T -lt $from-0.0005 -or $q.T -gt $to-0.1){continue};$b=Get-TimelineBarAtSeconds $m ($z+$q.T-$from);$e=[math]::Abs((Get-TimelineSecondsAtBar $m ([math]::Round($b)))-($z+$q.T-$from))*1000;if($e -gt $w){$w=$e}}
 foreach($q in $grid.Beats){if($q.T -lt $from-0.0005 -or $q.T -gt $to-0.1){continue};$b=Get-TimelineBeatAtSeconds $m ($z+$q.T-$from);$e=[math]::Abs((Get-TimelineSecondsAtBeat $m ([math]::Round($b)))-($z+$q.T-$from))*1000;if($e -gt $w){$w=$e}}
 return $w
}
function Lv($g,$len){$gm=Get-ArrGridMap $g $len;return (Get-ArrGridLevels $g $gm.Map $gm.Eff $len)}
$v=Lv $g1 60;$a0=[double]$v.Bars[4].T;$c=New-ArrChartLines $v $a0 60 4 128 'Song' 'song_cut.ogg'
Check ($c.Lead -eq 0 -and $c.BgmBar -eq 1 -and $c.Bpm -eq '128' -and $c.Changes -eq 0 -and $c.Lines -contains '#WAVZZ: song_cut.ogg' -and $c.Lines -contains '#TITLE: Song' -and $c.Lines -contains '#BPM: 128' -and $c.Lines -contains '#00101: ZZ') 'cut on a bar line: BGM at bar 001, BPM 128'
$w=Off $c $v $a0 60;Check ($w -lt 5) ('steady song: chart lines fit the music ({0:0.0} ms)' -f $w)
$m=Read-New $c;Check ((Get-TimelineSecondsAtBar $m ([double]($m.ChartLastBar+1)))-(Get-TimelineSecondsAtBar $m 1) -ge 60-$a0-0.01) 'the chart is long enough for the whole audio'
$c=New-ArrChartLines $v 0 60 4 128 'S' 'a.ogg';$w=Off $c $v 0 60
Check ((Near $c.Lead (1.875-0.37) 0.006) -and $c.BgmBar -eq 0 -and $w -lt 5) ('first beat inside the first bar: silence in front, first downbeat = bar 001 ({0:0.0} ms)' -f $w)
$v=Lv $g2 70;$c=New-ArrChartLines $v 5.0 66 4 150 'S' 'a.ogg';$w=Off $c $v 5.0 66
Check ($c.Bpm -eq '120' -and $c.Changes -eq 1 -and $c.Lines -contains '#BPM01: 150' -and $w -lt 5) ('120 -> 150: one change in the chart, at the right beat ({0:0.0} ms)' -f $w)
$v=Lv $g3 80;$c=New-ArrChartLines $v 0 80 4 127 'S' 'a.ogg';$w=Off $c $v 0 80
Check ($c.Changes -ge 3 -and $w -lt 6) ('drift: the changes are written into the chart ({0} changes, {1:0.0} ms)' -f $c.Changes,$w)
# cut off the grid: a stub of a beat at the join
$gm=Get-ArrGridMap $g2 70;$sg=Get-ArrGridSeg $gm.Map $gm.Eff 70;$one=New-Object System.Collections.ArrayList;[void]$one.Add($sg);$lay=Get-ArrLayout $one $gm.Map $gm.Eff 70
$cut=Get-ArrLayout (Remove-ArrBars $one (Get-ArrBarAtSec $lay $gm.Map $gm.Eff 12.3) (Get-ArrBarAtSec $lay $gm.Map $gm.Eff 35.95)) $gm.Map $gm.Eff 70
$script:ar=@{Only=$true;Layout=$cut;Total=(Get-ArrTotal $cut);Map=$gm.Map;Eff=$gm.Eff;BeatGrid=$g2;Marks=@();Lv=(Get-ArrGridLevels $g2 $gm.Map $gm.Eff 70)};Update-ArrOnlyGrid
$c=New-ArrChartLines $script:ar.Grid 0.2 $script:ar.Total 4 150 'S' 'a.ogg';$m=Read-New $c;$z=(Get-TimelineSecondsAtBar $m ([double]$c.BgmBar))+$c.Lead;$w=0.0
foreach($q in $script:ar.Grid.Bars){if($q.T -lt 0.1 -or $q.T -gt 40){continue};$b=Get-TimelineBarAtSeconds $m ($z+$q.T-0.2);$e=[math]::Abs((Get-TimelineSecondsAtBar $m ([math]::Round($b)))-($z+$q.T-0.2))*1000;if($e -gt $w){$w=$e}}
Check ($w -lt 6) ('join off the grid: the bars after it still fit ({0:0.0} ms)' -f $w)
$bad=@($c.Lines | Where-Object {$_ -match '^#BPM[0-9A-Z]{2}: ([\d.]+)' -and ([double]$matches[1] -gt 400 -or [double]$matches[1] -lt 40)});Check ($bad.Count -eq 0) 'without absurd BPM values'
$g=Copy-ArrGrid $g1;$g.Meter=3;$v=Lv $g 60;$c=New-ArrChartLines $v ([double]$v.Bars[2].T) 60 3 128 'S' 'a.ogg';$m=Read-New $c
Check ($c.Lines -contains '#00002: 0.75' -and $m.BarBeats[5]-$m.BarBeats[4] -eq 3 -and (Off $c $v ([double]$v.Bars[2].T) 60) -lt 5) '3/4: bar length 0.75'
$c=New-ArrChartLines ([pscustomobject]@{Bars=@();Beats=@()}) 0 0.6 4 120 'S' 'a.ogg';Check ($c.LastBar -ge 1 -and $c.Bpm -eq '120') 'audio without any line: still a valid chart'
# ---- G. BGM without drums + full song
$fb=[double[]](Beats 0.5 90 {param($t)if($t -lt 45){132}else{144}});$full=[GridSynth]::Make($fb,90,-1,-1)
$nod=New-Object 'single[]' ($full.Length-33075);$rnd=New-Object Random 3;$hold=New-Object 'single[]' $full.Length
$note=0.0;$nx=0;for($i=0;$i -lt $full.Length;$i++){if($i % 9000 -eq 0){$note=0.02+0.1*$rnd.NextDouble();$nx=$i};$hold[$i]=0.25*[math]::Exp(-($i-$nx)/6000.0)*[math]::Sin($note*$i)}
for($i=0;$i -lt $full.Length;$i++){$full[$i]=$full[$i]*0.5+$hold[$i]};[Array]::Copy($hold,33075,$nod,0,$nod.Length)   # the BGM starts 1.5 s later in the song
$r=Get-ArrRefGrid $nod $full ($nod.Length/22050.0);$sh=[double[]]@(foreach($t in $fb){if($t -gt 1.5){$t-1.5}})
Check ((Near $r.Lag -1.5 0.0005) -and $r.Exact -and $r.Status -eq 'ok' -and $r.Spread -lt 0.03) ('time difference of the two files found exactly (match {0:0.00})' -f $r.Score)
$w=Worst $r.Grid $sh ($nod.Length/22050.0);$mk=@(Get-ArrTempoMarks $r.Grid | ForEach-Object {$_} | Where-Object {$_.Kind -eq 'change'})
Check ($w -lt 8 -and $mk.Count -eq 1 -and (Near $mk[0].Bpm 144 0.2)) ('grid of the full song fits the BGM without drums ({0:0.0} ms), tempo change included' -f $w)
$oth=[BpmDiag]::CompareSamples([GridSynth]::Make([double[]](Beats 0.1 60 {101}),60,-1,-1),$full,60.0);Check ($oth.Status -ne 'ok') 'another song is not accepted silently'
$ed=New-Object 'single[]' ($nod.Length-11025);[Array]::Copy($nod,0,$ed,0,900000);[Array]::Copy($nod,911025,$ed,900000,$ed.Length-900000)
$r2=[BpmDiag]::CompareSamples($ed,$full,60.0);Check ($r2.SpreadSec -gt 0.4) 'half a second missing in the middle of one file: noticed'
Check ($fns['Confirm-ArrRef'].Contains("'mismatch'") -and $fns['Show-ArrangeDialog'].Contains('if(-not (Confirm-ArrRef $ref)){return}')) 'mismatch stops, doubt asks'
# ---- H. when can the current BGM be trimmed
function Get-ActiveBgmId{return 'ZZ'};$bg=[IO.Path]::GetTempFileName()
try{
 function Resolve-ReferenceSource([string]$id){return $script:bgPath}
 $q='';$script:file=$null;$script:events=@();Check ((Get-BgmTrimBlock ([ref]$q)) -ne '') 'no chart: not available'
 $script:file='C:\x\a.dtx';$script:bgPath='C:\x\none.ogg';Check ((Get-BgmTrimBlock ([ref]$q)) -ne '' -and $q -eq '') 'no BGM: not available'
 $script:bgPath=$bg;Check ((Get-BgmTrimBlock ([ref]$q)) -ne '' -and $q -eq $bg) 'BGM not on the chart: not available'
 $script:events=@([pscustomobject]@{Channel='01'});$q='';Check ((Get-BgmTrimBlock ([ref]$q)) -eq '' -and $q -eq $bg) 'BGM on the chart: available'
}finally{[IO.File]::Delete($bg)}
$nd=$fns['New-ArrDtx'];Check ($nd.IndexOf('Confirm-DiscardUnsaved') -lt $nd.IndexOf('SaveFileDialog') -and $nd.IndexOf('[IO.File]::Exists($path)') -lt $nd.IndexOf('WriteAllText') -and $nd.IndexOf('WriteAllText') -lt $nd.IndexOf('Read-Dtx $path')) 'new DTX: asks about unsaved work first, never overwrites, then opens it'
Check ($fns['Invoke-ArrFinish'].Contains('(-not $a.Only -and -not (Test-ArrChanged))')) 'finish also works for an untouched file'
Check ($nd.Contains('Set-DialogProjectDir') -and $nd.Contains('Get-ArrFreeName')) 'starts in the project folder; audio gets a free name'
$td=[IO.Path]::Combine([IO.Path]::GetTempPath(),[Guid]::NewGuid().ToString('N'));[void][IO.Directory]::CreateDirectory($td)
try{[IO.File]::WriteAllText("$td\s_cut.ogg",'x');Check ((Get-ArrFreeName $td 'C:\z\s.ogg' '.ogg') -eq 's_cut2.ogg') 'an existing file is never reused'}finally{[IO.File]::Delete("$td\s_cut.ogg");[IO.Directory]::Delete($td)}
# ---- I. right-click = play from the mouse; beats per bar are even
$app=[IO.File]::ReadAllText($source)
foreach($n in 'Test-SameClick','Switch-TrimPreviewAt','Invoke-ArrRightClick'){Invoke-Expression $fns[$n]}
if([IO.File]::Exists($dll)){
 Add-Type -TypeDefinition 'public class FakeOut{public NAudio.Wave.PlaybackState PlaybackState=NAudio.Wave.PlaybackState.Playing;public void Pause(){PlaybackState=NAudio.Wave.PlaybackState.Paused;}public void Play(){PlaybackState=NAudio.Wave.PlaybackState.Playing;}}' -ReferencedAssemblies $dll
 $script:log=New-Object System.Collections.ArrayList
 function Get-TrimOutNow{[pscustomobject]@{OutEnd=100.0}};function Update-TrimPlayhead{};function Format-TrimBar($t){''};function Get-ArrTimeAtX($x){$x/10.0};function Update-ArrPlayhead{};function Format-ArrPos($t){''}
 function Play-TrimPreview([double]$f,[double]$n){$script:trSt.ClickX=$null;$script:trSt.Out=New-Object FakeOut;[void]$script:log.Add('play '+$f)}
 function Start-ArrPreview([double]$f,[double]$n,[bool]$free){$script:ar.ClickX=$null;$script:ar.Out=New-Object FakeOut;[void]$script:log.Add('play '+$f)}
 function St($o){if($o.PlaybackState -eq 'Paused'){[void]$script:log.Add('pause')}}
 $script:trDuration=100.0;$script:trTimer=$null;$script:trUi=@{HoverText=@{Text=''}};$script:trSt=@{Out=$null;Reader=$null;Head=0.0;ClickX=$null}
 foreach($q in 300,301,300,500,500,500){Switch-TrimPreviewAt ($q/10.0) $q;St $script:trSt.Out};$page1=$script:log -join ', ';$script:log.Clear()
 $tm=New-Object psobject;$tm|Add-Member ScriptMethod Stop {};$script:ar=@{Only=$false;Out=$null;ClickX=$null;Timer=$tm;Head=0.0;Ui=@{ArrModeVol=@{IsChecked=$false};ArrHover=@{Text=''}}}
 foreach($q in 300,301,300,500,500,500){Invoke-ArrRightClick $q 5;St $script:ar.Out};$page2=$script:log -join ', '
 $want='play 30, pause, play 30, play 50, pause, play 50';Check ($page1 -eq $want -and $page2 -eq $want) 'right-click: plays from the mouse; same place again = pause, then from there again; another place = jumps there'
 $script:log.Clear();Start-ArrPreview 0 0;Invoke-ArrRightClick 700 5;Check (($script:log -join ', ') -eq 'play 0, play 70') 'started with the play button: the first right-click jumps to the mouse'
}
$rc=$fns['Invoke-ArrRightClick'];Check ($rc.IndexOf('Show-ArrLineMenu') -lt $rc.IndexOf('Start-ArrPreview') -and $rc.IndexOf('Env.Remove') -lt $rc.IndexOf('Start-ArrPreview')) 'grid line menu and deleting a volume point still come first'
$cb=[regex]::Match($app,'<ComboBox x:Name="ArrMeter"[^>]*>(.*?)</ComboBox>').Groups[1].Value;$v=@([regex]::Matches($cb,'Content="(\d+)"') | ForEach-Object {[int]$_.Groups[1].Value})
$ok=($v.Count -eq 6);for($i=0;$i -lt $v.Count;$i++){if($v[$i] % 2 -ne 0 -or $v[$i] -ne ($i+1)*2 -or [int]($v[$i]/2)-1 -ne $i){$ok=$false}};Check ($ok -and (New-ArrGridFrom $null 10).Meter -eq 4 -and $app.Contains('SelectedIndex+1)*2')) 'beats per bar: 2, 4, 6, 8, 10, 12 only; automatic = 4'
$g=Copy-ArrGrid $g1;$g.Meter=6;$v=Lv $g 60;$c=New-ArrChartLines $v ([double]$v.Bars[2].T) 60 6 128 'S' 'a.ogg';$m=Read-New $c
Check ($m.BarBeats[5]-$m.BarBeats[4] -eq 6 -and (Off $c $v ([double]$v.Bars[2].T) 60) -lt 5) 'a song in three as 6 beats: new DTX fits'
Write-Host ('ALL PASSED: '+$script:total+' checks') -ForegroundColor Green
}catch{
 Write-Host $_.Exception.Message -ForegroundColor Red;Write-Host $_.ScriptStackTrace
 if($Pause){Read-Host 'Press Enter to close'}
 exit 1
}
if($Pause){Read-Host 'Press Enter to close'}