# v0.9.5 self-test: the waveform lane (low band 30-200 Hz drawn from the samples, full band, view choice).
# Synthetic audio with 60 Hz bursts and hi-hat-like 6 kHz bursts at known times: the drawn rows must match those times (no time shift)
# at several zoom levels, with a tempo change and a BGM offset; 44.1 kHz and 48 kHz; mono and stereo files.
# Also: memory of the stored waveform, the cache limit, the editor wiring and the four languages.
$ErrorActionPreference='Stop'
$root=Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$fails=0;$count=0
function Check([bool]$ok,[string]$what){$script:count++;if($ok){Write-Host ('PASS: '+$what)}else{$script:fails++;Write-Host ('FAIL '+$what)}}
Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase,System.Xaml
$refs=New-Object 'System.Collections.Generic.List[string]'
foreach($name in 'System','System.Core','System.Xaml','WindowsBase','PresentationCore','PresentationFramework'){$a=[AppDomain]::CurrentDomain.GetAssemblies()|Where-Object {$_.GetName().Name -eq $name -and $_.Location}|Select-Object -First 1;if(-not $a){$a=[Reflection.Assembly]::Load($name)};[void]$refs.Add([string]$a.Location)}
Add-Type -Path (Join-Path $root 'Modules\DtxSmoothRenderer.cs') -ReferencedAssemblies ([string[]]$refs.ToArray())
$naudio=Join-Path $root 'Lib\NAudio.dll';[void][Reflection.Assembly]::LoadFrom($naudio)
Add-Type -Path (Join-Path $root 'Modules\DtxPlaybackEngine.cs') -ReferencedAssemblies ([string[]](@($refs.ToArray())+@($naudio)))
$tmp=Join-Path ([IO.Path]::GetTempPath()) ('DtxBassWave_'+[guid]::NewGuid().ToString('N'));New-Object IO.DirectoryInfo $tmp|ForEach-Object {$_.Create()}
try{
# ---- synthetic signal: 60 Hz bursts (sharp start, 0.25 s) and "hi-hats" (6 kHz, 30 ms) at known times
$bursts=@(2.0,5.3,9.0,16.0,21.5);$clicks=@(3.1,7.7,17.2)
function New-Signal([int]$rate,[double]$sec){
 $x=New-Object 'float[]' ([int]($rate*$sec))
 foreach($b in $script:bursts){$s=[int][math]::Round($b*$rate);for($i=0;$i -lt [int](0.25*$rate);$i++){$x[$s+$i]=[float](0.5*[math]::Sin(2*[math]::PI*60*$i/$rate))}}
 foreach($c in $script:clicks){$s=[int][math]::Round($c*$rate);for($i=0;$i -lt [int](0.03*$rate);$i++){$x[$s+$i]=[float](0.6*[math]::Sin(2*[math]::PI*6000*$i/$rate))}}
 return ,$x
}
# first value (in seconds) after $from where |low| reaches $frac of its peak in the next 0.3 s
function Get-Onset($arr,[double]$fs,[double]$from,[double]$frac){
 $a=[int](($from-0.2)*$fs);$z=[int](($from+0.3)*$fs);$pk=0.0;for($i=$a;$i -lt $z;$i++){$v=[math]::Abs($arr[$i]);if($v -gt $pk){$pk=$v}}
 for($i=$a;$i -lt $z;$i++){if([math]::Abs($arr[$i]) -ge $frac*$pk){return $i/$fs}};return -1
}
foreach($rate in 44100,48000){
 $x=New-Signal $rate 25.0
 $w=[DtxWaveLevels]::Build($x,$rate)
 Check ([math]::Abs($w.Seconds-25.0) -lt 0.001) "$rate Hz: length kept"
 Check ($w.Fs -gt 1900 -and $w.Fs -lt 2300 -and [math]::Abs($w.Fs-$rate/[math]::Round($rate/2000.0)) -lt 1e-9) "$rate Hz: about 2000 values per second, exact rate ($([math]::Round($w.Fs,2)))"
 $low=$w.LowMin[0]
 $worst=0.0;foreach($b in $bursts){$o=Get-Onset $low $w.Fs $b 0.5;$d=[math]::Abs($o-$b);if($d -gt $worst){$worst=$d}}
 Check ($worst -lt 0.008) "$rate Hz: low band: each 60 Hz burst starts where it is (worst $([math]::Round($worst*1000,1)) ms)"
 # zero phase: the burst's envelope is not delayed (a causal filter would put its centre later)
 $shift=0.0;foreach($b in $bursts){$a=[int](($b-0.1)*$w.Fs);$z=[int](($b+0.35)*$w.Fs);$s0=0.0;$s1=0.0;for($i=$a;$i -lt $z;$i++){$e=[double]$low[$i]*$low[$i];$s0+=$e;$s1+=$e*$i/$w.Fs};$shift+=($s1/$s0)-($b+0.125)};$shift/=$bursts.Count
 Check ([math]::Abs($shift) -lt 0.002) "$rate Hz: low band: no time shift (energy centre $([math]::Round($shift*1000,2)) ms)"
 $clickLow=0.0;foreach($c in $clicks){$i=[int]($c*$w.Fs);for($k=$i-20;$k -lt $i+80;$k++){$v=[math]::Abs($low[$k]);if($v -gt $clickLow){$clickLow=$v}}}
 $burstLow=0.0;foreach($b in $bursts){$i=[int](($b+0.1)*$w.Fs);for($k=$i;$k -lt $i+100;$k++){$v=[math]::Abs($low[$k]);if($v -gt $burstLow){$burstLow=$v}}}
 Check ($clickLow -lt 0.5*$burstLow) "$rate Hz: low band: the 6 kHz hi-hats are filtered out (click $([math]::Round($clickLow,2)) vs burst $([math]::Round($burstLow,2)))"
 $fmax=$w.FullMax[0];$cf=0.0;foreach($c in $clicks){$i=[int]($c*$w.Fs);for($k=$i;$k -lt $i+60;$k++){if($fmax[$k] -gt $cf){$cf=$fmax[$k]}}}
 Check ($cf -gt 0.5) "$rate Hz: full band: the hi-hats are there ($([math]::Round($cf,2)))"
 $sil=0.0;$i0=[int](12.0*$w.Fs);for($k=$i0;$k -lt $i0+2000;$k++){$v=[math]::Max([math]::Abs($w.FullMax[0][$k]),[math]::Abs($low[$k]));if($v -gt $sil){$sil=$v}}
 Check ($sil -lt 0.01) "$rate Hz: silence stays flat"
 # oscillation kept: one 60 Hz period = about 33 values; the sign changes about twice per period
 $i=[int](($bursts[0]+0.05)*$w.Fs);$zc=0;for($k=$i;$k -lt $i+[int]($w.Fs*0.1);$k++){if(($low[$k] -ge 0) -ne ($low[$k+1] -ge 0)){$zc++}}
 Check ($zc -ge 10 -and $zc -le 14) "$rate Hz: low band keeps the 60 Hz oscillation ($zc sign changes in 0.1 s)"
 # pyramid levels agree with level 0
 $ok=$true;for($lv=1;$lv -lt $w.LowMax.Length;$lv++){$sz=[math]::Pow(4,$lv);for($j=0;$j -lt $w.LowMax[$lv].Length;$j+=97){$a=[int]($j*$sz);$z=[int][math]::Min($low.Length,$a+$sz);$m=-2.0;for($k=$a;$k -lt $z;$k++){if($low[$k] -gt $m){$m=$low[$k]}};if([math]::Abs($m-$w.LowMax[$lv][$j]) -gt 1e-6){$ok=$false}}}
 Check $ok "$rate Hz: coarser levels = max of the finer values"
 Check ($w.Bytes -lt 25.0*$w.Fs*4*4.5) "$rate Hz: stored waveform is small ($([math]::Round($w.Bytes/1KB)) KB for 25 s = about $([math]::Round($w.Bytes/1MB*12,1)) MB for 5 minutes)"
}
# ---- contrast: a quiet passage is raised (at most 3x), silence stays silence
$rate=44100;$x=New-Object 'float[]' ($rate*20)
for($i=0;$i -lt $rate*8;$i++){$x[$i]=[float](0.8*[math]::Sin(2*[math]::PI*55*$i/$rate))}
for($i=$rate*10;$i -lt $rate*18;$i++){$x[$i]=[float](0.08*[math]::Sin(2*[math]::PI*55*$i/$rate))}
$w=[DtxWaveLevels]::Build($x,$rate);$l=$w.LowMax[0]
function PeakAt($a,$fs,$t0,$t1){$m=0.0;for($k=[int]($t0*$fs);$k -lt [int]($t1*$fs);$k++){$v=[math]::Abs($a[$k]);if($v -gt $m){$m=$v}};$m}
$loud=PeakAt $l $w.Fs 3 5;$quiet=PeakAt $l $w.Fs 13 15;$gap=PeakAt $l $w.Fs 9.4 9.6
Check ($loud -gt 0.85 -and $loud -le 1.0) "contrast: a loud passage fills the lane ($([math]::Round($loud,2)))"
Check ($quiet/$loud -gt 0.25 -and $quiet/$loud -lt 0.35) "contrast: a passage 20 dB quieter is raised by at most 3x ($([math]::Round($quiet/$loud,2)) of the loud one, was 0.10)"
Check ($gap -lt 0.02) "contrast: silence between them is not raised ($([math]::Round($gap,3)))"

# ---- drawing: render the strip and find the rows where the low band starts, compare with the chart time of each burst
$x=New-Signal 44100 25.0;$w=[DtxWaveLevels]::Build($x,44100)
$bpm1=128.0;$bpm2=150.0;$changeBar=8;$offset=0.75
$barBeats=New-Object 'double[]' 60;for($b=0;$b -lt 60;$b++){$barBeats[$b]=4.0*$b}
$sec2=$changeBar*4*60/$bpm1
function ChartSecToBar([double]$s){if($s -lt $script:sec2){return $s*$script:bpm1/60/4};return $script:changeBar+($s-$script:sec2)*$script:bpm2/60/4}
$strip=New-Object DtxWaveStrip
$strip.SetTempo($barBeats,[double[]]@(0.0,[double]($changeBar*4)),[double[]]@(0.0,$sec2),[double[]]@($bpm1,$bpm2))
$strip.SetData([float[]]@(),200.0,$offset)
$strip.SetBass([double[]]@(),[float[]]@(),[double[]]@(),[double[]]@(),[double[]]@())
$strip.SetWave($w.LowMin,$w.LowMax,$w.FullMin,$w.FullMax,$w.Fs)
$W=150;$H=900
function Render-Strip([double]$origin,[double]$barH,[int]$view){
 $script:strip.SetView($view);$script:strip.SetOrigin($origin,$false,$barH)
 $script:strip.Measure((New-Object Windows.Size($script:W,$script:H)));$script:strip.Arrange((New-Object Windows.Rect(0,0,$script:W,$script:H)));$script:strip.UpdateLayout()
 $bmp=New-Object Windows.Media.Imaging.RenderTargetBitmap($script:W,$script:H,96,96,[Windows.Media.PixelFormats]::Pbgra32);$bmp.Render($script:strip)
 $px=New-Object 'byte[]' ($script:W*$script:H*4);$bmp.CopyPixels($px,$script:W*4,0);return ,$px
}
# width (px) of bright wave pixels in the left 60 % of each row
function Get-RowWidths($px,[int]$view){
 $lane=[int][math]::Round($script:W*0.6);$out=New-Object 'int[]' $script:H
 for($y=0;$y -lt $script:H;$y++){$c=0;for($xx=0;$xx -lt $lane;$xx++){$o=($y*$script:W+$xx)*4;$b=$px[$o];$g=$px[$o+1];$r=$px[$o+2];if($view -ne 1){if($g -gt 150 -and $b -gt 170 -and $r -lt 120){$c++}}else{if($r -gt 110 -and $g -gt 120 -and $b -gt 150){$c++}}};$out[$y]=$c}
 return ,$out
}
$judgeY=$H-24.0
$cases=@(@{H=170.0;Name='zoom 1x'},@{H=340.0;Name='zoom 2x'},@{H=680.0;Name='zoom 4x'},@{H=85.0;Name='zoom 0.5x'})
foreach($cs in $cases){
 $worstPx=0.0;$worstMs=0.0;$seen=0
 foreach($b in $bursts){
  $bar=ChartSecToBar ($b+$offset)
  $origin=$bar-0.3*($H/$cs.H)/2     # the burst a bit above the middle
  $px=Render-Strip $origin $cs.H 0;$rw=Get-RowWidths $px 0
  $expY=$judgeY+($origin-$bar)*$cs.H
  # the burst begins at the lowest row (time goes up) where the wave gets wide; search upwards from below it
  $found=-1;for($y=[int][math]::Min($H-1,$expY+40);$y -ge [math]::Max(0,$expY-200);$y--){if($rw[$y] -ge 12){$found=$y;break}}
  if($found -lt 0){continue};$seen++
  $dpx=[math]::Abs($found-$expY);if($dpx -gt $worstPx){$worstPx=$dpx}
  $bps=$(if($b+$offset -lt $sec2){$bpm1}else{$bpm2})/60/4   # bars per second at this time
  $ms=$dpx/$cs.H/$bps*1000;if($ms -gt $worstMs){$worstMs=$ms}
 }
 Check ($seen -eq $bursts.Count) "$($cs.Name): every burst drawn ($seen / $($bursts.Count))"
 $rowMs=1000/($cs.H*(($bpm1)/60/4))
 Check ($worstMs -le [math]::Max(8.0,2*$rowMs)) "$($cs.Name): drawn where it is, across the tempo change and the BGM offset (worst $([math]::Round($worstPx,1)) px = $([math]::Round($worstMs,1)) ms; one row = $([math]::Round($rowMs,1)) ms)"
}
# close zoom: the oscillation itself (the line crosses the centre about twice per 60 Hz period)
$b=$bursts[1];$bar=ChartSecToBar ($b+$offset);$hz=1360.0;$px=Render-Strip ($bar) $hz 0
$lane=[int][math]::Round($W*0.6);$cx=[int][math]::Round($lane/2);$sides=@()
for($y=0;$y -lt $H;$y+=1){$l=0;$r=0;for($xx=0;$xx -lt $lane;$xx++){$o=($y*$W+$xx)*4;if($px[$o+1] -gt 150 -and $px[$o] -gt 170 -and $px[$o+2] -lt 120){if($xx -lt $cx-3){$l++}elseif($xx -gt $cx+3){$r++}}};$sides+=$(if($l -gt $r){-1}elseif($r -gt $l){1}else{0})}
$turns=0;$last=0;foreach($s in $sides){if($s -ne 0){if($last -ne 0 -and $s -ne $last){$turns++};$last=$s}}
$expTurns=2*60*0.25   # the whole 0.25 s burst is on screen, above the judge line
Check ($turns -ge 0.6*$expTurns -and $turns -le 1.4*$expTurns) "close zoom shows the oscillation ($turns side changes on screen, about $([math]::Round($expTurns)) expected)"
# views: full band shows the clicks, low band hides them
$c=$clicks[1]+0.015;$bar=ChartSecToBar ($c+$offset);$origin=$bar;$expY=$judgeY
$pxF=Render-Strip $origin 340.0 1;$rwF=Get-RowWidths $pxF 1;$pxL=Render-Strip $origin 340.0 0;$rwL=Get-RowWidths $pxL 0
$mf=0;$ml=0;for($y=[int]$expY-6;$y -le [int]$expY+6;$y++){if($rwF[$y] -gt $mf){$mf=$rwF[$y]};if($rwL[$y] -gt $ml){$ml=$rwL[$y]}}
Check ($mf -ge 25 -and $ml -lt $mf/2) "views: the full waveform shows a hi-hat the low band leaves out (full $mf px, low $ml px)"
$pxB=Render-Strip $origin 340.0 2
$faint=0;for($y=[int]$expY-6;$y -le [int]$expY+6;$y++){for($xx=0;$xx -lt $lane;$xx++){$o=($y*$W+$xx)*4;if($pxB[$o+2] -gt 40 -and $pxB[$o+2] -lt 110 -and $pxB[$o] -gt 50){$faint++}}}
Check ($faint -gt 20) "views: low + full draws the full band faintly behind ($faint faint pixels at the hi-hat)"
# no waveform yet: the old accent ticks, no crash
$s2=New-Object DtxWaveStrip;$s2.SetBass([double[]]@(1.0,2.0),[float[]]@(0.5,1.0),[double[]]@(),[double[]]@(),[double[]]@());$s2.SetOrigin(0,$false,170);$s2.Measure((New-Object Windows.Size(150,400)));$s2.Arrange((New-Object Windows.Rect(0,0,150,400)));$bm=New-Object Windows.Media.Imaging.RenderTargetBitmap(150,400,96,96,[Windows.Media.PixelFormats]::Pbgra32);$bm.Render($s2)
Check (-not $s2.HasWave) 'without a waveform the lane falls back to the accent ticks'
# a performance figure: drawing one full lane (900 rows) at a far zoom
$sw=[Diagnostics.Stopwatch]::StartNew();for($k=0;$k -lt 20;$k++){[void](Render-Strip (2.0+$k*0.3) 42.5 2)};$ms=$sw.Elapsed.TotalMilliseconds/20
Check ($ms -lt 40) "drawing a 900-row lane, both bands, far zoom: $([math]::Round($ms,1)) ms per frame (incl. reading the pixels back)"

# ---- real files: mono and stereo WAV through the analysis job (cache + waveform), and the cache limit
function Write-Wav([string]$path,[float[]]$mono,[int]$rate,[int]$ch){
 $fmt=New-Object NAudio.Wave.WaveFormat($rate,16,$ch);$wr=New-Object NAudio.Wave.WaveFileWriter($path,$fmt)
 try{$buf=New-Object 'byte[]' ($mono.Length*2*$ch);$o=0;foreach($v in $mono){$s=[int16][math]::Max(-32767,[math]::Min(32767,[math]::Round($v*32767)));$lo=[byte]($s -band 0xFF);$hi=[byte](($s -shr 8) -band 0xFF);for($c=0;$c -lt $ch;$c++){$buf[$o++]=$lo;$buf[$o++]=$hi}};$wr.Write($buf,0,$buf.Length)}finally{$wr.Dispose()}
}
$files=@()
foreach($spec in @(@{R=44100;C=1},@{R=48000;C=2},@{R=44100;C=2},@{R=22050;C=1},@{R=48000;C=1})){$p=Join-Path $tmp ("t_{0}_{1}.wav" -f $spec.R,$spec.C);Write-Wav $p (New-Signal $spec.R 25.0) $spec.R $spec.C;$files+=@{Path=$p;R=$spec.R;C=$spec.C}}
foreach($fi in $files){
 $j=[DtxBassAnalysis]::Start($fi.Path);$t0=[DateTime]::Now;while(-not $j.Done -and ([DateTime]::Now-$t0).TotalSeconds -lt 60){Start-Sleep -Milliseconds 50}
 $okW=$j.Done -and -not $j.Error -and $j.Result.Wave
 $tag="$($fi.R) Hz $(if($fi.C -eq 1){'mono'}else{'stereo'})"
 Check ([bool]$okW) "file $tag : analysis gives a waveform"
 if($okW){$o=Get-Onset $j.Result.Wave.LowMin[0] $j.Result.Wave.Fs $bursts[2] 0.5;Check ([math]::Abs($o-$bursts[2]) -lt 0.008) "file $tag : burst at $($bursts[2]) s found at $([math]::Round($o,4)) s"}
}
$keep=[DtxBassAnalysis]::MaxWaves;$first=[DtxBassAnalysis]::Cached($files[$files.Count-1-$keep].Path);$last=[DtxBassAnalysis]::Cached($files[$files.Count-1].Path)
Check ($first -and -not $first.Wave -and $first.AccentSec -ne $null) "cache: only the last $keep waveforms are kept (an older one dropped its waveform, kept its analysis)"
Check ($last -and $last.Wave) 'cache: the newest waveform is kept'

# ---- the editor wiring
$app=[IO.File]::ReadAllText((Join-Path $root 'App\DTXChartEditor.ps1'),[Text.Encoding]::UTF8)
Check ($app.Contains('x:Name="WaveViewBtn"') -and $app.Contains("'WaveBox','WaveViewBtn',") -and $app.Contains('$WaveViewBtn.Add_Click({UiSafe {Show-WaveViewMenu $WaveViewBtn}})') -and $app.Contains('$WaveBox.Add_PreviewMouseRightButtonUp(')) 'editor: ▾ button and right-click open the view menu'
Check ($app.Contains("Join-Path `$script:appDir 'Waveform.txt'") -and $app.Contains("'view='+(Get-WaveViewName `$v)") -and $app.Contains('Read-WaveViewSetting')) 'editor: the view is remembered in Waveform.txt'
Check ($app.Contains('$script:waveStrip.SetWave($wv.LowMin,$wv.LowMax,$wv.FullMin,$wv.FullMax,[double]$wv.Fs)') -and $app.Contains('if($hit -and -not $hit.Wave){$hit=$null}')) 'editor: the analysis result fills the lane; a dropped waveform is rebuilt'
# Waveform.txt round trip (the functions, without the window)
$ast=[Management.Automation.Language.Parser]::ParseInput($app,[ref]$null,[ref]$null)
foreach($fn in 'Read-WaveViewSetting','Get-WaveViewName'){$d=$ast.FindAll({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $fn},$true)|Select-Object -First 1;. ([scriptblock]::Create($d.Extent.Text))}
function Log($m){}
$script:waveViewFile=Join-Path $tmp 'Waveform.txt';$script:waveView=0
[IO.File]::WriteAllText($script:waveViewFile,'view=both');Read-WaveViewSetting;$a1=$script:waveView
[IO.File]::WriteAllText($script:waveViewFile,'view=nonsense');$script:waveView=0;Read-WaveViewSetting;$a2=$script:waveView
Remove-Item -LiteralPath $script:waveViewFile;$script:waveView=0;Read-WaveViewSetting;$a3=$script:waveView
Check ($a1 -eq 2 -and $a2 -eq 0 -and $a3 -eq 0 -and (Get-WaveViewName 1) -eq 'full') 'Waveform.txt: read back; a bad or missing file = low band'
# four languages
$texts=@('波形要顯示什麼：低音／完整／低音＋完整','低音（30–200 Hz，大鼓和貝斯）','完整波形','低音＋完整（完整的畫淡一點）','低音','完整','低音＋完整','波形顯示：{0}')
$tip=[regex]::Match($app,'x:Name="WaveBox"[^>]*ToolTip="([^"]+)"').Groups[1].Value;$texts+=$tip
$miss=@();foreach($s in $texts){$row=@($app.Split("`n")|Where-Object {$_.StartsWith($s+"`t")});if($row.Count -ne 1 -or @($row[0].Split("`t")).Count -lt 4 -or @($row[0].Split("`t")|Where-Object {-not $_.Trim()}).Count){$miss+=$s}}
Check ($miss.Count -eq 0) "every new text has EN / JA / KO ($($texts.Count) texts)$(if($miss.Count){': missing '+($miss -join ' | ')})"
}finally{try{Remove-Item -LiteralPath $tmp -Recurse -Force}catch{}}
if($fails -eq 0){Write-Host "ALL PASSED: $count checks (waveform lane: low band from the samples, no time shift, zooms, tempo change, offset, views, cache, languages)";exit 0}
Write-Host "FAILED: $fails of $count";exit 1
