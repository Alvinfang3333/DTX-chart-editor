# v0.9 side lanes: BGM low-end (kick / bass) accents + tempo curve. Runs the REAL C# analysis on a
# synthetic song (120 BPM, then 130 BPM, with a kick-less break) and the REAL lane classification.
param([switch]$Pause)
$ErrorActionPreference='Stop'
if(-not (Get-Command T -CommandType Function -ErrorAction SilentlyContinue)){function T([string]$s,[string]$lang){$s}} # v0.9: UI text lookup stub (identity) for isolated tests
$root=Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$source=Join-Path $root $(if($env:DTX_EDITOR_FILE){$env:DTX_EDITOR_FILE}else{'App\DTXChartEditor.ps1'})
$script:total=0
function Check([bool]$c,[string]$t){if(-not $c){throw ('FAIL: '+$t)};$script:total++;Write-Host ('PASS: '+$t)}
$inv=[Globalization.CultureInfo]::InvariantCulture

# ---- wiring in the editor
$src=[IO.File]::ReadAllText($source)
$tokens=$null;$errs=$null
$ast=[System.Management.Automation.Language.Parser]::ParseFile($source,[ref]$tokens,[ref]$errs)
if($errs.Count -gt 0){throw 'editor has syntax errors'}
function Fn([string]$name){$m=@($ast.FindAll({param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name},$true));if($m.Count -ne 1){throw ('Expected exactly one: '+$name)};return $m[0].Extent.Text}
$upd=Fn 'Update-WaveformData'
Check ($upd.Contains('Update-BassLanes ([string]$src.Path)') -and -not $upd.Contains('Get-WavePeaksTimed')) 'waveform lane no longer computes the full envelope; it starts the BASS / tempo analysis'
Check ($upd.Contains('$script:waveStrip.SetData([float[]]@(),200.0,[double]$tEff)')) 'BGM start (#BGMADJUST / BGM Note) still aligns the lanes'
$lanes=Fn 'Update-BassLanes'
Check ($lanes.Contains('[DtxBassAnalysis]::Cached($path)') -and $lanes.Contains('[DtxBassAnalysis]::Start($path)') -and $lanes.Contains('DispatcherTimer')) 'analysis is cached and runs off the UI thread (polled by a timer)'
Check ($src.Contains('$script:waveWidth=150.0')) 'side column widened for the two lanes'
Check ((Fn 'Show-BgmTrimDialog').Contains('Get-WavePeaksTimed')) 'BGM trim window keeps its own waveform'

# ---- C# lane drawing / classification (WPF only, no NAudio)
Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase,System.Xaml
Add-Type -Path (Join-Path $root 'Modules\DtxSmoothRenderer.cs') -ReferencedAssemblies PresentationFramework,PresentationCore,WindowsBase,System.Xaml,System.Core
function Arr($v,[int]$n){return ,([double[]](@(1..$n) | ForEach-Object {$v}))}
$n=30
$chart=Arr 120.0 $n
$conf=Arr 3.0 $n
$flat=Arr 120.3 $n
Check (@([DtxWaveStrip]::ClassifyTempo($flat,$conf,$chart,0.02,2.0,5) | Where-Object {$_ -ne 0}).Count -eq 0) 'steady song on the chart BPM = nothing flagged'
$jump=[double[]]@(foreach($i in 0..($n-1)){if($i -ge 12){130.0}else{120.0}})
$c=[DtxWaveStrip]::ClassifyTempo($jump,$conf,$chart,0.02,2.0,5)
Check ($c[11] -eq 0 -and $c[12] -eq 1 -and $c[29] -eq 1) 'lasting change to 130 BPM = suspected tempo change from its first window'
$blip=[double[]]@(foreach($i in 0..($n-1)){if($i -eq 7 -or $i -eq 8){96.0}else{120.0}})
$c=[DtxWaveStrip]::ClassifyTempo($blip,$conf,$chart,0.02,2.0,5)
Check ($c[7] -eq 2 -and $c[8] -eq 2 -and @($c | Where-Object {$_ -eq 1}).Count -eq 0) 'two odd windows (e.g. a quiet bridge) = faded, not a tempo change'
$low=[double[]]$conf.Clone();for($i=12;$i -lt $n;$i++){$low[$i]=1.7}
$c=[DtxWaveStrip]::ClassifyTempo($jump,$low,$chart,0.02,2.0,5)
Check (@($c[12..29] | Where-Object {$_ -ne 2}).Count -eq 0) 'no clear beat (low confidence) = faded, never orange'
$wob=[double[]]@(foreach($i in 0..($n-1)){if($i -ge 12){if($i%2){130.0}else{110.0}}else{120.0}})
Check (@([DtxWaveStrip]::ClassifyTempo($wob,$conf,$chart,0.02,2.0,5) | Where-Object {$_ -eq 1}).Count -eq 0) 'jumping between values = unstable (faded), not a steady new tempo'
Check ([math]::Abs([DtxWaveStrip]::FoldToChart(60.1,120)-120.2) -lt 1e-9 -and [math]::Abs([DtxWaveStrip]::FoldToChart(241,120)-120.5) -lt 1e-9 -and [DtxWaveStrip]::FoldToChart(130,120) -eq 130) 'half / double time folded to the chart BPM'
$strip=New-Object DtxWaveStrip
$strip.SetTempo([double[]]@(0,4,8,12,16,20,24,28,32,36,40,44,48,52,56,60,64,68,72,76,80,84,88,92,96,100,104,108,112,116,120,124,128,132,136,140,144,148,152,156,160),[double[]]@(0),[double[]]@(0),[double[]]@(120))
$strip.SetData([float[]]@(),200.0,1.0)   # BGM starts 1 s into the chart
$ts=[double[]]@(foreach($i in 0..($n-1)){5.0+$i})
$strip.SetBass([double[]]@(0.5,1.0),[float[]]@(1,0.5),$ts,$jump,$conf)
$sb=@($strip.SuspectBars())
Check ($strip.AccentCount -eq 2 -and $strip.TempoCount -eq $n -and $sb.Count -eq 1 -and [math]::Abs($sb[0]-9.0) -lt 1e-6) 'suspect start reported at the right bar (audio 17 s + 1 s offset = bar 9 at 120 BPM)'

# ---- C# analysis (needs NAudio, like playback)
$dll=Join-Path $root 'Lib\NAudio.dll'
if(-not (Test-Path -LiteralPath $dll)){Write-Host 'INFO: Lib\NAudio.dll missing - analysis checks skipped';Write-Host ('ALL PASSED: '+$script:total+' checks');exit 0}
Add-Type -Path $dll
Add-Type -Path (Join-Path $root 'Modules\DtxPlaybackEngine.cs') -ReferencedAssemblies @($dll,'System.dll','System.Core.dll')
Add-Type -TypeDefinition @'
public static class TempoLaneSynth {
    // kick (pitch-dropping sine) on every beat + hi-hat noise on every 8th; tempo a -> b at switchSec; no kick in [gapFrom, gapTo)
    public static float[] Make(int rate, double seconds, double a, double b, double switchSec, double gapFrom, double gapTo, out int kicks) {
        int len = (int)(rate * seconds); float[] x = new float[len]; var rnd = new System.Random(7); kicks = 0;
        double t = 0.5; int beat = 0;
        while (t < seconds - 0.5) {
            double bpm = t < switchSec ? a : b, p = 60.0 / bpm;
            if (!(t >= gapFrom && t < gapTo)) {
                kicks++;
                double amp = beat % 4 == 0 ? 0.9 : 0.6; int s = (int)(t * rate);
                for (int i = 0; i < (int)(0.15 * rate) && s + i < len; i++) { double tt = i / (double)rate; x[s + i] += (float)(amp * System.Math.Sin(2 * System.Math.PI * (55 + 60 * System.Math.Exp(-tt * 30)) * tt) * System.Math.Exp(-tt * 18)); }
            }
            foreach (double h in new double[] { t, t + p / 2 }) { int s = (int)(h * rate); for (int i = 0; i < (int)(0.03 * rate) && s + i < len; i++) x[s + i] += (float)(0.15 * (rnd.NextDouble() * 2 - 1) * System.Math.Exp(-i / (double)rate * 120)); }
            t += p; beat++;
        }
        return x;
    }
}
'@
$k=0
$x=[TempoLaneSynth]::Make(44100,90.0,120.0,130.0,45.0,30.0,36.0,[ref]$k)
$r=[DtxBassAnalysis]::AnalyseSamples($x,44100,$null)
Check ([math]::Abs($r.AccentSec.Length-$k) -le [math]::Ceiling($k*0.03)) ('accents = kicks only, hi-hats ignored ('+$r.AccentSec.Length+' accents, '+$k+' kicks)')
Check (@($r.AccentSec[0..5] | Where-Object {$v=($_-0.5)/0.5;[math]::Abs($v-[math]::Round($v))*500 -gt 12}).Count -eq 0) 'accent times land on the kicks (within 12 ms)'
$mid=@($r.AccentSec | Where-Object {$_ -ge 20 -and $_ -lt 29.9})
Check ($mid.Count -ge 15 -and @($mid | Where-Object {$v=($_-0.5)/0.5;[math]::Abs($v-[math]::Round($v))*500 -gt 12}).Count -eq 0) 'accents 20-30 s into the song still on the kicks (no frame-rate drift: 44100 / 220 is not 200)'
Check ([math]::Abs($r.GlobalBpm-120) -lt 1.0 -or [math]::Abs($r.GlobalBpm-130) -lt 1.0) ('whole-song tempo found ('+$r.GlobalBpm+')')
$early=@(for($i=0;$i -lt $r.TempoSec.Length;$i++){if($r.TempoSec[$i] -le 24){$r.TempoBpm[$i]}})
$late=@(for($i=0;$i -lt $r.TempoSec.Length;$i++){if($r.TempoSec[$i] -ge 52){$r.TempoBpm[$i]}})
Check ($early.Count -gt 10 -and @($early | Where-Object {[math]::Abs($_-120) -gt 1.2}).Count -eq 0) 'tempo curve: 120 BPM part read as 120 (+-1.2)'
Check ($late.Count -gt 10 -and @($late | Where-Object {[math]::Abs($_-130) -gt 1.3}).Count -eq 0) 'tempo curve: 130 BPM part read as 130 (+-1.3)'
$c2=[DtxWaveStrip]::ClassifyTempo($r.TempoBpm,$r.TempoConf,(Arr 120.0 $r.TempoSec.Length),0.02,2.0,5)
$firstSus=-1;for($i=0;$i -lt $c2.Length;$i++){if($c2[$i] -eq 1){$firstSus=$i;break}}
Check ($firstSus -ge 0 -and [math]::Abs($r.TempoSec[$firstSus]-45) -le 6 -and @($c2[0..([math]::Max(0,$firstSus-1))] | Where-Object {$_ -eq 1}).Count -eq 0) ('change flagged near 45 s (first orange window at '+$r.TempoSec[$firstSus]+' s), nothing before it')
# ---- background job + cache per file
$tmp=Join-Path ([IO.Path]::GetTempPath()) ('tempolane_'+[guid]::NewGuid().ToString('N')+'.wav')
try{
 $wf=New-Object NAudio.Wave.WaveFormat(22050,16,1)
 $y=[TempoLaneSynth]::Make(22050,20.0,120.0,120.0,99.0,99.0,99.0,[ref]$k)
 $w=New-Object NAudio.Wave.WaveFileWriter($tmp,$wf);$w.WriteSamples($y,0,$y.Length);$w.Dispose()
 Check ($null -eq [DtxBassAnalysis]::Cached($tmp)) 'nothing cached before the first analysis'
 $job=[DtxBassAnalysis]::Start($tmp);$sw=[Diagnostics.Stopwatch]::StartNew()
 while(-not $job.Done -and $sw.ElapsedMilliseconds -lt 30000){Start-Sleep -Milliseconds 50}
 Check ($job.Done -and -not $job.Error -and $job.Result.AccentSec.Length -gt 30) ('background job finishes ('+$sw.ElapsedMilliseconds+' ms)')
 $tail=@($job.Result.AccentSec | Where-Object {$_ -ge 15})
 Check ($tail.Count -ge 6 -and @($tail | Where-Object {$v=($_-0.5)/0.25;[math]::Abs($v-[math]::Round($v))*250 -gt 12}).Count -eq 0) '22.05 kHz file: accents at 15-20 s still on the beat grid (no drift)'
 Check ([object]::ReferenceEquals([DtxBassAnalysis]::Cached($tmp),$job.Result)) 'same file = cached result reused'
 [IO.File]::SetLastWriteTimeUtc($tmp,[DateTime]::UtcNow.AddMinutes(5))
 Check ($null -eq [DtxBassAnalysis]::Cached($tmp)) 'file changed = analysed again'
}finally{try{[IO.File]::Delete($tmp)}catch{}}
$bad=[DtxBassAnalysis]::Start((Join-Path ([IO.Path]::GetTempPath()) 'no_such_file_tempolane.wav'))
$sw=[Diagnostics.Stopwatch]::StartNew();while(-not $bad.Done -and $sw.ElapsedMilliseconds -lt 5000){Start-Sleep -Milliseconds 20}
Check ($bad.Done -and $bad.Error) 'missing / unreadable file = error message, no crash'
Write-Host ('ALL PASSED: '+$script:total+' checks') -ForegroundColor Green
if($Pause){Read-Host 'Press Enter'}
