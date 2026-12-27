// v0.9.6 (2026-12-27): sound adjust (音效調整) processing, done here instead of in FFmpeg filters.
// - Tail shortening (收尾): the loudest hit and the drum body after it are kept (60 ms), then a smooth bend into a steady dB/s fade.
// - Reverb (殘響): the original stays exactly as it is (1:1); a dense, diffuse room tail (FDN) is only ADDED to it.
//   No discrete echoes (the old 9-tap echo made comb-filter holes = a hollow, "soft" drum). Fixed settings: same result every time.
// - Peak guard: only when the result goes over -0.3 dBFS (or over the original's own peak) a smooth limiter brings it back.
// - DtxFxJob renders in the background (preview) or in place (save / overwrite); it can be cancelled and leaves no temp files.
// - DtxFxPlayer plays a preview WAV at once (NAudio) and its volume can change while it plays.
// FFmpeg still does decoding, pitch, the 3-band EQ and OGG encoding.
using System;
using System.Diagnostics;
using System.IO;
using System.Text;
using System.Threading;
using NAudio.Wave;
using NAudio.Wave.SampleProviders;

public sealed class DtxFxSettings {
    public double Decay;          // 收尾速度 0..100 %
    public double CutMs;          // 尾音長度, 0 = keep the whole sound
    public double Reverb;         // 殘響量 0..100 %
    public double TailMs = 400;   // 殘響長度 = time for the reverb to fall 60 dB
    public double GainDb;         // 增益
    public bool IsNeutral { get { return Decay <= 0 && CutMs <= 0 && Reverb <= 0 && Math.Abs(GainDb) < 1e-6; } }
    public override string ToString() {
        var c = System.Globalization.CultureInfo.InvariantCulture;
        return string.Format(c, "decay={0} cut={1} reverb={2} tail={3} gain={4}", Decay, CutMs, Reverb, TailMs, GainDb);
    }
}

public sealed class DtxFxResult {
    public float[] Data = new float[0];   // interleaved stereo
    public int Rate = 44100;
    public double PeakSec;                // loudest hit of the input
    public bool Limited;                  // the peak guard had to act
    public double LimitDb;                // largest gain reduction (dB, <= 0)
    public double Seconds { get { return Rate > 0 ? Data.Length / 2.0 / Rate : 0; } }
}

public static class DtxFxWav {
    // PCM 8/16/24/32-bit, float 32-bit (also WAVE_FORMAT_EXTENSIBLE). Mono becomes stereo; more channels keep the first two.
    public static float[] ReadStereo(string path, out int rate) {
        byte[] b = File.ReadAllBytes(path);
        if (b.Length < 12 || Encoding.ASCII.GetString(b, 0, 4) != "RIFF" || Encoding.ASCII.GetString(b, 8, 4) != "WAVE") throw new InvalidDataException("not a WAV file: " + path);
        int pos = 12, fmtTag = 0, ch = 0, bits = 0; rate = 0;
        long dataStart = -1, dataLen = 0;
        while (pos + 8 <= b.Length) {
            string id = Encoding.ASCII.GetString(b, pos, 4);
            long size = BitConverter.ToUInt32(b, pos + 4);
            int body = pos + 8;
            if (id == "fmt " && body + 16 <= b.Length) {
                fmtTag = BitConverter.ToUInt16(b, body); ch = BitConverter.ToUInt16(b, body + 2);
                rate = BitConverter.ToInt32(b, body + 4); bits = BitConverter.ToUInt16(b, body + 14);
                if (fmtTag == 0xFFFE && size >= 40 && body + 26 <= b.Length) fmtTag = BitConverter.ToUInt16(b, body + 24);
            } else if (id == "data") {
                dataStart = body; dataLen = Math.Min(size, (long)b.Length - body);
                break;
            }
            pos = (int)Math.Min((long)b.Length, body + size + (size % 2));
        }
        if (dataStart < 0 || ch < 1 || rate < 8000) throw new InvalidDataException("unsupported WAV: " + path);
        int bps = bits / 8;
        if (!((fmtTag == 1 && (bps == 1 || bps == 2 || bps == 3 || bps == 4)) || (fmtTag == 3 && bps == 4))) throw new InvalidDataException("unsupported WAV format " + fmtTag + "/" + bits + ": " + path);
        long frames = dataLen / (bps * ch);
        var d = new float[frames * 2];
        int p = (int)dataStart;
        for (long f = 0; f < frames; f++) {
            float l = 0, r = 0;
            for (int c = 0; c < ch; c++) {
                float v;
                if (fmtTag == 3) v = BitConverter.ToSingle(b, p);
                else if (bps == 2) v = (short)(b[p] | (b[p + 1] << 8)) / 32768f;
                else if (bps == 1) v = (b[p] - 128) / 128f;
                else if (bps == 3) v = ((b[p] << 8 | b[p + 1] << 16 | b[p + 2] << 24) >> 8) / 8388608f;
                else v = BitConverter.ToInt32(b, p) / 2147483648f;
                if (c == 0) l = v; else if (c == 1) r = v;
                p += bps;
            }
            if (ch == 1) r = l;
            d[f * 2] = l; d[f * 2 + 1] = r;
        }
        return d;
    }
    public static void WriteStereo16(string path, float[] d, int rate) {
        int frames = d.Length / 2;
        using (var fs = new FileStream(path, FileMode.Create, FileAccess.Write, FileShare.None))
        using (var w = new BinaryWriter(fs)) {
            int dataBytes = frames * 4;
            w.Write(Encoding.ASCII.GetBytes("RIFF")); w.Write(36 + dataBytes); w.Write(Encoding.ASCII.GetBytes("WAVE"));
            w.Write(Encoding.ASCII.GetBytes("fmt ")); w.Write(16); w.Write((short)1); w.Write((short)2); w.Write(rate); w.Write(rate * 4); w.Write((short)4); w.Write((short)16);
            w.Write(Encoding.ASCII.GetBytes("data")); w.Write(dataBytes);
            var buf = new byte[Math.Min(d.Length, 65536) * 2];
            int k = 0;
            for (int i = 0; i < d.Length; i++) {
                // x / 32768 -> x again exactly, so an untouched 16-bit sound comes back sample for sample
                double v = Math.Round(d[i] * 32768.0);
                if (v > 32767) v = 32767; else if (v < -32768) v = -32768;
                short s = (short)v;
                buf[k++] = (byte)(s & 0xFF); buf[k++] = (byte)((s >> 8) & 0xFF);
                if (k == buf.Length) { w.Write(buf, 0, k); k = 0; }
            }
            if (k > 0) w.Write(buf, 0, k);
        }
    }
}

public static class DtxSoundFx {
    public const double HoldSec = 0.060;       // drum body kept after the loudest hit
    public const double BendSec = 0.060;       // smooth bend from "no fade" into the steady fade
    public const double PreDelaySec = 0.008;
    public const double WetLevel = 0.8;        // reverb energy at 100 % (relative to an impulse)
    public static readonly float GuardLevel = (float)Math.Pow(10, -0.3 / 20);   // -0.3 dBFS

    // First frame of the loudest sample (any channel). One pass, no copy.
    public static int PeakFrame(float[] d) {
        float m = -1; int at = 0;
        for (int i = 0; i < d.Length; i++) { float v = Math.Abs(d[i]); if (v > m) { m = v; at = i; } }
        return at / 2;
    }
    public static double PeakTime(string wavPath) {
        int rate; float[] d = DtxFxWav.ReadStereo(wavPath, out rate);
        return d.Length == 0 ? 0.0 : PeakFrame(d) / (double)rate;
    }
    static float MaxAbs(float[] d, int count) { float m = 0; for (int i = 0; i < count; i++) { float v = Math.Abs(d[i]); if (v > m) m = v; } return m; }

    // Gain in dB of the tail shortening, t = seconds after the loudest hit.
    public static double DecayDb(double t, double decayPct) {
        double rate = 1.2 * decayPct;    // dB per second (same speed as before)
        t -= HoldSec;
        if (t <= 0 || rate <= 0) return 0;
        if (t < BendSec) return -rate * t * t / (2 * BendSec);
        return -rate * BendSec / 2 - rate * (t - BendSec);
    }
    // Seconds after the loudest hit where the tail shortening reaches -100 dB (the rest is silence and is cut).
    public static double DecayEndSec(double decayPct) {
        double rate = 1.2 * decayPct;
        if (rate <= 0) return double.PositiveInfinity;
        return HoldSec + BendSec + (100.0 - rate * BendSec / 2) / rate;
    }

    public static DtxFxResult Process(float[] x, int rate, DtxFxSettings s) {
        var res = new DtxFxResult { Rate = rate };
        int frames = x.Length / 2;
        int pk = frames > 0 ? PeakFrame(x) : 0;
        res.PeakSec = pk / (double)rate;
        if (s.IsNeutral || frames == 0) { res.Data = x; return res; }
        float inPeak = MaxAbs(x, x.Length);
        float[] y = x; int len = frames;
        // 1. 收尾
        if (s.Decay > 0) {
            double endSec = DecayEndSec(s.Decay);
            long end = pk + (long)Math.Ceiling(endSec * rate);
            if (end < len) len = (int)end;
            y = new float[len * 2];
            int holdEnd = pk + (int)(HoldSec * rate);
            for (int i = 0; i < len; i++) {
                double g = 1.0;
                if (i > holdEnd) g = Math.Pow(10, DecayDb((i - pk) / (double)rate, s.Decay) / 20);
                y[2 * i] = (float)(x[2 * i] * g); y[2 * i + 1] = (float)(x[2 * i + 1] * g);
            }
        }
        // 2. 尾音長度: keep the first N ms, short linear fade at the end (as before)
        if (s.CutMs > 0) {
            int cut = (int)Math.Round(s.CutMs / 1000.0 * rate);
            if (cut > 0 && cut < len) {
                double fd = Math.Max(0.01, Math.Min(0.15, cut / (double)rate * 0.25));
                int fdN = Math.Max(1, (int)Math.Round(fd * rate));
                var z = new float[cut * 2];
                for (int i = 0; i < cut; i++) {
                    double g = 1.0; int left = cut - i;
                    if (left <= fdN) g = (left - 1) / (double)fdN;
                    z[2 * i] = (float)(y[2 * i] * g); z[2 * i + 1] = (float)(y[2 * i + 1] * g);
                }
                y = z; len = cut;
            }
        }
        // 3. 殘響: dry 1:1 + reverb
        if (s.Reverb > 0) {
            double t60 = Math.Max(0.05, s.TailMs / 1000.0);
            int pre = (int)Math.Round(PreDelaySec * rate);
            int tailN = (int)Math.Round(t60 * rate);
            int outLen = len + pre + tailN;
            float[] wet = DtxFxReverb.Render(y, len, rate, t60, outLen);
            double k = Math.Min(1.0, s.Reverb / 100.0) * WetLevel / Math.Sqrt(Math.Max(1e-12, DtxFxReverb.ImpulseEnergy(rate, t60)));
            var z = new float[outLen * 2];
            int fadeN = (int)Math.Round(Math.Min(0.15, 0.2 * t60) * rate);
            for (int i = 0; i < outLen; i++) {
                double g = 1.0; int left = outLen - i;
                if (left <= fadeN) { double u = (left - 1) / (double)fadeN; g = 0.5 - 0.5 * Math.Cos(Math.PI * u); }
                double dl = i < len ? y[2 * i] : 0.0, dr = i < len ? y[2 * i + 1] : 0.0;
                z[2 * i] = (float)((dl + k * wet[2 * i]) * (i < len ? 1.0 : g));
                z[2 * i + 1] = (float)((dr + k * wet[2 * i + 1]) * (i < len ? 1.0 : g));
            }
            y = z; len = outLen;
        }
        // 4. 增益
        if (Math.Abs(s.GainDb) > 1e-6) {
            float g = (float)Math.Pow(10, s.GainDb / 20);
            if (ReferenceEquals(y, x)) y = (float[])x.Clone();
            for (int i = 0; i < len * 2; i++) y[i] *= g;
        }
        // 5. peak guard
        float thr = Math.Max(GuardLevel, Math.Min(inPeak, 32767f / 32768f));
        if (MaxAbs(y, len * 2) > thr) {
            if (ReferenceEquals(y, x)) y = (float[])x.Clone();
            res.LimitDb = Limit(y, len, rate, thr);
            res.Limited = true;
        }
        if (y.Length != len * 2) Array.Resize(ref y, len * 2);
        res.Data = y;
        return res;
    }

    // Look-ahead limiter: the gain is lowered 1.5 ms before a peak and comes back at 60 dB/s. Never above thr afterwards.
    static double Limit(float[] y, int frames, int rate, float thr) {
        var g = new float[frames];
        for (int i = 0; i < frames; i++) {
            float m = Math.Max(Math.Abs(y[2 * i]), Math.Abs(y[2 * i + 1]));
            g[i] = m > thr ? thr / m : 1f;
        }
        // hold the lowest gain needed within -2 ms .. +1.5 ms: neighbouring loud samples share one gain, so the wave keeps
        // its shape (only the single loudest sample reaches thr) instead of being flattened like a clipped wave
        int atk = Math.Max(1, (int)(0.0015 * rate)), hold = Math.Max(1, (int)(0.002 * rate));
        var h = new float[frames];
        var dq = new int[frames]; int qh = 0, qt = 0;        // monotonic queue = sliding-window minimum, O(n)
        for (int i = 0, j = 0; i < frames; i++) {
            int hi = Math.Min(frames - 1, i + atk);
            while (j <= hi) { while (qt > qh && g[dq[qt - 1]] >= g[j]) qt--; dq[qt++] = j; j++; }
            while (dq[qh] < i - hold) qh++;
            h[i] = g[dq[qh]];
        }
        g = h;
        float stepA = 1f / atk;
        for (int i = frames - 2; i >= 0; i--) { float v = g[i + 1] + stepA; if (v < g[i]) g[i] = v; }
        double rel = Math.Pow(10, 60.0 / 20 / rate);
        for (int i = 1; i < frames; i++) { float v = (float)(g[i - 1] * rel); if (v < g[i]) g[i] = v; }
        float minG = 1f;
        for (int i = 0; i < frames; i++) {
            float a = y[2 * i] * g[i], b = y[2 * i + 1] * g[i];
            if (a > thr) a = thr; else if (a < -thr) a = -thr;
            if (b > thr) b = thr; else if (b < -thr) b = -thr;
            y[2 * i] = a; y[2 * i + 1] = b;
            if (g[i] < minG) minG = g[i];
        }
        return 20 * Math.Log10(Math.Max(1e-6, minG));
    }
}

// Dense room tail: pre-delay -> 220 Hz high-pass -> 6.5 kHz low-pass -> 4 all-pass diffusers -> 8-line feedback delay network
// (Hadamard mixing, per-line gain for -60 dB at T60, gentle damping). Left and right take different line mixes.
public static class DtxFxReverb {
    static readonly int[] DiffBase = { 142, 107, 379, 277 };
    static readonly int[] LineBase = { 1153, 1327, 1489, 1613, 1777, 1951, 2131, 2293 };
    static readonly int[] OutL = { 1, -1, 1, -1, 1, -1, 1, -1 };
    static readonly int[] OutR = { 1, 1, -1, -1, 1, 1, -1, -1 };
    static readonly int[] InSign = { 1, 1, 1, 1, -1, -1, -1, -1 };

    sealed class Biquad {
        double b0, b1, b2, a1, a2, x1, x2, y1, y2;
        public static Biquad Make(bool high, double f, int rate) {
            double w = 2 * Math.PI * f / rate, cs = Math.Cos(w), al = Math.Sin(w) / (2 * 0.7071);
            double a0 = 1 + al;
            var q = new Biquad();
            if (high) { q.b0 = (1 + cs) / 2; q.b1 = -(1 + cs); q.b2 = (1 + cs) / 2; }
            else { q.b0 = (1 - cs) / 2; q.b1 = 1 - cs; q.b2 = (1 - cs) / 2; }
            q.a1 = -2 * cs; q.a2 = 1 - al;
            q.b0 /= a0; q.b1 /= a0; q.b2 /= a0; q.a1 /= a0; q.a2 /= a0;
            return q;
        }
        public double Run(double x) {
            double y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2;
            x2 = x1; x1 = x; y2 = y1; y1 = y;
            return y;
        }
    }

    // wet stereo signal (not scaled) for the first `frames` frames of dry, `outFrames` long
    public static float[] Render(float[] dry, int frames, int rate, double t60, int outFrames) {
        var outp = new float[outFrames * 2];
        double sr = rate / 44100.0;
        double f = Math.Max(0.3, Math.Min(1.0, t60 / 0.8));     // shorter rooms = shorter lines (denser, no slap)
        int pre = (int)Math.Round(DtxSoundFx.PreDelaySec * rate);
        var hp = Biquad.Make(true, 220, rate);
        var lp = Biquad.Make(false, 6500, rate);
        int nd = DiffBase.Length;
        var dBuf = new double[nd][]; var dPos = new int[nd];
        for (int i = 0; i < nd; i++) dBuf[i] = new double[Math.Max(1, (int)Math.Round(DiffBase[i] * sr))];
        const double dg = 0.62;
        int nl = LineBase.Length;
        var lBuf = new double[nl][]; var lPos = new int[nl]; var lg = new double[nl]; var damp = new double[nl];
        for (int i = 0; i < nl; i++) {
            int len = Math.Max(8, (int)Math.Round(LineBase[i] * sr * f));
            lBuf[i] = new double[len];
            lg[i] = Math.Pow(10, -3.0 * len / (rate * t60));
        }
        const double dampA = 0.22;
        double inScale = 1.0 / Math.Sqrt(nl);
        double outScale = 1.0 / Math.Sqrt(nl);
        var z = new double[nl]; var v = new double[nl];
        for (int n = 0; n < outFrames; n++) {
            int src = n - pre;
            double u = 0;
            if (src >= 0 && src < frames) u = 0.5 * (dry[2 * src] + dry[2 * src + 1]);
            u = lp.Run(hp.Run(u));
            for (int i = 0; i < nd; i++) {
                double[] b = dBuf[i]; double dl = b[dPos[i]];
                double w = u + dg * dl; double o = dl - dg * w;
                b[dPos[i]] = w; dPos[i] = (dPos[i] + 1) % b.Length;
                u = o;
            }
            double L = 0, R = 0;
            for (int i = 0; i < nl; i++) {
                double o = lBuf[i][lPos[i]];
                damp[i] = (1 - dampA) * o + dampA * damp[i];
                z[i] = damp[i];
                L += OutL[i] * z[i]; R += OutR[i] * z[i];
            }
            // fast 8-point Walsh-Hadamard (orthogonal after the 1/sqrt(8))
            for (int i = 0; i < nl; i++) v[i] = z[i];
            for (int h = 1; h < nl; h <<= 1)
                for (int i = 0; i < nl; i += h << 1)
                    for (int j = i; j < i + h; j++) { double a = v[j], c = v[j + h]; v[j] = a + c; v[j + h] = a - c; }
            for (int i = 0; i < nl; i++) {
                lBuf[i][lPos[i]] = lg[i] * v[i] * outScale + InSign[i] * inScale * u;
                lPos[i] = (lPos[i] + 1) % lBuf[i].Length;
            }
            outp[2 * n] = (float)(L * outScale); outp[2 * n + 1] = (float)(R * outScale);
        }
        return outp;
    }
    static readonly System.Collections.Generic.Dictionary<string, double> energyCache = new System.Collections.Generic.Dictionary<string, double>();
    // energy (mean of both channels) of the response to a unit impulse; used so every room length has the same loudness
    public static double ImpulseEnergy(int rate, double t60) {
        string key = rate + "|" + t60.ToString("R", System.Globalization.CultureInfo.InvariantCulture);
        lock (energyCache) { double e; if (energyCache.TryGetValue(key, out e)) return e; }
        int pre = (int)Math.Round(DtxSoundFx.PreDelaySec * rate);
        int n = pre + (int)Math.Round(t60 * rate * 1.5);
        var imp = new float[2]; imp[0] = 1f; imp[1] = 1f;
        float[] w = Render(imp, 1, rate, t60, n);
        double s = 0; for (int i = 0; i < w.Length; i++) s += (double)w[i] * w[i];
        s /= 2;
        lock (energyCache) { energyCache[key] = s; }
        return s;
    }
}

// One render: [decode to the preview cache if missing] -> [FFmpeg pitch / EQ, only if used] -> DtxSoundFx.Process -> WAV or OGG.
public sealed class DtxFxJob {
    public string FFmpeg, Source, PcmPath, Chain, OutPath;
    public DtxFxSettings Settings = new DtxFxSettings();
    public string Tag;                       // free text for the caller (which sound / which request)
    public volatile bool IsDone;
    public volatile bool Cancelled;
    public string Error, ErrorKind;          // ErrorKind: timeout / ffmpeg / nooutput / cancelled / other
    public bool Decoded, Limited;
    public double LimitDb, OutSeconds, PeakSec;
    public long Ms;
    readonly object gate = new object();
    Process proc;
    bool wroteOut;

    public void Start() { ThreadPool.QueueUserWorkItem(delegate { Run(); }); }
    public void RunSync() { Run(); }
    public void Cancel() {
        Cancelled = true;
        lock (gate) { if (proc != null) { try { if (!proc.HasExited) proc.Kill(); } catch { } } }
    }
    public bool Wait(int ms) { var sw = Stopwatch.StartNew(); while (!IsDone && sw.ElapsedMilliseconds < ms) Thread.Sleep(5); return IsDone; }
    public int RunningProcessId { get { lock (gate) { try { return proc != null && !proc.HasExited ? proc.Id : 0; } catch { return 0; } } } }

    void Check() { if (Cancelled) throw new OperationCanceledException(); }
    void Exec(string args, int timeoutMs) {
        Check();
        var psi = new ProcessStartInfo(FFmpeg, args) { UseShellExecute = false, CreateNoWindow = true, RedirectStandardError = true };
        Process p;
        lock (gate) { Check(); p = Process.Start(psi); proc = p; }
        try {
            string err = "";
            var reader = new Thread(delegate () { try { err = p.StandardError.ReadToEnd(); } catch { } });
            reader.IsBackground = true; reader.Start();
            if (!p.WaitForExit(timeoutMs)) { try { p.Kill(); } catch { } ErrorKind = "timeout"; throw new TimeoutException("ffmpeg timeout"); }
            reader.Join(2000);
            Check();
            if (p.ExitCode != 0) { ErrorKind = "ffmpeg"; throw new InvalidOperationException(err.Trim()); }
        } finally {
            lock (gate) { proc = null; }
            try { p.Dispose(); } catch { }
        }
    }
    static string Q(string s) { return "\"" + s + "\""; }
    static void TryDelete(string f) { try { if (f != null && File.Exists(f)) File.Delete(f); } catch { } }

    void Run() {
        var sw = Stopwatch.StartNew();
        string tmpStage = null, tmpOut = null, tmpPcm = null;
        string id = Guid.NewGuid().ToString("N").Substring(0, 8);
        try {
            string dir = Path.GetDirectoryName(Path.GetFullPath(OutPath));
            if (!File.Exists(PcmPath) || new FileInfo(PcmPath).Length <= 44) {
                tmpPcm = PcmPath + ".~" + id + ".wav";
                Exec("-hide_banner -loglevel error -nostdin -y -i " + Q(Source) + " -vn -f wav -acodec pcm_s16le -ar 44100 -ac 2 " + Q(tmpPcm), 90000);
                Check();
                if (!File.Exists(tmpPcm)) { ErrorKind = "nooutput"; throw new IOException("decode produced no file"); }
                try { if (File.Exists(PcmPath)) File.Delete(PcmPath); File.Move(tmpPcm, PcmPath); tmpPcm = null; }
                catch { if (!File.Exists(PcmPath)) throw; }
                Decoded = true;
            }
            string input = PcmPath;
            if (!string.IsNullOrEmpty(Chain)) {
                tmpStage = Path.Combine(dir, "~fxjob_" + id + "_a.wav");
                Exec("-hide_banner -loglevel error -nostdin -y -i " + Q(PcmPath) + " -af " + Q(Chain) + " -map_metadata -1 -ar 44100 -ac 2 -c:a pcm_f32le " + Q(tmpStage), 120000);
                input = tmpStage;
            }
            Check();
            int rate; float[] x = DtxFxWav.ReadStereo(input, out rate);
            Check();
            DtxFxResult r = DtxSoundFx.Process(x, rate, Settings);
            Check();
            Limited = r.Limited; LimitDb = r.LimitDb; OutSeconds = r.Seconds; PeakSec = r.PeakSec;
            bool ogg = OutPath.EndsWith(".ogg", StringComparison.OrdinalIgnoreCase);
            tmpOut = Path.Combine(dir, "~fxjob_" + id + "_b.wav");
            DtxFxWav.WriteStereo16(tmpOut, r.Data, rate);
            Check();
            if (ogg) {
                wroteOut = true;
                Exec("-hide_banner -loglevel error -nostdin -y -i " + Q(tmpOut) + " -map_metadata -1 -ar 44100 -ac 2 -c:a libvorbis -q:a 6 " + Q(OutPath), 120000);
            } else {
                wroteOut = true;
                if (File.Exists(OutPath)) File.Delete(OutPath);
                File.Move(tmpOut, OutPath); tmpOut = null;
            }
            Check();
            if (!File.Exists(OutPath) || new FileInfo(OutPath).Length < 100) { ErrorKind = "nooutput"; throw new IOException("no output file"); }
        } catch (OperationCanceledException) {
            ErrorKind = "cancelled"; Error = "cancelled";
        } catch (Exception e) {
            if (Cancelled) { ErrorKind = "cancelled"; Error = "cancelled"; }
            else { if (ErrorKind == null) ErrorKind = "other"; Error = e.Message; }
        } finally {
            TryDelete(tmpStage); TryDelete(tmpOut); TryDelete(tmpPcm);
            if (Error != null && wroteOut) TryDelete(OutPath);
            Ms = sw.ElapsedMilliseconds;
            IsDone = true;
        }
    }
}

// Preview player: starts at once (no MediaPlayer open delay) and follows the volume slider while it plays.
public static class DtxFxPlayer {
    static WaveOutEvent dev;
    static WaveFileReader reader;
    static VolumeSampleProvider vol;
    public static int Plays;
    public static string Current;
    public static long LastStartMs;
    public static void Play(string path, float volume) {
        Stop();
        var sw = Stopwatch.StartNew();
        try {
            reader = new WaveFileReader(path);
            vol = new VolumeSampleProvider(reader.ToSampleProvider());
            vol.Volume = Math.Max(0f, Math.Min(1f, volume));
            dev = new WaveOutEvent();
            dev.DesiredLatency = 80; dev.NumberOfBuffers = 2;
            dev.Init(vol);
            dev.Play();
            Current = path; Plays++;
        } catch { Stop(); throw; }
        LastStartMs = sw.ElapsedMilliseconds;
    }
    public static void SetVolume(float volume) { var v = vol; if (v != null) v.Volume = Math.Max(0f, Math.Min(1f, volume)); }
    public static float Volume { get { var v = vol; return v == null ? -1f : v.Volume; } }
    public static bool IsPlaying { get { var d = dev; try { return d != null && d.PlaybackState == PlaybackState.Playing; } catch { return false; } } }
    public static void Stop() {
        var d = dev; dev = null;
        if (d != null) { try { d.Stop(); } catch { } try { d.Dispose(); } catch { } }
        var r = reader; reader = null;
        if (r != null) { try { r.Dispose(); } catch { } }
        vol = null; Current = null;
    }
}
