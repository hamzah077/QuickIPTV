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

    [DllImport("user32.dll")] static extern int GetSystemMetrics(int i);
    /// <summary>How far a maximized borderless window overhangs the monitor (resize frame + padded border), in pixels</summary>
    public static int MaximizedOverhang => GetSystemMetrics(32 /*SM_CXSIZEFRAME*/) + GetSystemMetrics(92 /*SM_CXPADDEDBORDER*/);
}
