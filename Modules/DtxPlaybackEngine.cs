// DTX Chart Editor v0.4.0 test audio module. NAudio 1.10 (.NET Framework).
// One PCM sample timeline; no DispatcherTimer note triggering.
using System;
using System.IO;
using System.Linq;
using System.Collections.Generic;
using System.Threading;
using System.Diagnostics;
using NAudio.Wave;
using NAudio.Wave.SampleProviders;

// Waveform envelope for the side strip: one absolute-peak value per bucket (read-only analysis).
public sealed class DtxWavePeaks {
    public float[] Peaks = new float[0];
    public double PerSecond = 200.0;
    public double Seconds;
    public static DtxWavePeaks Compute(string path, int perSecond) {
        if (perSecond < 20 || perSecond > 2000) throw new ArgumentOutOfRangeException("perSecond");
        var list = new List<float>();
        var result = new DtxWavePeaks();
        using (var reader = new AudioFileReader(path)) {
            int ch = reader.WaveFormat.Channels, rate = reader.WaveFormat.SampleRate;
            if (ch < 1 || rate < 8000) throw new InvalidDataException("Unsupported audio format: " + path);
            int bucket = Math.Max(1, rate / perSecond);
            result.PerSecond = rate / (double)bucket;
            var buffer = new float[bucket * ch * 64];
            int inBucket = 0, read; float current = 0f; long frames = 0;
            while ((read = reader.Read(buffer, 0, buffer.Length)) > 0) {
                for (int i = 0; i + ch <= read; i += ch) {
                    float m = 0f;
                    for (int c = 0; c < ch; c++) { float a = Math.Abs(buffer[i + c]); if (a > m) m = a; }
                    if (m > current) current = m;
                    frames++;
                    if (++inBucket >= bucket) { list.Add(current); current = 0f; inBucket = 0; }
                }
                if (frames > (long)rate * 3600) throw new InvalidDataException("Audio longer than one hour: " + path);
            }
            if (inBucket > 0) list.Add(current);
            result.Seconds = frames / (double)rate;
        }
        result.Peaks = list.ToArray();
        return result;
    }
}
public sealed class DtxPlaybackEvent {
    public double Seconds { get; set; }
    public string Path { get; set; }
    public float Gain { get; set; }
    public bool Bgm { get; set; }
}
public sealed class DtxPlaybackEngine : IDisposable {
    private WaveOutEvent output;
    private DtxTimelineSource source;
    private double startSeconds;
    private double lastAudibleSeconds;
    private bool haveDeviceClock;
    private volatile string playbackError = "";
    private readonly object positionGate = new object();
    public bool BgmMuted { get { return source != null && source.BgmMuted; } set { if (source != null) source.BgmMuted=value; } }
    // Use the OUTPUT DEVICE cursor, not samples already rendered into the ahead-of-time buffer.
    // WaveOutEvent.GetPosition() returns the device-reported byte position for this playback stream.
    public double PositionSeconds {
        get {
            lock(positionGate) {
                if (source == null) return 0;
                double generated = source.PositionSeconds;
                if (output == null) return generated;
                try {
                    long bytes = output.GetPosition();
                    int bytesPerSecond = output.OutputWaveFormat.AverageBytesPerSecond;
                    if (bytesPerSecond <= 0 || bytes < 0) throw new InvalidOperationException("Invalid audio device clock");
                    double played = startSeconds + bytes / (double)bytesPerSecond;
                    // Never allow the device clock to outrun data that has actually been generated.
                    played = Math.Min(played, generated);
                    // Some waveOut drivers stop advancing the reported hardware cursor
                    // even when sample generation continues.  Avoid freezing chart motion.
                    // A 750ms discrepancy is far larger than our nominal queued latency.
                    if (output.PlaybackState == PlaybackState.Playing && generated - played > 0.75) {
                        haveDeviceClock = false;
                        lastAudibleSeconds = Math.Max(lastAudibleSeconds, Math.Max(startSeconds, generated - 0.18));
                        return lastAudibleSeconds;
                    }
                    if (!haveDeviceClock) { lastAudibleSeconds = Math.Max(lastAudibleSeconds, played); haveDeviceClock = true; }
                    else lastAudibleSeconds = Math.Max(lastAudibleSeconds, played);
                    return lastAudibleSeconds;
                } catch {
                    // Fallback is explicitly estimated; exposes this in DeviceClockActive.
                    haveDeviceClock = false;
                    double estimated = Math.Max(startSeconds, generated - 0.09);
                    lastAudibleSeconds = Math.Max(lastAudibleSeconds, estimated);
                    return lastAudibleSeconds;
                }
            }
        }
    }
    public bool DeviceClockActive { get { lock(positionGate) { return haveDeviceClock; } } }
    public double QueuedAheadMs {
        get {
            lock(positionGate) {
                if (source == null) return 0;
                return Math.Max(0, (source.PositionSeconds - PositionSeconds) * 1000.0);
            }
        }
    }
    public double EndSeconds { get { return source == null ? 0 : source.EndSeconds; } }
    public double BgmEndSeconds { get { return source == null ? 0 : source.BgmEndSeconds; } }
    // Called after Load, before Play. The sample source emits silence until this exact target.
    public void ConfigureEndSeconds(double seconds) {
        if(source == null || output == null) throw new InvalidOperationException("Playback has not been loaded");
        if(output.PlaybackState != PlaybackState.Stopped) throw new InvalidOperationException("Playback end may only be configured before Play");
        source.SetEndSeconds(seconds);
    }
    // Live BGM cut: silence before head, linear fade-in after head; full level up to tail, linear fade-out AFTER tail, then silence (chart time, seconds).
    // tailSeconds < 0 = no tail cut. Call after Load, before Play.
    public void ConfigureBgmEnvelope(double headSeconds,double tailSeconds,double fadeInSeconds,double fadeOutSeconds) {
        if(source == null) throw new InvalidOperationException("Playback has not been loaded");
        source.SetBgmEnvelope(headSeconds,tailSeconds,fadeInSeconds,fadeOutSeconds);
    }
    public double GeneratedSeconds { get { return source == null ? 0 : source.PositionSeconds; } }
    public long AudioReadCount { get { return source == null ? 0 : source.AudioReadCount; } }
    public double MaxAudioReadMs { get { return source == null ? 0 : source.MaxAudioReadMs; } }
    public long AudioReadErrors { get { return source == null ? 0 : source.AudioReadErrors; } }
    public string LastReadError { get { return source == null ? "" : source.LastReadError; } }
    public string PlaybackError { get { return playbackError; } }
    // Long BGM files are streamed, not decoded into a large float[] on every playback.
    public int StreamingBgmCount { get { return source == null ? 0 : source.StreamingBgmCount; } }
    public bool IsPlaying { get { return output != null && output.PlaybackState == PlaybackState.Playing; } }
    public void Load(IList<DtxPlaybackEvent> events, double startSeconds) {
        Stop();
        lock(positionGate) {
            this.startSeconds=startSeconds;
            this.lastAudibleSeconds=startSeconds;
            this.haveDeviceClock=false;
        }
        playbackError="";
        source=new DtxTimelineSource(events,startSeconds);
        try {
            output=new WaveOutEvent();
            // The previous 90ms / 3 buffers allowed only about 30ms for each
            // full WPF + NAudio render/decoder cycle, increasing underrun risk.
            output.DesiredLatency=180;
            output.NumberOfBuffers=3;
            output.Init(new SampleToWaveProvider(source));
            output.PlaybackStopped += (sender, args) => {
                if (args.Exception != null) playbackError = args.Exception.ToString();
            };
        } catch { Stop(); throw; }
    }
    public void Play() { if(output!=null) output.Play(); }
    public void Pause() { if(output!=null) output.Pause(); }
    public void Stop() {
        if(output!=null) { output.Stop(); output.Dispose(); output=null; }
        var previous=source;
        source=null;
        if(previous!=null) previous.Dispose();
        lock(positionGate) { haveDeviceClock=false; }
    }
    public void Dispose() { Stop(); }
}
// WAV/OGG source for percussive hits is still cached in memory for precise note timing.
// A long BGM is streamed via ISampleProvider to avoid 100s of MB of float arrays and GC pauses.
internal sealed class DtxTimelineSource : ISampleProvider, IDisposable {
    private const int Rate=44100;
    private readonly object gate = new object();
    private readonly Dictionary<string,float[]> files=new Dictionary<string,float[]>(StringComparer.OrdinalIgnoreCase);
    private readonly List<Note> notes=new List<Note>();
    private readonly List<Voice> voices=new List<Voice>();
    private readonly List<BgmVoice> bgmVoices=new List<BgmVoice>();
    private long frame; private int next; private long lastFrame, bgmEndFrame;
    // Published once per audio callback; the WPF render thread MUST NOT lock
    // the decoder's audio callback gate when reading its position.
    private long publishedFrame;
    private long audioReadCount, maxReadTicks, audioReadErrors;
    private volatile string lastReadError = "";
    internal long AudioReadCount { get { return Interlocked.Read(ref audioReadCount); } }
    internal double MaxAudioReadMs { get { return Interlocked.Read(ref maxReadTicks)*1000.0/Stopwatch.Frequency; } }
    internal long AudioReadErrors { get { return Interlocked.Read(ref audioReadErrors); } }
    internal string LastReadError { get { return lastReadError; } }
    private volatile bool muted;
    private bool disposed;
    internal bool BgmMuted { get {return muted;} set {muted=value;} }
    internal double PositionSeconds { get { return Interlocked.Read(ref publishedFrame)/(double)Rate; } }
    internal double EndSeconds { get { return Interlocked.Read(ref lastFrame)/(double)Rate; } }
    internal double BgmEndSeconds { get { return bgmEndFrame/(double)Rate; } }
    internal void SetEndSeconds(double seconds) {
        if(Double.IsNaN(seconds) || Double.IsInfinity(seconds) || seconds<0 || seconds>21660)
            throw new ArgumentOutOfRangeException("seconds", "Invalid playback end");
        lock(gate) {
            if(disposed) throw new ObjectDisposedException("DtxTimelineSource");
            long target=(long)Math.Ceiling(seconds*Rate);
            if(target<=frame) throw new InvalidOperationException("Playback end must be later than start");
            Interlocked.Exchange(ref lastFrame,target);
        }
    }
    internal int StreamingBgmCount { get { return bgmVoices.Count; } }
    private bool envOn; private long envHead, envTail=long.MaxValue, envFi, envFo;
    internal void SetBgmEnvelope(double head,double tail,double fadeIn,double fadeOut) {
        lock(gate) {
            envHead=Math.Max(0L,(long)Math.Round(head*Rate));
            envTail=tail<0 ? long.MaxValue : (long)Math.Round(tail*Rate);
            envFi=Math.Max(0L,(long)Math.Round(Math.Min(5.0,Math.Max(0.0,fadeIn))*Rate));
            envFo=Math.Max(0L,(long)Math.Round(Math.Min(5.0,Math.Max(0.0,fadeOut))*Rate));
            envOn=true;
        }
    }
    private float EnvGain(long f) {
        if(f<envHead) return 0f;
        double g=1.0;
        if(envFi>0 && f-envHead<envFi) g=(double)(f-envHead)/envFi;
        if(f>=envTail) { if(f-envTail>=envFo) return 0f; double h=1.0-(double)(f-envTail)/envFo; if(h<g) g=h; }
        return (float)g;
    }
    public WaveFormat WaveFormat { get { return WaveFormat.CreateIeeeFloatWaveFormat(Rate,2); } }
    private sealed class Note { internal long Frame; internal string Path; internal float Gain; }
    private sealed class Voice { internal float[] Data; internal int Index; internal float Gain; }
    private sealed class BgmVoice : IDisposable {
        internal readonly long StartFrame, EndFrame;
        internal readonly float Gain;
        internal readonly AudioFileReader Reader;
        internal readonly ISampleProvider Provider;
        internal readonly float[] Buffer = new float[16384];
        internal bool Ended;
        internal BgmVoice(string path, long startFrame, float gain, long currentFrame) {
            Reader=new AudioFileReader(path);
            try {
                double seconds=Reader.TotalTime.TotalSeconds;
                if(double.IsNaN(seconds) || double.IsInfinity(seconds) || seconds<=0 || seconds>21600)
                    throw new InvalidDataException("Invalid BGM length: "+path);
                StartFrame=startFrame;
                EndFrame=checked(startFrame+(long)Math.Ceiling(seconds*Rate));
                Gain=gain;
                // Seeking the file before wrapping the sample provider ensures the resampler
                // starts at the correct offset when playback begins in the middle of a song.
                if(currentFrame>startFrame) {
                    double seek=Math.Min(seconds,(currentFrame-startFrame)/(double)Rate);
                    Reader.CurrentTime=TimeSpan.FromSeconds(seek);
                }
                ISampleProvider provider=Reader;
                if(provider.WaveFormat.Channels==1) provider=new MonoToStereoSampleProvider(provider);
                else if(provider.WaveFormat.Channels!=2) throw new InvalidDataException("BGM must be mono/stereo: "+path);
                if(provider.WaveFormat.SampleRate!=Rate) provider=new WdlResamplingSampleProvider(provider,Rate);
                Provider=provider;
            } catch { Reader.Dispose(); throw; }
        }
        public void Dispose() { Reader.Dispose(); }
    }
    internal DtxTimelineSource(IList<DtxPlaybackEvent> events, double startSeconds) {
        if(events==null) throw new ArgumentNullException("events");
        if(double.IsNaN(startSeconds) || double.IsInfinity(startSeconds) || startSeconds<0)
            throw new ArgumentOutOfRangeException("startSeconds");
        frame=(long)Math.Round(startSeconds*Rate);
        Interlocked.Exchange(ref publishedFrame,frame);
        try {
            foreach(var ev in events) {
                if(ev==null || String.IsNullOrWhiteSpace(ev.Path) || double.IsNaN(ev.Seconds) ||
                   double.IsInfinity(ev.Seconds) || ev.Seconds<0) continue;
                if(!File.Exists(ev.Path)) continue;
                long start=(long)Math.Round(ev.Seconds*Rate);
                float gain=Math.Max(0,Math.Min(2,ev.Gain));
                if(ev.Bgm) {
                    var bgm=new BgmVoice(ev.Path,start,gain,frame);
                    lastFrame=Math.Max(lastFrame,bgm.EndFrame);
                    bgmEndFrame=Math.Max(bgmEndFrame,bgm.EndFrame);
                    if(bgm.EndFrame<=frame) bgm.Dispose();
                    else bgmVoices.Add(bgm);
                    continue;
                }
                if(!files.ContainsKey(ev.Path)) files.Add(ev.Path,ReadFile(ev.Path));
                var n=new Note {Frame=start,Path=ev.Path,Gain=gain};
                notes.Add(n);
                lastFrame=Math.Max(lastFrame,n.Frame+files[ev.Path].Length/2);
            }
            notes.Sort((a,b)=>a.Frame.CompareTo(b.Frame));
            while(next<notes.Count && notes[next].Frame<frame) {
                var n=notes[next++];
                long offset=(frame-n.Frame)*2;
                if(offset>=0 && offset<files[n.Path].Length)
                    voices.Add(new Voice {Data=files[n.Path],Index=(int)offset,Gain=n.Gain});
            }
        } catch { Dispose(); throw; }
    }
    // Decoded short sounds are kept between loads (loop restarts), keyed by path + size + write time,
    // so a changed file is always re-read. Bounded so memory cannot grow without limit.
    private static readonly Dictionary<string,float[]> sampleCache=new Dictionary<string,float[]>(StringComparer.OrdinalIgnoreCase);
    private static long sampleCacheFloats;
    private static float[] ReadFile(string path) {
        string key;
        try { var fi=new FileInfo(path); key=path+"|"+fi.Length+"|"+fi.LastWriteTimeUtc.Ticks; } catch { return ReadFileUncached(path); }
        lock(sampleCache) { float[] hit; if(sampleCache.TryGetValue(key,out hit)) return hit; }
        float[] data=ReadFileUncached(path);
        lock(sampleCache) {
            if(sampleCacheFloats+data.Length>Rate*2L*600) { sampleCache.Clear(); sampleCacheFloats=0; }
            if(!sampleCache.ContainsKey(key)) { sampleCache[key]=data; sampleCacheFloats+=data.Length; }
        }
        return data;
    }
    private static float[] ReadFileUncached(string path) {
        using(var reader=new AudioFileReader(path)) {
            ISampleProvider provider=reader;
            if(provider.WaveFormat.Channels==1) provider=new MonoToStereoSampleProvider(provider);
            else if(provider.WaveFormat.Channels!=2) throw new InvalidDataException("僅支援 mono/stereo: "+path);
            if(provider.WaveFormat.SampleRate!=Rate) provider=new WdlResamplingSampleProvider(provider,Rate);
            const int maxSamples=Rate*2*240;
            var samples=new List<float>(); var buf=new float[8192]; int n;
            while((n=provider.Read(buf,0,buf.Length))>0) {
                if(samples.Count+n>maxSamples) throw new InvalidDataException("非 BGM 音效超過 240 秒："+path);
                for(int i=0;i<n;i++) samples.Add(buf[i]);
            }
            return samples.ToArray();
        }
    }
    private static float LimitPeak(float sample) {
        const float threshold = 0.92f;
        float magnitude=Math.Abs(sample);
        if(magnitude<=threshold) return sample;
        double limited=threshold+(1.0-threshold)*(1.0-Math.Exp(-(magnitude-threshold)/(1.0-threshold)));
        return sample<0 ? -(float)limited : (float)limited;
    }
    public int Read(float[] buffer,int offset,int count) {
        if(count%2!=0) throw new ArgumentException("Stereo aligned buffer required");
        long started=Stopwatch.GetTimestamp();
        try {
        lock(gate) {
            if(disposed || frame>=lastFrame) return 0;
            int frames=(int)Math.Min((long)(count/2),lastFrame-frame);
            int resultSamples=frames*2;
            Array.Clear(buffer,offset,count);
            long blockStart=frame;
            int end=offset+resultSamples;
            // Short drum samples are mixed with sample-accurate scheduling.
            for(int p=offset;p<end;p+=2,frame++) {
                while(next<notes.Count && notes[next].Frame<=frame) {
                    var n=notes[next++];
                    voices.Add(new Voice {Data=files[n.Path],Index=0,Gain=n.Gain});
                }
                float left=0,right=0;
                for(int j=voices.Count-1;j>=0;j--) {
                    var v=voices[j];
                    left+=v.Data[v.Index]*v.Gain;right+=v.Data[v.Index+1]*v.Gain;
                    v.Index+=2;
                    if(v.Index+1>=v.Data.Length) voices.RemoveAt(j);
                }
                buffer[p]=left;buffer[p+1]=right;
            }
            // Each BGM sample stream is read once per audio buffer rather than once
            // per rendered audio frame. Muting never skips reading (clock stays synced).
            foreach(var bgm in bgmVoices) {
                if(bgm.Ended) continue;
                long first=Math.Max(blockStart,bgm.StartFrame);
                long last=Math.Min(blockStart+frames,bgm.EndFrame);
                if(first>=last) continue;
                int destination=offset+(int)(first-blockStart)*2;
                int baseDest=destination;
                int remaining=(int)(last-first)*2;
                while(remaining>0) {
                    int request=Math.Min(bgm.Buffer.Length,remaining);
                    int read=bgm.Provider.Read(bgm.Buffer,0,request);
                    if(read<=0) { bgm.Ended=true; break; }
                    read-=read%2;
                    if(read<=0) { bgm.Ended=true; break; }
                    if(!muted) {
                        if(!envOn) for(int i=0;i<read;i++) buffer[destination+i]+=bgm.Buffer[i]*bgm.Gain;
                        else {
                            long fr0=first+(destination-baseDest)/2;
                            for(int i=0;i<read;i++) buffer[destination+i]+=bgm.Buffer[i]*bgm.Gain*EnvGain(fr0+i/2);
                        }
                    }
                    destination+=read; remaining-=read;
                }
            }
            for(int p=offset;p<end;p++) buffer[p]=LimitPeak(buffer[p]);
            Interlocked.Exchange(ref publishedFrame,frame);
            return resultSamples;
        }
        } catch (Exception ex) {
            Interlocked.Increment(ref audioReadErrors);
            lastReadError=ex.GetType().Name+": "+ex.Message;
            throw;
        } finally {
            Interlocked.Exchange(ref publishedFrame,frame);
            Interlocked.Increment(ref audioReadCount);
            long ticks=Stopwatch.GetTimestamp()-started;
            long old;
            do {
                old=Interlocked.Read(ref maxReadTicks);
                if(ticks<=old) break;
            } while(Interlocked.CompareExchange(ref maxReadTicks,ticks,old)!=old);
        }
    }
    public void Dispose() {
        lock(gate) {
            if(disposed) return;
            disposed=true;
            foreach(var bgm in bgmVoices) bgm.Dispose();
            bgmVoices.Clear();
            voices.Clear(); notes.Clear(); files.Clear();
        }
    }
}

// ---- v0.9: side lane = low-end (kick / bass) accents + local tempo curve of the BGM. Read-only analysis.
// Low-pass ~150 Hz (4th-order Butterworth) -> 5 ms RMS frames -> log envelope -> onset strength.
// Accents = local peaks of that onset. Tempo = comb fit of the onset on sliding windows (same method
// as the BPM diagnosis), so a quiet / sparse passage shows up as LOW CONFIDENCE, not as a tempo change.
public sealed class DtxBassResult {
    public double Seconds;
    public double FrameRate = 200.0;
    public float[] Onset = new float[0];
    public double[] AccentSec = new double[0];
    public float[] AccentStrength = new float[0];
    public double GlobalBpm, GlobalConfidence;
    public double[] TempoSec = new double[0];
    public double[] TempoBpm = new double[0];
    public double[] TempoConf = new double[0];
    public float[] Flux = new float[0];   // full-band onset (for tempo + XML alignment)
    public double FluxDt = 0.005;
}
public sealed class DtxBassJob {
    public volatile bool Done;
    public volatile string Progress = "";
    public string Error = "";
    public string Key = "";
    public DtxBassResult Result;
}
public static class DtxBassAnalysis {
    public const double LowPassHz = 150.0;
    public const double FrameRate = 200.0;
    public static double WindowSec = 10.0, HopSec = 1.0;
    private static readonly Dictionary<string, DtxBassResult> cache = new Dictionary<string, DtxBassResult>();

    // Same file (path + size + modified time) = same analysis; computed once per editor session.
    public static string CacheKey(string path) {
        var fi = new FileInfo(path);
        return fi.FullName.ToLowerInvariant() + "|" + fi.Length + "|" + fi.LastWriteTimeUtc.Ticks;
    }
    public static DtxBassResult Cached(string path) {
        string k; try { k = CacheKey(path); } catch { return null; }
        lock (cache) { DtxBassResult r; return cache.TryGetValue(k, out r) ? r : null; }
    }
    public static DtxBassJob Start(string path) {
        var job = new DtxBassJob();
        try { job.Key = CacheKey(path); } catch { job.Key = path; }
        var th = new Thread(delegate() {
            try {
                DtxBassResult r = Analyse(path, job);
                lock (cache) { cache[job.Key] = r; }
                job.Result = r;
            } catch (Exception ex) { job.Error = ex.Message; }
            job.Done = true;
        });
        th.IsBackground = true;
        th.Priority = ThreadPriority.BelowNormal;
        th.Start();
        return job;
    }
    public static DtxBassResult Analyse(string path, DtxBassJob job) {
        if (job != null) job.Progress = "decode";
        float[] mono; int rate;
        using (var reader = new AudioFileReader(path)) {
            int ch = reader.WaveFormat.Channels; rate = reader.WaveFormat.SampleRate;
            if (ch < 1 || rate < 8000) throw new InvalidDataException("Unsupported audio format: " + path);
            var list = new List<float>(rate * 240);
            var buf = new float[rate * ch];
            int read;
            while ((read = reader.Read(buf, 0, buf.Length)) > 0) {
                for (int i = 0; i + ch <= read; i += ch) {
                    float s = 0f; for (int c = 0; c < ch; c++) s += buf[i + c];
                    list.Add(s / ch);
                }
                if (list.Count > (long)rate * 3600) throw new InvalidDataException("Audio longer than one hour: " + path);
            }
            mono = list.ToArray();
        }
        return AnalyseSamples(mono, rate, job);
    }

    private static void Biquad(float[] x, double fs, double f0, double q) {
        double w0 = 2.0 * Math.PI * f0 / fs, cw = Math.Cos(w0), alpha = Math.Sin(w0) / (2.0 * q);
        double a0 = 1.0 + alpha;
        double b0 = (1.0 - cw) / 2.0 / a0, b1 = (1.0 - cw) / a0, b2 = b0, a1 = -2.0 * cw / a0, a2 = (1.0 - alpha) / a0;
        double x1 = 0, x2 = 0, y1 = 0, y2 = 0;
        for (int i = 0; i < x.Length; i++) {
            double xi = x[i];
            double y = b0 * xi + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2;
            x2 = x1; x1 = xi; y2 = y1; y1 = y;
            x[i] = (float)y;
        }
    }

    public static DtxBassResult AnalyseSamples(float[] samples, int rate, DtxBassJob job) {
        var r = new DtxBassResult();
        r.Seconds = samples.Length / (double)rate;
        if (job != null) job.Progress = "lowpass";
        float[] x = (float[])samples.Clone();
        Biquad(x, rate, LowPassHz, 0.5412);   // 4th-order Butterworth = two 2nd-order stages
        Biquad(x, rate, LowPassHz, 1.3066);
        int hop = Math.Max(1, (int)Math.Round(rate / FrameRate));
        double fps = rate / (double)hop;   // real frame rate: 44100 / 220 = 200.45, not 200 (else times drift 0.23 %)
        r.FrameRate = fps;
        int n = x.Length / hop;
        if (n < 400) return r;   // < 2 s: nothing to show
        // RMS over a 25 ms window (longer than one period of a 40 Hz tone, so the envelope does not ripple)
        double[] sq = new double[x.Length + 1];
        for (int i = 0; i < x.Length; i++) sq[i + 1] = sq[i] + (double)x[i] * x[i];
        int half = Math.Max(1, (int)(0.0125 * rate));
        double[] e = new double[n];
        for (int f = 0; f < n; f++) {
            int c = f * hop + hop / 2, a = Math.Max(0, c - half), z = Math.Min(x.Length, c + half);
            e[f] = Math.Log(1.0 + 1000.0 * Math.Sqrt((sq[z] - sq[a]) / Math.Max(1, z - a)));
        }
        // onset = rise of the envelope over 15 ms, minus a 0.4 s moving average
        double[] d = new double[n];
        for (int i = 3; i < n; i++) { double v = e[i] - e[i - 3]; d[i] = v > 0 ? v : 0; }
        double[] pre = new double[n + 1];
        for (int i = 0; i < n; i++) pre[i + 1] = pre[i] + d[i];
        float[] o = new float[n];
        for (int i = 0; i < n; i++) {
            int lo = Math.Max(0, i - 40), hi = Math.Min(n - 1, i + 40);
            double v = d[i] - (pre[hi + 1] - pre[lo]) / (hi - lo + 1);
            o[i] = v > 0 ? (float)v : 0f;
        }
        r.Onset = o;
        // accents: local maxima (+-60 ms), above an adaptive threshold, at least 70 ms apart
        if (job != null) job.Progress = "accents";
        var nz = new List<float>(); for (int i = 0; i < n; i++) if (o[i] > 0) nz.Add(o[i]);
        nz.Sort();
        double p95 = nz.Count > 0 ? nz[(int)(nz.Count * 0.95)] : 0;
        double[] po = new double[n + 1];
        for (int i = 0; i < n; i++) po[i + 1] = po[i] + o[i];
        var accS = new List<double>(); var accV = new List<float>();
        if (p95 > 1e-9) {
            int last = -1000;
            for (int i = 1; i < n - 1; i++) {
                double v = o[i]; if (v <= 0) continue;
                int lo = Math.Max(0, i - 200), hi = Math.Min(n - 1, i + 200);
                double localMean = (po[hi + 1] - po[lo]) / (hi - lo + 1);
                if (v < 0.35 * p95 || v < 2.5 * localMean) continue;
                bool peak = true;
                for (int k = Math.Max(0, i - 12); k <= Math.Min(n - 1, i + 12); k++) if (o[k] > v || (o[k] == v && k < i)) { peak = false; break; }
                if (!peak) continue;
                float st = (float)Math.Min(1.0, v / p95);
                if (i - last < 14) {   // closer than 70 ms: keep the stronger one
                    if (accV.Count > 0 && st > accV[accV.Count - 1]) { accS[accS.Count - 1] = i / fps; accV[accV.Count - 1] = st; last = i; }
                    continue;
                }
                accS.Add(i / fps); accV.Add(st); last = i;
            }
        }
        r.AccentSec = accS.ToArray(); r.AccentStrength = accV.ToArray();
        // tempo: full-band spectral flux (a bass line alone can be too legato to carry the beat)
        if (job != null) job.Progress = "tempo";
        double dt;
        float[] fo = Flux(samples, rate, out dt);
        r.Flux = fo; r.FluxDt = dt;
        o = fo; n = fo.Length;
        double ph;
        double bestB = 0, bestV = -1, sum = 0; int cnt = 0;
        for (double b = 60.0; b <= 200.0001; b += 0.25) { double v = Comb(o, 0, n, dt, b, 16, out ph); sum += v; cnt++; if (v > bestV) { bestV = v; bestB = b; } }
        double mean = cnt > 0 ? sum / cnt : 0;
        if (bestB > 0 && bestB < 80.0) { double v2 = Comb(o, 0, n, dt, bestB * 2, 16, out ph); if (v2 >= 0.8 * bestV) { bestB *= 2; bestV = v2; } }
        else if (bestB > 180.0) { double v2 = Comb(o, 0, n, dt, bestB / 2, 16, out ph); if (v2 >= 0.8 * bestV) { bestB /= 2; bestV = v2; } }
        double fineB = bestB, fineV = -1;
        for (double b = bestB - 0.3; b <= bestB + 0.3001; b += 0.01) { double v = Comb(o, 0, n, dt, b, 32, out ph); if (v > fineV) { fineV = v; fineB = b; } }
        r.GlobalBpm = Math.Round(fineB, 2);
        r.GlobalConfidence = mean > 1e-12 ? bestV / mean : 0;
        int win = (int)(WindowSec * FrameRate), step = Math.Max(1, (int)(HopSec * FrameRate));
        var ts = new List<double>(); var tb = new List<double>(); var tc = new List<double>();
        if (r.GlobalBpm > 0 && n >= win) {
            double lo = r.GlobalBpm * 0.8, hi = r.GlobalBpm * 1.25;
            for (int s = 0; s + win <= n; s += step) {
                double bb = lo, bv = -1, ss = 0; int sc = 0;
                for (double b = lo; b <= hi + 1e-9; b += 0.2) { double v = Comb(o, s, s + win, dt, b, 12, out ph); ss += v; sc++; if (v > bv) { bv = v; bb = b; } }
                double fb = bb, fv = bv;
                for (double b = bb - 0.2; b <= bb + 0.2001; b += 0.02) { double v = Comb(o, s, s + win, dt, b, 24, out ph); if (v > fv) { fv = v; fb = b; } }
                double m = sc > 0 ? ss / sc : 0;
                ts.Add((s + win / 2.0) * dt); tb.Add(Math.Round(fb, 2)); tc.Add(m > 1e-12 ? bv / m : 0);
                if (job != null) job.Progress = "tempo " + (int)(100.0 * (s + win) / n) + "%";
            }
        }
        r.TempoSec = ts.ToArray(); r.TempoBpm = tb.ToArray(); r.TempoConf = tc.ToArray();
        return r;
    }

    // Log-spectral flux on a ~11 kHz copy (512-point FFT, ~5 ms hop), minus a 0.4 s moving average.
    public static float[] Flux(float[] x, int rate, out double dt) {
        int q = Math.Max(1, (int)Math.Round(rate / 11025.0));
        double fs = rate / (double)q;
        int m = x.Length / q;
        float[] y = new float[m];
        for (int i = 0; i < m; i++) { double s = 0; for (int k = 0; k < q; k++) s += x[i * q + k]; y[i] = (float)(s / q); }
        const int N = 512;
        int hop = Math.Max(1, (int)Math.Round(fs / FrameRate));
        dt = hop / fs;
        int frames = m / hop;
        double[] w = new double[N]; for (int i = 0; i < N; i++) w[i] = 0.5 - 0.5 * Math.Cos(2 * Math.PI * i / N);
        double[] re = new double[N], im = new double[N], prev = new double[N / 2 + 1], cur = new double[N / 2 + 1];
        double[] d = new double[frames];
        for (int f = 0; f < frames; f++) {
            int st = f * hop - N / 2;
            for (int i = 0; i < N; i++) { int idx = st + i; re[i] = (idx >= 0 && idx < m) ? y[idx] * w[i] : 0; im[i] = 0; }
            Fft(re, im);
            double s = 0;
            for (int k = 0; k <= N / 2; k++) {
                cur[k] = Math.Log(1.0 + 10.0 * Math.Sqrt(re[k] * re[k] + im[k] * im[k]) / (N / 2));
                if (f > 0) { double df = cur[k] - prev[k]; if (df > 0) s += df; }
            }
            d[f] = s;
            double[] tmp = prev; prev = cur; cur = tmp;
        }
        double[] pre = new double[frames + 1];
        for (int i = 0; i < frames; i++) pre[i + 1] = pre[i] + d[i];
        float[] o = new float[frames];
        for (int i = 0; i < frames; i++) {
            int lo = Math.Max(0, i - 40), hi = Math.Min(frames - 1, i + 40);
            double v = d[i] - (pre[hi + 1] - pre[lo]) / (hi - lo + 1);
            o[i] = v > 0 ? (float)v : 0f;
        }
        return o;
    }
    private static void Fft(double[] re, double[] im) {
        int n = re.Length;
        for (int i = 1, j = 0; i < n; i++) {
            int bit = n >> 1;
            for (; (j & bit) != 0; bit >>= 1) j ^= bit;
            j ^= bit;
            if (i < j) { double t = re[i]; re[i] = re[j]; re[j] = t; t = im[i]; im[i] = im[j]; im[j] = t; }
        }
        for (int len = 2; len <= n; len <<= 1) {
            double ang = -2 * Math.PI / len, wr = Math.Cos(ang), wi = Math.Sin(ang);
            for (int i = 0; i < n; i += len) {
                double cr = 1, ci = 0;
                for (int k = 0; k < len / 2; k++) {
                    int a = i + k, b = a + len / 2;
                    double xr = re[b] * cr - im[b] * ci, xi = re[b] * ci + im[b] * cr;
                    re[b] = re[a] - xr; im[b] = im[a] - xi; re[a] += xr; im[a] += xi;
                    double nr = cr * wr - ci * wi; ci = cr * wi + ci * wr; cr = nr;
                }
            }
        }
    }
    // Mean onset on a beat grid of the given BPM (best of nph phases), frames [from, to).
    public static double Comb(float[] o, int from, int to, double dt, double bpm, int nph, out double phaseSec) {
        double P = 60.0 / bpm / dt; double best = -1, bestPh = 0;
        int beats = (int)((to - from) / P) - 1;
        if (beats < 4) { phaseSec = 0; return 0; }
        for (int q = 0; q < nph; q++) {
            double p0 = P * q / nph; double s = 0; int c = 0;
            for (int k = 0; k < beats; k++) {
                double idx = from + p0 + k * P; int i0 = (int)idx; if (i0 + 1 >= to) break;
                double fr = idx - i0; s += o[i0] * (1 - fr) + o[i0 + 1] * fr; c++;
            }
            double v = c > 0 ? s / c : 0;
            if (v > best) { best = v; bestPh = p0; }
        }
        phaseSec = bestPh * dt; return best;
    }
}

// ---- v0.9: MusicXML import alignment. Finds where the audio has to start (chart seconds) so the imported
// drum Notes land on the drum hits: kick Notes are scored on the low-end onset, all others on the full-band
// onset. Searches +-searchSec around the current start, 2 ms coarse then 0.5 ms fine. Read-only.
public sealed class DtxAlignResult {
    public bool Ok;
    public double Zero, OldZero, ShiftMs, Confidence, Ambiguity, MedianBeforeMs, MedianAfterMs;
    public int Notes, Kicks, MatchedBefore, MatchedAfter;
    public string Reason = "";
}
public static class DtxImportAlign {
    public static double MinConfidence = 2.0, MaxAmbiguity = 0.92; public static int MinKicks = 8;
    private static float[] Norm(float[] x) {
        var y = (float[])x.Clone(); var s = new List<float>(); foreach (float v in x) if (v > 0) s.Add(v);
        if (s.Count == 0) return y; s.Sort(); double p = s[(int)(s.Count * 0.95)]; if (p <= 0) return y;
        for (int i = 0; i < y.Length; i++) y[i] = (float)Math.Min(1.5, y[i] / p);
        // widen each onset a little (+-2 frames) so 1-2 ms timing noise does not split the score
        var z = new float[y.Length];
        for (int i = 0; i < y.Length; i++) { float m = 0; for (int k = -2; k <= 2; k++) { int j = i + k; if (j >= 0 && j < y.Length && y[j] > m) m = y[j]; } z[i] = m; }
        return z;
    }
    private static double At(float[] e, double fps, double sec) {
        double idx = sec * fps; if (idx < 0 || idx >= e.Length - 1) return 0;
        int i = (int)idx; double f = idx - i; return e[i] * (1 - f) + e[i + 1] * f;
    }
    private static double Score(double[] t, bool[] kick, double[] w, float[] eb, double fb, float[] ef, double ff, double zero) {
        double s = 0; for (int i = 0; i < t.Length; i++) s += w[i] * (kick[i] ? At(eb, fb, t[i] - zero) : At(ef, ff, t[i] - zero)); return s;
    }
    private static double MedianKickError(double[] t, bool[] kick, double[] acc, double zero, out int matched, bool signed) {
        var d = new List<double>(); matched = 0;
        foreach (int i in Enumerable.Range(0, t.Length)) {
            if (!kick[i] || acc.Length == 0) continue;
            double a = t[i] - zero; int lo = 0, hi = acc.Length - 1;
            while (lo < hi) { int m = (lo + hi) / 2; if (acc[m] < a) lo = m + 1; else hi = m; }
            double best = acc[lo]; if (lo > 0 && Math.Abs(acc[lo - 1] - a) < Math.Abs(best - a)) best = acc[lo - 1];
            double e = (best - a) * 1000.0; if (Math.Abs(e) <= 120) { d.Add(signed ? e : Math.Abs(e)); matched++; }
        }
        if (d.Count == 0) return double.NaN; d.Sort(); return d[(d.Count - 1) / 2];
    }
    // chartSec: Note times in chart seconds; isKick: bass drum Notes; weight: per Note (e.g. 1 kick/snare, 0.5 cymbals)
    public static DtxAlignResult Solve(double[] chartSec, bool[] isKick, double[] weight, DtxBassResult a, double currentZero, double searchSec) {
        var r = new DtxAlignResult(); r.OldZero = currentZero; r.Zero = currentZero; r.Notes = chartSec.Length;
        foreach (bool k in isKick) if (k) r.Kicks++;
        if (a == null || a.Onset.Length == 0 || a.Flux.Length == 0) { r.Reason = "no-audio"; return r; }
        if (r.Kicks < MinKicks) { r.Reason = "few-kicks"; return r; }
        float[] eb = Norm(a.Onset), ef = Norm(a.Flux); double fb = a.FrameRate, ff = 1.0 / a.FluxDt;
        double lo = currentZero - searchSec, hi = currentZero + searchSec;
        var zs = new List<double>(); var sc = new List<double>();
        for (double z = lo; z <= hi + 1e-9; z += 0.002) { zs.Add(z); sc.Add(Score(chartSec, isKick, weight, eb, fb, ef, ff, z)); }
        int bi = 0; double sum = 0; for (int i = 0; i < sc.Count; i++) { sum += sc[i]; if (sc[i] > sc[bi]) bi = i; }
        double best = sc[bi], bestZ = zs[bi];
        for (double z = zs[bi] - 0.004; z <= zs[bi] + 0.004 + 1e-9; z += 0.0005) { double v = Score(chartSec, isKick, weight, eb, fb, ef, ff, z); if (v > best) { best = v; bestZ = z; } }
        double mean = sum / Math.Max(1, sc.Count), second = 0;
        for (int i = 0; i < sc.Count; i++) if (Math.Abs(zs[i] - bestZ) > 0.08 && sc[i] > second) second = sc[i];
        r.Confidence = mean > 1e-12 ? best / mean : 0; r.Ambiguity = best > 1e-12 ? second / best : 1;
        r.Zero = bestZ; r.ShiftMs = (bestZ - currentZero) * 1000.0;
        int mb, ma;
        r.MedianBeforeMs = MedianKickError(chartSec, isKick, a.AccentSec, currentZero, out mb, true);
        r.MedianAfterMs = MedianKickError(chartSec, isKick, a.AccentSec, bestZ, out ma, true);
        r.MatchedBefore = mb; r.MatchedAfter = ma;
        if (r.Confidence < MinConfidence) r.Reason = "low-confidence";
        else if (r.Ambiguity > MaxAmbiguity) r.Reason = "ambiguous";
        else if (ma < MinKicks) r.Reason = "few-matches";
        else r.Ok = true;
        return r;
    }
}