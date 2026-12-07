using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Media.Imaging;
using System.Windows.Threading;

namespace Urrox.Native;

/// <summary>
/// التيزر بالخلفية (مثل الآيباد): mpv يرسم الفيديو داخل صورة عادية بالواجهة (مو نافذة منفصلة)،
/// فالظل والبلر والعنوان والأزرار يقدرون يكونون فوقه. يوتيوب يشتغل عن طريق yt-dlp اللي مع البرنامج.
/// </summary>
public sealed class Teaser : IDisposable
{
    [StructLayout(LayoutKind.Sequential)]
    struct RenderParam { public int type; public IntPtr data; }

    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] delegate void UpdateCb(IntPtr data);

    [DllImport("libmpv-2.dll", CallingConvention = CallingConvention.Cdecl)] static extern int mpv_render_context_create(out IntPtr res, IntPtr mpv, RenderParam[] p);
    [DllImport("libmpv-2.dll", CallingConvention = CallingConvention.Cdecl)] static extern void mpv_render_context_set_update_callback(IntPtr ctx, UpdateCb cb, IntPtr data);
    [DllImport("libmpv-2.dll", CallingConvention = CallingConvention.Cdecl)] static extern ulong mpv_render_context_update(IntPtr ctx);
    [DllImport("libmpv-2.dll", CallingConvention = CallingConvention.Cdecl)] static extern int mpv_render_context_render(IntPtr ctx, RenderParam[] p);
    [DllImport("libmpv-2.dll", CallingConvention = CallingConvention.Cdecl)] static extern void mpv_render_context_free(IntPtr ctx);

    const int W = 1280, H = 720;
    public Image View { get; } = new() { Stretch = Stretch.UniformToFill, Opacity = 0, IsHitTestVisible = false, FlowDirection = FlowDirection.LeftToRight };
    public event Action Started, Ended;
    public bool Playing { get; private set; }
    public bool Muted { get; private set; } = true;

    IntPtr mpv, rctx;
    readonly WriteableBitmap wb = new(W, H, 96, 96, PixelFormats.Bgr32, null);
    readonly UpdateCb cb;
    readonly Dispatcher ui = Dispatcher.CurrentDispatcher;
    Thread events;
    int pending, gen;
    bool firstFrame, disposed;
    // مؤشرات ثابتة لمعلمات الرسم
    readonly IntPtr pSize, pFormat, pStride, pBlock;

    public static string YtDlp => System.IO.Path.Combine(AppContext.BaseDirectory, "yt-dlp.exe");
    public static bool Available => System.IO.File.Exists(YtDlp);

    public Teaser()
    {
        View.Source = wb;
        RenderOptions.SetBitmapScalingMode(View, BitmapScalingMode.Linear);
        pSize = Marshal.AllocHGlobal(8); Marshal.WriteInt32(pSize, 0, W); Marshal.WriteInt32(pSize, 4, H);
        pFormat = Marshal.StringToHGlobalAnsi("bgr0");
        pStride = Marshal.AllocHGlobal(IntPtr.Size); Marshal.WriteIntPtr(pStride, (IntPtr)wb.BackBufferStride);
        pBlock = Marshal.AllocHGlobal(4); Marshal.WriteInt32(pBlock, 0);
        cb = _ => { if (Interlocked.Exchange(ref pending, 1) == 0) ui.BeginInvoke(new Action(Render), DispatcherPriority.Render); };
        try
        {
            mpv = MpvApi.mpv_create();
            if (mpv == IntPtr.Zero) return;
            void O(string k, string v) => MpvApi.mpv_set_option_string(mpv, MpvApi.U8(k), MpvApi.U8(v));
            O("vo", "libmpv"); O("hwdec", "auto-copy"); O("mute", "yes"); O("volume", "70");
            O("keep-open", "no"); O("idle", "yes"); O("input-default-bindings", "no"); O("osc", "no"); O("terminal", "no");
            O("ytdl", "yes"); O("script-opts", "ytdl_hook-ytdl_path=" + YtDlp);
            O("ytdl-format", "bv*[height<=720][vcodec^=avc1]+ba/b[height<=720]/bv*[height<=720]+ba/best");
            O("log-file", System.IO.Path.Combine(Urrox.Services.Store.Dir, "teaser-mpv.log")); O("msg-level", "all=info,ytdl_hook=v");
            O("cache", "yes"); O("demuxer-max-bytes", "64MiB"); O("audio-display", "no");
            if (MpvApi.mpv_initialize(mpv) < 0) { MpvApi.mpv_terminate_destroy(mpv); mpv = IntPtr.Zero; return; }
            var api = Marshal.StringToHGlobalAnsi("sw");
            var ps = new[] { new RenderParam { type = 1, data = api }, new RenderParam { type = 0, data = IntPtr.Zero } };
            if (mpv_render_context_create(out rctx, mpv, ps) < 0) rctx = IntPtr.Zero;
            Marshal.FreeHGlobal(api);
            if (rctx != IntPtr.Zero) mpv_render_context_set_update_callback(rctx, cb, IntPtr.Zero);
            var h = mpv;
            events = new Thread(() => Loop(h)) { IsBackground = true, Name = "teaser-events" };
            events.Start();
        }
        catch (Exception e) { Urrox.Services.Diag.Error("teaser init", e); mpv = IntPtr.Zero; }
        Urrox.Services.Diag.Step($"التيزر: yt-dlp={(Available ? "موجود" : "ناقص")} mpv={(mpv != IntPtr.Zero ? "تمام" : "ناقص")} رسم={(rctx != IntPtr.Zero ? "تمام" : "ناقص")}");       // ما فيه libmpv: ببساطة ما فيه تيزر
    }

    public bool Ready => mpv != IntPtr.Zero && rctx != IntPtr.Zero && Available;

    void Loop(IntPtr h)
    {
        while (true)
        {
            var p = MpvApi.mpv_wait_event(h, -1);
            if (disposed) return;
            if (p == IntPtr.Zero) continue;
            var e = Marshal.PtrToStructure<MpvEvent>(p);
            if (e.event_id == 1) return;                 // SHUTDOWN
            if (e.event_id == 7)                         // END_FILE
            {
                Urrox.Services.Diag.Step("التيزر: انتهى/فشل (error " + e.error + ")");
                var g = gen;
                ui.BeginInvoke(new Action(() => { if (g == gen && Playing) { Playing = false; Fade(0); Ended?.Invoke(); } }));
            }
        }
    }

    void Render()
    {
        Interlocked.Exchange(ref pending, 0);
        if (disposed || rctx == IntPtr.Zero) return;
        if ((mpv_render_context_update(rctx) & 1) == 0) return;
        wb.Lock();
        try
        {
            var ps = new[]
            {
                new RenderParam { type = 17, data = pSize }, new RenderParam { type = 18, data = pFormat },
                new RenderParam { type = 19, data = pStride }, new RenderParam { type = 20, data = wb.BackBuffer },
                new RenderParam { type = 12, data = pBlock }, new RenderParam { type = 0, data = IntPtr.Zero },
            };
            mpv_render_context_render(rctx, ps);
            wb.AddDirtyRect(new Int32Rect(0, 0, W, H));
        }
        finally { wb.Unlock(); }
        if (Playing && !firstFrame) { firstFrame = true; Urrox.Services.Diag.Step("التيزر: أول صورة"); Fade(1); Started?.Invoke(); }
    }

    void Fade(double to) => View.BeginAnimation(UIElement.OpacityProperty, new DoubleAnimation(to, TimeSpan.FromMilliseconds(to > 0 ? 700 : 350)));

    void Cmd(params string[] a)
    {
        if (mpv == IntPtr.Zero) return;
        var hs = a.Select(x => GCHandle.Alloc(MpvApi.U8(x), GCHandleType.Pinned)).ToList();
        try
        {
            var arr = hs.Select(x => x.AddrOfPinnedObject()).Append(IntPtr.Zero).ToArray();
            MpvApi.mpv_command(mpv, arr);
        }
        finally { foreach (var x in hs) x.Free(); }
    }

    /// <summary>يشغل إعلان يوتيوب (بدون صوت افتراضياً)</summary>
    public void Play(string youtubeId)
    {
        Urrox.Services.Diag.Step("التيزر: تشغيل " + youtubeId + (Ready ? "" : " (مو جاهز)"));
        if (!Ready) return;
        gen++; firstFrame = false; Playing = true;
        Task.Run(() => Cmd("loadfile", "https://www.youtube.com/watch?v=" + youtubeId, "replace"));
    }

    public void Stop()
    {
        if (!Playing && View.Opacity == 0) return;
        gen++; Playing = false; Fade(0);
        Task.Run(() => Cmd("stop"));
    }

    public void SetMuted(bool m)
    {
        Muted = m;
        if (mpv != IntPtr.Zero) MpvApi.mpv_set_property_string(mpv, MpvApi.U8("mute"), MpvApi.U8(m ? "yes" : "no"));
    }

    public void Dispose()
    {
        if (disposed) return;
        disposed = true;
        Playing = false;
        var h = mpv; var r = rctx; var t = events;
        mpv = IntPtr.Zero; rctx = IntPtr.Zero;
        Task.Run(() =>
        {
            try
            {
                if (r != IntPtr.Zero) mpv_render_context_free(r);
                if (h != IntPtr.Zero) { MpvApi.mpv_wakeup(h); t?.Join(1500); MpvApi.mpv_terminate_destroy(h); }
            }
            catch { }
            Marshal.FreeHGlobal(pSize); Marshal.FreeHGlobal(pFormat); Marshal.FreeHGlobal(pStride); Marshal.FreeHGlobal(pBlock);
        });
        GC.KeepAlive(cb);
    }
}
