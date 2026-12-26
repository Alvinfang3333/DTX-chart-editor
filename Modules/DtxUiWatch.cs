// v0.9.5 UI watchdog (see Start-UiWatch in DTXChartEditor.ps1). Writes Logs\UiWatch.log only; never touches the chart.
using System;using System.Text;using System.Threading;using System.Runtime.InteropServices;using System.Windows.Threading;
public class DtxWin32Owner : System.Windows.Forms.IWin32Window { public IntPtr Handle { get; set; } }
public static class DtxUiWatch {
  public static volatile string Op = "";
  static Dispatcher disp; static string file; static IntPtr main; static Thread th; static volatile bool pending; static long sentAt; static bool stall; static long blockedSince; static bool blockedLogged;
  public static volatile int Stalls; public static volatile int Blocks;
  delegate bool EnumProc(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc cb, IntPtr l);
  [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] static extern bool IsWindowEnabled(IntPtr h);
  [DllImport("user32.dll")] static extern bool IsIconic(IntPtr h);
  [DllImport("user32.dll")] static extern IntPtr GetWindow(IntPtr h, uint c);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr h, StringBuilder s, int n);
  [StructLayout(LayoutKind.Sequential)] struct RECT { public int L, T, R, B; }
  [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr h, out RECT r);
  static long Now() { return Environment.TickCount & 0x7fffffffL; }
  public static void Write(string s) { for (int i = 0; i < 3; i++) { try { System.IO.File.AppendAllText(file, "[" + DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss") + "] " + s + "\r\n", new UTF8Encoding(false)); return; } catch { Thread.Sleep(50); } } }
  public static string Windows() {
    var sb = new StringBuilder(); uint me = (uint)System.Diagnostics.Process.GetCurrentProcess().Id;
    EnumWindows((h, l) => { uint p; GetWindowThreadProcessId(h, out p); if (p != me || !IsWindowVisible(h)) return true;
      var t = new StringBuilder(200); GetWindowText(h, t, 200); var c = new StringBuilder(80); GetClassName(h, c, 80); RECT r; GetWindowRect(h, out r);
      if (c.ToString() == "ConsoleWindowClass") return true;
      bool onScreen = false; foreach (var s in System.Windows.Forms.Screen.AllScreens) { var b = s.Bounds; if (r.R > b.Left + 20 && r.L < b.Right - 20 && r.B > b.Top + 20 && r.T < b.Bottom - 20) onScreen = true; }
      sb.Append(" | [" + t + "] class=" + c + " enabled=" + IsWindowEnabled(h) + " minimised=" + IsIconic(h) + " onScreen=" + onScreen + " rect=" + r.L + "," + r.T + "-" + r.R + "," + r.B + " owner=" + GetWindow(h, 4) + (h == main ? " MAIN" : ""));
      return true; }, IntPtr.Zero);
    return sb.ToString();
  }
  public static void Start(Dispatcher d, string logFile, IntPtr mainHwnd) {
    if (th != null) return; disp = d; file = logFile; main = mainHwnd;
    th = new Thread(Loop); th.IsBackground = true; th.Name = "DtxUiWatch"; th.Start();
  }
  static void Loop() {
    while (true) {
      try {
        Thread.Sleep(1000);
        if (disp == null || disp.HasShutdownStarted) return;
        long now = Now();
        if (!pending) {
          pending = true; sentAt = now;
          disp.BeginInvoke(DispatcherPriority.Input, new Action(() => { long ms = Now() - sentAt; pending = false; if (stall) { stall = false; Write("UI_STALL_END ms=" + ms + " op=" + Op); } }));
        } else if (!stall && now - sentAt > 5000) { stall = true; Stalls++; Write("UI_STALL over 5 s, op=" + Op + Windows()); }
        bool disabled = main != IntPtr.Zero && !IsWindowEnabled(main);
        if (disabled) { if (blockedSince == 0) blockedSince = now; else if (!blockedLogged && now - blockedSince > 15000) { blockedLogged = true; Blocks++; Write("UI_BLOCKED main window disabled for 15 s (a dialog is open), op=" + Op + Windows()); } }
        else { if (blockedLogged) Write("UI_BLOCKED_END after " + ((now - blockedSince) / 1000) + " s"); blockedSince = 0; blockedLogged = false; }
      } catch { }
    }
  }
}
