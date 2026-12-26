# v0.9.5 self-test: the waveform source (BGM or a file the user picks) and its reference track.
# Audio: click files at known times, played as the reference track at a start offset (also before 0 s, from the middle
# of the song, 44.1 / 48 kHz, mono / stereo): every click must come out at reference start + its time in the file.
# Own mute / volume, no BGM cut, no effect on the BGM end. Auto-align against the BGM (reliable / refused).
# MusicXML: the bass part is found (name, MIDI program, clef; drums only / no bass / ambiguous), ties and chords, safe
# loading (no external entities, size limits, .mxl), notes mapped onto the chart bars with tempo and bar-length changes.
# The lane: notes, beat lines, the same time -> y mapping. Settings file round trip, missing file notice, four languages.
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
$tmp=Join-Path ([IO.Path]::GetTempPath()) ('DtxRefWave_'+[guid]::NewGuid().ToString('N'));New-Object IO.DirectoryInfo $tmp|ForEach-Object {$_.Create()}
function Write-Wav([string]$path,[float[]]$mono,[int]$rate,[int]$ch){
 $fmt=New-Object NAudio.Wave.WaveFormat($rate,16,$ch);$wr=New-Object NAudio.Wave.WaveFileWriter($path,$fmt)
 try{$buf=New-Object 'byte[]' ($mono.Length*2*$ch);$o=0;foreach($v in $mono){$s=[int16][math]::Max(-32767,[math]::Min(32767,[math]::Round($v*32767)));$lo=[byte]($s -band 0xFF);$hi=[byte](($s -shr 8) -band 0xFF);for($c=0;$c -lt $ch;$c++){$buf[$o++]=$lo;$buf[$o++]=$hi}};$wr.Write($buf,0,$buf.Length)}finally{$wr.Dispose()}
}
# clicks: 3 ms bursts of 2 kHz at irregular times (no repeating pattern), optional 60 Hz bass notes between them
$clickTimes=@(0.8,1.9,2.35,3.6,4.05,5.5,6.2,7.75,8.3,9.9,11.15,11.6,13.0,14.45,15.2,16.9,17.35,18.8)
function New-Clicks([int]$rate,[double]$sec,[double]$shift=0.0,[double]$amp=0.8,[bool]$bass=$false){
 $x=New-Object 'float[]' ([int]($rate*$sec))
 foreach($c in $script:clickTimes){$s=[int][math]::Round(($c+$shift)*$rate);for($i=0;$i -lt [int](0.003*$rate);$i++){if($s+$i -ge 0 -and $s+$i -lt $x.Length){$x[$s+$i]=[float]($amp*[math]::Sin(2*[math]::PI*2000*$i/$rate))}}}
 if($bass){for($k=0;$k -lt 9;$k++){$s=[int]((1.2+2.1*$k)*$rate);for($i=0;$i -lt [int](0.5*$rate);$i++){if($s+$i -lt $x.Length){$x[$s+$i]+=[float](0.35*[math]::Sin(2*[math]::PI*(55+5*$k)*$i/$rate))}}}}
 return ,$x
}
# times (s) where the rendered output first reaches 0.3 after a quiet stretch
function Get-ClickOnsets([float[]]$buf,[int]$rate,[double]$start){
 $out=@();$quiet=0;$fr=$buf.Length/2
 for($i=0;$i -lt $fr;$i++){$v=[math]::Abs($buf[2*$i]);if($v -ge 0.3){if($quiet -gt [int](0.05*$rate)){$out+=($start+$i/$rate)};$quiet=0}else{$quiet++}}
 return $out
}
$srcType=[DtxPlaybackEngine].Assembly.GetType('DtxTimelineSource')
function New-Source($events,[double]$start){
 $list=New-Object 'System.Collections.Generic.List[DtxPlaybackEvent]';foreach($e in $events){$list.Add($e)}
 $ci=$srcType.GetConstructors([Reflection.BindingFlags]'NonPublic,Instance')[0]
 $args2=New-Object 'object[]' 2;$args2[0]=$list.psobject.BaseObject;$args2[1]=[double]$start
 return $ci.Invoke($args2)
}
function Render-Source($src,[double]$seconds){
 $n=[int]($seconds*44100)*2;$buf=New-Object 'float[]' $n;$o=0
 while($o -lt $n){$r=$src.Read($buf,$o,[math]::Min(8192,$n-$o));if($r -le 0){break};$o+=$r}
 return ,$buf
}
function New-Ev([string]$path,[double]$sec,[bool]$isRef,[bool]$isBgm=$false,[float]$gain=1.0){$e=New-Object DtxPlaybackEvent;$e.Path=$path;$e.Seconds=$sec;$e.Reference=$isRef;$e.Bgm=$isBgm;$e.Gain=$gain;return $e}
function Set-Internal($obj,[string]$prop,$value){$obj.GetType().GetProperty($prop,[Reflection.BindingFlags]'NonPublic,Instance').SetValue($obj,$value,$null)}
function Get-Internal($obj,[string]$prop){$obj.GetType().GetProperty($prop,[Reflection.BindingFlags]'NonPublic,Instance').GetValue($obj,$null)}
try{
# ---------------------------------------------------------------- reference track timing
$files=@()
foreach($spec in @(@{R=44100;C=1},@{R=48000;C=2},@{R=48000;C=1},@{R=44100;C=2})){$p=Join-Path $tmp ("click_{0}_{1}.wav" -f $spec.R,$spec.C);Write-Wav $p (New-Clicks $spec.R 20.0) $spec.R $spec.C;$files+=@{Path=$p;R=$spec.R;C=$spec.C}}
foreach($fi in $files){
 $tag="$($fi.R) Hz $(if($fi.C -eq 1){'mono'}else{'stereo'})"
 foreach($case in @(@{Ref=0.75;Start=0.0},@{Ref=-1.2;Start=0.0},@{Ref=2.0;Start=7.3},@{Ref=-0.5;Start=12.05})){
  $src=New-Source @((New-Ev $fi.Path $case.Ref $true)) $case.Start
  $buf=Render-Source $src 6.0;$src.Dispose()
  $got=@(Get-ClickOnsets $buf 44100 $case.Start)
  $exp=@($clickTimes|ForEach-Object {$_+$case.Ref}|Where-Object {$_ -ge $case.Start+0.002 -and $_ -lt $case.Start+5.99})
  $worst=0.0;$okN=($got.Count -eq $exp.Count)
  if($okN){for($k=0;$k -lt $exp.Count;$k++){$d=[math]::Abs($got[$k]-$exp[$k]);if($d -gt $worst){$worst=$d}}}
  Check ($okN -and $worst -lt 0.002) "reference $tag, starts at $($case.Ref) s, playback from $($case.Start) s: $($got.Count) clicks where expected (worst $([math]::Round($worst*1000,2)) ms)"
 }
}
$p44=$files[0].Path;$p48=$files[1].Path
# BGM mute does not mute the reference; reference mute / volume; BGM volume; no BGM cut on the reference; BGM end unchanged
$src=New-Source @((New-Ev $p44 0.0 $true),(New-Ev $p48 0.0 $false $true)) 0.0
Set-Internal $src 'BgmMuted' $true
$buf=Render-Source $src 3.0;$pk=0.0;foreach($v in $buf){if([math]::Abs($v) -gt $pk){$pk=[math]::Abs($v)}}
Check ($pk -gt 0.7) "BGM muted: the reference is still heard (peak $([math]::Round($pk,2)))"
$bgmEnd=[double](Get-Internal $src 'BgmEndSeconds');Check ([math]::Abs($bgmEnd-20.0) -lt 0.01) "the reference does not change the BGM end ($([math]::Round($bgmEnd,2)) s = the BGM file)"
Set-Internal $src 'RefMuted' $true
$buf=Render-Source $src 3.0;$pk=0.0;foreach($v in $buf){if([math]::Abs($v) -gt $pk){$pk=[math]::Abs($v)}};$src.Dispose()
Check ($pk -lt 0.001) 'BGM and reference muted: silence'
$src=New-Source @((New-Ev $p44 0.0 $true)) 0.0;Set-Internal $src 'RefGain' ([float]0.5)
$buf=Render-Source $src 3.0;$pk=0.0;foreach($v in $buf){if([math]::Abs($v) -gt $pk){$pk=[math]::Abs($v)}};$src.Dispose()
Check ([math]::Abs($pk-0.4) -lt 0.03) "reference volume 50 %: peak $([math]::Round($pk,2)) (0.8 x 0.5)"
$src=New-Source @((New-Ev $p44 0.0 $true),(New-Ev $p48 0.0 $false $true)) 0.0;Set-Internal $src 'BgmGain' ([float]0.0)
$buf=Render-Source $src 3.0;$pk=0.0;foreach($v in $buf){if([math]::Abs($v) -gt $pk){$pk=[math]::Abs($v)}}
Check ([math]::Abs($pk-0.8) -lt 0.05) "BGM volume 0: only the reference is heard (peak $([math]::Round($pk,2)))";$src.Dispose()
$src=New-Source @((New-Ev $p44 0.0 $true)) 0.0;$src.GetType().GetMethod('SetBgmEnvelope',[Reflection.BindingFlags]'NonPublic,Instance').Invoke($src,@([double]100.0,[double]-1.0,[double]0.0,[double]0.0))
$buf=Render-Source $src 3.0;$got=@(Get-ClickOnsets $buf 44100 0.0);$src.Dispose()
Check ($got.Count -ge 3) 'the BGM cut (silence before the head line) does not touch the reference'
$eng=New-Object DtxPlaybackEngine;Check (($eng.GetType().GetProperty('RefMuted')) -and ($eng.GetType().GetProperty('RefGain')) -and ($eng.GetType().GetProperty('BgmGain')) -and $eng.RefGain -eq 1) 'engine: live reference mute / volume and BGM volume';$eng.Dispose()
# ---------------------------------------------------------------- auto-align against the BGM
$bgm=[DtxWaveLevels]::Build((New-Clicks 44100 22.0 0.0 0.6 $true),44100)
foreach($c in @(@{Shift=0.437;R=44100},@{Shift=-1.25;R=48000},@{Shift=0.0;R=44100},@{Shift=3.1;R=48000})){
 $ref=[DtxWaveLevels]::Build((New-Clicks $c.R 24.0 $c.Shift 0.8 $false),$c.R)
 $res=[DtxWaveAlign]::Align($ref,$bgm,30.0)
 $exp=-$c.Shift
 Check ($res.Reliable -and [math]::Abs($res.Lag-$exp) -lt 0.005) "auto-align: drum clicks $($c.Shift) s later in their file ($($c.R) Hz) vs BGM with bass -> offset $([math]::Round($res.Lag*1000,1)) ms (expected $([math]::Round($exp*1000)) ms; score $([math]::Round($res.Score,2)), ratio $([math]::Round($res.Ratio,2)))"
}
$rnd=New-Object Random 7;$noise=New-Object 'float[]' (44100*20);for($i=0;$i -lt $noise.Length;$i++){$noise[$i]=[float](($rnd.NextDouble()-0.5)*0.4)};for($k=0;$k -lt 40;$k++){$s=$rnd.Next(0,$noise.Length-4000);for($i=0;$i -lt 3000;$i++){$noise[$s+$i]*=3}}
$res=[DtxWaveAlign]::Align([DtxWaveLevels]::Build($noise,44100),$bgm,30.0)
Check (-not $res.Reliable) "auto-align: an unrelated file is refused ($($res.Reason), score $([math]::Round($res.Score,2)))"
$met=New-Object 'float[]' (44100*20);for($b=0;$b -lt 38;$b++){$s=[int]((0.5+$b*0.5)*44100);for($i=0;$i -lt 132;$i++){$met[$s+$i]=[float](0.8*[math]::Sin(2*[math]::PI*2000*$i/44100))}}
$metB=[DtxWaveLevels]::Build($met,44100);$met2=New-Object 'float[]' (44100*20);[Array]::Copy($met,0,$met2,4410,$met.Length-4410)
$res=[DtxWaveAlign]::Align([DtxWaveLevels]::Build($met2,44100),$metB,30.0)
Check (-not $res.Reliable -and $res.Reason -eq 'ambiguous') "auto-align: a steady metronome (every beat looks the same) is refused as ambiguous (ratio $([math]::Round($res.Ratio,2)))"
# ---------------------------------------------------------------- the lane: notes, beat lines, time -> y
$strip=New-Object DtxWaveStrip;$strip.SetLaneStatus('')
$barBeats=New-Object 'double[]' 40;$acc=0.0;for($b=0;$b -lt 40;$b++){$barBeats[$b]=$acc;$acc+=$(if($b -eq 3){3.0}else{4.0})}
$strip.SetTempo($barBeats,[double[]]@(0.0,24.0),[double[]]@(0.0,(24.0*60/120)),[double[]]@(120.0,150.0))
function ChartSecAtBar([double]$bar){$w=[int][math]::Floor($bar);$beat=$barBeats[$w]+($bar-$w)*($barBeats[$w+1]-$barBeats[$w]);if($beat -lt 24){return $beat*60/120};return 12.0+($beat-24)*60/150}
$strip.SetOrigin(3.0,$false,200.0)
$H=700.0;$judge=$H-24
$okY=$true;foreach($bar in 3.0,3.5,4.0,5.25,6.0){$y=$strip.YAtSeconds((ChartSecAtBar $bar),$H);$e=$judge-($bar-3.0)*200;if([math]::Abs($y-$e) -gt 0.01){$okY=$false}}
Check $okY 'lane: a chart time is drawn at the same height as its bar (3/4 bar and a BPM change)'
$st=[double[]]@((ChartSecAtBar 3.0),(ChartSecAtBar 3.5),(ChartSecAtBar 4.25));$en=[double[]]@((ChartSecAtBar 3.25),(ChartSecAtBar 4.0),(ChartSecAtBar 4.5))
$strip.SetNotes($st,$en,[int[]]@(28,40,35),[string[]]@('E1','E2','B1'))
Check ($strip.HasNotes -and $strip.NoteCount -eq 3 -and -not $strip.HasWave) 'lane: MusicXML notes replace the waveform'
$strip.Width=150;$strip.Height=$H;$strip.Measure((New-Object Windows.Size(150,$H)));$strip.Arrange((New-Object Windows.Rect(0,0,150,$H)));$strip.UpdateLayout()
$rtb=New-Object Windows.Media.Imaging.RenderTargetBitmap(150,[int]$H,96,96,[Windows.Media.PixelFormats]::Pbgra32);$rtb.Render($strip)
$px=New-Object 'byte[]' (150*[int]$H*4);$rtb.CopyPixels($px,600,0)
function Px([int]$x,[int]$y){$i=($y*150+$x)*4;return @($px[$i+2],$px[$i+1],$px[$i])}
$laneW=[math]::Round(150*0.6)
$x0=[int]($strip.NoteX(28,$laneW)+1);$ymid=[int](($strip.YAtSeconds($st[0],$H)+$strip.YAtSeconds($en[0],$H))/2)
$c=Px $x0 $ymid;$cOff=Px ([int]($strip.NoteX(40,$laneW)+1)) $ymid
Check ($c[2] -gt 150 -and $c[1] -gt 150 -and $cOff[2] -lt 100) "lane: the E1 note is drawn in its pitch column over its time (rgb $($c -join ','), the E2 column at that time $($cOff -join ','))"
Check ($strip.NoteX(40,$laneW) -gt $strip.NoteX(35,$laneW) -and $strip.NoteX(35,$laneW) -gt $strip.NoteX(28,$laneW)) 'lane: higher notes are further right'
$yb=[int][math]::Round($judge-1*200/4.0*0+0);$ybeat=[int][math]::Round($judge-(1.0/3.0)*200)   # bar 3 is 3/4: a beat line at a third of the bar
$cb=Px 140 $ybeat;$cn=Px 140 ($ybeat+5)
Check ($cb[2] -ne $cn[2] -or $cb[1] -ne $cn[1]) "lane: beat lines follow the bar's own length (3/4 bar: line at 1/3; $($cb -join ',') vs $($cn -join ','))"
$strip.SetNotes($null,$null,$null,$null);Check (-not $strip.HasNotes) 'lane: notes can be cleared (back to the waveform)'
# ---------------------------------------------------------------- MusicXML (the editor's functions, without the window)
$app=[IO.File]::ReadAllText((Join-Path $root 'App\DTXChartEditor.ps1'),[Text.Encoding]::UTF8)
$ast=[Management.Automation.Language.Parser]::ParseInput($app,[ref]$null,[ref]$null)
foreach($fn in 'New-SafeXmlReaderSettings','Open-MusicXmlSafe','Read-MusicXmlParts','Select-XmlBassPart','Read-MusicXmlBassNotes','Get-XmlBassChartNotes','Get-TimelineSecondsAtBar','Get-TimelineSecondsAtBeat','ConvertTo-WaveRefNumber','ConvertFrom-WaveRefLine','ConvertTo-WaveRefLine','Read-WaveRefStore','Save-WaveRefChart','Sync-WaveRefChart','Get-WaveRefKey','Get-BgmStartSeconds','Get-RefStartSeconds','Get-BgmAdjustMs','Test-SameFileContent','Get-WaveRefPlaybackEvent','Update-RefMuteBox','Set-RefMuteFromToolbar','Set-WaveRefVolume'){
 $d=$ast.FindAll({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $fn},$true)|Select-Object -First 1
 if(-not $d){throw "missing function $fn"};. ([scriptblock]::Create($d.Extent.Text))
}
function T([string]$s){$s};function Log($m){$script:logged+=@($m)}
$script:xmlRefMaxBytes=100MB;$script:xmlRefMaxZipBytes=50MB;$script:xmlRefMaxZipEntries=5000
$script:noteNames=@('C','C#','D','D#','E','F','F#','G','G#','A','A#','B')
$hdr='<?xml version="1.0" encoding="UTF-8"?>'
function Part-List([string]$inner){"<part-list>$inner</part-list>"}
$scoreMulti=$hdr+'<score-partwise version="3.1">'+(Part-List '<score-part id="P1"><part-name>Piano</part-name><midi-instrument id="P1-I1"><midi-program>1</midi-program></midi-instrument></score-part><score-part id="P2"><part-name>Electric Bass</part-name><midi-instrument id="P2-I1"><midi-program>34</midi-program></midi-instrument></score-part><score-part id="P3"><part-name>Drumset</part-name></score-part>')+
 '<part id="P1"><measure number="1"><attributes><divisions>1</divisions><staves>2</staves><time><beats>4</beats><beat-type>4</beat-type></time><clef number="1"><sign>G</sign></clef><clef number="2"><sign>F</sign></clef></attributes><note><pitch><step>C</step><octave>4</octave></pitch><duration>4</duration></note></measure></part>'+
 '<part id="P2"><measure number="1"><attributes><divisions>2</divisions><time><beats>4</beats><beat-type>4</beat-type></time><clef><sign>F</sign><line>4</line></clef></attributes>'+
 '<note><pitch><step>E</step><octave>1</octave></pitch><duration>2</duration></note><note><pitch><step>E</step><octave>1</octave></pitch><duration>2</duration></note>'+
 '<note><rest/><duration>1</duration></note><note><pitch><step>G</step><octave>1</octave></pitch><duration>1</duration></note><note><chord/><pitch><step>B</step><octave>1</octave></pitch><duration>1</duration></note>'+
 '<note><pitch><step>A</step><alter>-1</alter><octave>1</octave></pitch><duration>2</duration><tie type="start"/></note></measure>'+
 '<measure number="2"><attributes><time><beats>3</beats><beat-type>4</beat-type></time></attributes><direction><sound tempo="90"/></direction>'+
 '<note><pitch><step>A</step><alter>-1</alter><octave>1</octave></pitch><duration>2</duration><tie type="stop"/></note><note><grace/><pitch><step>C</step><octave>2</octave></pitch></note><note><pitch><step>D</step><octave>2</octave></pitch><duration>4</duration></note></measure>'+
 '<measure number="3"><note><pitch><step>F</step><alter>1</alter><octave>2</octave></pitch><duration>6</duration></note></measure></part>'+
 '<part id="P3"><measure number="1"><attributes><divisions>1</divisions></attributes><note><unpitched><display-step>C</display-step><display-octave>5</display-octave></unpitched><duration>1</duration></note></measure></part></score-partwise>'
$px1=Join-Path $tmp 'multi.musicxml';[IO.File]::WriteAllText($px1,$scoreMulti)
$doc=Open-MusicXmlSafe $px1;$parts=@(Read-MusicXmlParts $doc);$sel=Select-XmlBassPart $parts
Check ($sel.Part -and $sel.Part.Id -eq 'P2' -and $sel.Sure) "MusicXML: piano + electric bass (program 34) + drums -> the bass part is P2 ($($sel.Why))"
$bn=Read-MusicXmlBassNotes $doc 'P2';$ns=@($bn.Notes)
$sig=($ns|ForEach-Object {'{0}:{1}:{2}:{3}' -f $_.Measure,$_.Beat,$_.Dur,$_.Midi}) -join ' '
Check ($sig -eq '0:0:1:28 0:1:1:28 0:2.5:0.5:31 0:2.5:0.5:35 0:3:2:32 1:1:2:38 2:0:3:42') "MusicXML: notes, rest, chord, tie across the bar line (merged), grace note skipped, sharps / flats ($sig)"
Check ((@($bn.Meters) -join ',') -eq '4,3,3') 'MusicXML: bar lengths 4/4, 3/4, 3/4 kept'
# chart: bar 1 starts XML measure 1 (start bar 2 here), chart BPM 120 -> 150 at beat 24 (bar 6 when bar 3 is 3/4)
$map=[pscustomobject]@{BarBeats=$barBeats;Segments=@([pscustomobject]@{Beat=0.0;Sec=0.0;Bpm=120.0},[pscustomobject]@{Beat=24.0;Sec=12.0;Bpm=150.0})}
$pl=Get-XmlBassChartNotes $bn 2 0.0 $map
$expS=@((ChartSecAtBar 2.0),(ChartSecAtBar 2.25),(ChartSecAtBar 2.625),(ChartSecAtBar 2.625),(ChartSecAtBar 2.75),(ChartSecAtBar (3+1/3)),(ChartSecAtBar 4.0))
$expE=@((ChartSecAtBar 2.25),(ChartSecAtBar 2.5),(ChartSecAtBar 2.75),(ChartSecAtBar 2.75),(ChartSecAtBar (3+1/3)),(ChartSecAtBar 4.0),(ChartSecAtBar 5.0))
$worst=0.0;for($k=0;$k -lt 7;$k++){$worst=[math]::Max($worst,[math]::Max([math]::Abs($pl.Start[$k]-$expS[$k]),[math]::Abs($pl.End[$k]-$expE[$k])))}
Check ($pl.Start.Length -eq 7 -and $worst -lt 1e-9) "MusicXML on the chart: measure i -> DTX bar (start bar + i), beat -> same fraction of the bar, the chart's 3/4 bar and BPM change (worst $worst s)"
$pl2=Get-XmlBassChartNotes $bn 2 -250.0 $map
Check ([math]::Abs($pl2.Start[0]-($expS[0]-0.25)) -lt 1e-9 -and [math]::Abs($pl2.End[6]-($expE[6]-0.25)) -lt 1e-9) 'MusicXML on the chart: the offset (-250 ms) moves every note'
$bn6=[pscustomobject]@{Notes=@([pscustomobject]@{Measure=0;Beat=0.0;Dur=4.0;Midi=40}, [pscustomobject]@{Measure=2;Beat=0.0;Dur=1.0;Midi=40});Meters=@(4.0,4.0,4.0)}
$pl6=Get-XmlBassChartNotes $bn6 38 0.0 $map
Check ($pl6.Start.Length -eq 1) 'MusicXML on the chart: notes past the last bar are left out'
Check (($pl.Name -join ',') -eq 'E1,E1,G1,B1,G#1,D2,F#2') "MusicXML: note names ($($pl.Name -join ','))"
# which part is the bass
function New-Score([string]$plist,[string]$parts){$hdr+'<score-partwise version="3.1">'+(Part-List $plist)+$parts+'</score-partwise>'}
function PNote([string]$step,[int]$oct){"<note><pitch><step>$step</step><octave>$oct</octave></pitch><duration>1</duration></note>"}
function UNote{'<note><unpitched><display-step>C</display-step><display-octave>5</display-octave></unpitched><duration>1</duration></note>'}
function Sel([string]$xml){$p=Join-Path $tmp ('s'+[guid]::NewGuid().ToString('N')+'.xml');[IO.File]::WriteAllText($p,$xml);$d=Open-MusicXmlSafe $p;return (Select-XmlBassPart @(Read-MusicXmlParts $d))}
$s=Sel (New-Score '<score-part id="P1"><part-name>Drums</part-name></score-part>' ('<part id="P1"><measure number="1"><attributes><divisions>1</divisions></attributes>'+(UNote)+'</measure></part>'))
Check ([bool]$s.Error -and $s.Error.Contains('只有鼓')) "MusicXML: drums only -> clear message"
$s=Sel (New-Score '<score-part id="P1"><part-name>Gtr</part-name></score-part><score-part id="P2"><part-name>Vox</part-name></score-part>' ('<part id="P1"><measure number="1"><attributes><divisions>1</divisions><clef><sign>G</sign></clef></attributes>'+(PNote 'E' 3)+'</measure></part><part id="P2"><measure number="1"><attributes><divisions>1</divisions><clef><sign>G</sign></clef></attributes>'+(PNote 'A' 4)+'</measure></part>'))
Check ([bool]$s.Ask) 'MusicXML: two unnamed treble parts -> the user picks'
$s=Sel (New-Score '<score-part id="P1"><part-name>Gtr</part-name></score-part><score-part id="P2"><part-name>Low</part-name></score-part>' ('<part id="P1"><measure number="1"><attributes><divisions>1</divisions><clef><sign>G</sign></clef></attributes>'+(PNote 'E' 3)+'</measure></part><part id="P2"><measure number="1"><attributes><divisions>1</divisions><clef><sign>F</sign><line>4</line></clef></attributes>'+(PNote 'A' 1)+'</measure></part>'))
Check ($s.Part -and $s.Part.Id -eq 'P2' -and -not $s.Sure) 'MusicXML: only one part in bass clef -> taken as a guess (said so)'
$s=Sel (New-Score '<score-part id="P1"><part-name>Bass Drum</part-name></score-part><score-part id="P2"><part-name>ベース</part-name></score-part>' ('<part id="P1"><measure number="1"><attributes><divisions>1</divisions></attributes>'+(PNote 'C' 2)+'</measure></part><part id="P2"><measure number="1"><attributes><divisions>1</divisions></attributes>'+(PNote 'A' 1)+'</measure></part>'))
Check ($s.Part -and $s.Part.Id -eq 'P2' -and $s.Sure) 'MusicXML: "Bass Drum" is not a bass; a Japanese name is'
$s=Sel (New-Score '<score-part id="P1"><part-name>Bass 1</part-name></score-part><score-part id="P2"><part-name>Bass 2</part-name></score-part>' ('<part id="P1"><measure number="1"><attributes><divisions>1</divisions></attributes>'+(PNote 'C' 2)+'</measure></part><part id="P2"><measure number="1"><attributes><divisions>1</divisions></attributes>'+(PNote 'A' 1)+'</measure></part>'))
Check ([bool]$s.Ask) 'MusicXML: two bass parts -> the user picks'
$s=Sel (New-Score '<score-part id="P1"><part-name>Bass</part-name></score-part>' '<part id="P1"><measure number="1"><attributes><divisions>1</divisions></attributes><note><rest/><duration>4</duration></note></measure></part>')
Check ([bool]$s.Error) 'MusicXML: no notes at all -> clear message'
# safe loading: an external entity is not read; size limits; .mxl with container.xml; score-timewise refused
$secret=Join-Path $tmp 'secret.txt';[IO.File]::WriteAllText($secret,'TOPSECRET-12345')
$xxe='<?xml version="1.0"?><!DOCTYPE score-partwise [<!ENTITY xx SYSTEM "file:///'+$secret.Replace('\','/')+'">]><score-partwise version="3.1"><part-list><score-part id="P1"><part-name>&xx;</part-name></score-part></part-list><part id="P1"><measure number="1"><attributes><divisions>1</divisions></attributes>'+(PNote 'E' 1)+'</measure></part></score-partwise>'
$pxx=Join-Path $tmp 'xxe.xml';[IO.File]::WriteAllText($pxx,$xxe)
$leak=$false;$threw=$false;try{$d=Open-MusicXmlSafe $pxx;if($d.OuterXml.Contains('TOPSECRET')){$leak=$true}}catch{$threw=$true}
Check (-not $leak) "MusicXML: an external entity in the DTD is never read ($(if($threw){'the file is refused'}else{'ignored'}))"
$script:xmlRefMaxBytes=1KB;$big=$false;try{[void](Open-MusicXmlSafe $px1)}catch{$big=$_.Exception.Message.Contains('太大')};$script:xmlRefMaxBytes=100MB
Check $big 'MusicXML: a file over the size limit is refused'
Add-Type -AssemblyName System.IO.Compression,System.IO.Compression.FileSystem
$mxl=Join-Path $tmp 'song.mxl';$zs=[IO.File]::Create($mxl);$za=New-Object IO.Compression.ZipArchive($zs,[IO.Compression.ZipArchiveMode]::Create)
foreach($ent in @(@('META-INF/container.xml','<?xml version="1.0"?><container><rootfiles><rootfile full-path="score/main.musicxml"/></rootfiles></container>'),@('other.xml','<x/>'),@('score/main.musicxml',$scoreMulti))){$e=$za.CreateEntry($ent[0]);$w=New-Object IO.StreamWriter($e.Open());$w.Write($ent[1]);$w.Dispose()}
$za.Dispose();$zs.Dispose()
$d=Open-MusicXmlSafe $mxl;$s=Select-XmlBassPart @(Read-MusicXmlParts $d)
Check ($s.Part -and $s.Part.Id -eq 'P2') '.mxl: the score named in META-INF/container.xml is read (not the first .xml)'
$script:xmlRefMaxZipBytes=100;$zb=$false;try{[void](Open-MusicXmlSafe $mxl)}catch{$zb=$true};$script:xmlRefMaxZipBytes=50MB
Check $zb '.mxl: an archive over the size limit is refused'
$ptw=Join-Path $tmp 'tw.xml';[IO.File]::WriteAllText($ptw,'<?xml version="1.0"?><score-timewise version="3.1"/>');$tw=$false;try{[void](Open-MusicXmlSafe $ptw)}catch{$tw=$true}
Check $tw 'MusicXML: score-timewise is refused with a message'
# ---------------------------------------------------------------- settings (WaveformRefs.txt) and the reference start
$rec=@{Key='c:\songs\曲 a\mstr.dtx';Active=$true;BgmVol=0.8;View=2;Items=New-Object System.Collections.ArrayList}
[void]$rec.Items.Add(@{Kind='audio';Play=$true;OffsetMs=-12.5;Vol=1.2;Mute=$true;XmlStart=1;XmlPart='';Path='D:\stems\鼓 drums (1).wav'})
[void]$rec.Items.Add(@{Kind='xml';Play=$false;OffsetMs=30;Vol=1.0;Mute=$false;XmlStart=3;XmlPart='P2';Path='D:\x\song.musicxml'})
$back=ConvertFrom-WaveRefLine (ConvertTo-WaveRefLine $rec)
Check ($back.Key -eq $rec.Key -and $back.Active -and $back.BgmVol -eq 0.8 -and $back.View -eq 2 -and $back.Items.Count -eq 2 -and $back.Items[0].Path -eq 'D:\stems\鼓 drums (1).wav' -and $back.Items[0].OffsetMs -eq -12.5 -and $back.Items[0].Mute -and $back.Items[0].Vol -eq 1.2 -and $back.Items[1].XmlPart -eq 'P2' -and $back.Items[1].XmlStart -eq 3) 'settings: one line per chart, read back exactly (paths with spaces and Chinese)'
Check ($null -eq (ConvertFrom-WaveRefLine 'garbage') -and (ConvertFrom-WaveRefLine "v1`tk`t1`tx`t9`taudio*1*abc*9*0*1**C:\a.wav").Items[0].Vol -eq 1.5) 'settings: a broken line is ignored; bad numbers fall back or are clamped'
$script:waveRefFile=Join-Path $tmp 'WaveformRefs.txt';$script:waveRefStore=$null;$script:waveRefMaxCharts=300
$status=[pscustomobject]@{Text=''};$script:waveView=0;$script:waveStrip=$null;$script:waveRefWin=$null;$script:waveRefOffsetUndo=New-Object System.Collections.ArrayList
$real=Join-Path $tmp 'ref.wav';Copy-Item $p44 $real
$chart=Join-Path $tmp 'chart.dtx';$script:file=$chart
$script:waveRefKey=$null;$script:waveRefChart=$null;Sync-WaveRefChart
$script:waveRefChart.Items.Insert(0,@{Kind='audio';Play=$true;OffsetMs=40;Vol=1.0;Mute=$false;XmlStart=1;XmlPart='';Path=$real});$script:waveRefChart.Active=$true;Save-WaveRefChart
$script:waveRefStore=$null;$script:waveRefKey=$null;$script:waveRefChart=$null;$script:waveRef=$null;Sync-WaveRefChart
Check ($script:waveRef -and $script:waveRef.Path -eq $real -and $script:waveRef.OffsetMs -eq 40) 'settings: the chart''s reference is restored when the chart is opened again'
$script:waveRef.OffsetMs=-7.5;Save-WaveRefChart;$script:waveRefStore=$null;$script:waveRefKey=$null;$script:waveRefChart=$null;$script:waveRef=$null;Sync-WaveRefChart
Check ($script:waveRef -and $script:waveRef.OffsetMs -eq -7.5 -and -not (Test-Path ($script:waveRefFile+'.tmp')) -and -not ($script:logged -match 'WAVEREF_SAVE_FAILED')) 'settings: saving again over the existing file works (changed offset read back)'
$script:file=Join-Path $tmp 'other.dtx';Sync-WaveRefChart
Check (-not $script:waveRef) 'settings: another chart has its own (none)'
Remove-Item -LiteralPath $real;$script:file=$chart;$status.Text='';Sync-WaveRefChart
Check (-not $script:waveRef -and $status.Text.Contains('找不到') -and $status.Text.Contains('ref.wav')) "settings: a remembered file that is gone -> friendly notice, back to the BGM ($($status.Text))"
# reference start = BGM start (first Channel 01 Note + #BGMADJUST) + offset; same number for drawing and playback
$script:bgmAdjustSign=1;$script:lines=@('#BPM 120','#BGMADJUST 250');$script:events=@([pscustomobject]@{Channel='01';Bar=2;Numer=1;Denom=4;Id='ZZ'})
$script:waveRef=@{Kind='audio';Play=$true;OffsetMs=-100;Vol=1.0;Mute=$false;Path=$p44};$script:waveRefKey=Get-WaveRefKey
$rs=Get-RefStartSeconds $map
Check ([math]::Abs($rs-((ChartSecAtBar 2.25)+0.25-0.1)) -lt 1e-9) "reference start = BGM Note (bar 2 1/4) + #BGMADJUST 250 ms + offset -100 ms = $([math]::Round($rs,4)) s"
function Resolve-RefAudio([string]$p){$p}
$script:waveRefAudioPath=$p44;$ev=Get-WaveRefPlaybackEvent $map
Check ($ev -and $ev.Reference -and -not $ev.Bgm -and [math]::Abs($ev.Seconds-$rs) -lt 1e-12) 'playback uses the same start as the drawing, as a reference voice (not a BGM, not a drum sample)'
$script:events=@();$script:lines=@('#BPM 120');$script:waveRef.OffsetMs=500;Check ([math]::Abs((Get-RefStartSeconds $map)-0.5) -lt 1e-12) 'no BGM: the reference starts at the chart start + offset'
$script:waveRef.Play=$false;Check ($null -eq (Get-WaveRefPlaybackEvent $map)) '只看波形: nothing is played'
$script:waveRef=@{Kind='xml';Play=$false;Path=$px1};Check ($null -eq (Get-WaveRefPlaybackEvent $map)) 'MusicXML: nothing is played'
$a1=Join-Path $tmp 'a1.bin';$a2=Join-Path $tmp 'a2.bin';$a3=Join-Path $tmp 'a3.bin';[IO.File]::WriteAllBytes($a1,[byte[]](1,2,3));[IO.File]::WriteAllBytes($a2,[byte[]](1,2,3));[IO.File]::WriteAllBytes($a3,[byte[]](1,2,4))
Check ((Test-SameFileContent $a1 $a2) -and -not (Test-SameFileContent $a1 $a3)) 'set as BGM: a same-named file in the song folder is compared by content (different = new name, never overwritten)'
# toolbar 「參考靜音」: shown only for a play-along audio reference, the same setting as the dialog, live in the engine
$script:RefMuteBox=New-Object System.Windows.Controls.CheckBox;$script:dlgUpdates=0
function Update-WaveRefDialog {Update-RefMuteBox;$script:dlgUpdates++}
$script:RefMuteBox.Add_Checked({Set-RefMuteFromToolbar $true});$script:RefMuteBox.Add_Unchecked({Set-RefMuteFromToolbar $false})
$script:waveRef=$null;Update-RefMuteBox;Check ($script:RefMuteBox.Visibility -ne 'Visible') 'ref mute button: hidden with no reference'
$script:waveRef=@{Kind='xml';Play=$false;Mute=$false;Vol=1.0;OffsetMs=0.0;Path=$px1};Update-RefMuteBox;Check ($script:RefMuteBox.Visibility -ne 'Visible') 'ref mute button: hidden for a MusicXML source (nothing is played)'
$script:waveRef=@{Kind='audio';Play=$false;Mute=$false;Vol=1.0;OffsetMs=0.0;XmlStart=1;XmlPart='';Path=$p44};$script:waveRefChart.Items.Insert(0,$script:waveRef);$script:waveRefChart.Active=$true
Update-RefMuteBox;Check ($script:RefMuteBox.Visibility -ne 'Visible') 'ref mute button: hidden when the reference only shows its waveform'
Set-WaveRefVolume 'Play' $true;Check ($script:RefMuteBox.Visibility -eq 'Visible' -and -not $script:RefMuteBox.IsChecked) 'ref mute button: shown as soon as the reference plays along'
$fakeEng=[pscustomobject]@{RefMuted=$false;RefGain=[float]1;BgmGain=[float]1};$script:playbackEngine=$fakeEng;$d0=$script:dlgUpdates
$script:RefMuteBox.IsChecked=$true
Check ([bool]$script:waveRef.Mute -and $fakeEng.RefMuted -and $script:dlgUpdates -gt $d0) 'ref mute button: ticking it mutes the reference, live in the running engine, and updates the dialog'
Check ([string]$script:waveRefStore[$script:waveRefKey] -match ('\*1\*'+[regex]::Escape([string]1)+'\*1\*')) 'ref mute button: the mute is remembered with the chart''s settings'
Set-WaveRefVolume 'RefMute' $false;Check (-not $script:RefMuteBox.IsChecked -and -not $fakeEng.RefMuted) 'ref mute button: the dialog''s mute updates the button (two-way)'
$script:waveRef.Mute=$true;$script:refMuteBoxBusy=$false;Update-RefMuteBox;Check ($script:RefMuteBox.IsChecked -and $fakeEng.RefMuted -eq $false) 'ref mute button: showing the saved state does not write back (no loop)'
$script:playbackEngine=$null;$script:waveRef.Mute=$false
Check ($app.Contains('<CheckBox x:Name="RefMuteBox" Content="參考靜音"') -and $app.Contains("'MuteAccompBox','RefMuteBox',") -and $app.Contains('$RefMuteBox.Add_Checked({UiSafe {Set-RefMuteFromToolbar $true}})') -and $app.Contains("(T ' ｜ 參考 靜音')")) 'editor: 參考靜音 next to BGM 靜音 / 伴奏靜音, wired, shown in the playing status'
Check ($app.Contains('if($refFiles.ContainsKey($f.ToLowerInvariant())){continue}')) 'editor: a reference file in the song folder is never offered as an unused sound on save'# ---------------------------------------------------------------- editor wiring and languages
Check ($app.Contains('$refEv=Get-WaveRefPlaybackEvent $map') -and $app.Contains('if($ev.Bgm -or $ev.Reference -or') -and $app.Contains('$engine.RefGain=[float]$script:waveRef.Vol')) 'editor: the reference is added to playback, kept by the BGM cut filter, its volume applied'
Check ($app.Contains('Background="Transparent"/>') -and $app.Contains('$WaveHost.Add_PreviewMouseLeftButtonDown(') -and $app.Contains('function Start-WaveRefDrag')) 'editor: Alt + drag on the waveform'
Check ($app.Contains("Join-Path `$script:appDir 'WaveformRefs.txt'") -and -not ([regex]::IsMatch($app,'WaveformRefs[^\n]*(Get-DtxSafeSavePlan|ExportLines)'))) 'editor: settings live in WaveformRefs.txt next to the editor'
Check ($app.Contains('$dp=Get-WaveDrawPath') -and $app.Contains('Sync-WaveRefChart') -and $app.Contains('try{Copy-WaveRefToSavedChart}')) 'editor: the analysis result is shown for the drawn file; Save As keeps the settings'
$blockStart=$app.IndexOf('function Show-WaveViewMenu');$blockEnd=$app.IndexOf("`nRead-WaveViewSetting`n",$blockStart);$blk=$app.Substring($blockStart,$blockEnd-$blockStart)
$texts=@([regex]::Matches($blk,"\(T '((?:[^']|'')+)'\)")|ForEach-Object {$_.Groups[1].Value.Replace("''","'")})+@([regex]::Matches($blk,'(?:Text|Content|ToolTip|Title)="([^"]*[\u3400-\u9fff][^"]*)"')|ForEach-Object {$_.Groups[1].Value})+@('參考的 MusicXML 讀取失敗：','；波形改畫 BGM。','參考檔無法解碼：','Bass（XML）')
$tip=[regex]::Match($app,'x:Name="WaveViewBtn"[^>]*ToolTip="([^"]+)"').Groups[1].Value;$texts+=$tip
$texts+=@([regex]::Match($app,'x:Name="RefMuteBox"[^>]*ToolTip="([^"]+)"').Groups[1].Value,'參考靜音',' ｜ 參考 靜音')
$texts=@($texts|Select-Object -Unique)
$rows=@{};foreach($l in $app.Split("`n")){$i=$l.IndexOf("`t");if($i -gt 0){$rows[$l.Substring(0,$i)]=$l}}
$miss=@();foreach($s in $texts){$row=$rows[$s];if(-not $row -or @($row.Split("`t")).Count -lt 4 -or @($row.Split("`t")|Where-Object {-not $_.Trim()}).Count){$miss+=$s}}
Check ($miss.Count -eq 0) "every new text has EN / JA / KO ($($texts.Count) texts)$(if($miss.Count){': missing '+($miss -join ' | ')})"
}finally{try{Remove-Item -LiteralPath $tmp -Recurse -Force}catch{}}
if($fails -eq 0){Write-Host "ALL PASSED: $count checks (reference track timing, auto-align, MusicXML bass, lane, settings, languages)";exit 0}
Write-Host "FAILED: $fails of $count";exit 1
