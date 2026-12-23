// DTX Chart Editor v0.4.6 - playback-only C# WPF visual renderer.
// Targets .NET Framework / Windows PowerShell 5.1; no SoundWave code used.
// Audio samples and rendering share the DTX tempo map; UI code is not called per frame.
using System;
using System.Collections.Generic;
using System.Globalization;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Shapes;

public sealed class DtxVisualNote {
    public int Bar { get; set; }
    public double Fraction { get; set; }
    public int Lane { get; set; }
    public string SoundId { get; set; }
}
// Narrow waveform column beside the chart. It only reads data and draws; it never touches the DTX.
public sealed class DtxWaveStrip : FrameworkElement {
    private float[] peaks = new float[0];
    private double perSecond = 200.0, offsetSec = 0.0, gain = 1.0;
    private double[] barBeats = new double[] { 0.0, 4.0 };
    private double[] segBeat = new double[] { 0.0 }, segSec = new double[] { 0.0 }, segBpm = new double[] { 120.0 };
    private double origin; private bool playing;
    public double BarHeight = 170.0;
    private readonly Brush back, fill, barLine, judgeBrush;
    public DtxWaveStrip() {
        IsHitTestVisible = false; ClipToBounds = true;
        back = Freeze(new SolidColorBrush(Color.FromRgb(0x0C, 0x13, 0x24)));
        fill = Freeze(new SolidColorBrush(Color.FromArgb(0xE0, 0x4F, 0xC3, 0xE0)));
        barLine = Freeze(new SolidColorBrush(Color.FromRgb(0x2A, 0x3A, 0x5C)));
        judgeBrush = Freeze(new SolidColorBrush(Color.FromRgb(0xF3, 0x3E, 0x52)));
    }
    private static Brush Freeze(Brush b) { if (b.CanFreeze) b.Freeze(); return b; }
    public void SetTempo(double[] bars, double[] beats, double[] secs, double[] bpms) {
        if (bars == null || bars.Length < 2 || beats == null || beats.Length < 1 || secs.Length != beats.Length || bpms.Length != beats.Length) return;
        barBeats = bars; segBeat = beats; segSec = secs; segBpm = bpms; InvalidateVisual();
    }
    public void SetData(float[] data, double peaksPerSecond, double startSeconds) {
        peaks = data ?? new float[0]; perSecond = peaksPerSecond > 1 ? peaksPerSecond : 200.0; offsetSec = startSeconds;
        float max = 0f; foreach (float p in peaks) if (p > max) max = p;
        gain = max > 0.0001f ? 0.98 / max : 1.0;
        InvalidateVisual();
    }
    public void SetOrigin(double bar, bool isPlaying, double barHeight) {
        origin = bar; playing = isPlaying; if (barHeight > 4) BarHeight = barHeight; InvalidateVisual();
    }
    private double SecAtBar(double bar) {
        int last = barBeats.Length - 2;
        int w = (int)Math.Floor(bar); if (w < 0) w = 0; if (w > last) w = last;
        double beat = barBeats[w] + (bar - w) * (barBeats[w + 1] - barBeats[w]);
        int i = segBeat.Length - 1;
        while (i > 0 && segBeat[i] > beat) i--;
        return segSec[i] + (beat - segBeat[i]) * 60.0 / segBpm[i];
    }
    // ---- v0.9 side lanes: low-end accents (left) + tempo curve of the BGM (right). Once SetBass has been
    // called the old full envelope is no longer drawn.
    private bool lanes;
    private double[] accSec = new double[0]; private float[] accStr = new float[0];
    private double[] tSec = new double[0], tBpm = new double[0], tConf = new double[0];
    public double TempoDevLimit = 0.02;   // 2 % away from the chart BPM ...
    public double TempoConfMin = 2.0;     // ... with a clear beat ...
    public int TempoMinRun = 5;           // ... for 5 windows (1 s apart) in a row = suspected tempo change
    public double TempoRange = 0.12;      // the lane shows -12 % .. +12 % around the chart BPM
    public string Status = "";
    public void SetBass(double[] accentSec, float[] strength, double[] tempoSec, double[] tempoBpm, double[] tempoConf) {
        lanes = true;
        accSec = accentSec ?? new double[0]; accStr = strength ?? new float[0];
        tSec = tempoSec ?? new double[0]; tBpm = tempoBpm ?? new double[0]; tConf = tempoConf ?? new double[0];
        InvalidateVisual();
    }
    public void SetLaneStatus(string text) { lanes = true; Status = text ?? ""; InvalidateVisual(); }
    // Bars where a suspected tempo change starts (same rule as the orange "?"), for the status bar.
    public double[] SuspectBars() {
        int n = Math.Min(tSec.Length, Math.Min(tBpm.Length, tConf.Length));
        double[] chart = new double[n];
        for (int i = 0; i < n; i++) chart[i] = ChartBpmAtChartSec(tSec[i] + offsetSec);
        int[] cls = ClassifyTempo(tBpm, tConf, chart, TempoDevLimit, TempoConfMin, TempoMinRun);
        var list = new List<double>();
        for (int i = 0; i < n; i++) if (cls[i] == 1 && (i == 0 || cls[i - 1] != 1)) list.Add(BarAtChartSec(tSec[i] + offsetSec));
        return list.ToArray();
    }    public int AccentCount { get { return accSec.Length; } }
    public int TempoCount { get { return tSec.Length; } }
    // bpm folded by x0.5 / x1 / x2 to the chart scale (a half-time feel is not a tempo change)
    public static double FoldToChart(double bpm, double chart) {
        if (bpm <= 0 || chart <= 0) return bpm;
        double best = bpm, bd = Math.Abs(bpm / chart - 1);
        foreach (double f in new double[] { 0.5, 2.0 }) { double v = bpm * f, d = Math.Abs(v / chart - 1); if (d < bd) { bd = d; best = v; } }
        return best;
    }
    // 0 = follows the chart, 1 = suspected tempo change (steady, confident, >= minRun in a row), 2 = unclear (faded)
    public static int[] ClassifyTempo(double[] bpm, double[] conf, double[] chart, double devLimit, double confMin, int minRun) {
        int n = bpm.Length; int[] c = new int[n];
        double[] v = new double[n];
        for (int i = 0; i < n; i++) v[i] = FoldToChart(bpm[i], chart[i]);
        for (int i = 0; i < n; i++) {
            double dev = chart[i] > 0 ? v[i] / chart[i] - 1 : 0;
            c[i] = conf[i] < confMin ? 2 : (Math.Abs(dev) >= devLimit ? 3 : 0);   // 3 = deviating, run not checked yet
        }
        int s = 0;
        while (s < n) {
            if (c[s] != 3) { s++; continue; }
            int e = s;
            while (e + 1 < n && c[e + 1] == 3 && Math.Abs(v[e + 1] / v[s] - 1) < devLimit * 0.75) e++;
            int code = (e - s + 1 >= minRun) ? 1 : 2;
            for (int k = s; k <= e; k++) c[k] = code;
            s = e + 1;
        }
        return c;
    }
    private double BarAtChartSec(double sec) {
        int i = segSec.Length - 1;
        while (i > 0 && segSec[i] > sec) i--;
        double beat = segBeat[i] + (sec - segSec[i]) * segBpm[i] / 60.0;
        int lo = 0, hi = barBeats.Length - 2;
        if (beat <= barBeats[0]) return 0;
        while (lo < hi) { int mid = (lo + hi + 1) / 2; if (barBeats[mid] <= beat) lo = mid; else hi = mid - 1; }
        double width = Math.Max(1e-6, barBeats[lo + 1] - barBeats[lo]);
        return lo + Math.Min(1.0, (beat - barBeats[lo]) / width);
    }
    private double ChartBpmAtChartSec(double sec) {
        int i = segSec.Length - 1;
        while (i > 0 && segSec[i] > sec) i--;
        return segBpm[i];
    }
    private static Brush B(byte a, byte r, byte g, byte b) { var x = new SolidColorBrush(Color.FromArgb(a, r, g, b)); x.Freeze(); return x; }
    private static readonly Brush laneBack2 = B(0xFF, 0x0A, 0x10, 0x1E), divider = B(0xFF, 0x22, 0x30, 0x4E), headBrush = B(0xFF, 0x6F, 0x80, 0xA8),
        refBrush = B(0x99, 0xFF, 0x3B, 0x3B), guideBrush = B(0x40, 0xFF, 0xFF, 0xFF),
        okBrush = B(0xFF, 0x4F, 0xC3, 0xE0), susBrush = B(0xFF, 0xFF, 0x9F, 0x1C), fadeBrush = B(0x60, 0x90, 0x98, 0xA8), qText = B(0xFF, 0x1A, 0x1A, 0x1A);
    private static readonly Typeface laneFace = new Typeface(new FontFamily("Consolas"), FontStyles.Normal, FontWeights.SemiBold, FontStretches.Normal);
    private void Text(DrawingContext dc, string s, double x, double y, double size, Brush b, double ppd) {
        var ft = new FormattedText(s, CultureInfo.InvariantCulture, FlowDirection.LeftToRight, laneFace, size, b, ppd);
        dc.DrawText(ft, new Point(x, y));
    }
    private void RenderLanes(DrawingContext dc, double w, double h, double judgeY) {
        double ppd = 1.0; try { ppd = VisualTreeHelper.GetDpi(this).PixelsPerDip; } catch { }
        double bassW = Math.Round(w * 0.42), x0 = bassW + 1, tw = w - x0;
        dc.DrawRectangle(laneBack2, null, new Rect(x0, 0, tw, h));
        dc.DrawRectangle(divider, null, new Rect(bassW, 0, 1, h));
        int firstBar = (int)Math.Floor(origin - (h - judgeY) / BarHeight) - 1;
        int lastBar = (int)Math.Ceiling(origin + judgeY / BarHeight) + 1;
        for (int b = Math.Max(0, firstBar); b <= lastBar; b++) {
            double y = judgeY + (origin - b) * BarHeight;
            if (y >= 0 && y <= h) dc.DrawRectangle(barLine, null, new Rect(0, y, w, 1));
        }
        // left: low-end accents, one tick per accent, longer and brighter = stronger
        double cx = bassW / 2.0, maxW = Math.Max(4.0, bassW - 6.0);
        for (int i = 0; i < accSec.Length; i++) {
            double cs = accSec[i] + offsetSec;
            double y = judgeY + (origin - BarAtChartSec(cs)) * BarHeight;
            if (y < -4 || y > h + 4) continue;
            double s = i < accStr.Length ? Math.Max(0.0, Math.Min(1.0, accStr[i])) : 1.0;
            double len = (0.25 + 0.75 * s) * maxW, th = s >= 0.7 ? 3.0 : 2.0;
            byte a = (byte)(70 + 185 * s);
            Brush br = s >= 0.7 ? B(a, 0xB8, 0xF0, 0xFF) : B(a, 0x4F, 0xC3, 0xE0);
            dc.DrawRectangle(br, null, new Rect(cx - len / 2, y - th / 2, len, th));
        }
        // right: tempo curve; centre line = chart BPM, faint lines = +-2 %
        double tcx = x0 + tw / 2.0, half = Math.Max(4.0, tw / 2.0 - 4.0);
        dc.DrawRectangle(refBrush, null, new Rect(Math.Round(tcx), 0, 1, h));
        double g = TempoDevLimit / TempoRange * half;
        dc.DrawRectangle(guideBrush, null, new Rect(Math.Round(tcx - g), 0, 1, h));
        dc.DrawRectangle(guideBrush, null, new Rect(Math.Round(tcx + g), 0, 1, h));
        int n = Math.Min(tSec.Length, Math.Min(tBpm.Length, tConf.Length));
        if (n > 0) {
            double[] chart = new double[n], ys = new double[n], xs = new double[n], fv = new double[n];
            for (int i = 0; i < n; i++) {
                double cs = tSec[i] + offsetSec;
                chart[i] = ChartBpmAtChartSec(cs);
                ys[i] = judgeY + (origin - BarAtChartSec(cs)) * BarHeight;
                fv[i] = FoldToChart(tBpm[i], chart[i]);
                double dev = chart[i] > 0 ? fv[i] / chart[i] - 1 : 0;
                xs[i] = tcx + Math.Max(-1.0, Math.Min(1.0, dev / TempoRange)) * half;
            }
            int[] cls = ClassifyTempo(tBpm, tConf, chart, TempoDevLimit, TempoConfMin, TempoMinRun);
            for (int i = 0; i < n; i++) {
                if (ys[i] < -60 || ys[i] > h + 60) continue;
                Brush br = cls[i] == 1 ? susBrush : (cls[i] == 2 ? fadeBrush : okBrush);
                if (i > 0 && Math.Abs(ys[i] - ys[i - 1]) < BarHeight * 2) {
                    var pen = new Pen(br, cls[i] == 2 ? 1.0 : 2.0); pen.Freeze();
                    dc.DrawLine(pen, new Point(xs[i - 1], ys[i - 1]), new Point(xs[i], ys[i]));
                }
                dc.DrawEllipse(br, null, new Point(xs[i], ys[i]), 1.6, 1.6);
                if (cls[i] == 1 && (i == 0 || cls[i - 1] != 1)) {   // start of a suspected change
                    dc.DrawRectangle(susBrush, null, new Rect(w - 15, ys[i] - 8, 14, 16));
                    Text(dc, "?", w - 12, ys[i] - 8, 12, qText, ppd);
                }
            }
            // song BPM written at each bar line (nearest window)
            for (int b = Math.Max(0, firstBar); b <= lastBar; b++) {
                double y = judgeY + (origin - b) * BarHeight;
                if (y < 12 || y > h) continue;
                int best = -1; double bd = double.MaxValue;
                for (int i = 0; i < n; i++) { double d = Math.Abs(ys[i] - y); if (d < bd) { bd = d; best = i; } }
                if (best < 0 || bd > BarHeight) continue;
                Brush br = cls[best] == 1 ? susBrush : (cls[best] == 2 ? fadeBrush : okBrush);
                Text(dc, fv[best].ToString("0.0", CultureInfo.InvariantCulture), x0 + 2, y - 12, 9.5, br, ppd);
            }
        }
        Text(dc, "BASS", 3, 2, 9, headBrush, ppd);
        Text(dc, "BPM", x0 + 3, 2, 9, headBrush, ppd);
        if (!string.IsNullOrEmpty(Status)) Text(dc, Status, x0 + 3, 13, 9, headBrush, ppd);
    }
    protected override void OnRender(DrawingContext dc) {
        double w = ActualWidth, h = ActualHeight;
        dc.DrawRectangle(back, null, new Rect(0, 0, w, h));
        if (w < 8 || h < 20) return;
        double judgeY = Math.Max(12.0, h - 24.0);
        if (lanes) { RenderLanes(dc, w, h, judgeY); if (playing) dc.DrawRectangle(judgeBrush, null, new Rect(0, judgeY, w, 3)); return; }
        // Bar lines (same bar -> y mapping as the chart).
        int firstBar = (int)Math.Floor(origin - (h - judgeY) / BarHeight) - 1;
        int lastBar = (int)Math.Ceiling(origin + judgeY / BarHeight) + 1;
        for (int b = Math.Max(0, firstBar); b <= lastBar; b++) {
            double y = judgeY + (origin - b) * BarHeight;
            if (y >= 0 && y <= h) dc.DrawRectangle(barLine, null, new Rect(0, y, w, 1));
        }
        if (peaks.Length > 0) {
            int rows = (int)Math.Ceiling(h);
            double[] secs = new double[rows + 2];
            for (int y = 0; y <= rows + 1; y++) secs[y] = SecAtBar(origin + (judgeY - y) / BarHeight);
            double cx = w / 2.0, maxHalf = Math.Max(2.0, w / 2.0 - 3.0);
            var left = new List<Point>(rows + 2); var right = new List<Point>(rows + 2);
            for (int y = 0; y <= rows; y++) {
                double t0 = secs[y + 1], t1 = secs[y];
                int i0 = (int)Math.Floor((t0 - offsetSec) * perSecond), i1 = (int)Math.Ceiling((t1 - offsetSec) * perSecond);
                if (i1 < i0) { int tmp = i0; i0 = i1; i1 = tmp; }
                float v = 0f;
                if (i1 >= 0 && i0 < peaks.Length) {
                    int a = Math.Max(0, i0), z = Math.Min(peaks.Length - 1, Math.Max(i1, a));
                    for (int k = a; k <= z; k++) if (peaks[k] > v) v = peaks[k];
                }
                double amp = Math.Min(1.0, v * gain);
                double hw = Math.Pow(amp, 0.7) * maxHalf;
                left.Add(new Point(cx - hw, y + 0.5)); right.Add(new Point(cx + hw, y + 0.5));
            }
            var geo = new StreamGeometry();
            using (StreamGeometryContext ctx = geo.Open()) {
                ctx.BeginFigure(left[0], true, true);
                ctx.PolyLineTo(left, true, false);
                right.Reverse();
                ctx.PolyLineTo(right, true, false);
            }
            geo.Freeze();
            dc.DrawGeometry(fill, null, geo);
        }
        if (playing) dc.DrawRectangle(judgeBrush, null, new Rect(0, judgeY, w, 3));
    }
}
public sealed class DtxMarkLine {
    public int Bar { get; set; }
    public double Fraction { get; set; }
    public string Label { get; set; }
}
// BPM marks during playback: Kind 0 = real BPM change (red line + "!" by the bar number + "145.5 BPM"),
// Kind 1 = suspected tempo change from the anchors (orange "?" at the left + label on the right).
public sealed class DtxTempoMark {
    public int Bar { get; set; }
    public double Fraction { get; set; }
    public string Label { get; set; }
    public int Kind { get; set; }
}
public sealed class DtxTempoPoint {
    public double Beat { get; set; }
    public double Seconds { get; set; }
    public double Bpm { get; set; }
}
public sealed class DtxSmoothRenderer : IDisposable {
    private readonly Canvas chart;
    private readonly Func<double> audioPosition;
    private readonly Func<double> queuedAhead;
    private readonly Func<bool> clockActive;
    private readonly System.Diagnostics.Stopwatch frameWatch=System.Diagnostics.Stopwatch.StartNew();
    private readonly double[] barBeats;
    private readonly DtxTempoPoint[] tempos;
    private readonly DtxVisualNote[] notes;
    private DtxMarkLine[] marks = new DtxMarkLine[0];
    public DtxWaveStrip Strip; // optional side waveform, driven by the same bar coordinate
    // Editor-only bookmarks: never audio, never saved into the DTX.
    public void SetMarks(DtxMarkLine[] value) {
        marks = value ?? new DtxMarkLine[0];
        if (disposed) return;
        anchorBar = Double.NaN; // redraw on the next frame
        if (!running) Rebuild(GetBar(audioPosition()));
    }
    private DtxTempoMark[] tempoMarks = new DtxTempoMark[0];
    public int TempoMarkCount { get { return tempoMarks.Length; } }
    public void SetTempoMarks(DtxTempoMark[] value) {
        tempoMarks = value ?? new DtxTempoMark[0];
        if (disposed) return;
        anchorBar = Double.NaN;
        if (!running) Rebuild(GetBar(audioPosition()));
    }
    private readonly Brush[] laneBrushes;
    private readonly Brush[] laneHighlightBrushes;
    private readonly bool[] laneHighlights = new bool[11];
    public void SetLaneHighlight(int lane, bool enabled) {
        if (lane < 0 || lane >= laneHighlights.Length) throw new ArgumentOutOfRangeException("lane");
        if (disposed) return;
        if (laneHighlights[lane] == enabled) return;
        laneHighlights[lane] = enabled;
        anchorBar = Double.NaN; // Force the next frame to redraw its tinted background.
        if (!running) Rebuild(GetBar(audioPosition()));
    }
    private readonly Brush noteTextBrush;
    private readonly Typeface noteTypeface;
    private readonly Canvas host;
    private readonly Image image;
    private readonly Rectangle judge;
    private readonly TranslateTransform transform;
    private readonly Dictionary<string, Brush> brushes = new Dictionary<string, Brush>();
    private readonly double barHeight;
    private readonly double noteHeight;
    private double anchorBar = Double.NaN;
    private double lastWidth = -1;
    private double lastHeight = -1;
    private int tempoCursor, barCursor;
    private int renderedFrames, redrawn;
    private double maxDelta, previousSeconds = Double.NaN;
    private double latestBar;
    private DateTime lastReport = DateTime.UtcNow;
    private bool running, disposed;
    private readonly EventHandler frameHandler;
    private readonly SizeChangedEventHandler sizeHandler;
    private readonly Brush judgeBrush;
    private readonly Brush majorLineBrush;
    private readonly Brush minorLineBrush;
    private readonly Brush barLabelBrush;
    private const double Left = 54.0;
    private double maxFrameGapMs, maxRedrawMs;
    private double totalGapMs, maxQueueAheadMs;
    private int frameGapSamples;
    private double lastFrameElapsedMs=Double.NaN;
    public double AudioLatencyCompensationMs { get; set; }
    public double CurrentBar { get { return latestBar; } }
    public string Diagnostic { get; private set; }

    public DtxSmoothRenderer(Canvas target, object audioEngine,
        double[] bars, DtxTempoPoint[] tempoPoints, DtxVisualNote[] visualNotes,
        string[] laneColors, double pixelsPerBar, double pixelsPerNote) {
        if (target == null || audioEngine == null || bars == null || bars.Length < 2 || tempoPoints == null || tempoPoints.Length == 0)
            throw new ArgumentException("Playback renderer requires Canvas, audio clock and tempo map");
        chart = target;
        TextOptions.SetTextFormattingMode(chart, TextFormattingMode.Display);
        TextOptions.SetTextRenderingMode(chart, TextRenderingMode.ClearType);
        var getter = audioEngine.GetType().GetProperty("PositionSeconds").GetGetMethod();
        audioPosition = (Func<double>)Delegate.CreateDelegate(typeof(Func<double>), audioEngine, getter);
        var q = audioEngine.GetType().GetProperty("QueuedAheadMs");
        if (q != null) queuedAhead = (Func<double>)Delegate.CreateDelegate(typeof(Func<double>), audioEngine, q.GetGetMethod());
        var c = audioEngine.GetType().GetProperty("DeviceClockActive");
        if (c != null) clockActive = (Func<bool>)Delegate.CreateDelegate(typeof(Func<bool>), audioEngine, c.GetGetMethod());
        barBeats = bars; tempos = tempoPoints; notes = visualNotes ?? new DtxVisualNote[0];
        barHeight = pixelsPerBar; noteHeight = pixelsPerNote;
        noteTextBrush = GetBrush("#FFFFFF");
        noteTypeface = new Typeface(new FontFamily("Consolas"), FontStyles.Normal, FontWeights.Bold, FontStretches.Normal);
        if (barHeight <= 0 || noteHeight <= 0) throw new ArgumentException("Invalid chart dimensions");
        laneBrushes = new Brush[11];
        laneHighlightBrushes = new Brush[11];
        for (int i = 0; i < laneBrushes.Length; i++) {
            laneBrushes[i] = GetBrush(laneColors[i]);
            Color color = ((SolidColorBrush)laneBrushes[i]).Color;
            var tint = new SolidColorBrush(Color.FromArgb(26, color.R, color.G, color.B));
            tint.Freeze();
            laneHighlightBrushes[i] = tint;
        }
        judgeBrush = GetBrush("#F33E52");
        majorLineBrush = GetBrush("#354360"); minorLineBrush = GetBrush("#24324A");
        barLabelBrush = GetBrush("#70DCEC");
        host = new Canvas(); host.IsHitTestVisible = false; host.ClipToBounds = true;
        image = new Image(); image.Stretch = Stretch.None; image.IsHitTestVisible = false;
        image.HorizontalAlignment = HorizontalAlignment.Left;
        image.VerticalAlignment = VerticalAlignment.Top;
        transform = new TranslateTransform(); image.RenderTransform = transform;
        judge = new Rectangle(); judge.Height = 3; judge.Fill = judgeBrush; judge.IsHitTestVisible = false;
        host.Children.Add(image); host.Children.Add(judge);
        chart.Children.Clear(); chart.Children.Add(host);
        AudioLatencyCompensationMs = 0.0;
        frameHandler = new EventHandler(OnFrame);
        sizeHandler = new SizeChangedEventHandler(OnSizeChanged);
        chart.SizeChanged += sizeHandler;
        Rebuild(GetBar(audioPosition()));
    }
    private Brush GetBrush(string name) {
        Brush b; if (brushes.TryGetValue(name, out b)) return b;
        b = (Brush)new BrushConverter().ConvertFromString(name);
        if (b.CanFreeze) b.Freeze(); brushes.Add(name, b); return b;
    }
    private double GetBar(double sec) {
        int i = Math.Min(Math.Max(tempoCursor,0),tempos.Length - 1);
        while (i+1 < tempos.Length && tempos[i+1].Seconds <= sec) i++;
        while (i > 0 && tempos[i].Seconds > sec) i--;
        tempoCursor=i;
        double beat = tempos[i].Beat + (sec-tempos[i].Seconds)*tempos[i].Bpm/60.0;
        int b = Math.Min(Math.Max(barCursor,0),barBeats.Length - 2);
        while (b+1 < barBeats.Length-1 && barBeats[b+1] <= beat) b++;
        while (b>0 && barBeats[b] > beat) b--;
        barCursor=b;
        double fraction=(beat-barBeats[b])/Math.Max(0.000001,barBeats[b+1]-barBeats[b]);
        return b+Math.Max(0.0,Math.Min(1.0,fraction));
    }
    private void OnSizeChanged(object sender, SizeChangedEventArgs e) {
        if (!disposed) anchorBar = Double.NaN;
    }
    private void OnFrame(object sender, EventArgs args) {
        if (!running || disposed) return;
        double sec = Math.Max(0.0, audioPosition() - AudioLatencyCompensationMs / 1000.0);
        double bar = GetBar(sec); latestBar=bar;
        if (Strip != null) Strip.SetOrigin(bar, true, barHeight);
        // Stopwatch is monotonic and has finer resolution than DateTime.UtcNow.
        double elapsedMs = frameWatch.Elapsed.TotalMilliseconds;
        if (!Double.IsNaN(lastFrameElapsedMs)) {
            double gap = elapsedMs - lastFrameElapsedMs;
            if (gap > maxFrameGapMs) maxFrameGapMs = gap;
            totalGapMs += gap;
            frameGapSamples++;
        }
        lastFrameElapsedMs = elapsedMs;
        if (queuedAhead != null) maxQueueAheadMs = Math.Max(maxQueueAheadMs, queuedAhead());
        if (Double.IsNaN(anchorBar) || chart.ActualWidth != lastWidth || chart.ActualHeight != lastHeight || Math.Abs(bar-anchorBar)>=2.0)
            Rebuild(bar);
        // The exact same bar coordinate drives gridlines AND note positions.
        transform.Y=(bar-anchorBar)*barHeight;
        renderedFrames++;
        if (!Double.IsNaN(previousSeconds)) maxDelta=Math.Max(maxDelta,Math.Abs(sec-previousSeconds));
        previousSeconds=sec;
        if ((DateTime.UtcNow-lastReport).TotalSeconds>=5.0) {
            double meanFrameGap = frameGapSamples > 0 ? totalGapMs / frameGapSamples : 0;
            Diagnostic=String.Format(CultureInfo.InvariantCulture,"frames={0} redraws={1} maxAudioDeltaMs={2:F1} maxFrameGapMs={3:F1} avgFrameGapMs={4:F1} maxRedrawMs={5:F1} maxQueueAheadMs={6:F1} deviceClock={7} bar={8:F4}",renderedFrames,redrawn,maxDelta*1000,maxFrameGapMs,meanFrameGap,maxRedrawMs,maxQueueAheadMs,clockActive == null ? "unknown" : (clockActive() ? "yes" : "fallback"),bar);
            renderedFrames=0; redrawn=0; maxDelta=0; maxFrameGapMs=0; maxRedrawMs=0; maxQueueAheadMs=0; totalGapMs=0; frameGapSamples=0; lastReport=DateTime.UtcNow;
        }
    }
    private void Rebuild(double bar) {
        long redrawStart=System.Diagnostics.Stopwatch.GetTimestamp();
        double w=chart.ActualWidth,h=chart.ActualHeight;
        if (w<90 || h<90) return;
        anchorBar=bar; lastWidth=w; lastHeight=h;
        host.Width=w; host.Height=h;
        double judgeY = Math.Max(12.0,h-24.0);
        judge.Width=w; Canvas.SetLeft(judge,0); Canvas.SetTop(judge,judgeY);
        // Draw roughly two full viewports of future/previous measures around anchor.
        double pad=Math.Max(4.0*barHeight,h*1.7);
        double cw=(w-Left)/11.0;
        double cellHeight=barHeight/16.0;
        double pixelsPerDip=VisualTreeHelper.GetDpi(chart).PixelsPerDip;
        double lowY=-pad, highY=h+pad;
        int first=Math.Max(0,(int)Math.Floor(bar-(highY-judgeY)/barHeight)-2);
        int last=Math.Min(barBeats.Length-1,(int)Math.Ceiling(bar+(judgeY-lowY)/barHeight)+2);
        DrawingGroup group=new DrawingGroup();
        using (DrawingContext dc=group.Open()) {
            for (int lane=0;lane<11;lane++) {
                double x=Left+lane*cw;
                dc.DrawRectangle(GetBrush(lane>=9?"#202543":(lane%2==0?"#141F35":"#101B30")),null,new Rect(x,lowY,cw,highY-lowY));
                if (laneHighlights[lane]) dc.DrawRectangle(laneHighlightBrushes[lane],null,new Rect(x,lowY,cw,highY-lowY));
                dc.DrawRectangle(GetBrush("#334265"),null,new Rect(x,lowY,2,highY-lowY));
                dc.DrawRectangle(laneBrushes[lane],null,new Rect(x+1,lowY,cw-2,4));
            }
            for (int b=first;b<=last;b++) {
                // Visual grid is half a slot offset, putting the event marker
                // in the CENTER of its cell, without offsetting its audio timestamp.
                double y=judgeY+(bar-b)*barHeight+cellHeight/2.0;
                dc.DrawRectangle(GetBrush("#5A6284"),null,new Rect(0,y,w,1));
                // Use the DPI-aware overload to avoid obsolete-constructor CS0618 warnings.
                // The WPF canvas is already created when the renderer is initialized.
                FormattedText t=new FormattedText(b.ToString("D3"),CultureInfo.InvariantCulture,FlowDirection.LeftToRight,
                   new Typeface(new FontFamily("Consolas"), FontStyles.Normal, FontWeights.SemiBold, FontStretches.Normal),12,barLabelBrush,pixelsPerDip);
                dc.DrawText(t,new Point(6,Math.Round(y+5)));
                for (int s=1;s<16;s++) {
                    double gy=y-(s/16.0)*barHeight;
                    dc.DrawRectangle((s%4==0)?majorLineBrush:minorLineBrush,null,new Rect(Left,gy,w-Left,1));
                }
            }
            foreach (DtxVisualNote n in notes) {
                if (n.Bar<first || n.Bar>last || n.Lane<0 || n.Lane>=11) continue;
                double y=judgeY+(bar-(n.Bar+n.Fraction))*barHeight-noteHeight/2.0;
                if (y<lowY-noteHeight || y>highY) continue;
                double nw=Math.Min(cw-2.0,Math.Max(19.0,cw*0.94));
                double x=Left+n.Lane*cw+(cw-nw)/2.0;
                Rect noteBounds=new Rect(x,y,nw,noteHeight);
                dc.DrawRoundedRectangle(laneBrushes[n.Lane],new Pen(GetBrush("#071321"),0.7),noteBounds,2,2);
                string soundId=n.SoundId;
                if (!String.IsNullOrEmpty(soundId)) {
                    FormattedText label=new FormattedText(soundId.ToUpperInvariant(),CultureInfo.InvariantCulture,
                        FlowDirection.LeftToRight,noteTypeface,12.0,noteTextBrush,pixelsPerDip);
                    // Keep labels legible without changing note timing or position.
                    if (label.Width <= nw-2.0 && label.Height <= noteHeight+1.0)
                        dc.DrawText(label,new Point(Math.Round(x+(nw-label.Width)/2.0),Math.Round(y+(noteHeight-label.Height)/2.0)));
                }
            }
            DrawTempoMarks(dc,bar,first,last,judgeY,lowY,highY,w,pixelsPerDip);
            foreach (DtxMarkLine mk in marks) {
                if (mk.Bar<first-1 || mk.Bar>last+1) continue;
                double my=judgeY+(bar-(mk.Bar+mk.Fraction))*barHeight;
                if (my<lowY-12 || my>highY+12) continue;
                bool labeled=!String.IsNullOrEmpty(mk.Label);
                dc.DrawRectangle(GetBrush(labeled?"#F5C542":"#FF4D6A"),null,new Rect(0,my-1,w,2));
                if (labeled) {
                    Rect box=new Rect(6,my-9,40,18);
                    dc.DrawRectangle(GetBrush("#1B1A10"),new Pen(GetBrush("#F5C542"),2),box);
                    FormattedText mt=new FormattedText(mk.Label.ToUpperInvariant(),CultureInfo.InvariantCulture,FlowDirection.LeftToRight,
                        noteTypeface,12.0,GetBrush("#F5C542"),pixelsPerDip);
                    dc.DrawText(mt,new Point(Math.Round(box.X+(box.Width-mt.Width)/2.0),Math.Round(box.Y+(box.Height-mt.Height)/2.0)));
                }
            }
        }
        if (group.CanFreeze) group.Freeze();
        DrawingImage drawing=new DrawingImage(group);
        if (drawing.CanFreeze) drawing.Freeze();
        image.Source=drawing;
        // DrawingImage intrinsic bounds may start at a nonzero Y: align source origin with the scene.
        Canvas.SetLeft(image,group.Bounds.X);
        Canvas.SetTop(image,group.Bounds.Y);
        image.Width=group.Bounds.Width; image.Height=group.Bounds.Height;
        transform.Y=0;
        redrawn++;
        double redrawMs=(System.Diagnostics.Stopwatch.GetTimestamp()-redrawStart)*1000.0/System.Diagnostics.Stopwatch.Frequency;
        if (redrawMs > maxRedrawMs) maxRedrawMs=redrawMs;
    }
    // Same look as the edit view, so the marks do not vanish when playback starts.
    private void DrawTempoMarks(DrawingContext dc, double bar, int first, int last, double judgeY, double lowY, double highY, double w, double ppd) {
        if (tempoMarks.Length == 0) return;
        Typeface bold = new Typeface(new FontFamily("Consolas"), FontStyles.Normal, FontWeights.Bold, FontStretches.Normal);
        double cellHeight = barHeight / 16.0;
        int lastBangBar = Int32.MinValue; double lastLabelY = Double.NaN; int lastLabelBar = Int32.MinValue;
        foreach (DtxTempoMark tm in tempoMarks) {
            if (tm == null || tm.Bar < first - 1 || tm.Bar > last + 1) continue;
            double my = judgeY + (bar - (tm.Bar + tm.Fraction)) * barHeight;
            if (my < lowY - 20 || my > highY + 20) continue;
            string label = tm.Label ?? "";
            if (tm.Kind == 1) {
                dc.DrawRectangle(GetBrush("#FF9F1C"), null, new Rect(1, Math.Round(my - 9), 16, 18));
                FormattedText q = new FormattedText("?", CultureInfo.InvariantCulture, FlowDirection.LeftToRight, bold, 14.0, GetBrush("#1A1A1A"), ppd);
                dc.DrawText(q, new Point(Math.Round(1 + (16 - q.Width) / 2.0), Math.Round(my - 9 + (18 - q.Height) / 2.0)));
                if (label.Length > 0) {
                    FormattedText st = new FormattedText(label, CultureInfo.CurrentUICulture, FlowDirection.LeftToRight, bold, 11.0, GetBrush("#FFB347"), ppd);
                    Rect box = new Rect(Math.Round(w - 8 - st.Width - 6), Math.Round(my + 3), st.Width + 6, st.Height);
                    dc.DrawRectangle(GetBrush("#CC0E1626"), null, box);
                    dc.DrawText(st, new Point(box.X + 3, box.Y));
                }
                continue;
            }
            dc.DrawRectangle(GetBrush("#CCFF3B3B"), null, new Rect(Left, my - 1, w - Left, 2));
            if (tm.Bar != lastBangBar) {
                double by = judgeY + (bar - tm.Bar) * barHeight + cellHeight / 2.0;
                FormattedText bang = new FormattedText("!", CultureInfo.InvariantCulture, FlowDirection.LeftToRight, bold, 14.0, GetBrush("#FF3B3B"), ppd);
                dc.DrawText(bang, new Point(32 + Math.Round((14 - bang.Width) / 2.0), Math.Round(by + 2)));
                lastBangBar = tm.Bar;
            }
            if (label.Length > 0 && (tm.Bar != lastLabelBar || Double.IsNaN(lastLabelY) || Math.Abs(lastLabelY - my) >= 16)) {
                FormattedText bl = new FormattedText(label, CultureInfo.InvariantCulture, FlowDirection.LeftToRight, bold, 11.0, GetBrush("#FF8A8A"), ppd);
                Rect box = new Rect(Left + 2, Math.Round(my + 2), bl.Width + 6, bl.Height);
                dc.DrawRectangle(GetBrush("#CC0E1626"), null, box);
                dc.DrawText(bl, new Point(box.X + 3, box.Y));
                lastLabelY = my; lastLabelBar = tm.Bar;
            }
        }
    }
    public void Start() { if (disposed) throw new ObjectDisposedException("DtxSmoothRenderer");
        if (running) return; running=true;
        lastFrameElapsedMs=Double.NaN;
        CompositionTarget.Rendering += frameHandler;
    }
    public void Pause() { if (!running) return; running=false; CompositionTarget.Rendering -= frameHandler; }
    public void Dispose() { if (disposed) return; Pause(); disposed=true; chart.SizeChanged -= sizeHandler;
        chart.Children.Remove(host); image.Source=null; }
}
