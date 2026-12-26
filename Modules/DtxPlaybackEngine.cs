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
    // v0.9.5: the waveform's reference track (a file the user picked). Streamed like a BGM, may start before 0 s,
    // has its own mute / volume and never takes the BGM cut. Editor playback only: it is never in the .dtx.
    public bool Reference { get; set; }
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
    // v0.9.5: live, editor playback only
    public bool RefMuted { get { return source != null && source.RefMuted; } set { if (source != null) source.RefMuted=value; } }
    public float RefGain { get { return source == null ? 1f : source.RefGain; } set { if (source != null) source.RefGain=value; } }
    public float BgmGain { get { return source == null ? 1f : source.BgmGain; } set { if (source != null) source.BgmGain=value; } }
    public int ReferenceCount { get { return source == null ? 0 : source.ReferenceCount; } }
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
    private volatile bool refMuted; private float refGain=1f, bgmGain=1f;
    internal bool RefMuted { get {return refMuted;} set {refMuted=value;} }
    internal float RefGain { get {return refGain;} set {refGain=Math.Max(0f,Math.Min(2f,value));} }
    internal float BgmGain { get {return bgmGain;} set {bgmGain=Math.Max(0f,Math.Min(2f,value));} }
    internal int ReferenceCount { get { int n=0; foreach(var b in bgmVoices) if(b.IsRef) n++; return n; } }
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
        internal readonly bool IsRef;
        internal readonly AudioFileReader Reader;
        internal readonly ISampleProvider Provider;
        internal readonly float[] Buffer = new float[16384];
        internal bool Ended;
        internal BgmVoice(string path, long startFrame, float gain, long currentFrame, bool isRef) {
            Reader=new AudioFileReader(path);
            IsRef=isRef;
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
                   double.IsInfinity(ev.Seconds) || (ev.Seconds<0 && !ev.Reference) || ev.Seconds<-21600) continue;
                if(!File.Exists(ev.Path)) continue;
                long start=(long)Math.Round(ev.Seconds*Rate);
                float gain=Math.Max(0,Math.Min(2,ev.Gain));
                if(ev.Bgm || ev.Reference) {
                    var bgm=new BgmVoice(ev.Path,start,gain,frame,ev.Reference);
                    lastFrame=Math.Max(lastFrame,bgm.EndFrame);
                    if(!ev.Reference) bgmEndFrame=Math.Max(bgmEndFrame,bgm.EndFrame);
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
                    if(!(bgm.IsRef ? refMuted : muted)) {
                        float vg=bgm.Gain*(bgm.IsRef ? refGain : bgmGain);
                        if(!envOn || bgm.IsRef) for(int i=0;i<read;i++) buffer[destination+i]+=bgm.Buffer[i]*vg;
                        else {
                            long fr0=first+(destination-baseDest)/2;
                            for(int i=0;i<read;i++) buffer[destination+i]+=bgm.Buffer[i]*vg*EnvGain(fr0+i/2);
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
    public DtxWaveLevels Wave;   // v0.9.5: waveform of the low band (and the full band) for the side strip; null = not kept
}
public sealed class DtxBassJob {
    public volatile bool Done;
    public volatile string Progress = "";
    public string Error = "";
    public string Key = "";
    public DtxBassResult Result;
}
// ---- v0.9.5: waveform for the side strip, drawn from the samples (not an envelope).
// Low band = 30..200 Hz, filtered forward AND backward (zero phase: a kick's attack stays where it is).
// Both bands are kept at about 2000 values per second (low band: the filtered samples themselves, so a
// close zoom shows the real oscillation; full band: min / max per 0.5 ms), plus coarser min / max levels
// (each 4x coarser) so a zoomed-out view reads only a few values per pixel row. About 10 MB for 5 minutes.
// Contrast: a gain per 0.25 s block that brings each passage (loudest within +-1 s) to the full width,
// at most 3x (about +10 dB), so a quiet passage stays readable and silence stays flat.
public sealed class DtxWaveLevels {
    public double Fs;            // values per second of level 0
    public double Seconds;
    public float[][] LowMin, LowMax, FullMin, FullMax;   // [level][index], level k = 4^k values of level 0
    public double MaxBoost = 3.0;
    public long Bytes {
        get { long b = 0; foreach (var a in new[] { LowMin, LowMax, FullMin, FullMax }) if (a != null) for (int i = 0; i < a.Length; i++) if (a[i] != null && !(a == LowMax && LowMin != null && i < LowMin.Length && ReferenceEquals(a[i], LowMin[i]))) b += a[i].Length * 4L; return b; }
    }
    private static void Biquad(float[] x, double fs, double f0, double q, bool high, bool backward) {
        double w0 = 2.0 * Math.PI * f0 / fs, cw = Math.Cos(w0), alpha = Math.Sin(w0) / (2.0 * q), a0 = 1.0 + alpha;
        double b0, b1, b2;
        if (high) { b0 = (1.0 + cw) / 2.0 / a0; b1 = -(1.0 + cw) / a0; b2 = b0; }
        else { b0 = (1.0 - cw) / 2.0 / a0; b1 = (1.0 - cw) / a0; b2 = b0; }
        double a1 = -2.0 * cw / a0, a2 = (1.0 - alpha) / a0;
        double x1 = 0, x2 = 0, y1 = 0, y2 = 0;
        int n = x.Length;
        for (int k = 0; k < n; k++) {
            int i = backward ? n - 1 - k : k;
            double xi = x[i];
            double y = b0 * xi + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2;
            x2 = x1; x1 = xi; y2 = y1; y1 = y;
            x[i] = (float)y;
        }
    }
    public const double LowHz = 30.0, HighHz = 200.0;
    // Zero-phase band pass in place: 2nd-order high pass 30 Hz + 4th-order low pass 200 Hz, run forward then backward.
    public static void ZeroPhaseBand(float[] x, double fs) {
        for (int pass = 0; pass < 2; pass++) {
            bool back = pass == 1;
            Biquad(x, fs, LowHz, 0.70711, true, back);
            Biquad(x, fs, HighHz, 0.5412, false, back);
            Biquad(x, fs, HighHz, 1.3066, false, back);
        }
    }
    public static DtxWaveLevels Build(float[] mono, int rate) {
        var w = new DtxWaveLevels();
        int dec = Math.Max(1, (int)Math.Round(rate / 2000.0));
        w.Fs = rate / (double)dec;
        w.Seconds = mono.Length / (double)rate;
        int nb = (mono.Length + dec - 1) / dec;
        float[] fmin = new float[nb], fmax = new float[nb];
        for (int b = 0; b < nb; b++) {
            int a = b * dec, z = Math.Min(mono.Length, a + dec);
            float lo = mono[a], hi = mono[a];
            for (int i = a + 1; i < z; i++) { float v = mono[i]; if (v < lo) lo = v; if (v > hi) hi = v; }
            fmin[b] = lo; fmax[b] = hi;
        }
        float[] x = (float[])mono.Clone();
        ZeroPhaseBand(x, rate);
        float[] low = new float[nb];
        for (int b = 0; b < nb; b++) low[b] = x[b * dec];   // band-limited to 200 Hz: every dec-th sample is exact
        x = null;
        ApplyContrast(low, low, w.Fs, w.MaxBoost);
        ApplyContrast(fmin, fmax, w.Fs, w.MaxBoost);
        w.LowMin = Pyramid(low, true, low); w.LowMax = Pyramid(low, false, low);
        w.FullMin = Pyramid(fmin, true, null); w.FullMax = Pyramid(fmax, false, null);
        return w;
    }
    // level 0 = the given array; the low band shares it between min and max
    private static float[][] Pyramid(float[] l0, bool isMin, float[] shared) {
        var levels = new List<float[]>(); levels.Add(l0);
        float[] cur = l0;
        while (cur.Length > 8) {
            int n = (cur.Length + 3) / 4; float[] nx = new float[n];
            for (int i = 0; i < n; i++) {
                int a = i * 4, z = Math.Min(cur.Length, a + 4); float v = cur[a];
                for (int k = a + 1; k < z; k++) { if (isMin ? cur[k] < v : cur[k] > v) v = cur[k]; }
                nx[i] = v;
            }
            levels.Add(nx); cur = nx;
        }
        return levels.ToArray();
    }
    // lo / hi: the same array (low band) or the min / max of the full band. Scales both in place.
    public static void ApplyContrast(float[] lo, float[] hi, double fs, double maxBoost) {
        int n = lo.Length; if (n == 0) return;
        int blk = Math.Max(1, (int)Math.Round(fs * 0.25));
        int nbk = (n + blk - 1) / blk;
        double[] pk = new double[nbk];
        for (int b = 0; b < nbk; b++) {
            int a = b * blk, z = Math.Min(n, a + blk); double m = 0;
            for (int i = a; i < z; i++) { double v = Math.Max(Math.Abs(lo[i]), Math.Abs(hi[i])); if (v > m) m = v; }
            pk[b] = m;
        }
        var loud = new List<double>(); foreach (double v in pk) if (v > 1e-4) loud.Add(v);
        if (loud.Count == 0) return;
        loud.Sort();
        double g = loud[Math.Min(loud.Count - 1, (int)(loud.Count * 0.98))];   // loud passages of the song
        if (g <= 1e-9) return;
        double floor = g / maxBoost;
        double[] gain = new double[nbk];
        for (int b = 0; b < nbk; b++) {
            double m = 0; for (int k = Math.Max(0, b - 4); k <= Math.Min(nbk - 1, b + 4); k++) if (pk[k] > m) m = pk[k];
            gain[b] = 0.95 / Math.Max(m, floor);
        }
        for (int i = 0; i < n; i++) {
            double pos = (i + 0.5) / blk - 0.5; int b0 = (int)Math.Floor(pos); double f = pos - b0;
            int ba = Math.Max(0, Math.Min(nbk - 1, b0)), bb = Math.Max(0, Math.Min(nbk - 1, b0 + 1));
            double gg = gain[ba] * (1 - f) + gain[bb] * f;
            lo[i] = (float)Math.Max(-1.0, Math.Min(1.0, lo[i] * gg));
            if (!ReferenceEquals(lo, hi)) hi[i] = (float)Math.Max(-1.0, Math.Min(1.0, hi[i] * gg));
        }
    }
}
// v0.9.5: lines a reference file up with the BGM. Both are reduced to an onset curve (rise of the log level of the
// full band, 200 per second, then 1000 per second around the best match) and cross-correlated. Lag = how much later
// (seconds) the reference has to start than the BGM so the same sounds meet; Reliable only with a clear single peak.
public sealed class DtxRefAlignResult {
    public double Lag; public double Score; public double Ratio; public bool Reliable; public string Reason = "";
}
public static class DtxWaveAlign {
    public static double MinScore = 0.2, MinRatio = 1.12, MaxCompareSeconds = 150.0;
    public static double[] Onsets(DtxWaveLevels w, double rate, double fromSec, double toSec) {
        if (w == null || w.FullMax == null || w.FullMax.Length == 0) return new double[0];
        float[] mx = w.FullMax[0], mn = w.FullMin[0];
        int n = (int)Math.Max(0, Math.Floor((toSec - fromSec) * rate));
        var env = new double[n];
        for (int k = 0; k < n; k++) {
            int a = (int)Math.Floor((fromSec + k / rate) * w.Fs), z = (int)Math.Floor((fromSec + (k + 1) / rate) * w.Fs);
            if (z <= a) z = a + 1;
            float hi = 0f, lo = 0f;
            for (int i = Math.Max(0, a); i < Math.Min(mx.Length, z); i++) { if (mx[i] > hi) hi = mx[i]; if (mn[i] < lo) lo = mn[i]; }
            env[k] = Math.Log(1.0 + 30.0 * (hi - lo));
        }
        var o = new double[n];
        for (int k = 1; k < n; k++) { double d = env[k] - env[k - 1]; o[k] = d > 0 ? d : 0; }
        return o;   // not mean-removed: silence must add nothing (two silent stretches would otherwise "match")
    }
    // normalised correlation (cosine) of r[i+d] with g[i] over their overlap; at least minOverlap values must overlap
    private static double Corr(double[] r, double[] g, int d, int minOverlap) {
        double s = 0, sr = 0, sg = 0;
        int i0 = Math.Max(0, -d), i1 = Math.Min(g.Length, r.Length - d);
        if (i1 - i0 < minOverlap) return 0;
        for (int i = i0; i < i1; i++) { double a = r[i + d], b = g[i]; s += a * b; sr += a * a; sg += b * b; }
        if (sr <= 1e-12 || sg <= 1e-12) return 0;
        return s / Math.Sqrt(sr * sg);
    }
    public static System.Threading.Tasks.Task<DtxRefAlignResult> AlignAsync(DtxWaveLevels reference, DtxWaveLevels bgm, double maxLagSec) {
        return System.Threading.Tasks.Task.Run(() => Align(reference, bgm, maxLagSec));
    }
    public static DtxRefAlignResult Align(DtxWaveLevels reference, DtxWaveLevels bgm, double maxLagSec) {
        var res = new DtxRefAlignResult();
        if (reference == null || bgm == null) { res.Reason = "no-wave"; return res; }
        double cmp = Math.Min(MaxCompareSeconds, bgm.Seconds);
        const double R1 = 200.0;
        double[] g = Onsets(bgm, R1, 0, cmp), r = Onsets(reference, R1, 0, reference.Seconds);
        int maxLag = (int)Math.Round(maxLagSec * R1);
        double best = double.MinValue; int bestD = 0;
        var c = new double[2 * maxLag + 1];
        int minOv = (int)Math.Max(5 * R1, 0.4 * Math.Min(r.Length, g.Length));
        for (int d = -maxLag; d <= maxLag; d++) { double v = Corr(r, g, d, minOv); c[d + maxLag] = v; if (v > best) { best = v; bestD = d; } }
        double second = 0; int guard = (int)(0.06 * R1);
        for (int d = -maxLag; d <= maxLag; d++) if (Math.Abs(d - bestD) > guard && c[d + maxLag] > second) second = c[d + maxLag];
        // fine: 1000 per second within +-15 ms of the coarse peak, the parts of both files around it
        const double R2 = 1000.0;
        double coarse = bestD / R1;
        double g0 = 0, g1 = cmp, r0 = Math.Max(0, g0 + coarse - 0.05), r1 = Math.Min(reference.Seconds, g1 + coarse + 0.05);
        double[] g2 = Onsets(bgm, R2, g0, g1), r2 = Onsets(reference, R2, r0, r1);
        int baseD = (int)Math.Round((coarse - (r0 - g0)) * R2);
        double fb = double.MinValue; int fd = baseD; var fc = new double[31];
        for (int k = -15; k <= 15; k++) { double v = Corr(r2, g2, baseD + k, (int)(0.3 * Math.Min(r2.Length, g2.Length))); fc[k + 15] = v; if (v > fb) { fb = v; fd = baseD + k; } }
        double sub = 0; int fi = fd - baseD + 15;
        if (fi > 0 && fi < 30) { double a = fc[fi - 1], b = fc[fi], cc = fc[fi + 1], den = a - 2 * b + cc; if (Math.Abs(den) > 1e-12) sub = Math.Max(-0.5, Math.Min(0.5, 0.5 * (a - cc) / den)); }
        double delay = (fd + sub) / R2 + (r0 - g0);   // reference file time - BGM file time of the same sound
        res.Lag = -delay;
        res.Score = best; res.Ratio = second > 1e-9 ? best / second : 99.0;
        if (best < MinScore) res.Reason = "weak";
        else if (res.Ratio < MinRatio) res.Reason = "ambiguous";
        else if (Math.Abs(bestD) >= maxLag) res.Reason = "edge";
        else res.Reliable = true;
        return res;
    }
}
public static class DtxBassAnalysis {
    public const double LowPassHz = 150.0;
    public const double FrameRate = 200.0;
    public static double WindowSec = 10.0, HopSec = 1.0;
    private static readonly Dictionary<string, DtxBassResult> cache = new Dictionary<string, DtxBassResult>();
    private static readonly List<string> waveOrder = new List<string>();
    public static int MaxWaves = 3;   // v0.9.5: waveforms kept (BGM + reference + one more) (about 10 MB each for 5 minutes); older ones are rebuilt when needed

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
                lock (cache) {
                    cache[job.Key] = r;
                    waveOrder.Remove(job.Key); waveOrder.Add(job.Key);
                    while (waveOrder.Count > MaxWaves) { DtxBassResult old; if (cache.TryGetValue(waveOrder[0], out old)) old.Wave = null; waveOrder.RemoveAt(0); }
                }
                job.Result = r;
            } catch (Exception ex) { job.Error = ex.Message; }
            job.Done = true;
            try { GC.Collect(2, GCCollectionMode.Forced, false); } catch { }   // the decoded song (tens of MB) is garbage now; background collection, the window does not wait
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
            // v0.9.5: one array of the expected size (was a growing list + a copy: about 3x the memory)
            long expect = 0; try { expect = reader.Length / (4L * ch); } catch { expect = 0; }
            if (expect > (long)rate * 3600) throw new InvalidDataException("Audio longer than one hour: " + path);
            float[] arr = new float[Math.Max(rate, (int)Math.Min(int.MaxValue / 2, expect + rate))];
            int count = 0;
            var buf = new float[rate * ch];
            int read;
            while ((read = reader.Read(buf, 0, buf.Length)) > 0) {
                for (int i = 0; i + ch <= read; i += ch) {
                    float s = 0f; for (int c = 0; c < ch; c++) s += buf[i + c];
                    if (count == arr.Length) Array.Resize(ref arr, arr.Length + arr.Length / 2 + rate);
                    arr[count++] = s / ch;
                }
                if (count > (long)rate * 3600) throw new InvalidDataException("Audio longer than one hour: " + path);
            }
            if (count != arr.Length) Array.Resize(ref arr, count);
            mono = arr;
        }
        if (job != null) job.Progress = "wave";
        DtxWaveLevels wave = null;
        try { wave = DtxWaveLevels.Build(mono, rate); } catch (OutOfMemoryException) { wave = null; }
        DtxBassResult r = AnalyseSamples(mono, rate, job);
        r.Wave = wave;
        return r;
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
        // v0.9.5: summed per frame (the old prefix-sum array took 8 bytes per sample)
        int half = Math.Max(1, (int)(0.0125 * rate));
        double[] e = new double[n];
        for (int f = 0; f < n; f++) {
            int c = f * hop + hop / 2, a = Math.Max(0, c - half), z = Math.Min(x.Length, c + half);
            double acc = 0; for (int i = a; i < z; i++) acc += (double)x[i] * x[i];
            e[f] = Math.Log(1.0 + 1000.0 * Math.Sqrt(acc / Math.Max(1, z - a)));
        }
        x = null;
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