// DTX Chart Editor - BPM diagnostic module (READ ONLY). C# 5 compatible (Windows PowerShell 5.1 Add-Type).
// Port of the validated Python prototype (bpm_diag.py). Chart BPM is the truth; audio is only a hint.
// Nothing here ever writes to a chart or to any audio file.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;

public sealed class BpmDiagJob
{
    public volatile bool Done;
    public volatile string Progress = "";
    public string Report = "";
    public string Error = "";
    public BpmDiagResult Result;
}

public sealed class BpmDiagResult
{
    public string File = "";
    public double BaseBpm;
    public double MinBpm, MaxBpm;
    public int TempoChanges, BarLengthChanges, DrumNotes;
    public double ChartEndSec, LastDrumSec;
    public string AnalysisSource = "";
    public string AudioName = "";
    public double AudioLenSec;
    public bool HasAudio;
    public double LengthRatio;
    public double StretchRatio = 1.0;
    public double StretchScore, StretchScoreAt1, StretchProminence;
    public bool HasOffset;
    public double OffsetMs, DriftPpm, ResidualMadMs, MedianScore, BgmOffsetMs;
    public bool HasBgmOffset;
    public double BgmNoteSec, CurAdjustMs, BgmStartSec;
    public bool HasBgmNote;
    public int WindowsUsed, WindowsTotal, AliasWindows;
    public double BeatMs;
    public string Confidence = "n/a";
    public bool HasSuggest;
    public double SuggestScale, SuggestBpm;
    public List<string> Warnings = new List<string>();
    public List<string> Info = new List<string>();
    public List<string> Checks = new List<string>();
    public bool SameSongBad;
}

internal sealed class DtxEv { public int Bar; public double Frac; public string Ch; public string Id; }
internal sealed class DtxMark { public int Bar; public double Frac; public bool Hex; public string Id; public double Val; }

internal sealed class DtxChartData
{
    public double Bpm = -1;
    public double BgmAdjustMs;
    public Dictionary<string, double> BpmX = new Dictionary<string, double>();
    public Dictionary<int, double> Ratio = new Dictionary<int, double>();
    public List<DtxEv> Events = new List<DtxEv>();
    public List<DtxMark> Marks = new List<DtxMark>();
    public List<string> Warn = new List<string>();
}

internal sealed class DtxTempoMap
{
    public double[] BarStart;
    public double[] BarBpm;
    public List<double> ChangeTime = new List<double>();
    public List<double> ChangeBpm = new List<double>();
    public int TempoChanges;
    public int LastBar;
    private Dictionary<int, List<DtxMark>> mk = new Dictionary<int, List<DtxMark>>();
    private DtxChartData c;

    public DtxTempoMap(DtxChartData chart, int lastBar)
    {
        c = chart; LastBar = lastBar;
        foreach (DtxMark m in c.Marks)
        {
            List<DtxMark> l;
            if (!mk.TryGetValue(m.Bar, out l)) { l = new List<DtxMark>(); mk[m.Bar] = l; }
            l.Add(m);
        }
        foreach (KeyValuePair<int, List<DtxMark>> kv in mk) kv.Value.Sort(delegate(DtxMark a, DtxMark b) { return a.Frac.CompareTo(b.Frac); });
        BarStart = new double[lastBar + 2];
        BarBpm = new double[lastBar + 2];
        double t = 0.0; double cur = c.Bpm;
        ChangeTime.Add(0.0); ChangeBpm.Add(cur);
        for (int b = 0; b <= lastBar; b++)
        {
            BarStart[b] = t; BarBpm[b] = cur;
            double r = 1.0; double rv;
            if (c.Ratio.TryGetValue(b, out rv)) r = rv;
            double pos = 0.0;
            List<DtxMark> l;
            if (mk.TryGetValue(b, out l))
            {
                foreach (DtxMark m in l)
                {
                    t += (m.Frac - pos) * r * 240.0 / cur; pos = m.Frac;
                    double nb = NewBpm(m, cur, b);
                    if (nb != cur) { ChangeTime.Add(t); ChangeBpm.Add(nb); }
                    cur = nb;
                }
            }
            t += (1.0 - pos) * r * 240.0 / cur;
        }
        BarStart[lastBar + 1] = t; BarBpm[lastBar + 1] = cur;
        TempoChanges = ChangeTime.Count - 1;
    }
    private double NewBpm(DtxMark m, double cur, int bar)
    {
        if (m.Hex) return m.Val;
        double v;
        if (c.BpmX.TryGetValue(m.Id, out v)) return v;
        c.Warn.Add("#xxx08 使用了未定義的 #BPM" + m.Id + "（第 " + bar + " 小節），忽略");
        return cur;
    }
    public double Time(int bar, double frac)
    {
        double t = BarStart[bar]; double r = 1.0; double rv;
        if (c.Ratio.TryGetValue(bar, out rv)) r = rv;
        double cur = BarBpm[bar]; double pos = 0.0;
        List<DtxMark> l;
        if (mk.TryGetValue(bar, out l))
        {
            foreach (DtxMark m in l)
            {
                if (m.Frac > frac) break;
                t += (m.Frac - pos) * r * 240.0 / cur; pos = m.Frac;
                if (m.Hex) cur = m.Val;
                else { double v; if (c.BpmX.TryGetValue(m.Id, out v)) cur = v; }
            }
        }
        return t + (frac - pos) * r * 240.0 / cur;
    }
    public double BpmAt(double t)
    {
        double cur = ChangeBpm[0];
        for (int i = 0; i < ChangeTime.Count; i++) { if (ChangeTime[i] <= t + 1e-9) cur = ChangeBpm[i]; }
        return cur;
    }
    public double EndSeconds { get { return BarStart[LastBar + 1]; } }
}

public static class BpmDiag
{
    private static readonly string[] DrumChannels = new string[] { "11", "12", "13", "14", "15", "16", "17", "18", "19", "1A", "1B", "1C" };
    public static double BgmAdjustSign = 1.0; // +1: positive #BGMADJUST = BGM plays later (unverified in game)
    private const int SampleRate = 22050;
    private const int Hop = 128;
    private const double SameOk = 0.35, SameBad = 0.28;

    // ------------------------------------------------------------------ public entry points
    public static BpmDiagJob Start(string dtxPath, string bgm, string drums, string full, string ffmpeg)
    {
        BpmDiagJob job = new BpmDiagJob();
        Thread th = new Thread(delegate()
        {
            try { BpmDiagResult res = RunMulti(dtxPath, bgm, drums, full, ffmpeg, job); job.Result = res; job.Report = Render(res); }
            catch (Exception ex) { job.Error = ex.Message; }
            job.Done = true;
        });
        th.IsBackground = true;
        th.Start();
        return job;
    }

    public static BpmDiagResult RunMulti(string dtxPath, string bgm, string drums, string full, string ffmpeg, BpmDiagJob job)
    {
        string primary; string kind;
        if (!string.IsNullOrEmpty(drums)) { primary = drums; kind = "鼓聲音軌"; }
        else if (!string.IsNullOrEmpty(full)) { primary = full; kind = "原始完整音檔"; }
        else { primary = bgm; kind = "無鼓 BGM"; }
        if (string.IsNullOrEmpty(primary)) throw new InvalidOperationException("沒有可分析的音檔（譜面沒有可用的 BGM，也沒有匯入其他音軌）。");
        SetProgress(job, "解碼音檔：" + Path.GetFileName(primary));
        float[] x = Decode(primary, ffmpeg);
        BpmDiagResult r = AnalyseSamples(dtxPath, x, SampleRate, job);
        r.AnalysisSource = kind; r.AudioName = Path.GetFileName(primary);
        if (kind == "無鼓 BGM")
        {
            r.Info.Add("目前只用 BGM 分析；若 BGM 已移除鼓聲，結果的可信度會偏低。建議再匯入「鼓聲音軌」或「原始完整音檔」。");
            if (r.Confidence == "high") r.Confidence = "medium"; // drumless audio: never trusted enough to change the chart by itself
            return r;
        }
        if (!string.IsNullOrEmpty(full))
        {
            SetProgress(job, "交叉檢查：是否為同一首歌");
            double dt; double[] ff = Flux(primary == full ? x : Decode(full, ffmpeg), SampleRate, out dt);
            CheckSame(r, "BGM", bgm, ff, dt, ffmpeg, true);
            CheckSame(r, "鼓聲音軌", drums, ff, dt, ffmpeg, false);
        }
        else
        {
            r.Info.Add("未提供原始完整音檔，無法交叉驗證 BGM 與鼓聲音軌是否同一首；請自行確認。");
        }
        // honest confidence: files that do not clearly belong together -> low, and no BPM suggestion at all
        if (r.SameSongBad) r.Confidence = "low";
        if (r.Confidence == "low" && r.HasSuggest) { r.HasSuggest = false; r.Info.Add("可信度低，不提供 BPM 建議。"); }
        if (r.HasOffset && !r.HasBgmOffset && !string.IsNullOrEmpty(drums) && !string.IsNullOrEmpty(bgm))
        { r.BgmOffsetMs = r.OffsetMs; r.HasBgmOffset = true; }
        return r;
    }

    private static void CheckSame(BpmDiagResult r, string name, string path, double[] fullFlux, double dt, string ffmpeg, bool setBgmOffset)
    {
        if (string.IsNullOrEmpty(path) || !File.Exists(path)) return;
        double d2; double[] fx = Flux(Decode(path, ffmpeg), SampleRate, out d2);
        double lagMs; double sc = RelativeLag(fx, fullFlux, dt, 1.0, out lagMs);
        string status = sc >= SameOk ? "ok" : (sc < SameBad ? "mismatch" : "uncertain");
        r.Checks.Add(name + " 對 原始完整音檔：相關 " + sc.ToString("0.000", CultureInfo.InvariantCulture) + "，偏移 " + lagMs.ToString("+0.0;-0.0", CultureInfo.InvariantCulture) + " ms → " + status);
        if (status == "mismatch")
        {
            r.SameSongBad = true;
            r.Warnings.Add(name + " 與原始完整音檔看起來不是同一首（相關 " + sc.ToString("0.00", CultureInfo.InvariantCulture) + "）：請確認匯入的檔案。BPM 結果不可採信");
        }
        else if (status == "uncertain")
        {
            r.Confidence = "low";
            r.Warnings.Add(name + " 與原始完整音檔的相似度偏低（相關 " + sc.ToString("0.00", CultureInfo.InvariantCulture) + "，偏移 " + lagMs.ToString("+0;-0", CultureInfo.InvariantCulture) + " ms）：請確認檔案");
        }
        else if (Math.Abs(lagMs) >= 60 && status == "ok")
            r.Info.Add(name + " 相對原始完整音檔有 " + lagMs.ToString("+0;-0", CultureInfo.InvariantCulture) + " ms 的時間差（可能已裁切或補過靜音，屬正常）。");
        if (status == "ok" && setBgmOffset && r.HasOffset) { r.BgmOffsetMs = r.OffsetMs + lagMs; r.HasBgmOffset = true; }
    }

    // ------------------------------------------------------------------ chart parsing
    private static string ReadText(string path)
    {
        byte[] raw = File.ReadAllBytes(path);
        try
        {
            UTF8Encoding strict = new UTF8Encoding(false, true);
            int skip = (raw.Length >= 3 && raw[0] == 0xEF && raw[1] == 0xBB && raw[2] == 0xBF) ? 3 : 0;
            return strict.GetString(raw, skip, raw.Length - skip).Replace("\r", "");
        }
        catch (Exception)
        {
            try { return Encoding.GetEncoding(932).GetString(raw).Replace("\r", ""); }
            catch (Exception) { return Encoding.Default.GetString(raw).Replace("\r", ""); }
        }
    }

    private static double CleanBpm(double v)
    {
        double r = Math.Round(v);
        return Math.Abs(v - r) < 0.01 + 1e-9 ? r : v;
    }

    private static readonly Regex ReAdj = new Regex(@"^\s*#BGMADJUST(?:\s*:\s*|\s+)(-?\d+(?:\.\d+)?)", RegexOptions.IgnoreCase);
    private static readonly Regex ReBpm = new Regex(@"^\s*#BPM(?:\s*:\s*|\s+)([\d.]+)", RegexOptions.IgnoreCase);
    private static readonly Regex ReBpmX = new Regex(@"^\s*#BPM([0-9A-Za-z]{2})(?:\s*:\s*|\s+)([\d.]+)", RegexOptions.IgnoreCase);
    private static readonly Regex ReRatio = new Regex(@"^\s*#(\d{3})02(?:\s*:\s*|\s+)([\d.]+)\s*$");
    private static readonly Regex ReEvent = new Regex(@"^\s*#(\d{3})([0-9A-Fa-f]{2})(?:\s*:\s*|\s+)([0-9A-Za-z]+)\s*$");

    private static DtxChartData Parse(string path)
    {
        DtxChartData c = new DtxChartData();
        string[] lines = ReadText(path).Split('\n');
        foreach (string l in lines)
        {
            Match m = ReAdj.Match(l);
            if (m.Success) { double av; if (double.TryParse(m.Groups[1].Value, NumberStyles.Float, CultureInfo.InvariantCulture, out av)) c.BgmAdjustMs = av; continue; }
            m = ReBpm.Match(l);
            if (m.Success) { double pv; if (double.TryParse(m.Groups[1].Value, NumberStyles.Float, CultureInfo.InvariantCulture, out pv)) c.Bpm = pv; continue; }
            m = ReBpmX.Match(l);
            if (m.Success) { double px; if (double.TryParse(m.Groups[2].Value, NumberStyles.Float, CultureInfo.InvariantCulture, out px)) c.BpmX[m.Groups[1].Value.ToUpperInvariant()] = CleanBpm(px); continue; }
            m = ReRatio.Match(l);
            if (m.Success) { double pr; if (double.TryParse(m.Groups[2].Value, NumberStyles.Float, CultureInfo.InvariantCulture, out pr)) c.Ratio[int.Parse(m.Groups[1].Value)] = pr; continue; }
            m = ReEvent.Match(l);
            if (!m.Success) continue;
            int bar = int.Parse(m.Groups[1].Value);
            string ch = m.Groups[2].Value.ToUpperInvariant();
            string d = m.Groups[3].Value;
            int n = d.Length / 2;
            for (int i = 0; i < n; i++)
            {
                string v = d.Substring(2 * i, 2).ToUpperInvariant();
                if (v == "00") continue;
                double fr = (double)i / (double)n;
                if (ch == "08") { DtxMark mk = new DtxMark(); mk.Bar = bar; mk.Frac = fr; mk.Hex = false; mk.Id = v; c.Marks.Add(mk); }
                else if (ch == "03")
                {
                    int hv;
                    if (int.TryParse(v, NumberStyles.HexNumber, CultureInfo.InvariantCulture, out hv))
                    { DtxMark mk = new DtxMark(); mk.Bar = bar; mk.Frac = fr; mk.Hex = true; mk.Val = hv; c.Marks.Add(mk); }
                }
                else { DtxEv ev = new DtxEv(); ev.Bar = bar; ev.Frac = fr; ev.Ch = ch; ev.Id = v; c.Events.Add(ev); }
            }
        }
        if (c.Bpm < 0) { c.Bpm = 120.0; c.Warn.Add("找不到 #BPM，依規格預設 120"); }
        c.Bpm = CleanBpm(c.Bpm);
        return c;
    }

    // ------------------------------------------------------------------ audio decode / DSP
    private static void SetProgress(BpmDiagJob job, string s) { if (job != null) job.Progress = s; }

    public static float[] Decode(string path, string ffmpeg)
    {
        if (string.IsNullOrEmpty(ffmpeg) || !File.Exists(ffmpeg)) throw new InvalidOperationException("找不到 ffmpeg.exe，無法解碼音檔。");
        ProcessStartInfo psi = new ProcessStartInfo();
        psi.FileName = ffmpeg;
        psi.Arguments = "-v error -i \"" + path + "\" -ac 1 -ar " + SampleRate + " -f f32le -";
        psi.UseShellExecute = false; psi.CreateNoWindow = true;
        psi.RedirectStandardOutput = true; psi.RedirectStandardError = true;
        using (Process p = Process.Start(psi))
        {
            StringBuilder err = new StringBuilder();
            p.ErrorDataReceived += delegate(object s, DataReceivedEventArgs e) { if (e.Data != null) err.AppendLine(e.Data); };
            p.BeginErrorReadLine();
            MemoryStream ms = new MemoryStream();
            p.StandardOutput.BaseStream.CopyTo(ms);
            p.WaitForExit();
            byte[] bytes = ms.ToArray();
            if (bytes.Length < 4 * SampleRate) throw new InvalidOperationException("音檔解碼失敗或太短：" + Path.GetFileName(path) + " " + err.ToString().Trim());
            float[] x = new float[bytes.Length / 4];
            Buffer.BlockCopy(bytes, 0, x, 0, x.Length * 4);
            return x;
        }
    }

    private static readonly Dictionary<int, double[]> TwCos = new Dictionary<int, double[]>();
    private static readonly Dictionary<int, double[]> TwSin = new Dictionary<int, double[]>();
    private static void Twiddles(int n, out double[] c, out double[] s)
    {
        lock (TwCos)
        {
            if (!TwCos.TryGetValue(n, out c))
            {
                c = new double[n / 2]; s = new double[n / 2];
                for (int k = 0; k < n / 2; k++) { double ang = -2.0 * Math.PI * k / n; c[k] = Math.Cos(ang); s[k] = Math.Sin(ang); }
                TwCos[n] = c; TwSin[n] = s;
            }
            else s = TwSin[n];
        }
    }

    // In-place radix-2 complex FFT (forward when inverse == false), cached twiddle tables.
    private static void Fft(double[] re, double[] im, bool inverse)
    {
        int n = re.Length;
        double[] tc; double[] ts; Twiddles(n, out tc, out ts);
        double sgn = inverse ? -1.0 : 1.0;
        int j = 0;
        for (int i = 1; i < n; i++)
        {
            int bit = n >> 1;
            for (; (j & bit) != 0; bit >>= 1) j ^= bit;
            j ^= bit;
            if (i < j) { double t = re[i]; re[i] = re[j]; re[j] = t; t = im[i]; im[i] = im[j]; im[j] = t; }
        }
        for (int len = 2; len <= n; len <<= 1)
        {
            int half = len >> 1; int step = n / len;
            for (int i = 0; i < n; i += len)
            {
                for (int k = 0; k < half; k++)
                {
                    double wr = tc[k * step], wi = ts[k * step] * sgn;
                    int a = i + k, b = i + k + half;
                    double xr = re[b] * wr - im[b] * wi;
                    double xi = re[b] * wi + im[b] * wr;
                    re[b] = re[a] - xr; im[b] = im[a] - xi;
                    re[a] += xr; im[a] += xi;
                }
            }
        }
        if (inverse) { for (int i = 0; i < n; i++) { re[i] /= n; im[i] /= n; } }
    }

    // Log-spectral flux (onset strength), frame i centred at i*Hop samples. Equivalent to the Python prototype.
    public static double[] Flux(float[] x, int sr, out double dt)
    {
        const int N = 1024;
        int frames = x.Length / Hop + 1;
        double[] w = new double[N];
        for (int i = 0; i < N; i++) w[i] = 0.5 - 0.5 * Math.Cos(2.0 * Math.PI * i / N);
        double[] re = new double[N]; double[] im = new double[N];
        double[] prev = new double[N / 2 + 1]; double[] cur = new double[N / 2 + 1];
        double[] d = new double[frames];
        for (int f = 0; f < frames; f++)
        {
            int start = f * Hop - N / 2;
            for (int i = 0; i < N; i++)
            {
                int idx = start + i;
                re[i] = (idx >= 0 && idx < x.Length) ? x[idx] * w[i] : 0.0;
                im[i] = 0.0;
            }
            Fft(re, im, false);
            double s = 0.0;
            for (int k = 0; k <= N / 2; k++)
            {
                double mag = Math.Sqrt(re[k] * re[k] + im[k] * im[k]) / 512.0;   // scipy.signal.stft scales by 1/sum(window)
                cur[k] = Math.Log(1.0 + 10.0 * mag);
                if (f > 0) { double df = cur[k] - prev[k]; if (df > 0) s += df; }
            }
            d[f] = s;
            double[] tmp = prev; prev = cur; cur = tmp;
        }
        // subtract an 85-frame moving average (zero padded, as numpy 'same'), clamp at 0
        double[] pre = new double[frames + 1];
        for (int i = 0; i < frames; i++) pre[i + 1] = pre[i] + d[i];
        double[] o = new double[frames];
        for (int i = 0; i < frames; i++)
        {
            int lo = Math.Max(0, i - 42), hi = Math.Min(frames - 1, i + 42);
            double avg = (pre[hi + 1] - pre[lo]) / 85.0;
            double v = d[i] - avg;
            o[i] = v > 0 ? v : 0.0;
        }
        dt = (double)Hop / sr;
        return o;
    }


    // ---- v0.7.4: tempo detection from a single audio file (used when a BGM is added to a blank chart).
    // Constant-tempo comb fit on the onset envelope. Only the BPM is trusted; the phase is returned as a hint only.
    public sealed class TempoResult { public bool Ok; public double Bpm, Confidence, PhaseSec; public string Note = ""; }

    private static double CombScore(double[] o, double dt, double bpm, int nph, out double phaseSec)
    {
        double P = 60.0 / bpm / dt; int n = o.Length; double best = -1.0, bestPh = 0.0;
        int beats = (int)(n / P) - 1; if (beats < 8) { phaseSec = 0; return 0; }
        for (int q = 0; q < nph; q++)
        {
            double ph = P * q / nph; double sum = 0.0; int cnt = 0;
            for (int k = 0; k < beats; k++)
            {
                double idx = ph + k * P; int i0 = (int)idx; if (i0 + 1 >= n) break;
                double fr = idx - i0; sum += o[i0] * (1.0 - fr) + o[i0 + 1] * fr; cnt++;
            }
            double v = cnt > 0 ? sum / cnt : 0.0;
            if (v > best) { best = v; bestPh = ph; }
        }
        phaseSec = bestPh * dt; return best;
    }

    public sealed class LagResult { public double LagSec, Score, SpreadSec; public bool Exact; public string Status = ""; }
    // BGM without drums (a) against the full song (b), both mono 22050 Hz. The same check as the BPM diagnosis (CheckSame), but up to maxLag seconds
    // and, when both contain the same recording, exact to the sample. LagSec > 0 = everything in a comes later than in b.
    private static double[] Low(float[] x, int frames)
    {
        double[] r = new double[(int)(frames * (long)Hop / 10)];
        for (int i = 0; i < r.Length && i * 10 + 10 <= x.Length; i++) { double v = 0; for (int k = 0; k < 10; k++) v += x[i * 10 + k]; r[i] = v; }
        return r;
    }
    public static LagResult CompareSamples(float[] a, float[] b, double maxLag)
    {
        LagResult r = new LagResult(); double dt;
        double[] fa = Flux(a, SampleRate, out dt), fb = Flux(b, SampleRate, out dt);
        int n = Math.Max(fa.Length, fb.Length); Array.Resize(ref fa, n); Array.Resize(ref fb, n);
        double ms; r.Score = RelativeLag(fa, fb, dt, maxLag, out ms); r.LagSec = ms / 1000.0;
        r.Status = r.Score >= SameOk ? "ok" : (r.Score < SameBad ? "mismatch" : "uncertain");
        // A regular rhythm fits at many places; the accompaniment itself (below 1 kHz, the same recording in both files) fits at one only.
        double[] la = Low(a, n), lb = Low(b, n); double ms2, sw2 = RelativeLag(la, lb, 10.0 / SampleRate, maxLag, out ms2);
        if (sw2 > 0.2) r.LagSec = ms2 / 1000.0;
        // sample-exact: raw waveform around the coarse lag, on four 8 s pieces
        int c0 = (int)Math.Round(r.LagSec * SampleRate), R = 400, len = 8 * SampleRate; double[] sum = new double[2 * R + 1]; int used = 0;
        List<double> lags = new List<double>();
        for (int w = 0; w < 4; w++)
        {
            int s = (int)((w + 0.5) / 4.0 * a.Length) - len / 2; if (s < 0 || s + len > a.Length || s - c0 - R < 0 || s - c0 + R + len > b.Length) continue;
            double[] cc = new double[2 * R + 1]; double ea = 0, eb = 0; for (int i = 0; i < len; i++) { ea += a[s + i] * a[s + i]; double v = b[s - c0 + i]; eb += v * v; }
            if (ea < 1e-3 || eb < 1e-3) continue;
            double nn = Math.Sqrt(ea * eb); int bk = 0;
            for (int k = -R; k <= R; k++)
            {
                double q = 0; int o = s - c0 - k; for (int i = 0; i < len; i += 2) q += a[s + i] * b[o + i];
                cc[k + R] = 2 * q / nn; if (cc[k + R] > cc[bk]) bk = k + R;
            }
            for (int k = 0; k < cc.Length; k++) sum[k] += cc[k];
            used++; if (cc[bk] > 0.2) lags.Add((bk - R) / (double)SampleRate);
        }
        if (used > 0)
        {
            int bk = 0; for (int k = 1; k < sum.Length; k++) if (sum[k] > sum[bk]) bk = k;
            if (sum[bk] / used > 0.2) { r.Exact = true; r.LagSec = (c0 + bk - R) / (double)SampleRate; if (r.Status != "ok") r.Status = "ok"; }
        }
        // same speed / no edits? the difference must be the same at the beginning and at the end
        int win = (int)(40.0 / dt), reach = (int)(1.0 / dt), cf = (int)Math.Round(r.LagSec / dt); double lo = 1e9, hi = -1e9; int cnt = 0;
        int na = (int)(a.Length / (double)SampleRate / dt);
        if (sw2 > 0.2)
        {
            int lw = 30 * SampleRate / 10, lc = (int)Math.Round(r.LagSec * SampleRate / 10), end = a.Length / 10;
            for (int w = 0; w < 5; w++)
            {
                int s = (int)((end - lw) * (long)w / 4); if (s < 0 || s - lc < 0 || s + lw > la.Length || s - lc + lw > lb.Length) continue;
                double[] pa = new double[lw], pb = new double[lw]; Array.Copy(la, s, pa, 0, lw); Array.Copy(lb, s - lc, pb, 0, lw);
                double m3; if (RelativeLag(pa, pb, 10.0 / SampleRate, 1.0, out m3) < 0.2) continue;
                if (m3 / 1000 < lo) lo = m3 / 1000; if (m3 / 1000 > hi) hi = m3 / 1000; cnt++;
            }
        }
        else
        for (int w = 0; w < 5; w++)
        {
            int s = (int)((na - win) * w / 4.0); if (s < 0 || s - cf - reach < 0 || s - cf + reach + win > n) continue;
            double best = -1, e1 = 0, e2 = 0; int bk = 0;
            for (int i = 0; i < win; i++) { e1 += fa[s + i] * fa[s + i]; e2 += fb[s - cf + i] * fb[s - cf + i]; }
            for (int k = -reach; k <= reach; k++) { double q = 0; for (int i = 0; i < win; i++) q += fa[s + i] * fb[s - cf - k + i]; if (q > best) { best = q; bk = k; } }
            if (best / (Math.Sqrt(e1 * e2) + 1e-9) < SameOk) continue;
            double d = bk * dt; if (d < lo) lo = d; if (d > hi) hi = d; cnt++;
        }
        if (cnt >= 2) r.SpreadSec = hi - lo;
        return r;
    }

    public static TempoResult DetectTempo(string path, string ffmpeg) { return DetectTempo(Decode(path, ffmpeg)); }
    public static TempoResult DetectTempo(float[] x)
    {
        TempoResult r = new TempoResult();
        double dt; double[] o = Flux(x, SampleRate, out dt);
        double ph;
        List<double> bpms = new List<double>(); List<double> sc = new List<double>();
        for (double b = 60.0; b <= 220.0; b += 0.25) { bpms.Add(b); sc.Add(CombScore(o, dt, b, 24, out ph)); }
        int bi = 0; double sum = 0.0;
        for (int i = 0; i < sc.Count; i++) { sum += sc[i]; if (sc[i] > sc[bi]) bi = i; }
        double mean = sum / sc.Count; double bpm = bpms[bi]; double s0 = sc[bi];
        if (mean <= 1e-9 || s0 / mean < 1.4) { r.Note = "找不到穩定的節拍（可能不是固定速度，或幾乎沒有節奏）。"; return r; }
        // octave folding into 85..190
        if (bpm < 85.0) { double sd = CombScore(o, dt, bpm * 2.0, 24, out ph); if (sd >= 0.8 * s0) { bpm *= 2.0; s0 = sd; r.Note = "已把偵測到的半速換算為兩倍。"; } }
        else if (bpm > 190.0) { double sh = CombScore(o, dt, bpm / 2.0, 24, out ph); if (sh >= 0.8 * s0) { bpm /= 2.0; s0 = sh; r.Note = "已把偵測到的倍速換算為一半。"; } }
        double fb = bpm, fs = -1.0, fph = 0.0;
        for (double b = bpm - 0.3; b <= bpm + 0.3001; b += 0.005)
        {
            double p2; double v = CombScore(o, dt, b, 96, out p2);
            if (v > fs) { fs = v; fb = b; fph = p2; }
        }
        r.Bpm = Math.Round(fb, 2); r.Confidence = s0 / mean; r.PhaseSec = fph; r.Ok = true;
        return r;
    }

    private static int NextPow2(int n) { int p = 1; while (p < n) p <<= 1; return p; }

    // Normalised cross-correlation lag (ms) of a relative to b: positive = a later than b.
    private static double RelativeLag(double[] a, double[] b, double dt, double maxLag, out double lagMs)
    {
        int n = Math.Min(a.Length, b.Length);
        int L = (int)(maxLag / dt);
        int N = NextPow2(2 * n);
        double[] ar = new double[N], ai = new double[N], br = new double[N], bi = new double[N];
        double na = 0, nb = 0;
        for (int i = 0; i < n; i++) { ar[i] = a[i]; br[i] = b[i]; na += a[i] * a[i]; nb += b[i] * b[i]; }
        Fft(ar, ai, false); Fft(br, bi, false);
        for (int i = 0; i < N; i++)
        {
            double xr = ar[i] * br[i] + ai[i] * bi[i];
            double xi = ai[i] * br[i] - ar[i] * bi[i];
            ar[i] = xr; ai[i] = xi;
        }
        Fft(ar, ai, true);
        double norm = Math.Sqrt(na) * Math.Sqrt(nb) + 1e-9;
        double best = double.MinValue; int bk = 0;
        for (int k = -L; k <= L; k++)
        {
            double v = ar[(k + N) % N];
            if (v > best) { best = v; bk = k; }
        }
        lagMs = bk * dt * 1000.0;
        return best / norm;
    }

    private struct Peak { public double Lag; public double Score; }

    // Top-k local maxima of the normalised cross-correlation of a (flux) vs b (impulse train), lags in frames, sub-sample refined.
    private static List<Peak> CorrPeaks(double[] a, double[] b, int L, int topk)
    {
        int n = a.Length;
        int N = NextPow2(2 * n);
        double[] ar = new double[N], ai = new double[N], br = new double[N], bi = new double[N];
        double na = 0, nb = 0;
        for (int i = 0; i < n; i++) { ar[i] = a[i]; br[i] = b[i]; na += a[i] * a[i]; nb += b[i] * b[i]; }
        Fft(ar, ai, false); Fft(br, bi, false);
        for (int i = 0; i < N; i++)
        {
            double xr = ar[i] * br[i] + ai[i] * bi[i];
            double xi = ai[i] * br[i] - ar[i] * bi[i];
            ar[i] = xr; ai[i] = xi;
        }
        Fft(ar, ai, true);
        double norm = Math.Sqrt(na) * Math.Sqrt(nb) + 1e-9;
        double[] cc = new double[2 * L + 1];
        for (int k = -L; k <= L; k++) cc[k + L] = ar[(k + N) % N] / norm;
        List<int> idx = new List<int>();
        for (int i = 1; i < cc.Length - 1; i++) if (cc[i] >= cc[i - 1] && cc[i] > cc[i + 1]) idx.Add(i);
        idx.Sort(delegate(int p, int q) { return cc[q].CompareTo(cc[p]); });
        List<Peak> res = new List<Peak>();
        for (int t = 0; t < idx.Count && t < topk; t++)
        {
            int i = idx[t];
            double y0 = cc[i - 1], y1 = cc[i], y2 = cc[i + 1];
            double den = y0 - 2 * y1 + y2;
            double fr = den != 0 ? 0.5 * (y0 - y2) / den : 0.0;
            if (fr > 0.5) fr = 0.5; if (fr < -0.5) fr = -0.5;
            Peak p = new Peak(); p.Lag = (i - L) + fr; p.Score = y1; res.Add(p);
        }
        return res;
    }

    private static double[] ImpulseTrain(double[] times, double scale, int length, double dt)
    {
        // one impulse per frame (coincident notes count once, as in the prototype), then Hann-7 smoothing
        double[] mark = new double[length];
        for (int i = 0; i < times.Length; i++)
        {
            int c = (int)Math.Round(times[i] * scale / dt);
            if (c >= 0 && c < length) mark[c] = 1.0;
        }
        double[] imp = new double[length];
        double[] hw = new double[] { 0.0, 0.25, 0.75, 1.0, 0.75, 0.25, 0.0 };
        for (int c = 0; c < length; c++)
        {
            if (mark[c] == 0.0) continue;
            for (int k = 0; k < 7; k++) { int p = c + k - 3; if (p >= 0 && p < length) imp[p] += hw[k]; }
        }
        return imp;
    }

    private sealed class StretchInfo { public double R, Score, Lag, ScoreAt1, Prominence; }

    // Search r (= audio time / chart time) maximising whole-song alignment of drum notes with the flux.
    private static StretchInfo StretchSearch(double[] fl, double dt, double[] ct, BpmDiagJob job)
    {
        int n = fl.Length; int Lg = (int)(0.30 / dt);
        int N = NextPow2(n + Lg + 8);
        double[] fr = new double[N], fi = new double[N];
        double nf = 0;
        for (int i = 0; i < n; i++) { fr[i] = fl[i]; nf += fl[i] * fl[i]; }
        nf = Math.Sqrt(nf) + 1e-9;
        Fft(fr, fi, false);
        Func<double, double[]> score = delegate(double r)
        {
            double[] imp = ImpulseTrain(ct, r, n, dt);
            double[] xr = new double[N], xi = new double[N];
            double ni = 0;
            for (int i = 0; i < n; i++) { xr[i] = imp[i]; ni += imp[i] * imp[i]; }
            Fft(xr, xi, false);
            for (int i = 0; i < N; i++)
            {
                double pr = fr[i] * xr[i] + fi[i] * xi[i];
                double pi = fi[i] * xr[i] - fr[i] * xi[i];
                xr[i] = pr; xi[i] = pi;
            }
            Fft(xr, xi, true);
            double best = double.MinValue; int bk = 0;
            for (int k = -Lg; k <= Lg; k++) { double v = xr[(k + N) % N]; if (v > best) { best = v; bk = k; } }
            return new double[] { best / (nf * (Math.Sqrt(ni) + 1e-9)), bk * dt };
        };
        double lo = 0.88, hi = 1.14, coarse = 0.002, fine = 0.0002;
        List<double> curve = new List<double>();
        double bestS = double.MinValue, bestR = 1.0;
        int steps = (int)Math.Round((hi - lo) / coarse);
        for (int s = 0; s <= steps; s++)
        {
            double r = lo + s * coarse;
            double[] sc = score(r); curve.Add(sc[0]);
            if (sc[0] > bestS) { bestS = sc[0]; bestR = r; }
            if (job != null && (s % 10) == 0) job.Progress = "搜尋拉伸倍率 " + (100 * s / steps) + "%";
        }
        double fBestS = double.MinValue, fBestR = bestR, fLag = 0;
        for (double r = bestR - coarse; r <= bestR + coarse + 1e-9; r += fine)
        {
            double[] sc = score(r);
            if (sc[0] > fBestS) { fBestS = sc[0]; fBestR = r; fLag = sc[1]; }
        }
        double[] at1 = score(1.0);
        curve.Sort();
        double med = curve[curve.Count / 2];
        StretchInfo si = new StretchInfo();
        si.R = fBestR; si.Score = fBestS; si.Lag = fLag; si.ScoreAt1 = at1[0];
        si.Prominence = (fBestS - med) / (fBestS + 1e-9);
        return si;
    }

    // ------------------------------------------------------------------ main analysis
    public static BpmDiagResult AnalyseSamples(string dtxPath, float[] x, int sr, BpmDiagJob job)
    {
        DtxChartData c = Parse(dtxPath);
        int lastBar = 0;
        foreach (DtxEv e in c.Events) if (e.Bar > lastBar) lastBar = e.Bar;
        foreach (DtxMark m in c.Marks) if (m.Bar > lastBar) lastBar = m.Bar;
        DtxTempoMap tm = new DtxTempoMap(c, lastBar + 1);
        double chartEnd = tm.BarStart[lastBar + 1];
        List<double> ctl = new List<double>();
        double bgmNote = double.MaxValue;
        foreach (DtxEv e in c.Events) if (e.Ch == "01") { double tb = tm.Time(e.Bar, e.Frac); if (tb < bgmNote) bgmNote = tb; }
        bool hasBgmNote = bgmNote != double.MaxValue;
        double tEff = hasBgmNote ? bgmNote + BgmAdjustSign * c.BgmAdjustMs / 1000.0 : 0.0;
        if (tEff < 0) tEff = 0;
        foreach (DtxEv e in c.Events) if (Array.IndexOf(DrumChannels, e.Ch) >= 0) { double tt = tm.Time(e.Bar, e.Frac) - tEff; if (tt >= 0) ctl.Add(tt); }
        double[] ct = ctl.ToArray();
        chartEnd = Math.Max(0.0, chartEnd - tEff);

        BpmDiagResult r = new BpmDiagResult();
        r.File = dtxPath; r.BaseBpm = c.Bpm; r.TempoChanges = tm.TempoChanges; r.DrumNotes = ct.Length; r.ChartEndSec = chartEnd;
        r.MinBpm = double.MaxValue; r.MaxBpm = 0;
        foreach (double b in tm.ChangeBpm) { if (b < r.MinBpm) r.MinBpm = b; if (b > r.MaxBpm) r.MaxBpm = b; }
        foreach (KeyValuePair<int, double> kv in c.Ratio) if (kv.Value != 1.0) r.BarLengthChanges++;
        r.Warnings.AddRange(c.Warn);
        r.HasAudio = true; r.HasBgmNote = hasBgmNote; r.BgmNoteSec = hasBgmNote ? bgmNote : 0; r.CurAdjustMs = c.BgmAdjustMs; r.BgmStartSec = tEff;
        double dur = (double)x.Length / sr; r.AudioLenSec = dur;
        double lastDrum = 0; foreach (double t in ct) if (t > lastDrum) lastDrum = t;
        r.LastDrumSec = lastDrum;
        double d = dur - chartEnd; r.LengthRatio = chartEnd > 0 ? dur / chartEnd : 0;
        if (dur < lastDrum - 2)
            r.Warnings.Add("音檔在最後一個鼓 Note 前 " + (lastDrum - dur).ToString("0.0", CultureInfo.InvariantCulture) + " 秒就結束了（音檔 " + dur.ToString("0.0", CultureInfo.InvariantCulture) + "s／最後鼓 Note " + lastDrum.ToString("0.0", CultureInfo.InvariantCulture) + "s）：譜面後段沒有伴奏，請確認是否為截短的檔案");
        else if (d > 8)
            r.Info.Add("音檔比譜面長 " + d.ToString("0.0", CultureInfo.InvariantCulture) + " 秒（遊戲會在最後小節結束，預聽也會截斷；通常無害）");
        string[] rn = new string[] { "2×", "0.5×", "2/3", "3/2", "1.07×", "1/1.07" };
        double[] rk = new double[] { 2.0, 0.5, 2.0 / 3.0, 1.5, 1.07, 1 / 1.07 };
        for (int i = 0; i < rk.Length; i++)
            if (Math.Abs(r.LengthRatio / rk[i] - 1) < 0.012 && Math.Abs(d) > 2)
                r.Warnings.Add("長度比 " + r.LengthRatio.ToString("0.000", CultureInfo.InvariantCulture) + " 接近 " + rn[i] + "：音檔速度與譜面 BPM 可能不一致");
        if (ct.Length < 30) { r.Warnings.Add("鼓 Note 太少，無法可靠比對"); r.Confidence = "low"; return r; }

        SetProgress(job, "計算音訊特徵（頻譜通量）");
        double dt; double[] fl = Flux(x, sr, out dt);
        StretchInfo ss = StretchSearch(fl, dt, ct, job);
        r.StretchScore = ss.Score; r.StretchScoreAt1 = ss.ScoreAt1; r.StretchProminence = ss.Prominence;
        double rst = 1.0;
        double gain = (ss.Score - ss.ScoreAt1) / (ss.Score + 1e-9);
        if (Math.Abs(ss.R - 1) > 0.0007 && gain > 0.12 && ss.Prominence > 0.25) rst = ss.R;
        r.StretchRatio = rst;

        SetProgress(job, "分段追蹤偏移");
        double[] imp = ImpulseTrain(ct, rst, fl.Length, dt);
        int L = (int)(0.6 / dt); int W = (int)(25.0 / dt);
        List<double> wt = new List<double>(); List<List<Peak>> wp = new List<List<Peak>>();
        for (int s0 = 0; s0 + W <= fl.Length; s0 += W)
        {
            double[] a = new double[W]; double[] b = new double[W];
            Array.Copy(fl, s0, a, 0, W); Array.Copy(imp, s0, b, 0, W);
            double sumB = 0, mean = 0; for (int i = 0; i < W; i++) { sumB += b[i]; mean += a[i]; }
            mean /= W; double variance = 0; for (int i = 0; i < W; i++) variance += (a[i] - mean) * (a[i] - mean);
            if (sumB < 20 || variance <= 0) continue;
            List<Peak> pk = CorrPeaks(a, b, L, 15);
            if (pk.Count == 0) continue;
            for (int i = 0; i < pk.Count; i++) { Peak p = pk[i]; p.Lag = p.Lag * dt; pk[i] = p; }
            wt.Add((s0 + W / 2.0) * dt); wp.Add(pk);
        }
        r.WindowsTotal = wt.Count;
        if (wt.Count == 0) { r.Warnings.Add("沒有足夠含鼓點的區段"); r.Confidence = "low"; return r; }

        // Viterbi over window peaks: score, mild small-offset prior, penalise jumps
        int K = wt.Count;
        double[][] bs = new double[K][]; int[][] bj = new int[K][]; double[][] bl = new double[K][]; double[][] bsc = new double[K][];
        for (int i = 0; i < K; i++)
        {
            double top = double.MinValue; foreach (Peak p in wp[i]) if (p.Score > top) top = p.Score;
            List<Peak> cand = new List<Peak>(); foreach (Peak p in wp[i]) if (p.Score >= 0.70 * top) cand.Add(p);
            int m = cand.Count;
            bs[i] = new double[m]; bj[i] = new int[m]; bl[i] = new double[m]; bsc[i] = new double[m];
            for (int q = 0; q < m; q++)
            {
                double prior = 0.15 * Math.Min(Math.Abs(cand[q].Lag), 0.8);
                bl[i][q] = cand[q].Lag; bsc[i][q] = cand[q].Score;
                if (i == 0) { bs[i][q] = cand[q].Score - prior; bj[i][q] = -1; }
                else
                {
                    double bestT = double.MinValue; int bestJ = 0;
                    for (int j = 0; j < bs[i - 1].Length; j++)
                    {
                        double jump = Math.Abs(cand[q].Lag - bl[i - 1][j]);
                        double pen = jump <= 0.03 ? 0.0 : (jump <= 0.12 ? 0.15 : 1.0);
                        double tot = bs[i - 1][j] + cand[q].Score - pen;
                        if (tot > bestT) { bestT = tot; bestJ = j; }
                    }
                    bs[i][q] = bestT - prior; bj[i][q] = bestJ;
                }
            }
        }
        double[] Tg = new double[K], Lg2 = new double[K], Sc = new double[K];
        int kk = 0; double bestEnd = double.MinValue;
        for (int q = 0; q < bs[K - 1].Length; q++) if (bs[K - 1][q] > bestEnd) { bestEnd = bs[K - 1][q]; kk = q; }
        for (int i = K - 1; i >= 0; i--)
        {
            Tg[i] = wt[i]; Lg2[i] = bl[i][kk]; Sc[i] = bsc[i][kk];
            kk = bj[i][kk] >= 0 ? bj[i][kk] : 0;
        }
        List<double> tg = new List<double>(), lg = new List<double>(), scg = new List<double>();
        for (int i = 0; i < K; i++) if (Sc[i] >= 0.12) { tg.Add(Tg[i]); lg.Add(Lg2[i]); scg.Add(Sc[i]); }
        r.WindowsUsed = tg.Count;

        // aliasing disclosure: strong runner-up peaks at other grid positions
        int amb = 0;
        for (int i = 0; i < K; i++)
        {
            List<Peak> ps = new List<Peak>(wp[i]); ps.Sort(delegate(Peak p, Peak q) { return q.Score.CompareTo(p.Score); });
            if (ps.Count > 1 && ps[1].Score >= 0.9 * ps[0].Score && Math.Abs(ps[1].Lag - ps[0].Lag) > 0.03) amb++;
        }
        r.AliasWindows = amb;
        double beat = 60.0 / tm.BpmAt(tEff + chartEnd / 2.0); r.BeatMs = beat * 1000.0;

        if (tg.Count < 3)
        {
            r.Warnings.Add("可用比對區段少於 3 個（音檔可能沒有鼓聲）"); r.Confidence = "low";
            return r;
        }
        // Theil-Sen slope
        List<double> sl = new List<double>();
        for (int i = 0; i < tg.Count; i++)
            for (int j = i + 1; j < tg.Count; j++)
                if (tg[j] - tg[i] > 15) sl.Add((lg[j] - lg[i]) / (tg[j] - tg[i]));
        double slopeRes = sl.Count > 0 ? Median(sl) : 0.0;
        List<double> ic = new List<double>(); for (int i = 0; i < tg.Count; i++) ic.Add(lg[i] - slopeRes * tg[i]);
        double icpt = Median(ic);
        List<double> res = new List<double>(), absRes = new List<double>();
        for (int i = 0; i < tg.Count; i++) { double rs = lg[i] - (icpt + slopeRes * tg[i]); res.Add(rs); absRes.Add(Math.Abs(rs)); }
        double mad = Median(absRes);
        r.HasOffset = true; r.OffsetMs = icpt * 1000.0;
        double slope = (1 + slopeRes) * rst - 1; r.DriftPpm = slope * 1e6;
        r.ResidualMadMs = mad * 1000.0;
        r.MedianScore = Median(scg);
        double span = tg[tg.Count - 1] - tg[0];
        double totalDrift = slope * span;
        int outliers = 0; for (int i = 0; i < res.Count; i++) if (Math.Abs(res[i]) > 0.03) outliers++;
        if (outliers > 0) r.Warnings.Add(outliers + " 個區段偏離整體趨勢 >30 ms（可能是變速或編輯區段）");

        string conf = "high";
        if (r.MedianScore < 0.40) conf = "medium";
        if (r.MedianScore < 0.30 || mad > 0.03) conf = "low";
        if (conf == "low" && r.MedianScore < 0.30)
            r.Info.Add("相關分數偏低（音檔可能沒有鼓聲或節奏很稀疏）：偏移數值僅供參考，只有「與格點的相對位置」較可靠");
        if (tg.Count < 0.6 * K) conf = conf != "high" ? "low" : "medium";
        if (r.MaxBpm > 240 && conf == "high") conf = "medium";
        if (tm.TempoChanges > 0 && conf == "high") conf = "medium";
        if (Math.Abs(icpt) > 0.25) { r.Warnings.Add("起始偏移 " + (icpt * 1000).ToString("+0;-0", CultureInfo.InvariantCulture) + " ms 偏大；可能是對到相鄰拍（格點混疊）"); conf = "low"; }
        if (amb >= 0.5 * K && conf == "high") conf = "medium";
        if (amb >= 0.5 * K) r.Info.Add("有 " + amb + "/" + K + " 個區段出現分數接近的相鄰拍候選（1 拍 ≈ " + (beat * 1000).ToString("0", CultureInfo.InvariantCulture) + " ms）；偏移只能確定到格點內，請以聽感確認");
        bool stretchEvidence = rst != 1.0;
        if ((conf == "high" || conf == "medium") && Math.Abs(totalDrift) > 0.06 && Math.Abs(slope) > 2e-4 && (stretchEvidence || (tg.Count >= 4 && mad < 0.02)))
        {
            r.HasSuggest = true; r.SuggestScale = 1.0 / (1.0 + slope); r.SuggestBpm = c.Bpm * r.SuggestScale;
            r.Warnings.Add("音檔相對譜面有速度差 " + (slope * 1e6).ToString("+0;-0", CultureInfo.InvariantCulture) + " ppm（整首累積 " + (totalDrift * 1000).ToString("+0;-0", CultureInfo.InvariantCulture) + " ms）");
        }
        r.Confidence = conf;
        return r;
    }

    private static double Median(List<double> v)
    {
        List<double> s = new List<double>(v); s.Sort();
        int n = s.Count; if (n == 0) return 0.0;
        return (n % 2 == 1) ? s[n / 2] : 0.5 * (s[n / 2 - 1] + s[n / 2]);
    }

    // ------------------------------------------------------------------ report
    public static string Render(BpmDiagResult r)
    {
        CultureInfo ic = CultureInfo.InvariantCulture;
        StringBuilder sb = new StringBuilder();
        sb.AppendLine("BPM 診斷報告（唯讀；不會修改任何檔案）");
        sb.AppendLine("檔案：" + r.File);
        sb.AppendLine("譜面：基準 BPM " + r.BaseBpm.ToString("0.###", ic) + "（範圍 " + r.MinBpm.ToString("0.###", ic) + "–" + r.MaxBpm.ToString("0.###", ic) + "），變速 " + r.TempoChanges + " 次，拍號變化 " + r.BarLengthChanges + " 小節，鼓 Note " + r.DrumNotes + "，長度 " + r.ChartEndSec.ToString("0.0", ic) + " 秒");
        if (r.HasAudio)
            sb.AppendLine("分析音檔：" + r.AnalysisSource + "（" + r.AudioName + "，" + r.AudioLenSec.ToString("0.0", ic) + " 秒，與譜面差 " + (r.AudioLenSec - r.ChartEndSec).ToString("+0.0;-0.0", ic) + " 秒）");
        if (Math.Abs(r.StretchRatio - 1.0) > 1e-9)
            sb.AppendLine("拉伸倍率：音檔 / 譜面 = " + r.StretchRatio.ToString("0.0000", ic));
        if (r.HasAudio && r.HasBgmNote)
            sb.AppendLine("BGM 起點：譜面 " + r.BgmNoteSec.ToString("0.000", ic) + " 秒；目前 #BGMADJUST " + r.CurAdjustMs.ToString("0.#", ic) + " ms；實際起播 " + r.BgmStartSec.ToString("0.000", ic) + " 秒（偏移以此為時間 0 計算，長度與 Note 時間皆相對於 BGM 起點）");
        if (r.HasOffset)
        {
            sb.AppendLine("比對：起始偏移 " + r.OffsetMs.ToString("+0.0;-0.0", ic) + " ms；速度差 " + r.DriftPpm.ToString("+0;-0;0", ic) + " ppm；殘差 MAD " + r.ResidualMadMs.ToString("0.0", ic) + " ms；相關分數 " + r.MedianScore.ToString("0.000", ic) + "；用到 " + r.WindowsUsed + "/" + r.WindowsTotal + " 區段");
            sb.AppendLine("（上面的起始偏移只是比對用的技術數值；BGM 要不要調整，以報告最上方的結論為準。）");
        }
        string cf = r.SameSongBad ? "低" : r.Confidence == "high" ? "高" : (r.Confidence == "medium" ? "中" : (r.Confidence == "low" ? "低" : "無法判定"));
        sb.AppendLine("可信度：" + cf + (r.SameSongBad ? "（同一首檢查未通過，BPM 結果不可採信）" : ""));
        foreach (string s in r.Checks) sb.AppendLine("  檢查：" + s);
        foreach (string w in r.Warnings) sb.AppendLine("  ⚠ " + w);
        foreach (string w in r.Info) sb.AppendLine("  ℹ " + w);
        if (r.HasSuggest && !r.SameSongBad)
            sb.AppendLine("建議：若要讓譜面貼合音檔，所有 BPM 乘以 " + r.SuggestScale.ToString("0.00000", ic) + "（基準 BPM ≈ " + r.SuggestBpm.ToString("0.###", ic) + "）。");
        return sb.ToString();
    }

    // ------------------------------------------------------------------ self-test helpers (synthetic, no audio files)
    // Noise bursts at drum-note times * stretch + offset, so the whole pipeline can be verified without any copyrighted audio.
    public static float[] SynthFromChart(string dtxPath, double stretch, double offsetSec, double lengthSec, int seed)
    {
        DtxChartData c = Parse(dtxPath);
        int lastBar = 0; foreach (DtxEv e in c.Events) if (e.Bar > lastBar) lastBar = e.Bar;
        DtxTempoMap tm = new DtxTempoMap(c, lastBar + 1);
        Random rnd = new Random(seed);
        int n = (int)(lengthSec * SampleRate);
        float[] x = new float[n];
        for (int i = 0; i < n; i++) x[i] = (float)((rnd.NextDouble() - 0.5) * 0.002);
        foreach (DtxEv e in c.Events)
        {
            if (Array.IndexOf(DrumChannels, e.Ch) < 0) continue;
            double t = tm.Time(e.Bar, e.Frac) * stretch + offsetSec;
            int s0 = (int)(t * SampleRate);
            for (int k = 0; k < 900; k++)
            {
                int p = s0 + k; if (p < 0 || p >= n) continue;
                double env = Math.Exp(-k / 180.0);
                x[p] += (float)((rnd.NextDouble() - 0.5) * 1.2 * env);
            }
        }
        return x;
    }
}

// ---- v0.9 (2026-12-17): beat grid of a single audio file, for cutting audio without a chart.
// Onset strength is BpmDiag.Flux (same analysis as the BPM diagnosis). Steps: local tempo (comb on the autocorrelation, followed
// through the song with Viterbi) -> beat tracking (dynamic programming) -> straight pieces "beat number -> seconds".
// A joint of two pieces is a Knot: a tempo change (big step) or drift (small step). Beats without clear onsets are Low.
public sealed class BeatGridResult
{
    public bool Ok;
    public int[] KnotBeat = new int[0];
    public double[] KnotSec = new double[0];
    public double EndBpm = 120.0;                       // tempo after the last knot
    public double[] Beats = new double[0];              // tracked beats (seconds), before the straight pieces
    public double[] LowStart = new double[0], LowEnd = new double[0];
    public int[] Down = new int[0];                     // beats where a bar starts anew (first = first bar line)
    public double Confidence;
}

public static class BeatGrid
{
    public const int Rate = 22050;
    private const int PerOct = 96;                      // tempo steps per octave (0.7 %)
    private const double LoBpm = 70.0; private const int NTempo = PerOct * 8 / 5 + 1;   // 70 .. 212

    public static float[] Mono(float[] data, int ch, long frames, int rate)
    {
        int n = (int)(frames * (long)Rate / rate); float[] x = new float[Math.Max(0, n)];
        double step = rate / (double)Rate;
        for (int i = 0; i < n; i++)
        {
            long a = (long)(i * step), b = Math.Max(a + 1, (long)((i + 1) * step)); if (b > frames) b = frames;
            double v = 0; int c = 0;
            for (long f = a; f < b; f++) for (int q = 0; q < ch; q++) { v += data[f * ch + q]; c++; }
            x[i] = c > 0 ? (float)(v / c) : 0f;
        }
        return x;
    }

    private static double Bpm(int k) { return LoBpm * Math.Pow(2.0, k / (double)PerOct); }

    public static BeatGridResult Analyse(float[] x)
    {
        BeatGridResult r = new BeatGridResult();
        if (x.Length < Rate * 4) return r;
        double dt; double[] fl = BpmDiag.Flux(x, Rate, out dt); int n = fl.Length;
        // local normalisation (4 s), so that quiet parts count as well; a light smoothing makes near misses count
        double[] p1 = new double[n + 1], p2 = new double[n + 1];
        for (int i = 0; i < n; i++) { p1[i + 1] = p1[i] + fl[i]; p2[i + 1] = p2[i] + fl[i] * fl[i]; }
        double all = Math.Sqrt(p2[n] / n) + 1e-12; int hw = (int)(2.0 / dt);
        double[] o = new double[n];
        for (int i = 0; i < n; i++)
        {
            int a = Math.Max(0, i - hw), b = Math.Min(n, i + hw + 1);
            double sd = Math.Sqrt((p2[b] - p2[a]) / (b - a));
            o[i] = Math.Min(6.0, fl[i] / Math.Max(sd, 0.12 * all));
        }
        double[] s = new double[n]; double[] kr = new double[] { 0.1, 0.4, 0.8, 1.0, 0.8, 0.4, 0.1 };
        for (int i = 0; i < n; i++) { double v = 0; for (int k = -3; k <= 3; k++) if (i + k >= 0 && i + k < n) v += o[i + k] * kr[k + 3]; s[i] = v / 2.0; }

        // ---- local tempo every 0.5 s from 8 s
        double hop = 0.5; int W = Math.Min(n, (int)(8.0 / dt)), K = Math.Max(1, (int)(n * dt / hop));
        int maxLag = Math.Min(W - 1, (int)(4 * 60.0 / LoBpm / dt) + 2);
        double[][] sc = new double[K][]; double[] sal = new double[K];
        double[] glob = new double[NTempo];
        for (int k = 0; k < K; k++)
        {
            int c = (int)((k + 0.5) * hop / dt), a = Math.Max(0, Math.Min(n - W, c - W / 2));
            double mean = 0; for (int i = 0; i < W; i++) mean += s[a + i]; mean /= W;
            double[] ac = new double[maxLag + 2]; double e0 = 1e-9;
            for (int i = 0; i < W; i++) { double v = s[a + i] - mean; e0 += v * v; }
            for (int lag = (int)(60.0 / 215.0 / dt) - 2; lag <= maxLag; lag++)
            {
                double v = 0; for (int i = 0; i + lag < W; i += 1) v += (s[a + i] - mean) * (s[a + i + lag] - mean);
                ac[lag] = v / e0 * W / (W - lag);
            }
            sc[k] = new double[NTempo]; double top = 0;
            for (int t = 0; t < NTempo; t++)
            {
                double P = 60.0 / Bpm(t) / dt, v = 0;
                for (int m = 1; m <= 4; m++) { double q = P * m; int i0 = (int)q; if (i0 + 1 <= maxLag) { double f = q - i0; v += (ac[i0] * (1 - f) + ac[i0 + 1] * f); } }
                v = Math.Max(0, v / 4.0);
                if (v > top) top = v;
                double oc = Math.Log(Bpm(t) / 135.0, 2.0);
                sc[k][t] = v * Math.Exp(-0.5 * oc * oc / (0.75 * 0.75));
            }
            sal[k] = top;
        }
        // Viterbi: staying is free, small moves cheap (drift), a jump costs a fixed amount (tempo change)
        double[][] D = new double[K][]; int[][] from = new int[K][];
        for (int k = 0; k < K; k++)
        {
            D[k] = new double[NTempo]; from[k] = new int[NTempo];
            int bj = 0; if (k > 0) for (int t = 1; t < NTempo; t++) if (D[k - 1][t] > D[k - 1][bj]) bj = t;
            for (int t = 0; t < NTempo; t++)
            {
                if (k == 0) { D[k][t] = sc[k][t]; continue; }
                double best = D[k - 1][bj] - 0.9; int b = bj;
                for (int q = -4; q <= 4; q++) { int u = t + q; if (u < 0 || u >= NTempo) continue; double v = D[k - 1][u] - 0.012 * Math.Abs(q); if (v > best) { best = v; b = u; } }
                D[k][t] = best + sc[k][t]; from[k][t] = b;
            }
        }
        int[] path = new int[K]; for (int t = 1; t < NTempo; t++) if (D[K - 1][t] > D[K - 1][path[K - 1]]) path[K - 1] = t;
        for (int k = K - 1; k > 0; k--) path[k - 1] = from[k][path[k]];

        // period in frames, smoothed over +-2 s inside a steady stretch (the tempo steps are 0.7 % apart)
        double[] per = new double[K];
        for (int k = 0; k < K; k++)
        {
            double v = 0; int c = 0;
            for (int d = 0; d <= 4; d++) { if (k - d < 0 || Math.Abs(path[k - d] - path[k]) > 5) break; v += path[k - d]; c++; }
            for (int d = 1; d <= 4; d++) { if (k + d >= K || Math.Abs(path[k + d] - path[k]) > 5) break; v += path[k + d]; c++; }
            per[k] = 60.0 / (LoBpm * Math.Pow(2.0, v / c / PerOct)) / dt;
        }

        // ---- beats
        double[] C = new double[n]; int[] prev = new int[n];
        for (int i = 0; i < n; i++)
        {
            // a beat may only leave the pace when the tempo itself jumps near here; off-beat accents must not drag the grid along
            int ki = Math.Min(K - 1, (int)(i * dt / hop)); double P = per[ki];
            bool jump = false; for (int k = Math.Max(1, ki - 3); k <= Math.Min(K - 1, ki + 3); k++) if (Math.Abs(per[k] / per[k - 1] - 1) > 0.035) jump = true;
            int a = i - (int)(1.6 * P), b = i - (int)(0.6 * P); double best = 0; int bi = -1;
            for (int j = Math.Max(0, a); j <= b; j++)
            {
                double l = Math.Abs(Math.Log((i - j) / P)), l2 = Math.Abs(Math.Log((i - j) / per[Math.Min(K - 1, (int)(j * dt / hop))]));
                if (l2 < l) l = l2;
                double v = C[j] - Math.Min(jump ? 8.0 : 45.0, 1500.0 * l * l);
                if (bi < 0 || v > best) { best = v; bi = j; }
            }
            C[i] = s[i] + (bi >= 0 ? best : 0); prev[i] = bi;
        }
        int end = n - 1; int tail = Math.Max(0, n - (int)(60.0 / Bpm(path[K - 1]) / dt) - 1);
        for (int i = tail; i < n; i++) if (C[i] > C[end]) end = i;
        List<int> bl = new List<int>(); for (int i = end; i >= 0; i = prev[i]) { bl.Add(i); if (prev[i] < 0) break; }
        bl.Reverse(); int N = bl.Count; if (N < 8) return r;
        double[] bt = new double[N], w = new double[N], clear = new double[N];
        for (int i = 0; i < N; i++)
        {
            int q = bl[i]; double f = 0;
            if (q > 0 && q < n - 1) { double y0 = s[q - 1], y1 = s[q], y2 = s[q + 1], den = y0 - 2 * y1 + y2; if (y1 >= y0 && y1 >= y2 && den < 0) f = 0.5 * (y0 - y2) / den; }
            bt[i] = (q + f) * dt + 0.0045;                   // the flux rises 4.5 ms before the hit (measured)
            // clear beat: the onset stands out from what lies between the beats
            double mid = 0; int mc = 0; int P = i + 1 < N ? bl[i + 1] - q : q - bl[i - 1];
            for (int j = q - P / 2; j <= q + P / 2; j++) if (j >= 0 && j < n) { mid += s[j]; mc++; }
            clear[i] = s[q] / (mid / Math.Max(1, mc) + 0.15);
            w[i] = Math.Min(1.0, Math.Max(0.0, (clear[i] - 1.2) / 1.5));
        }
        // confidence over +-6 beats
        bool[] low = new bool[N]; double cs = 0; 
        for (int i = 0; i < N; i++)
        {
            double v = 0; int c = 0; for (int j = Math.Max(0, i - 6); j <= Math.Min(N - 1, i + 6); j++) { v += w[j]; c++; }
            double loud = 0; { int a = Math.Max(0, bl[i] - hw), b = Math.Min(n, bl[i] + hw); loud = Math.Sqrt((p2[b] - p2[a]) / (b - a)) / all; }
            double cf = v / c * Math.Min(1.0, loud / 0.30) * Math.Min(1.0, sal[Math.Min(K - 1, (int)(bt[i] / hop))] / 0.12);
            cs += cf; low[i] = cf < 0.30;
        }
        r.Confidence = cs / N;
        for (int i = 0; i < N; i++) if (low[i]) w[i] = 0.0;
        List<double> ic = new List<double>(), sl = new List<double>();
        Fit(r, bt, w, N, ic, sl);
        double[] g = Consistent(s, dt, ic.ToArray(), sl.ToArray());
        if (g.Length >= 8)
        {   // the consistent grid, put back on the real onsets, then split into straight pieces again
            double[] w2 = new double[g.Length]; bool[] l2 = new bool[g.Length]; int near = 0;
            for (int i = 0; i < g.Length; i++)
            {
                while (near + 1 < N && Math.Abs(bt[near + 1] - g[i]) <= Math.Abs(bt[near] - g[i])) near++;
                l2[i] = low[near];
                int c = (int)Math.Round((g[i] - 0.0045) / dt), q = -1;
                for (int j = c - 4; j <= c + 4; j++) if (j > 0 && j < n - 1 && s[j] >= s[j - 1] && s[j] > s[j + 1] && s[j] > 0.5 && (q < 0 || s[j] - 0.12 * Math.Abs(j - c) > s[q] - 0.12 * Math.Abs(q - c))) q = j;
                if (q >= 0)
                {
                    double y0 = s[q - 1], y1 = s[q], y2 = s[q + 1], den = y0 - 2 * y1 + y2;
                    g[i] = (q + (den < 0 ? 0.5 * (y0 - y2) / den : 0.0)) * dt + 0.0045;
                    if (!l2[i]) w2[i] = Math.Min(1.0, y1 / 2.0);
                }
            }
            for (int i = 1; i < g.Length; i++) if (g[i] <= g[i - 1]) g[i] = g[i - 1] + 0.001;
            bt = g; w = w2; low = l2; N = g.Length;
            Fit(r, bt, w, N, null, null);
        }
        r.Beats = bt; r.Ok = r.KnotBeat.Length > 0;
        Downbeats(r, x, N, 4);
        // low ranges in seconds
        List<double> ls = new List<double>(), le = new List<double>();
        for (int i = 0; i < N; i++) if (low[i])
            {
                int j = i; while (j + 1 < N && low[j + 1]) j++;
                if (j - i >= 3) { ls.Add(i == 0 ? 0.0 : bt[i]); le.Add(j == N - 1 ? n * dt : bt[j]); }
                i = j;
            }
        r.LowStart = ls.ToArray(); r.LowEnd = le.ToArray();
        return r;
    }

    // Best split of the beats into straight pieces: squared error (9 ms = 1, capped per beat by the weights) + a price per piece.
    // Among the straight lines found, follow the one whose beats have the best onsets. Leaving a line costs a lot when the tempo is the
    // same (that is a slip to the off-beat, not music), less at a real tempo change, almost nothing when both lines meet (drift).
    private static double[] Consistent(double[] s, double dt, double[] ic, double[] sl)
    {
        int n = s.Length, J = ic.Length; double hop = 0.5, len = n * dt; int K = Math.Max(1, (int)(len / hop));
        double[][] su = new double[J][];
        for (int j = 0; j < J; j++)
        {
            su[j] = new double[K]; double[] one = new double[K]; int[] cnt = new int[K];
            if (sl[j] < 0.2 || sl[j] > 1.2) { for (int k = 0; k < K; k++) su[j][k] = -50; continue; }
            for (int b = (int)Math.Ceiling(-ic[j] / sl[j]); ; b++)
            {
                double t = ic[j] + sl[j] * b; int c = (int)Math.Round((t - 0.0045) / dt); if (t >= len) break; if (c < 0) continue;
                double v = 0; for (int q = c - 3; q <= c + 3; q++) if (q >= 0 && q < n && s[q] > v) v = s[q];
                int k = Math.Min(K - 1, (int)(t / hop)); one[k] += Math.Min(3.0, v); cnt[k]++;
            }
            for (int k = 0; k < K; k++) { double v = 0; int c = 0; for (int q = Math.Max(0, k - 2); q <= Math.Min(K - 1, k + 2); q++) { v += one[q]; c += cnt[q]; } su[j][k] = c > 0 ? v / c : 0; }
        }
        double[][] D = new double[K][]; int[][] from = new int[K][];
        for (int k = 0; k < K; k++)
        {
            D[k] = new double[J]; from[k] = new int[J]; double t = k * hop;
            for (int j = 0; j < J; j++)
            {
                if (k == 0) { D[k][j] = su[j][k]; continue; }
                double best = D[k - 1][j]; int bi = j;
                for (int q = 0; q < J; q++)
                {
                    if (q == j || D[k - 1][q] - 1.0 <= best) continue;
                    double ph = (t - ic[q]) / sl[q], d = ic[q] + sl[q] * Math.Round(ph), e = (d - ic[j]) / sl[j]; e = Math.Abs(e - Math.Round(e)) * sl[j];
                    double ratio = Math.Abs(sl[q] / sl[j] - 1), cost = e < 0.020 && ratio < 0.03 ? 1.5 : (ratio > 0.03 ? 16.0 : 100.0);
                    if (D[k - 1][q] - cost > best) { best = D[k - 1][q] - cost; bi = q; }
                }
                D[k][j] = best + su[j][k]; from[k][j] = bi;
            }
        }
        int[] path = new int[K]; for (int j = 1; j < J; j++) if (D[K - 1][j] > D[K - 1][path[K - 1]]) path[K - 1] = j;
        for (int k = K - 1; k > 0; k--) path[k - 1] = from[k][path[k]];
        List<double> g = new List<double>(); int cur = path[0];
        for (double t = ic[cur] + sl[cur] * Math.Ceiling(-ic[cur] / sl[cur] - 0.02); t < hop; t += sl[cur]) g.Add(t);
        for (int k = 1; k < K; k++)
        {
            double to = (k + 1) * hop; if (k == K - 1) to = len;
            if (path[k] != cur)
            {   // exact place of the change: try every beat of the old line within 2.5 s
                int a = cur, nw = path[k]; double t0 = k * hop, best = double.MinValue, la = g[g.Count - 1], fb = la + sl[nw];
                for (double p = t0 - 2.5; p <= t0 + 2.5; p += sl[a])
                {
                    double A = ic[a] + sl[a] * Math.Round((p - ic[a]) / sl[a]), B = ic[nw] + sl[nw] * Math.Ceiling((A + 0.75 * Math.Min(sl[a], sl[nw]) - ic[nw]) / sl[nw]);
                    if (A < 0) continue;
                    double v = 0; int c = 0;
                    for (double t = A; t > t0 - 3.5; t -= sl[a]) { v += At(s, dt, t); c++; }
                    for (double t = B; t < t0 + 3.5; t += sl[nw]) { v += At(s, dt, t); c++; }
                    v = v / Math.Max(1, c); double gap = B - A;
                    v -= 1.2 * Math.Min(Math.Abs(Math.Log(gap / sl[a])), Math.Abs(Math.Log(gap / sl[nw])));
                    if (v > best) { best = v; la = A; fb = B; }
                }
                while (g.Count > 0 && g[g.Count - 1] > la + 0.01) g.RemoveAt(g.Count - 1);
                for (double t = (g.Count > 0 ? g[g.Count - 1] : la) + sl[a]; t <= la + 0.01; t += sl[a]) g.Add(t);
                for (double t = fb; t < to; t += sl[nw]) g.Add(t);
                cur = nw; continue;
            }
            double last = g.Count > 0 ? g[g.Count - 1] : ic[cur] - sl[cur];
            for (double t = ic[cur] + sl[cur] * (Math.Round((last - ic[cur]) / sl[cur]) + 1); t < to; t += sl[cur]) g.Add(t);
        }
        return g.ToArray();
    }
    private static double At(double[] s, double dt, double t)
    {
        int c = (int)Math.Round((t - 0.0045) / dt); double v = 0; for (int q = c - 3; q <= c + 3; q++) if (q >= 0 && q < s.Length && s[q] > v) v = s[q];
        return Math.Min(3.0, v);
    }

    private static void Fit(BeatGridResult r, double[] bt, double[] w, int N, List<double> lineIc, List<double> lineSl)
    {
        double[] W0 = new double[N + 1], X1 = new double[N + 1], X2 = new double[N + 1], Y1 = new double[N + 1], Y2 = new double[N + 1], XY = new double[N + 1];
        double[] ww = (double[])w.Clone();
        double per0 = (bt[N - 1] - bt[0]) / (N - 1);
        int[] cut = new int[N + 1];
        for (int pass = 0; pass < 3; pass++)
        {
            for (int i = 0; i < N; i++)
            {
                double y = bt[i] - bt[0] - per0 * i, q = ww[i] + 1e-6;
                W0[i + 1] = W0[i] + q; X1[i + 1] = X1[i] + q * i; X2[i + 1] = X2[i] + q * i * (double)i; Y1[i + 1] = Y1[i] + q * y; Y2[i + 1] = Y2[i] + q * y * y; XY[i + 1] = XY[i] + q * i * y;
            }
            double[] best = new double[N + 1]; for (int i = 1; i <= N; i++) best[i] = double.MaxValue;
            for (int e = 1; e <= N; e++)
                for (int b = 0; b < e; b++)
                {
                    if (best[b] == double.MaxValue || (e - b < 6 && !(b == 0 && e == N))) continue;
                    double sl, ic, er = Line(W0, X1, X2, Y1, Y2, XY, b, e, out sl, out ic);
                    double v = best[b] + er / (0.010 * 0.010) + 40.0;
                    if (v < best[e]) { best[e] = v; cut[e] = b; }
                }
            // beats far from their piece (tracker slips) get no say in the next pass
            for (int e = N; e > 0; e = cut[e])
            {
                double sl, ic; Line(W0, X1, X2, Y1, Y2, XY, cut[e], e, out sl, out ic);
                for (int i = cut[e]; i < e; i++) { double d = Math.Abs(bt[i] - bt[0] - per0 * i - (ic + sl * i)); ww[i] = w[i] * (d > 0.030 ? 0.02 : 1.0); }
            }
        }
        List<int> cuts = new List<int>(); for (int e = N; e > 0; e = cut[e]) cuts.Insert(0, cut[e]); cuts.Add(N);
        List<int> kb = new List<int>(); List<double> kt = new List<double>(); double lastSl = 0, lastIc = 0;
        for (int q = 0; q + 1 < cuts.Count; q++)
        {
            double sl, ic; Line(W0, X1, X2, Y1, Y2, XY, cuts[q], cuts[q + 1], out sl, out ic);
            double t = bt[0] + per0 * cuts[q] + ic + sl * cuts[q];
            if (lineIc != null) { lineIc.Add(bt[0] + ic); lineSl.Add(per0 + sl); }
            if (q == 0) { kb.Add(0); kt.Add(t); }
            else
            {
                // both pieces meet somewhere near the cut: take the beat where they agree best
                int at = cuts[q]; double gap = double.MaxValue;
                for (int i = Math.Max(kb[kb.Count - 1] + 2, cuts[q] - 2); i <= Math.Min(N - 1, cuts[q] + 2); i++)
                { double g = Math.Abs((lastIc + lastSl * i) - (ic + sl * i)); if (g < gap) { gap = g; at = i; } }
                double ta = bt[0] + per0 * at + lastIc + lastSl * at, tb = bt[0] + per0 * at + ic + sl * at;
                if (gap <= 0.015) { kb.Add(at); kt.Add((ta + tb) / 2); }
                else
                {   // a pause or a jump: the beat between the two pieces gets its own length
                    at = cuts[q]; int b1 = at - 1; double t1 = bt[0] + per0 * b1 + lastIc + lastSl * b1, t2 = bt[0] + per0 * at + ic + sl * at;
                    if (b1 > kb[kb.Count - 1]) { kb.Add(b1); kt.Add(t1); }
                    kb.Add(at); kt.Add(Math.Max(kt[kt.Count - 1] + 0.05, t2));
                }
            }
            lastSl = sl; lastIc = ic;
        }
        r.KnotBeat = kb.ToArray(); r.KnotSec = kt.ToArray(); r.EndBpm = 60.0 / Math.Max(0.05, per0 + lastSl);
    }
    private static double Line(double[] W0, double[] X1, double[] X2, double[] Y1, double[] Y2, double[] XY, int b, int e, out double sl, out double ic)
    {
        double n = W0[e] - W0[b], x = X1[e] - X1[b], y = Y1[e] - Y1[b], xx = X2[e] - X2[b], yy = Y2[e] - Y2[b], xy = XY[e] - XY[b];
        double mx = x / n, my = y / n, sx = xx - x * mx, sxy = xy - x * my, sy = yy - y * my;
        sl = sx > 1e-12 ? sxy / sx : 0.0; ic = my - sl * mx;
        return Math.Max(0.0, sy - sl * sxy);
    }

    public static double SecAt(double[] kb, double[] ks, double endBpm, double beat)
    {
        int k = 0; while (k + 1 < kb.Length && kb[k + 1] <= beat) k++;
        double per = k + 1 < kb.Length ? (ks[k + 1] - ks[k]) / (kb[k + 1] - kb[k]) : 60.0 / endBpm;
        return ks[k] + (beat - kb[k]) * per;
    }
    public static double SecAt(int[] kb, double[] ks, double endBpm, double beat)
    {
        int k = 0; while (k + 1 < kb.Length && kb[k + 1] <= beat) k++;
        double per = k + 1 < kb.Length ? (ks[k + 1] - ks[k]) / (kb[k + 1] - kb[k]) : 60.0 / endBpm;
        return ks[k] + (beat - kb[k]) * per;
    }

    // Which beat is "one": bass accents on the beats, voted separately between big tempo changes.
    private static void Downbeats(BeatGridResult r, float[] x, int N, int meter)
    {
        float[] lo = new float[x.Length]; double a = 1 - Math.Exp(-2 * Math.PI * 130.0 / Rate), y1 = 0, y2 = 0;
        for (int i = 0; i < x.Length; i++) { y1 += a * (x[i] - y1); y2 += a * (y1 - y2); lo[i] = (float)y2; }
        List<int> sec = new List<int>(); sec.Add(0);
        double last = -1;
        for (int k = 0; k < r.KnotBeat.Length; k++)
        {
            double per = k + 1 < r.KnotBeat.Length ? (r.KnotSec[k + 1] - r.KnotSec[k]) / (r.KnotBeat[k + 1] - r.KnotBeat[k]) : 60.0 / r.EndBpm;
            if (last > 0 && Math.Abs(per / last - 1) > 0.03 && r.KnotBeat[k] - sec[sec.Count - 1] >= meter) sec.Add(r.KnotBeat[k]);
            last = per;
        }
        sec.Add(N); List<int> down = new List<int>(); int cur = 0;
        for (int q = 0; q + 1 < sec.Count; q++)
        {
            double[] v = new double[meter]; double sum = 0;
            for (int b = sec[q]; b < sec[q + 1]; b++)
            {
                int s0 = (int)(SecAt(r.KnotBeat, r.KnotSec, r.EndBpm, b) * Rate), len = Rate / 12; double e1 = 0, e0 = 0;
                for (int i = 0; i < len; i++) { int j = s0 + i; if (j >= 0 && j < lo.Length) e1 += lo[j] * lo[j]; j = s0 - 200 - i; if (j >= 0 && j < lo.Length) e0 += lo[j] * lo[j]; }
                double g = Math.Max(0, Math.Sqrt(e1 / len) - Math.Sqrt(e0 / len)); v[b % meter] += g; sum += g;
            }
            int top = 0; for (int m = 1; m < meter; m++) if (v[m] > v[top]) top = m;
            // a new section: the change itself is most likely a bar line unless the bass clearly says otherwise
            int pre = q == 0 ? 0 : sec[q] % meter;
            if (v[top] < v[pre] * 1.15) top = pre;
            int first = sec[q]; while (first % meter != top) first++;
            if (q == 0 || (first - cur) % meter != 0) { down.Add(first); cur = first; }
        }
        r.Down = down.ToArray();
    }
}