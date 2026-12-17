using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Interop;

namespace Urrox.Native;

/// <summary>Windows 11 window integration: Mica backdrop, rounded corners, dark caption. Older Windows: silently no-op.</summary>
public static class Dwm
{
    const int DWMWA_USE_IMMERSIVE_DARK_MODE = 20, DWMWA_WINDOW_CORNER_PREFERENCE = 33, DWMWA_SYSTEMBACKDROP_TYPE = 38;
    const int DWMWCP_ROUND = 2, DWMSBT_MAINWINDOW = 2 /* Mica */, DWMSBT_TABBEDWINDOW = 4 /* Mica Alt */;

    [DllImport("dwmapi.dll")] static extern int DwmSetWindowAttribute(IntPtr h, int attr, ref int v, int size);
    [DllImport("dwmapi.dll")] static extern int DwmExtendFrameIntoClientArea(IntPtr h, ref Margins m);
    [StructLayout(LayoutKind.Sequential)] struct Margins { public int L, R, T, B; }

    /// <summary>Rounded corners on (normal window) or off (fullscreen)</summary>
    public static void Corners(Window w, bool round)
    {
        if (!Win11) return;
        var h = new WindowInteropHelper(w).Handle;
        if (h == IntPtr.Zero) return;
        int c = round ? DWMWCP_ROUND : 1 /* DWMWCP_DONOTROUND */;
        try { DwmSetWindowAttribute(h, DWMWA_WINDOW_CORNER_PREFERENCE, ref c, 4); } catch { }
    }

    /// <summary>Windows 11 22H2+ supports the system backdrop attribute</summary>
    public static bool BackdropSupported => Environment.OSVersion.Version.Build >= 22621;
    public static bool Win11 => Environment.OSVersion.Version.Build >= 22000;

    public static void Apply(Window w, bool dark, bool micaAlt = true)
    {
        var h = new WindowInteropHelper(w).Handle;
        if (h == IntPtr.Zero) return;
        try
        {
            int d = dark ? 1 : 0;
            DwmSetWindowAttribute(h, DWMWA_USE_IMMERSIVE_DARK_MODE, ref d, 4);
            if (Win11) { int c = DWMWCP_ROUND; DwmSetWindowAttribute(h, DWMWA_WINDOW_CORNER_PREFERENCE, ref c, 4); }
            if (BackdropSupported)
            {
                var m = new Margins { L = -1, R = -1, T = -1, B = -1 };
                DwmExtendFrameIntoClientArea(h, ref m);
                int b = micaAlt ? DWMSBT_TABBEDWINDOW : DWMSBT_MAINWINDOW;
                DwmSetWindowAttribute(h, DWMWA_SYSTEMBACKDROP_TYPE, ref b, 4);
            }
        }
        catch { }
    }

    [DllImport("user32.dll")] static extern int GetWindowLong(IntPtr h, int i);
    [DllImport("user32.dll")] static extern int SetWindowLong(IntPtr h, int i, int v);
    const int GWL_STYLE = -16, WS_SYSMENU = 0x00080000;

    /// <summary>
    /// With the window frame extended into the client area (Mica), Windows 11 draws its own minimize / maximize / close
    /// buttons for any window that has WS_SYSMENU — underneath our custom ones, which showed up as duplicated, misaligned icons.
    /// The window keeps WS_CAPTION / MINIMIZEBOX / MAXIMIZEBOX (snap, animations, taskbar behaviour); only the system-drawn buttons go.
    /// </summary>
    public static void HideSystemCaptionButtons(Window w)
    {
        var h = new WindowInteropHelper(w).Handle;
        if (h == IntPtr.Zero) return;
        var st = GetWindowLong(h, GWL_STYLE);
        if ((st & WS_SYSMENU) != 0) SetWindowLong(h, GWL_STYLE, st & ~WS_SYSMENU);
    }

    [DllImport("user32.dll")] static extern int GetSystemMetrics(int i);
    /// <summary>How far a maximized borderless window overhangs the monitor (resize frame + padded border), in pixels</summary>
    public static int MaximizedOverhang => GetSystemMetrics(32 /*SM_CXSIZEFRAME*/) + GetSystemMetrics(92 /*SM_CXPADDEDBORDER*/);
}
