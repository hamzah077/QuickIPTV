using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Threading;
using Urrox.Native;
using Urrox.Services;
using Urrox.Ui;

namespace Urrox.Player;

/// <summary>شي يتشغل: فيلم، حلقة، قناة، أو رابط</summary>
public class PlayItem
{
    public string Key, Type, Title, Sub, Url, Image, SeriesId;
    public int Season, Ep;
    public double Start;
    public bool Live => Type == "live";
}

/// <summary>
/// المشغل: نافذة فيها فيديو mpv، وفوقها نافذة شفافة فيها الأزرار (لأن ويندوز ما يسمح يترسم شي فوق نافذة الفيديو نفسها).
/// </summary>
public class PlayerWindow : Window
{
    static PlayerWindow open;
    /// <summary>المشغل المفتوح الحين (للقائمة الجانبية: يشغل الآن)</summary>
    public static PlayerWindow Now => open;
    public static event Action StateChanged;
    public bool IsPaused => P?.Paused ?? false;
    bool lastPaused;
    readonly Grid root = new() { Background = Brushes.Black };
    readonly MpvHost host;
    readonly Overlay ov;
    PlayItem item;
    // للمسلسل
    Vod series;
    SortedDictionary<int, List<Episode>> seasons;
    // للمباشر
    List<Channel> channels;
    Action<Channel> onChannel;
    readonly DispatcherTimer saveTimer = new() { Interval = TimeSpan.FromSeconds(5) };
    bool fullscreen, pip;
    Rect normalBounds;
    WindowState normalState;
    bool endedHandled;

    PlayerWindow(PlayItem first, bool live)
    {
        item = first;
        Title = first.Title;
        Background = Brushes.Black;
        var main = Application.Current.MainWindow;
        if (main != null && main.IsVisible && main.WindowState != WindowState.Minimized)
        {
            Width = Math.Max(800, main.ActualWidth); Height = Math.Max(480, main.ActualHeight);
            Left = main.Left; Top = main.Top;
            if (main.WindowState == WindowState.Maximized) WindowState = WindowState.Maximized;
        }
        else { Width = 1280; Height = 760; WindowStartupLocation = WindowStartupLocation.CenterScreen; }
        MinWidth = 320; MinHeight = 180;
        host = new MpvHost(live) { FlowDirection = FlowDirection.LeftToRight };
        root.Children.Add(host);
        Content = root;
        ov = new Overlay(this);
        host.Created += OnMpv;
        SourceInitialized += (_, _) => DarkTitle();
        Loaded += (_, _) => { ov.Owner = this; ov.Show(); Track(); };
        LocationChanged += (_, _) => Track();
        SizeChanged += (_, _) => Track();
        StateChanged += (_, _) => { Track(); ov.Visibility = WindowState == WindowState.Minimized ? Visibility.Hidden : Visibility.Visible; };
        PreviewKeyDown += (_, e) => { if (HandleKey(e)) e.Handled = true; };
        Closing += (_, _) => SaveProgress(true);
        Closed += (_, _) =>
        {
            saveTimer.Stop();
            try { ov.Close(); } catch { }
            host.Dispose();
            if (open == this) open = null;
            StateChanged?.Invoke();
            Sync.Kick(500);
            Application.Current.MainWindow?.Activate();
            if (item?.Live == true && Nav.Main != null) Dispatcher.BeginInvoke(new Action(() => (Application.Current.MainWindow as MainWindow)?.ResumeLivePreview()), DispatcherPriority.Background);
        };
        saveTimer.Tick += (_, _) => SaveProgress(false);
    }

    MpvPlayer P => host.Player;
    public MpvPlayer Player() => host.Player;

    // ───────── تشغيل (نقاط الدخول)

    static PlayerWindow Open(PlayItem it)
    {
        if (open != null) { open.Close(); }
        var w = new PlayerWindow(it, it.Live);
        open = w;
        w.Show();
        w.Activate();
        return w;
    }

    public static void CloseAll() { if (open != null) open.Close(); }

    static string PosterOf(Vod v)
    {
        var p = Tmdb.Cached("poster", v.Id, v.Series);
        return string.IsNullOrEmpty(p) ? v.Icon : p;
    }

    public static void PlayMovie(Vod v, double start, string ext = null)
    {
        Open(new PlayItem
        {
            Key = v.Key, Type = "movie", Title = v.Name, Url = Downloads.LocalFile(v.Key) ?? Catalog.Api.VodUrl(v.Id, ext ?? v.Ext), Image = Tmdb.Cached("bd", v.Id, false) is { Length: > 0 } bd ? bd : PosterOf(v), Start = start,
        });
    }

    public static async Task PlaySeries(Vod s, string epId, double start, SortedDictionary<int, List<Episode>> seasons = null)
    {
        if (seasons == null)
        {
            try { seasons = (await Catalog.Api.SeriesInfo(s.Id)).seasons; } catch { MessageBox.Show("ما قدر يجيب الحلقات", "URROX"); return; }
        }
        var ep = seasons.SelectMany(x => x.Value).FirstOrDefault(e => e.Id == epId);
        if (ep == null) return;
        var w = Open(EpItem(s, ep, start));
        w.series = s; w.seasons = seasons;
        w.ov.SetSeries(true);
    }

    static PlayItem EpItem(Vod s, Episode e, double start) => new()
    {
        Key = "ep:" + e.Id, Type = "episode", Title = Tmdb.Clean(s.Name).name is { Length: > 0 } n ? n : s.Name,
        Sub = $"الموسم {e.Season} · الحلقة {e.Num}" + (string.IsNullOrWhiteSpace(e.Title) || e.Title.Contains("S0") || e.Title.Contains(s.Name) ? "" : " · " + e.Title),
        Url = Downloads.LocalFile("ep:" + e.Id) ?? Catalog.Api.EpisodeUrl(e.Id, e.Ext), Image = string.IsNullOrEmpty(e.Image) ? PosterOf(s) : e.Image,
        SeriesId = s.Id, Season = e.Season, Ep = e.Num, Start = start,
    };

    public static void PlayLive(Channel c, List<Channel> list, Action<Channel> changed)
    {
        var w = Open(LiveItem(c));
        w.channels = list; w.onChannel = changed;
    }

    static PlayItem LiveItem(Channel c) => new() { Key = c.Key, Type = "live", Title = c.Name, Url = Catalog.Api.LiveUrl(c.Id), Image = c.Logo };

    /// <summary>تشغيل ملف محمل (بدون نت) — نفس مفتاح السجل عشان التقدم مشترك</summary>
    public static void PlayDownload(DownloadItem d) => Open(new PlayItem
    {
        Key = d.Key, Type = d.Type, Title = d.Title, Sub = d.Sub, Url = d.File, Image = d.Image, SeriesId = d.SeriesId, Season = d.Season, Ep = d.Ep,
        Start = Store.ResumePoint(d.Key),
    });

    public static void PlayUrl(string title, string url, double start) => Open(new PlayItem { Key = "url:" + url, Type = "movie", Title = title, Url = url, Start = start });

    // ───────── mpv

    void OnMpv()
    {
        if (P == null) return;
        if (P.Error != null) { ov.Error(P.Error + "\nتأكد إن ملف libmpv-2.dll جنب البرنامج"); return; }
        P.Changed += () => { ov.Tick(); if (P != null && P.Paused != lastPaused) { lastPaused = P.Paused; StateChanged?.Invoke(); } };
        P.FileLoaded += () => { ov.OnFileLoaded(); ApplySubPref(); saveTimer.Start(); };
        P.TracksChanged += ApplySubPref;
        P.Ended += ok =>
        {
            if (!ok) { ov.Error(item.Live ? "القناة ما اشتغلت — جرب قناة ثانية أو ارجع للمباشر" : "ما قدر يشغل الملف من السيرفر"); return; }
            OnEnded();
        };
        Start(item);
    }

    void Start(PlayItem it)
    {
        item = it;
        endedHandled = false;
        Title = it.Title;
        ov.SetItem(it);
        StateChanged?.Invoke();
        P?.Load(it.Url, it.Start);
        if (it.Live) Store.Record(new HistoryItem { Key = it.Key, Type = "live", Title = it.Title, Image = it.Image, Url = it.Url });
    }

    bool subApplied;
    void ApplySubPref()
    {
        if (P == null || subApplied) return;
        if (Store.Data.SubLang == "no") { P.Set("sid", "no"); subApplied = true; return; }
        // mpv يختار حسب slang، ولو المفضل إنجليزي نقدمه
        if (Store.Data.SubLang == "en") P.Set("slang", "en,eng,ar,ara");
        subApplied = true;
    }

    public void SaveProgress(bool final)
    {
        if (P == null || item == null || item.Live || P.Duration <= 0) return;
        var pos = P.Position;
        if (pos < 5 && !final) return;
        Store.Record(new HistoryItem
        {
            Key = item.Key, Type = item.Type, Title = item.Title, Sub = item.Sub ?? "", Image = item.Image ?? "", Url = item.Url,
            SeriesId = item.SeriesId ?? "", Season = item.Season, Ep = item.Ep, Pos = (long)pos, Dur = (long)P.Duration,
        });
        if (final) Sync.Kick(300);
    }

    // ───────── الحلقات

    public Episode NextEpisode()
    {
        if (seasons == null || item?.Type != "episode") return null;
        var flat = seasons.SelectMany(s => s.Value).ToList();
        var i = flat.FindIndex(e => "ep:" + e.Id == item.Key);
        return i >= 0 && i + 1 < flat.Count ? flat[i + 1] : null;
    }

    public SortedDictionary<int, List<Episode>> Seasons => seasons;
    public PlayItem Item => item;

    public void PlayEpisode(Episode e, double start = -1)
    {
        if (series == null) return;
        SaveProgress(true);
        Start(EpItem(series, e, start < 0 ? Store.ResumePoint("ep:" + e.Id) : start));
    }

    void OnEnded()
    {
        if (endedHandled) return;
        endedHandled = true;
        if (item.Live) { ov.Error("انقطع البث"); return; }
        if (P != null && P.Duration > 0)
            Store.Record(new HistoryItem { Key = item.Key, Type = item.Type, Title = item.Title, Sub = item.Sub ?? "", Image = item.Image ?? "", Url = item.Url, SeriesId = item.SeriesId ?? "", Season = item.Season, Ep = item.Ep, Pos = (long)P.Duration, Dur = (long)P.Duration });
        var next = NextEpisode();
        if (next != null && Store.Data.AutoNext) { PlayEpisode(next, 0); return; }
        if (next == null) Close();
    }

    // ───────── المباشر

    public void ChannelStep(int d)
    {
        if (channels == null || channels.Count == 0 || item?.Live != true) return;
        var i = channels.FindIndex(c => c.Key == item.Key);
        var c2 = channels[((i < 0 ? 0 : i + d) % channels.Count + channels.Count) % channels.Count];
        onChannel?.Invoke(c2);
        Start(LiveItem(c2));
    }

    /// <summary>رجوع للبث المباشر: نعيد فتح الرابط (يبدأ من آخر نقطة)</summary>
    public void BackToLive() { if (item?.Live == true) Start(item); }

    // ───────── النافذة

    public void ToggleFullscreen()
    {
        if (pip) TogglePip();
        if (!fullscreen)
        {
            normalState = WindowState;
            WindowState = WindowState.Normal;
            WindowStyle = WindowStyle.None; ResizeMode = ResizeMode.NoResize;
            WindowState = WindowState.Maximized;
            fullscreen = true;
        }
        else
        {
            WindowStyle = WindowStyle.SingleBorderWindow; ResizeMode = ResizeMode.CanResize;
            WindowState = normalState == WindowState.Maximized ? WindowState.Maximized : WindowState.Normal;
            fullscreen = false;
        }
        ov.SetFullscreen(fullscreen);
        Track();
    }

    /// <summary>صورة داخل صورة: نافذة صغيرة فوق كل شي بالزاوية</summary>
    public void TogglePip()
    {
        if (fullscreen) ToggleFullscreen();
        if (!pip)
        {
            normalState = WindowState;
            WindowState = WindowState.Normal;
            normalBounds = new Rect(Left, Top, Width, Height);
            var wa = SystemParameters.WorkArea;
            WindowStyle = WindowStyle.None; ResizeMode = ResizeMode.CanResizeWithGrip;
            Width = 480; Height = 270;
            Left = wa.Right - Width - 24; Top = wa.Bottom - Height - 24;
            Topmost = true; ov.Topmost = true;
            pip = true;
        }
        else
        {
            Topmost = false; ov.Topmost = false;
            WindowStyle = WindowStyle.SingleBorderWindow; ResizeMode = ResizeMode.CanResize;
            Left = normalBounds.Left; Top = normalBounds.Top; Width = normalBounds.Width; Height = normalBounds.Height;
            WindowState = normalState;
            pip = false;
        }
        ov.SetPip(pip);
        Track();
    }

    public bool IsPip => pip;
    public bool IsFull => fullscreen;

    /// <summary>نخلي نافذة الأزرار فوق مكان الفيديو بالضبط</summary>
    public void Track()
    {
        if (!IsLoaded || !ov.IsLoaded && !ov.IsVisible) return;
        var src = PresentationSource.FromVisual(root);
        if (src?.CompositionTarget == null) return;
        var tl = root.PointToScreen(new Point(0, 0));
        var m = src.CompositionTarget.TransformFromDevice;
        var p = m.Transform(tl);
        ov.Left = p.X; ov.Top = p.Y;
        ov.Width = Math.Max(1, root.ActualWidth); ov.Height = Math.Max(1, root.ActualHeight);
    }

    public bool HandleKey(KeyEventArgs e) => Do(e.Key == Key.System ? e.SystemKey : e.Key);

    public bool Do(Key k)
    {
        if (P == null) return false;
        ov.Poke();
        switch (k)
        {
            case Key.Space: case Key.K: case Key.MediaPlayPause: P.TogglePause(); return true;
            case Key.Left: if (!item.Live) P.SeekRelative(Keyboard.Modifiers == ModifierKeys.Shift ? -60 : -10); return true;
            case Key.Right: if (!item.Live) P.SeekRelative(Keyboard.Modifiers == ModifierKeys.Shift ? 60 : 10); return true;
            case Key.J: if (!item.Live) P.SeekRelative(-10); return true;
            case Key.L: if (!item.Live) P.SeekRelative(10); return true;
            case Key.Up: ov.Volume(+5); return true;
            case Key.Down: ov.Volume(-5); return true;
            case Key.M: case Key.VolumeMute: P.Command("cycle", "mute"); ov.Tick(); return true;
            case Key.F: case Key.F11: ToggleFullscreen(); return true;
            case Key.Enter when Keyboard.Modifiers == ModifierKeys.Alt: ToggleFullscreen(); return true;
            case Key.P: TogglePip(); return true;
            case Key.E: ov.ToggleEpisodes(); return true;
            case Key.N: case Key.MediaNextTrack:
                if (item.Live) ChannelStep(1); else { var n = NextEpisode(); if (n != null) PlayEpisode(n, 0); }
                return true;
            case Key.PageDown: ChannelStep(1); return true;
            case Key.PageUp: ChannelStep(-1); return true;
            case Key.Escape:
                if (ov.CloseEpisodes()) return true;
                if (fullscreen) ToggleFullscreen(); else if (pip) TogglePip(); else Close();
                return true;
            case Key.Back: Close(); return true;
        }
        if (k >= Key.D0 && k <= Key.D9 && !item.Live && P.Duration > 0) { P.SeekAbsolute(P.Duration * (k - Key.D0) / 10.0); return true; }
        return false;
    }

    // شريط العنوان الغامق (ويندوز ١٠/١١)
    void DarkTitle()
    {
        try
        {
            var h = new WindowInteropHelper(this).Handle;
            int on = 1;
            if (DwmSetWindowAttribute(h, 20, ref on, 4) != 0) DwmSetWindowAttribute(h, 19, ref on, 4);
        }
        catch { }
    }
    [DllImport("dwmapi.dll")] static extern int DwmSetWindowAttribute(IntPtr h, int attr, ref int val, int size);
}
