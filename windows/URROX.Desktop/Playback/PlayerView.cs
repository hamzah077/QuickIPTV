using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using Urrox.Features;
using Urrox.Native;
using Urrox.Services;
using Urrox.Shell;
using Urrox.Ui;

namespace Urrox.Playback;

/// <summary>What is playing</summary>
public class PlayItem
{
    public string Key, Type, Title, Sub, Url, Image, SeriesId;
    public int Season, Ep;
    public double Start;
    public bool Local;
    public Vod Vod;
    public Channel Channel;
    public bool Live => Type == "live";
}

public class PlayRequest
{
    public PlayItem Item;
    public Vod Series;
    public SortedDictionary<int, List<Episode>> Seasons;
    public List<Channel> Channels;
}

/// <summary>
/// The player, presented inside the main window (no second player window). One mpv instance = one playback session:
/// switching episode/channel/title reuses it ("loadfile replace": the old stream is closed before the new one opens),
/// fullscreen and panel layouts only resize the same video surface.
///
/// The video is a native child window (GPU, hardware decoding); the controls live in <see cref="Chrome"/>, a transparent
/// owned window kept exactly over the player area (WPF cannot draw over a native child window).
/// </summary>
public class PlayerView : Grid
{
    public static PlayerView Current { get; private set; }
    public static event Action NowChanged;

    readonly Grid stage = new() { Background = Brushes.Black };
    readonly Grid videoBox = new();   // always fills the player: the native video window keeps one size while panels animate
    MpvHost host;
    readonly Chrome chrome;
    public PlayItem Item { get; private set; }
    public Vod Series { get; private set; }
    public SortedDictionary<int, List<Episode>> Seasons { get; private set; }
    public List<Channel> Channels { get; private set; }
    readonly System.Windows.Threading.DispatcherTimer saveTimer = new() { Interval = TimeSpan.FromSeconds(5) };
    bool liveHost;
    bool endedHandled;
    int failovers;
    bool closed;

    /// <summary>0 = full video, 1 = video shrunk to the top with a panel below (Continue Watching / Episodes / Channels)</summary>
    double panelT;
    public string ActivePanel { get; private set; }

    public MpvPlayer P => host?.Player;

    PlayerView()
    {
        Background = Brushes.Black;
        stage.Children.Add(videoBox);
        Children.Add(stage);
        chrome = new Chrome(this);
        saveTimer.Tick += (_, _) => SaveProgress(false);
        SizeChanged += (_, _) => LayoutVideo();
    }

    // ───────── open / close

    public static void Open(PlayRequest r)
    {
        if (r?.Item == null || string.IsNullOrEmpty(r.Item.Url)) return;
        Teaser.Stop();                       // teaser audio stops before any IPTV playback
        var w = MainWindow.Current;
        if (Current == null)
        {
            Current = new PlayerView();
            w.PlayerLayer.Children.Clear();
            w.PlayerLayer.Children.Add(Current);
            w.PlayerLayer.Visibility = Visibility.Visible;
            w.PlayerLayer.Opacity = 0;
            // the native video surface always draws above WPF, so it is attached only after the black curtain has faded in
            var pv = Current;
            Motion.Fade(w.PlayerLayer, 1, Motion.Base, () => { pv.ready = true; if (pv.pending) { pv.pending = false; pv.Attach(); } });
            Current.TopView?.OnHidden();
        }
        Current.Start(r);
    }

    View TopView => MainWindow.Current.TopView;

    void Start(PlayRequest r)
    {
        if (Item != null) SaveProgress(true);
        Series = r.Series ?? (r.Item.Type == "episode" ? Series : null);
        Seasons = r.Seasons ?? (Series != null && Series.Id == r.Item.SeriesId ? Seasons : null);
        if (r.Channels != null) Channels = r.Channels;
        Play(r.Item);
    }

    void Play(PlayItem it)
    {
        // repeated clicks on the same item while it is still connecting never start a second session
        if (Item != null && Item.Key == it.Key && P != null && P.Starting) return;
        var wasLocal = Item?.Local ?? true;
        if (Item != null) Connections.EndPlayback();
        Item = it;
        endedHandled = false;
        failovers = 0;
        Connections.BeginPlayback(it.Local);
        if (ready) Attach(); else pending = true;
        chrome.SetItem(it);
        NowChanged?.Invoke();
        if (it.Live) Store.Record(new HistoryItem { Key = it.Key, Type = "live", Title = it.Title, Image = it.Image, Url = it.Url });
    }

    bool ready, pending;

    /// <summary>Create the video surface (first start, or live ⇄ on-demand switch: different buffering profile) or reuse it</summary>
    void Attach()
    {
        var it = Item;
        if (it == null || closed) return;
        if (host == null || liveHost != it.Live)
        {
            if (host != null) { videoBox.Children.Remove(host); host.Dispose(); }
            liveHost = it.Live;
            host = new MpvHost(it.Live) { FlowDirection = FlowDirection.LeftToRight };
            host.Created += () => OnMpv();
            videoBox.Children.Add(host);
        }
        else Load();
    }

    void OnMpv()
    {
        if (P == null) return;
        if (P.Error != null) { chrome.Error(P.Error); return; }
        P.Changed += () => chrome.Tick();
        P.FileLoaded += () => { chrome.OnLoaded(); if (panelT > 0.0005) { var a = P.VideoAspect(); if (a > 0.2) aspect = a; ApplyVideoTransform(); } saveTimer.Start(); failovers = 0; };
        P.TracksChanged += () => chrome.Tick();
        P.Ended += ok => { if (ok) OnEnded(); else OnFailed(); };
        Load();
    }

    void Load() => P?.Load(Item.Url, Item.Start);

    void OnFailed()
    {
        // bounded failover: each alternate address of the server is tried once, then we stop
        if (!Item.Local && Catalog.Api != null && failovers < Math.Max(0, (Store.Current?.Hosts.Count ?? 1) - 1))
        {
            var next = Catalog.Api.SwitchHost(Item.Url);
            if (next != null)
            {
                failovers++;
                Item.Url = next;
                chrome.Notice(Loc.T("Trying another server address…"));
                Item.Start = P?.Position > 5 ? P.Position : Item.Start;
                Load();
                return;
            }
        }
        chrome.Error(Loc.T(Item.Live ? "This channel did not start. Try another channel." : "The server could not play this file."));
    }

    void OnEnded()
    {
        if (endedHandled) return;
        endedHandled = true;
        if (Item.Live) { chrome.Error(Loc.T("The stream stopped.")); return; }
        if (P != null && P.Duration > 0)
            Store.Record(ToHistory((long)P.Duration, (long)P.Duration));
        var next = NextEpisode();
        if (next != null && Store.Data.AutoNext) { PlayEpisode(next, 0); return; }
        Close();
    }

    public void Close()
    {
        if (closed) return;
        closed = true;
        SaveProgress(true);
        saveTimer.Stop();
        chrome.CloseChrome();
        var w = MainWindow.Current;
        if (w.Fullscreen) w.SetFullscreen(false);
        Connections.EndPlayback();
        var h = host; host = null;
        Current = null;
        NowChanged?.Invoke();
        // the video surface goes first (it cannot fade), then the black curtain fades out over the page
        if (h != null) { videoBox.Children.Remove(h); h.Dispose(); }
        Motion.Fade(w.PlayerLayer, 0, Motion.Slow, () =>
        {
            w.PlayerLayer.Children.Remove(this);
            if (Current == null) w.PlayerLayer.Visibility = Visibility.Collapsed;
        });
        w.TopView?.OnShown();
        Sync.Kick(500);
    }

    /// <summary>Esc / Back: close the panel, else leave fullscreen, else close the player</summary>
    public bool Back()
    {
        if (chrome.CloseMenus()) return true;
        if (ActivePanel != null) { SetPanel(null); return true; }
        if (MainWindow.Current.Fullscreen) { MainWindow.Current.SetFullscreen(false); return true; }
        Close();
        return true;
    }

    // ───────── progress

    HistoryItem ToHistory(long pos, long dur) => new()
    {
        Key = Item.Key, Type = Item.Type, Title = Item.Title, Sub = Item.Sub ?? "", Image = Item.Image ?? "",
        Url = Item.Local ? "" : Item.Url, SeriesId = Item.SeriesId ?? "", Season = Item.Season, Ep = Item.Ep, Pos = pos, Dur = dur,
    };

    public void SaveProgress(bool final)
    {
        if (P == null || Item == null || Item.Live || P.Duration <= 0) return;
        var pos = P.Position;
        if (pos < 5 && !final) return;
        var h = ToHistory((long)pos, (long)P.Duration);
        // keep the remote URL for a local file's entry, so it can resume online too
        if (Item.Local) h.Url = Store.Find(Item.Key)?.Url ?? "";
        Store.Record(h);
        if (final) Sync.Kick(300);
    }

    // ───────── episodes / channels

    public async Task<SortedDictionary<int, List<Episode>>> EnsureSeasons()
    {
        if (Seasons != null || Item?.Type != "episode" || Catalog.Api == null) return Seasons;
        Series ??= await Catalog.FindVod(true, Item.SeriesId);
        if (Series == null) return null;
        try { Seasons = (await Catalog.Api.SeriesInfo(Series.Id)).seasons; } catch { }
        return Seasons;
    }

    public Episode NextEpisode()
    {
        if (Seasons == null || Item?.Type != "episode") return null;
        var flat = Seasons.Where(s => s.Key > 0).SelectMany(s => s.Value).ToList();
        var i = flat.FindIndex(e => "ep:" + e.Id == Item.Key);
        return i >= 0 && i + 1 < flat.Count ? flat[i + 1] : null;
    }

    public void PlayEpisode(Episode e, double start = -1)
    {
        if (Series == null) return;
        SaveProgress(true);
        Play(Features.Play.EpisodeItem(Series, e, start));
    }

    public void PlayHistory(HistoryItem h)
    {
        SaveProgress(true);
        Features.Play.History(h);
    }

    public void PlayChannel(Channel c)
    {
        Play(Features.Play.LiveItem(c));
    }

    public void ChannelStep(int d)
    {
        if (Channels == null || Channels.Count == 0 || Item?.Live != true) return;
        var i = Channels.FindIndex(c => c.Key == Item.Key);
        PlayChannel(Channels[((i < 0 ? 0 : i + d) % Channels.Count + Channels.Count) % Channels.Count]);
    }

    public void BackToLive() { if (Item?.Live == true) Load(); }

    /// <summary>Retry after an error: same address, from where it stopped</summary>
    public void Reload()
    {
        if (Item == null) return;
        if (!Item.Live && P?.Position > 5) Item.Start = P.Position;
        failovers = 0;
        Load();
    }

    // ───────── panels: the same video surface shrinks to the top, a shelf appears below

    public void SetPanel(string name)
    {
        if (name == ActivePanel) name = null;
        ActivePanel = name;
        chrome.ShowPanel(name);
        var from = panelT; var to = name == null ? 0 : 1;
        if (P != null && to > from) { var a = P.VideoAspect(); if (a > 0.2) aspect = a; }
        // interruptible + reversible: a new request continues from wherever the previous one was
        panelTween?.Cancel();
        long last = 0, worst = 0, sum = 0; int frames = 0;
        panelTween = new Motion.Tween(TimeSpan.FromMilliseconds(340), v =>
        {
            var now = System.Diagnostics.Stopwatch.GetTimestamp();
            if (last != 0) { var dt = now - last; sum += dt; frames++; if (dt > worst) worst = dt; }
            last = now;
            panelT = Motion.Lerp(from, to, v); LayoutVideo();
        }, () =>
        {
            if (frames > 0)
            {
                var f = System.Diagnostics.Stopwatch.Frequency / 1000.0;
                Diag.Step($"panel animation: {frames} frames · avg {sum / f / frames:0.0} ms · worst {worst / f:0.0} ms · native window resizes 0");
            }
        }, PanelEase);
    }

    static readonly System.Windows.Media.Animation.IEasingFunction PanelEase = new Motion.Bezier(0.45, 0, 0.15, 1);   // ease-in-out, critically damped feel, no overshoot
    Motion.Tween panelTween;
    double aspect = 16.0 / 9;
    bool panscanOff;

    static (double w, double h) Fit(double a, double w, double h) => w / h > a ? (h * a, h) : (w, w / a);

    /// <summary>
    /// The video window never changes size while a panel opens/closes (a native child window cannot be composited,
    /// and resizing its GPU swap chain on every frame is what made the animation stutter). Instead mpv positions the
    /// picture inside it: zoom + pan are set per frame, which is a cheap async property change.
    /// </summary>
    void ApplyVideoTransform()
    {
        var p = P;
        if (p == null) return;
        double W = ActualWidth, H = ActualHeight;
        if (W <= 0 || H <= 0) return;
        if (panelT <= 0.0005)
        {
            p.SetZoomPan(0, 0, 0);
            if (panscanOff) { panscanOff = false; p.Set("panscan", Store.Data.Aspect == "fill" ? "1.0" : "0.0"); }
            return;
        }
        if (!panscanOff) { panscanOff = true; p.Set("panscan", "0.0"); }
        var r = VideoRect;
        var (d0w, _) = Fit(aspect, W, H);
        var (d1w, d1h) = Fit(aspect, r.Width, r.Height);
        var zoom = Math.Log2(Math.Max(0.01, d1w / d0w));
        // centre of the target rectangle relative to the window centre, as a fraction of the scaled picture (positive = right / down)
        var cx = r.X + r.Width / 2 - W / 2;
        var cy = r.Y + r.Height / 2 - H / 2;
        p.SetZoomPan(zoom, cx / d1w, cy / d1h);
    }

    /// <summary>Rectangle of the video inside the player (also used by the chrome to place its controls)</summary>
    public Rect VideoRect
    {
        get
        {
            double W = ActualWidth, H = ActualHeight;
            if (W <= 0 || H <= 0) return Rect.Empty;
            var top = Motion.Lerp(0, 24, panelT);
            var h = Motion.Lerp(H, H * 0.56, panelT);
            var w = Motion.Lerp(W, Math.Min(W - 48, h * 16 / 9), panelT);
            return new Rect((W - w) / 2, top, w, h);
        }
    }

    void LayoutVideo()
    {
        if (VideoRect.IsEmpty) return;
        ApplyVideoTransform();
        chrome.LayoutFrame();      // controls follow the picture frame by frame (cheap: only margins in the controls window)
    }

    // ───────── keyboard (from the main window; text fields keep their keys)

    public bool HandleKey(KeyEventArgs e, bool typing)
    {
        if (typing) return false;
        var mods = Keyboard.Modifiers;
        switch (e.Key)
        {
            case Key.Space: case Key.K: case Key.MediaPlayPause: P?.TogglePause(); chrome.Poke(); return true;
            case Key.Left when mods == 0: if (Item?.Live != true) P?.SeekRelative(-10); chrome.Poke(); return true;
            case Key.Right when mods == 0: if (Item?.Live != true) P?.SeekRelative(10); chrome.Poke(); return true;
            case Key.J: if (Item?.Live != true) P?.SeekRelative(-10); chrome.Poke(); return true;
            case Key.L: if (Item?.Live != true) P?.SeekRelative(10); chrome.Poke(); return true;
            case Key.Up: Volume(+5); return true;
            case Key.Down: Volume(-5); return true;
            case Key.M: case Key.VolumeMute: P?.Command("cycle", "mute"); chrome.ShowVolume(); return true;
            case Key.F: case Key.F11: ToggleFullscreen(); return true;
            case Key.PageUp: case Key.MediaPreviousTrack: if (Item?.Live == true) ChannelStep(-1); return true;
            case Key.PageDown: case Key.MediaNextTrack:
                if (Item?.Live == true) ChannelStep(1);
                else if (NextEpisode() is { } n) PlayEpisode(n, 0);
                return true;
            case Key.Escape: return Back();
        }
        return false;
    }

    public void Volume(int d)
    {
        if (P == null) return;
        var v = Math.Clamp((P.VolumeNow > 0 ? P.VolumeNow : P.Volume) + d, 0, 130);
        P.Volume = v;
        if (P.Muted) P.Set("mute", "no");
        Store.Data.Volume = v;
        chrome.ShowVolume();
    }

    public void RelayoutChrome() => chrome.Relayout();

    public void ToggleFullscreen()
    {
        var w = MainWindow.Current;
        w.SetFullscreen(!w.Fullscreen);
        chrome.SetFullscreen(w.Fullscreen);
        Dispatcher.BeginInvoke(new Action(chrome.Relayout), System.Windows.Threading.DispatcherPriority.Loaded);
    }
}
