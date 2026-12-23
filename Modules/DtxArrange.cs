// v0.9 (2026-12-17): section editing of the BGM (cut out / repeat whole bars, volume curve).
// One renderer for the preview AND the exported file, so what is heard is what is written.
using System;
using System.Collections.Generic;
using System.IO;
using NAudio.Wave;

public sealed class DtxArrangeAudio {
    public float[] Data = new float[0];
    public int Channels, Rate;
    public long Frames;
    public double Seconds { get { return Rate > 0 ? Frames / (double)Rate : 0; } }
    public static DtxArrangeAudio Load(string path) {
        using (var r = new AudioFileReader(path)) {
            var a = new DtxArrangeAudio { Channels = r.WaveFormat.Channels, Rate = r.WaveFormat.SampleRate };
            if (a.Channels < 1 || a.Rate < 8000) throw new InvalidDataException("Unsupported audio format: " + path);
            long expect = Math.Max(1L, r.Length / 4);
            if (expect > (long)a.Rate * a.Channels * 1800) throw new InvalidDataException("Audio longer than 30 minutes: " + path);
            var buf = new float[expect + a.Channels];
            long got = 0; int n;
            while (true) {
                if (got >= buf.Length) {
                    if (got > (long)a.Rate * a.Channels * 1800) throw new InvalidDataException("Audio longer than 30 minutes: " + path);
                    Array.Resize(ref buf, buf.Length + a.Rate * a.Channels);
                }
                n = r.Read(buf, (int)got, (int)Math.Min(1 << 18, buf.Length - got));
                if (n <= 0) break;
                got += n;
            }
            a.Data = buf; a.Frames = got / a.Channels;
            return a;
        }
    }
}

// Sections are ranges of the source file (seconds). Section i starts in the result where section i-1 ends.
// Join: the previous section goes on for a moment under the new one BEFORE the join and is gone AT the join, so the first
// hit of the new section keeps its full attack and the length (= the beat) does not change.
public sealed class DtxArrangeSource : ISampleProvider {
    private readonly DtxArrangeAudio a;
    private readonly long[] s0, d0; private readonly long total; private readonly long xf;
    private readonly double[] et, eg;
    private long pos; private int seg, ev;
    public float Peak; public long Clipped;
    public WaveFormat WaveFormat { get; private set; }
    public long TotalFrames { get { return total; } }
    public long Position { get { return pos; } set { pos = Math.Max(0, Math.Min(total, value)); seg = 0; ev = 0; } }
    public DtxArrangeSource(DtxArrangeAudio audio, double[] start, double[] end, double fadeSec, double[] envT, double[] envG) {
        if (start.Length == 0 || start.Length != end.Length || envT.Length != envG.Length) throw new ArgumentException("sections");
        a = audio; int n = start.Length; s0 = new long[n]; d0 = new long[n + 1];
        double sum = 0;
        for (int i = 0; i < n; i++) {
            if (end[i] < start[i]) throw new ArgumentException("section " + i);
            s0[i] = (long)Math.Round(start[i] * a.Rate);
            d0[i] = (long)Math.Round(sum * a.Rate);   // rounded from the running sum: joins never drift
            sum += end[i] - start[i];
        }
        total = d0[n] = (long)Math.Round(sum * a.Rate);
        xf = (long)Math.Round(Math.Max(0, fadeSec) * a.Rate);
        et = envT; eg = envG;
        WaveFormat = WaveFormat.CreateIeeeFloatWaveFormat(a.Rate, a.Channels);
    }
    // Start line / end line (audio-only mode), seconds of the result: nothing outside is heard or written; fade in from a, fade out until b.
    private long r0 = 0, r1 = long.MaxValue; private double fi, fo;
    public void SetTrim(double a0, double b0, double fadeIn, double fadeOut) {
        r0 = Math.Max(0, Math.Min(total, (long)Math.Round(a0 * a.Rate))); r1 = Math.Max(r0, Math.Min(total, (long)Math.Round(b0 * a.Rate)));
        fi = Math.Max(0, fadeIn * a.Rate); fo = Math.Max(0, fadeOut * a.Rate);
    }
    public double OutSeconds { get { return (Math.Min(r1, total) - r0) / (double)a.Rate; } }
    private double Fade(long p) {
        double g = 1.0, e = Math.Min(r1, total) - p;
        if (fi > 0 && p - r0 < fi) g = Math.Max(0, p - r0) / fi;
        if (fo > 0 && e < fo) g = Math.Min(g, Math.Max(0, e) / fo);
        return g;
    }
    public double GainAt(double t) { int k = 0; return Gain(t, ref k) * Fade((long)(t * a.Rate)); }
    private double Gain(double t, ref int k) {
        int n = et.Length; if (n == 0) return 1.0;
        if (t <= et[0]) return eg[0];
        if (t >= et[n - 1]) return eg[n - 1];
        while (k < n - 2 && t >= et[k + 1]) k++;
        double w = et[k + 1] - et[k];
        return w <= 0 ? eg[k + 1] : eg[k] + (eg[k + 1] - eg[k]) * (t - et[k]) / w;
    }
    private float Src(long frame, int c) { return frame < 0 || frame >= a.Frames ? 0f : a.Data[frame * a.Channels + c]; }
    public int Read(float[] buffer, int offset, int count) {
        int ch = a.Channels, frames = (int)Math.Min(count / ch, total - pos), last = s0.Length - 1;
        for (int f = 0; f < frames; f++) {
            while (seg < last && pos >= d0[seg + 1]) seg++;
            long into = pos - d0[seg], left = d0[seg + 1] - pos, src = s0[seg] + into;
            double g = pos < r0 || pos >= r1 ? 0.0 : Gain(pos / (double)a.Rate, ref ev) * Fade(pos);
            long x = 0;
            if (seg < last) x = Math.Min(xf, d0[seg + 1] - d0[seg]);
            for (int c = 0; c < ch; c++) {
                double v = Src(src, c);
                if (x > 0 && left <= x) { double w = 1.0 - left / (double)x; v = v * (1.0 - w) + Src(s0[seg + 1] - left, c) * w; }
                v *= g;
                double m = Math.Abs(v); if (m > Peak) Peak = (float)m;
                if (m > 1.0) { Clipped++; v = v > 0 ? 1.0 : -1.0; }
                buffer[offset + f * ch + c] = (float)v;
            }
            pos++;
        }
        return frames * ch;
    }
    public void WriteWav16(string path) { WriteWav16(path, 0); }
    public void WriteWav16(string path, double leadSilence) {
        Position = r0; Peak = 0; Clipped = 0;
        long togo = (Math.Min(r1, total) - r0) * a.Channels;
        using (var w = new WaveFileWriter(path, new WaveFormat(a.Rate, 16, a.Channels))) {
            var buf = new float[4096 * a.Channels]; var bytes = new byte[buf.Length * 2]; int n;
            for (long z = (long)Math.Round(Math.Max(0, leadSilence) * a.Rate) * a.Channels * 2; z > 0; ) { int m = (int)Math.Min(z, bytes.Length); w.Write(bytes, 0, m); z -= m; }
            while (togo > 0 && (n = Read(buf, 0, (int)Math.Min(togo, buf.Length))) > 0) {
                togo -= n;
                for (int i = 0; i < n; i++) { short s = (short)Math.Round(buf[i] * 32767.0); bytes[i * 2] = (byte)(s & 0xFF); bytes[i * 2 + 1] = (byte)((s >> 8) & 0xFF); }
                w.Write(bytes, 0, n * 2);
            }
        }
        Position = 0;
    }
    // Highest peak per screen column of the RESULT, from the peaks of the source file.
    public double[] Columns(float[] pk, double perSec, double start, double len, int cols) {
        var r = new double[cols]; int n = s0.Length, k = 0, e = 0;
        for (int c = 0; c < cols; c++) {
            double t0 = start + len * c / cols, t1 = start + len * (c + 1) / cols, m = 0;
            double step = Math.Max(1.0 / perSec, 1e-4);
            for (double t = t0; t < t1 || t == t0; t += step) {
                long fr = (long)(t * a.Rate); if (fr >= total) break;
                while (k < n - 1 && fr >= d0[k + 1]) k++;
                int i = (int)((s0[k] + fr - d0[k]) / (double)a.Rate * perSec);
                if (i >= 0 && i < pk.Length && pk[i] > m) m = pk[i];
            }
            long mid = (long)((t0 + t1) / 2 * a.Rate);   // outside the lines the wave stays as it is (the window darkens it)
            r[c] = m * Gain((t0 + t1) / 2, ref e) * (mid >= r0 && mid < r1 ? Fade(mid) : 1.0);
        }
        return r;
    }
}