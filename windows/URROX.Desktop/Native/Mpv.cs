using System.Runtime.InteropServices;
using System.Text;

namespace Urrox.Native;

/// <summary>ربط مكتبة mpv (libmpv-2.dll) — نفس محرك الآيفون. كل نداء يمر من هنا.</summary>
internal static class MpvApi
{
    const string Lib = "libmpv-2.dll";

    [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)] public static extern IntPtr mpv_create();
    [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)] public static extern int mpv_initialize(IntPtr ctx);
    [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)] public static extern void mpv_terminate_destroy(IntPtr ctx);
    [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)] public static extern int mpv_set_option_string(IntPtr ctx, byte[] name, byte[] data);
    [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)] public static extern int mpv_set_property_string(IntPtr ctx, byte[] name, byte[] data);
    [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)] public static extern IntPtr mpv_get_property_string(IntPtr ctx, byte[] name);
    [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)] public static extern void mpv_free(IntPtr data);
    [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)] public static extern int mpv_command(IntPtr ctx, IntPtr[] args);
    [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)] public static extern int mpv_command_async(IntPtr ctx, ulong replyUserdata, IntPtr[] args);
    [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)] public static extern int mpv_observe_property(IntPtr ctx, ulong replyUserdata, byte[] name, int format);
    [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)] public static extern IntPtr mpv_wait_event(IntPtr ctx, double timeout);
    [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)] public static extern void mpv_wakeup(IntPtr ctx);

    public static byte[] U8(string s) => Encoding.UTF8.GetBytes(s + "\0");

    public static string FromU8(IntPtr p)
    {
        if (p == IntPtr.Zero) return null;
        int len = 0;
        while (Marshal.ReadByte(p, len) != 0) len++;
        var buf = new byte[len];
        Marshal.Copy(p, buf, 0, len);
        return Encoding.UTF8.GetString(buf);
    }
}

[StructLayout(LayoutKind.Sequential)]
internal struct MpvEvent
{
    public int event_id;
    public int error;
    public ulong reply_userdata;
    public IntPtr data;
}

[StructLayout(LayoutKind.Sequential)]
internal struct MpvEventProperty
{
    public IntPtr name;
    public int format;
    public IntPtr data;
}

[StructLayout(LayoutKind.Sequential)]
internal struct MpvEventEndFile
{
    public int reason;
    public int error;
}

/// <summary>
/// مشغل mpv واحد. يرسم داخل نافذة ([wid]). الأحداث تجي من خيط بالخلفية وتنرسل للواجهة.
/// إعدادات البث السريع: تخزين قليل قبل البداية، وفك الفيديو بكرت الشاشة.
/// </summary>
/// <summary>What the engine is really doing (never optimistic): the UI reflects this, not assumptions</summary>
public enum PlayState { Idle, Connecting, Opening, Buffering, Playing, Paused, Seeking, Ended, Failed, Closing }

public sealed class MpvPlayer : IDisposable
{
    IntPtr ctx;
    Thread loop;
    volatile bool alive;
    readonly System.Windows.Threading.Dispatcher ui;

    public double Position { get; private set; }
    public double Duration { get; private set; }
    public bool Paused { get; private set; }
    public bool Buffering { get; private set; }
    public bool Muted { get; private set; }
    public double VolumeNow { get; private set; } = 100;
    public bool Ready => ctx != IntPtr.Zero;
    public string Error { get; private set; }

    // ---- real engine state + startup timings (no URLs or credentials are ever logged)
    volatile bool loadSent, started, loaded, restarted, seeking, ended, closing;
    long tReq, tStart, tLoaded, tFrame, tMoving;
    bool timed;
    static double Ms(long a, long b) => (b - a) * 1000.0 / System.Diagnostics.Stopwatch.Frequency;
    public PlayState State
    {
        get
        {
            if (closing) return PlayState.Closing;
            if (Error != null) return PlayState.Failed;
            if (ended) return PlayState.Ended;
            if (!loadSent) return PlayState.Idle;
            if (!started) return PlayState.Connecting;
            if (!loaded) return PlayState.Opening;
            if (!restarted || Buffering) return PlayState.Buffering;
            if (seeking) return PlayState.Seeking;
            return Paused ? PlayState.Paused : PlayState.Playing;
        }
    }
    /// <summary>true while we are still waiting for the very first picture</summary>
    public bool Starting => loadSent && !restarted && Error == null && !ended;
    string kind = "vod";

    public event Action Changed;          // الوقت/الإيقاف/التحميل تغير
    public event Action FileLoaded;       // بدأ يعرض
    public event Action<bool> Ended;      // true = خلص لآخره، false = خطأ
    public event Action TracksChanged;

    const int FMT_FLAG = 3, FMT_DOUBLE = 5, FMT_STRING = 1;
    const int EV_SHUTDOWN = 1, EV_START_FILE = 6, EV_END_FILE = 7, EV_FILE_LOADED = 8, EV_SEEK = 20, EV_PLAYBACK_RESTART = 21, EV_PROPERTY_CHANGE = 22;

    public MpvPlayer(IntPtr wid, bool live = false)
    {
        ui = System.Windows.Application.Current.Dispatcher;
        try { ctx = MpvApi.mpv_create(); }
        catch (Exception e) { Error = Services.Loc.T("libmpv-2.dll is missing next to URROX.exe.") + " " + e.Message; ctx = IntPtr.Zero; return; }
        if (ctx == IntPtr.Zero) { Error = "mpv"; return; }
        Opt("wid", ((long)wid).ToString());
        Opt("vo", "gpu-next");
        Opt("gpu-api", "d3d11");
        Opt("hwdec", Services.Store.Data.Hwdec == "no" ? "no" : "auto-safe");
        Opt("keep-open", "yes");
        Opt("idle", "yes");
        Opt("input-default-bindings", "no");
        Opt("input-vo-keyboard", "no");
        Opt("input-cursor", "no");
        Opt("cursor-autohide", "no");
        Opt("osc", "no");
        Opt("osd-level", "0");
        Opt("ytdl", "no");
        // compiled GPU shaders are kept between runs: the first frame of a new session does not pay for shader compilation again
        try
        {
            var sc = System.IO.Path.Combine(Services.Store.Dir, "shader-cache");
            System.IO.Directory.CreateDirectory(sc);
            Opt("gpu-shader-cache-dir", sc);
        }
        catch { }
        kind = live ? "live" : "vod";
        Opt("user-agent", "URROX/1.0 (Windows)");
        // بداية سريعة: يبدأ يعرض أول ما يكفي، والباقي يتعبى وهو شغال
        Opt("cache", "yes");
        Opt("demuxer-readahead-secs", live ? "3" : "10");
        Opt("demuxer-max-bytes", "150MiB");
        Opt("cache-pause-initial", "no");
        Opt("cache-pause-wait", "1");
        Opt("network-timeout", "15");
        Opt("stream-lavf-o", "reconnect=1,reconnect_streamed=1,reconnect_delay_max=4");
        if (live) { Opt("profile", "low-latency"); Opt("untimed", "no"); }
        Opt("sub-font", "Segoe UI");
        Opt("sub-font-size", "46");
        Opt("sub-border-size", "2.5");
        var sl = Services.Store.Data.SubLang; var al = Services.Store.Data.AudioLang;
        Opt("slang", sl == "en" ? "en,eng,ar,ara" : "ar,ara,en,eng");
        Opt("alang", al == "ar" ? "ar,ara,en,eng" : "en,eng,ar,ara");
        Opt("sub-scale", Services.Store.Data.SubScale.ToString(System.Globalization.CultureInfo.InvariantCulture));
        if (Services.Store.Data.SubLang == "no") Opt("sid", "no");
        if (Services.Store.Data.Aspect == "fill") Opt("panscan", "1.0");
        Opt("volume-max", "130");
        Opt("volume", Services.Store.Data.Volume.ToString(System.Globalization.CultureInfo.InvariantCulture));
        if (MpvApi.mpv_initialize(ctx) < 0) { Error = "mpv init"; MpvApi.mpv_terminate_destroy(ctx); ctx = IntPtr.Zero; return; }
        Observe("time-pos", FMT_DOUBLE);
        Observe("duration", FMT_DOUBLE);
        Observe("pause", FMT_FLAG);
        Observe("paused-for-cache", FMT_FLAG);
        Observe("track-list/count", FMT_DOUBLE);
        Observe("mute", FMT_FLAG);
        Observe("volume", FMT_DOUBLE);
        alive = true;
        loop = new Thread(EventLoop) { IsBackground = true, Name = "mpv-events" };
        loop.Start();
    }

    void Opt(string k, string v) { if (ctx != IntPtr.Zero) MpvApi.mpv_set_option_string(ctx, MpvApi.U8(k), MpvApi.U8(v)); }
    void Observe(string name, int fmt) => MpvApi.mpv_observe_property(ctx, 0, MpvApi.U8(name), fmt);

    public void Command(params string[] args)
    {
        if (ctx == IntPtr.Zero) return;
        var ptrs = new IntPtr[args.Length + 1];
        var handles = new List<GCHandle>();
        try
        {
            for (int i = 0; i < args.Length; i++)
            {
                var h = GCHandle.Alloc(MpvApi.U8(args[i]), GCHandleType.Pinned);
                handles.Add(h);
                ptrs[i] = h.AddrOfPinnedObject();
            }
            ptrs[args.Length] = IntPtr.Zero;
            MpvApi.mpv_command_async(ctx, 0, ptrs);
        }
        finally { foreach (var h in handles) h.Free(); }
    }

    public void Set(string name, string value) { if (ctx != IntPtr.Zero) MpvApi.mpv_set_property_string(ctx, MpvApi.U8(name), MpvApi.U8(value)); }

    public string Get(string name)
    {
        if (ctx == IntPtr.Zero) return null;
        var p = MpvApi.mpv_get_property_string(ctx, MpvApi.U8(name));
        if (p == IntPtr.Zero) return null;
        try { return MpvApi.FromU8(p); } finally { MpvApi.mpv_free(p); }
    }

    public void Load(string url, double start = 0)
    {
        Error = null; Position = 0; Duration = 0;
        started = loaded = restarted = seeking = ended = false; loadSent = true; timed = false;
        tReq = System.Diagnostics.Stopwatch.GetTimestamp(); tStart = tLoaded = tFrame = tMoving = 0;
        if (start > 5) Command("loadfile", url, "replace", "-1", "start=" + ((int)start).ToString());
        else Command("loadfile", url, "replace");
        Set("pause", "no");
    }

    double zoomNow, panXNow, panYNow;
    /// <summary>
    /// Places the picture inside the (constant-size) video window without resizing it: video-zoom is log2 of the scale,
    /// video-pan-x/y are fractions of the scaled picture. Cheap async property changes, so the swap chain is never resized per frame.
    /// </summary>
    public void SetZoomPan(double zoom, double panX, double panY)
    {
        static string F(double v) => v.ToString("0.#####", System.Globalization.CultureInfo.InvariantCulture);
        if (Math.Abs(zoom - zoomNow) > 1e-5) { zoomNow = zoom; Command("set", "video-zoom", F(zoom)); }
        if (Math.Abs(panX - panXNow) > 1e-5) { panXNow = panX; Command("set", "video-pan-x", F(panX)); }
        if (Math.Abs(panY - panYNow) > 1e-5) { panYNow = panY; Command("set", "video-pan-y", F(panY)); }
    }

    /// <summary>Display aspect of the current picture (0 when unknown yet)</summary>
    public double VideoAspect()
    {
        double.TryParse(Get("video-params/aspect"), System.Globalization.NumberStyles.Float, System.Globalization.CultureInfo.InvariantCulture, out var a);
        return a;
    }

    public void TogglePause() => Command("cycle", "pause");
    public void SetPause(bool p) => Set("pause", p ? "yes" : "no");
    public void SeekRelative(double s) => Command("seek", s.ToString(System.Globalization.CultureInfo.InvariantCulture), "relative");
    public void SeekAbsolute(double s) => Command("seek", s.ToString(System.Globalization.CultureInfo.InvariantCulture), "absolute");
    public void Stop() => Command("stop");

    public double Volume
    {
        get { double.TryParse(Get("volume"), System.Globalization.NumberStyles.Float, System.Globalization.CultureInfo.InvariantCulture, out var v); return v; }
        set => Set("volume", Math.Clamp(value, 0, 130).ToString(System.Globalization.CultureInfo.InvariantCulture));
    }

    public record Track(int Id, string Type, string Title, bool Selected);

    /// <summary>مسارات الصوت والترجمة الموجودة بالملف</summary>
    public List<Track> Tracks()
    {
        var list = new List<Track>();
        if (!int.TryParse(Get("track-list/count"), out var n)) return list;
        for (int i = 0; i < n; i++)
        {
            var type = Get($"track-list/{i}/type");
            if (type != "audio" && type != "sub") continue;
            int.TryParse(Get($"track-list/{i}/id"), out var id);
            var lang = Get($"track-list/{i}/lang") ?? "";
            var title = Get($"track-list/{i}/title") ?? "";
            var sel = Get($"track-list/{i}/selected") == "yes";
            var name = string.Join(" · ", new[] { LangName(lang), title }.Where(x => !string.IsNullOrWhiteSpace(x)));
            list.Add(new Track(id, type, string.IsNullOrWhiteSpace(name) ? $"#{id}" : name, sel));
        }
        return list;
    }

    static string LangName(string l) => l switch
    {
        "ar" or "ara" => Services.Loc.Arabic ? "عربي" : "Arabic",
        "en" or "eng" => Services.Loc.Arabic ? "إنجليزي" : "English",
        "fr" or "fre" or "fra" => Services.Loc.Arabic ? "فرنسي" : "French",
        "tr" or "tur" => Services.Loc.Arabic ? "تركي" : "Turkish",
        "es" or "spa" => Services.Loc.Arabic ? "إسباني" : "Spanish",
        "de" or "ger" or "deu" => Services.Loc.Arabic ? "ألماني" : "German",
        "hi" or "hin" => Services.Loc.Arabic ? "هندي" : "Hindi",
        _ => l
    };

    public void SelectTrack(string type, int id) => Set(type == "audio" ? "aid" : "sid", id < 0 ? "no" : id.ToString());

    void EventLoop()
    {
        var c = ctx;
        while (alive)
        {
            IntPtr evp;
            try { evp = MpvApi.mpv_wait_event(c, 0.5); } catch { return; }
            if (evp == IntPtr.Zero) continue;
            var ev = Marshal.PtrToStructure<MpvEvent>(evp);
            if (ev.event_id == 0) continue;
            if (ev.event_id == EV_SHUTDOWN) return;
            switch (ev.event_id)
            {
                case EV_START_FILE:
                    tStart = System.Diagnostics.Stopwatch.GetTimestamp(); started = true;
                    Post(() => Changed?.Invoke());
                    break;
                case EV_SEEK:
                    seeking = true;
                    Post(() => Changed?.Invoke());
                    break;
                case EV_PLAYBACK_RESTART:
                    // first picture is ready (after a seek: the picture after the seek)
                    seeking = false;
                    if (!restarted)
                    {
                        restarted = true; tFrame = System.Diagnostics.Stopwatch.GetTimestamp();
                    }
                    Post(() => Changed?.Invoke());
                    break;
                case EV_FILE_LOADED:
                    tLoaded = System.Diagnostics.Stopwatch.GetTimestamp(); loaded = true;
                    Post(() => { FileLoaded?.Invoke(); Changed?.Invoke(); });
                    break;
                case EV_END_FILE:
                    var ef = Marshal.PtrToStructure<MpvEventEndFile>(ev.data);
                    // 0 = خلص لآخره، 4 = خطأ (2 = stop/loadfile جديد = نتجاهله)
                    if (ef.reason == 0) { ended = true; Post(() => { Changed?.Invoke(); Ended?.Invoke(true); }); }
                    else if (ef.reason == 4) { Error = "load"; Post(() => { Changed?.Invoke(); Ended?.Invoke(false); }); }
                    break;
                case EV_PROPERTY_CHANGE:
                    var pr = Marshal.PtrToStructure<MpvEventProperty>(ev.data);
                    var name = MpvApi.FromU8(pr.name);
                    if (pr.data == IntPtr.Zero) break;
                    if (pr.format == FMT_DOUBLE)
                    {
                        var d = Marshal.PtrToStructure<double>(pr.data);
                        if (name == "time-pos")
                        {
                            Position = d;
                            if (!timed && restarted && d > 0.05)
                            {
                                timed = true; tMoving = System.Diagnostics.Stopwatch.GetTimestamp();
                                Services.Diag.Step($"play[{kind}] connect+open {Ms(tReq, tStart):0} ms · metadata {Ms(tReq, tLoaded):0} ms · first frame {Ms(tReq, tFrame):0} ms · moving {Ms(tReq, tMoving):0} ms");
                            }
                        }
                        else if (name == "duration") Duration = d;
                        else if (name == "volume") VolumeNow = d;
                        else if (name == "track-list/count") { Post(() => TracksChanged?.Invoke()); break; }
                    }
                    else if (pr.format == FMT_FLAG)
                    {
                        var f = Marshal.ReadInt32(pr.data) != 0;
                        if (name == "pause") Paused = f;
                        else if (name == "paused-for-cache") Buffering = f;
                        else if (name == "mute") Muted = f;
                    }
                    Post(() => Changed?.Invoke());
                    break;
            }
        }
    }

    void Post(Action a)
    {
        try { ui.BeginInvoke(a); } catch { }
    }

    public void Dispose()
    {
        if (ctx == IntPtr.Zero) return;
        closing = true;
        alive = false;
        var c = ctx; ctx = IntPtr.Zero;
        try { Services.Store.Data.Volume = VolumeOf(c); Services.Store.Save(); } catch { }
        // الإغلاق بخيط ثاني: ما يعلق الواجهة لو السيرفر بطيء (بعد ما يوقف خيط الأحداث)
        var l = loop;
        new Thread(() =>
        {
            try { MpvApi.mpv_wakeup(c); l?.Join(1500); } catch { }
            try { MpvApi.mpv_terminate_destroy(c); } catch { }
        }) { IsBackground = true }.Start();
    }

    static double VolumeOf(IntPtr c)
    {
        var p = MpvApi.mpv_get_property_string(c, MpvApi.U8("volume"));
        if (p == IntPtr.Zero) return 100;
        try { double.TryParse(MpvApi.FromU8(p), System.Globalization.NumberStyles.Float, System.Globalization.CultureInfo.InvariantCulture, out var v); return v; }
        finally { MpvApi.mpv_free(p); }
    }
}
