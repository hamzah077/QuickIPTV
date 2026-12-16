using System.Runtime.InteropServices;
using System.Windows.Interop;

namespace Urrox.Native;

/// <summary>
/// مكان الفيديو داخل الواجهة: نافذة ويندوز صغيرة (Win32) mpv يرسم فيها.
/// ملاحظة: أي شي من الواجهة ما يقدر يترسم فوقها — أزرار المشغل بنافذة شفافة فوقها (PlayerWindow).
/// </summary>
public sealed class MpvHost : HwndHost
{
    IntPtr hwnd;
    public new IntPtr Handle => hwnd;
    public MpvPlayer Player { get; private set; }
    readonly bool live;
    public event Action Created;

    public MpvHost(bool live = false) { this.live = live; }

    protected override HandleRef BuildWindowCore(HandleRef parent)
    {
        hwnd = CreateWindowEx(0, "static", "", WS_CHILD | WS_VISIBLE | WS_CLIPSIBLINGS | WS_CLIPCHILDREN | 0x4 /* SS_BLACKRECT */,
            0, 0, 100, 100, parent.Handle, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero);
        SetClassBlack(hwnd);
        Player = new MpvPlayer(hwnd, live);
        Dispatcher.BeginInvoke(new Action(() => Created?.Invoke()));
        return new HandleRef(this, hwnd);
    }

    protected override void DestroyWindowCore(HandleRef h)
    {
        Player?.Dispose(); Player = null;
        DestroyWindow(h.Handle);
    }

    static void SetClassBlack(IntPtr h)
    {
        try { SetClassLongPtr(h, -10 /*GCLP_HBRBACKGROUND*/, GetStockObject(4 /*BLACK_BRUSH*/)); } catch { }
    }

    const int WS_CHILD = 0x40000000, WS_VISIBLE = 0x10000000, WS_CLIPSIBLINGS = 0x04000000, WS_CLIPCHILDREN = 0x02000000;

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    static extern IntPtr CreateWindowEx(int exStyle, string cls, string name, int style, int x, int y, int w, int h,
        IntPtr parent, IntPtr menu, IntPtr inst, IntPtr param);
    [DllImport("user32.dll")] static extern bool DestroyWindow(IntPtr h);
    [DllImport("user32.dll", EntryPoint = "SetClassLongPtrW")] static extern IntPtr SetClassLongPtr(IntPtr h, int idx, IntPtr v);
    [DllImport("gdi32.dll")] static extern IntPtr GetStockObject(int i);
}
