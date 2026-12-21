using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using Urrox.Features;
using Urrox.Services;
using Urrox.Shell;
using Urrox.Ui;

namespace Urrox.Playback;

/// <summary>
/// Player controls: a transparent, non-activating window owned by the main window and kept exactly over the player.
/// Top: close · speaker (anchored volume capsule) · fullscreen · info. Center: −10 · play/pause · +10.
/// Bottom: title, episode, scrubber with elapsed/remaining, then Continue Watching · Episodes · Next · Channels ·
/// Audio · Subtitles · Speed · Fit/Fill. Controls auto-hide after 3 s of no mouse movement (never while paused or
/// while a menu/panel is open); hidden controls don't take clicks; the cursor hides with them.
/// </summary>
public class Chrome : Window
{
    readonly PlayerView pv;
    readonly Grid root = new() { Background = new SolidColorBrush(Color.FromArgb(1, 0, 0, 0)) };
    readonly Grid frame = new() { HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Top };
    readonly Grid controls = new();
    readonly TextBlock title = Ds.TF("", 21, Dk.White, FontWeights.SemiBold, true);
    readonly TextBlock sub = Ds.TF("", 14, Dk.Text2);
    readonly TextBlock elapsed = Ds.TF("0:00", 13, Dk.Text2), remaining = Ds.TF("", 13, Dk.Text2);
    readonly SeekBar seek;
    readonly Button playBtn, backBtn, fwdBtn, fullBtn, speakerBtn, info;
    readonly StackPanel actions = new() { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Left };
    readonly FrameworkElement spinner = Ds.Spinner(46, Dk.White);
    readonly TextBlock status = Ds.TF("", 14, Dk.Text2);
    readonly Border notice = new() { CornerRadius = new CornerRadius(10), Background = Dk.GlassStrong, Padding = new Thickness(14, 9, 14, 9), HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Top, Margin = new Thickness(0, 80, 0, 0), Opacity = 0, IsHitTestVisible = false };
    readonly Border errorCard = new() { CornerRadius = new CornerRadius(14), Background = Dk.GlassStrong, Padding = new Thickness(22, 18, 22, 18), HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center, Visibility = Visibility.Collapsed };
    readonly Border upNext = new() { CornerRadius = new CornerRadius(14), Background = Dk.GlassStrong, BorderBrush = Dk.GlassStroke, BorderThickness = new Thickness(1), Padding = new Thickness(18, 14, 18, 14), HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Bottom, Margin = new Thickness(0, 0, 32, 170), Visibility = Visibility.Collapsed };
    readonly Grid panelArea = new() { VerticalAlignment = VerticalAlignment.Top, HorizontalAlignment = HorizontalAlignment.Stretch, Opacity = 0, Visibility = Visibility.Collapsed };
    readonly Popup volPop = new() { StaysOpen = false, AllowsTransparency = true, Placement = PlacementMode.Bottom, PopupAnimation = PopupAnimation.Fade };
    readonly Slider volSlider = new() { Minimum = 0, Maximum = 130, Width = 170, VerticalAlignment = VerticalAlignment.Center, IsMoveToPointEnabled = true, Focusable = false };
    readonly System.Windows.Threading.DispatcherTimer idle = new() { Interval = TimeSpan.FromSeconds(3) };
    readonly System.Windows.Threading.DispatcherTimer clickTimer = new() { Interval = TimeSpan.FromMilliseconds(260) };
    readonly System.Windows.Threading.DispatcherTimer tick = new() { Interval = TimeSpan.FromMilliseconds(250) };
    bool shown = true;
    bool nextDismissed;
    ContextMenu openMenu;

    public Chrome(PlayerView pv)
    {
        this.pv = pv;
        WindowStyle = WindowStyle.None; AllowsTransparency = true; Background = Brushes.Transparent;
        ShowInTaskbar = false; ShowActivated = false; ResizeMode = ResizeMode.NoResize;
        FontFamily = Ds.UiFont;
        FlowDirection = FlowDirection.LeftToRight;     // transport controls keep media-player direction in every language
        Content = root;
        root.Children.Add(frame);
        root.Children.Add(panelArea);
        frame.Children.Add(controls);

        // shades top/bottom
        controls.Children.Add(new Border { Height = 150, VerticalAlignment = VerticalAlignment.Top, IsHitTestVisible = false, Background = new LinearGradientBrush(Color.FromArgb(0xB0, 0, 0, 0), Color.FromArgb(0, 0, 0, 0), 90) });
        controls.Children.Add(new Border { Height = 260, VerticalAlignment = VerticalAlignment.Bottom, IsHitTestVisible = false, Background = new LinearGradientBrush(Color.FromArgb(0, 0, 0, 0), Color.FromArgb(0xD8, 0, 0, 0), 90) });

        // top bar
        var top = new Grid { VerticalAlignment = VerticalAlignment.Top, Margin = new Thickness(24, 20, 24, 0) };
        var close = GlassSf(G.Close, Loc.T("Close"), () => pv.Close(), 44, 15);
        close.HorizontalAlignment = HorizontalAlignment.Left;
        top.Children.Add(close);
        var right = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right };
        speakerBtn = GlassSf(G.Volume, Loc.T("Volume"), ToggleVolume, 44, 16);
        right.Children.Add(speakerBtn);
        fullBtn = GlassSf(G.Full, Loc.T("Fullscreen"), () => pv.ToggleFullscreen(), 44, 15);
        fullBtn.Margin = new Thickness(12, 0, 0, 0);
        right.Children.Add(fullBtn);
        info = GlassSf(G.More, Loc.T("More"), ShowMore, 44, 15);
        info.Margin = new Thickness(12, 0, 0, 0);
        right.Children.Add(info);
        top.Children.Add(right);
        controls.Children.Add(top);
        BuildVolumePopup();

        // center transport
        var center = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
        backBtn = SkipButton(false);
        playBtn = GlassSf(G.Pause, Loc.T("Pause"), () => { pv.P?.TogglePause(); Poke(); }, 84, 34);
        playBtn.Margin = new Thickness(44, 0, 44, 0);
        fwdBtn = SkipButton(true);
        center.Children.Add(backBtn); center.Children.Add(playBtn); center.Children.Add(fwdBtn);
        controls.Children.Add(center);

        // bottom
        var bottom = new StackPanel { VerticalAlignment = VerticalAlignment.Bottom, Margin = new Thickness(32, 0, 32, 24) };
        bottom.Children.Add(title);
        sub.Margin = new Thickness(0, 2, 0, 10);
        bottom.Children.Add(sub);
        var bar = new Grid { Margin = new Thickness(0, 4, 0, 12) };
        bar.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        bar.ColumnDefinitions.Add(new ColumnDefinition());
        bar.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        elapsed.VerticalAlignment = remaining.VerticalAlignment = VerticalAlignment.Center;
        elapsed.MinWidth = 56; remaining.MinWidth = 64; remaining.TextAlignment = TextAlignment.Right;
        seek = new SeekBar { Margin = new Thickness(12, 0, 12, 0) };
        seek.Seek += s => { pv.P?.SeekAbsolute(s); Poke(); };
        seek.Scrubbing += s => elapsed.Text = Ds.Clock(s);
        bar.Children.Add(elapsed);
        Grid.SetColumn(seek, 1); bar.Children.Add(seek);
        Grid.SetColumn(remaining, 2); bar.Children.Add(remaining);
        bottom.Children.Add(bar);
        bottom.Children.Add(actions);
        controls.Children.Add(bottom);

        frame.Children.Add(spinner);
        spinner.HorizontalAlignment = HorizontalAlignment.Center; spinner.VerticalAlignment = VerticalAlignment.Center;
        spinner.IsHitTestVisible = false;
        status.HorizontalAlignment = HorizontalAlignment.Center; status.VerticalAlignment = VerticalAlignment.Center;
        status.Margin = new Thickness(0, 96, 0, 0); status.IsHitTestVisible = false;
        frame.Children.Add(status);
        notice.Child = Ds.TF("", 14, Dk.White);
        frame.Children.Add(notice);
        frame.Children.Add(errorCard);
        frame.Children.Add(upNext);

        // mouse: move = show, click = play/pause, double click = fullscreen
        root.MouseMove += (_, _) => Poke();
        root.MouseLeftButtonDown += (s, e) =>
        {
            if (e.OriginalSource != root && e.OriginalSource != frame && e.OriginalSource != controls) return;
            if (e.ClickCount == 2) { clickTimer.Stop(); pv.ToggleFullscreen(); }
            else clickTimer.Start();
            e.Handled = true;
        };
        clickTimer.Tick += (_, _) => { clickTimer.Stop(); if (pv.ActivePanel != null) { pv.SetPanel(null); return; } pv.P?.TogglePause(); Poke(); };
        root.MouseWheel += (_, e) => pv.Volume(e.Delta > 0 ? 5 : -5);
        idle.Tick += (_, _) => { idle.Stop(); if (CanHide()) Hide(true); };
        tick.Tick += (_, _) => Tick();

        var w = MainWindow.Current;
        Owner = w;
        w.LocationChanged += OnHostMoved;
        w.SizeChanged += OnHostMoved;
        w.StateChanged += OnHostState;
        w.Activated += OnHostMoved;
        pv.SizeChanged += OnHostMoved;
        SourceInitialized += (_, _) =>
        {
            var h = new WindowInteropHelper(this).Handle;
            SetWindowLong(h, -20, GetWindowLong(h, -20) | 0x08000000 /*WS_EX_NOACTIVATE*/ | 0x80 /*WS_EX_TOOLWINDOW*/);
        };
        Loaded += (_, _) => Relayout();
        DpiChanged += (_, _) => RequestRelayout();
        pv.Loaded += (_, _) => { if (!IsVisible) Show(); Relayout(); tick.Start(); Poke(); };
        Theme.Changed += () => { };
    }

    // ───────── placement (device pixels, so per-monitor DPI and multi-monitor stay exact)

    [DllImport("user32.dll")] static extern int GetWindowLong(IntPtr h, int i);
    [DllImport("user32.dll")] static extern int SetWindowLong(IntPtr h, int i, int v);
    [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int w, int hh, uint flags);

    public static int Relayouts, WindowMoves;
    public static void ResetCounters() { Relayouts = 0; WindowMoves = 0; }

    bool relayoutQueued;
    int lastX = int.MinValue, lastY, lastW, lastH;

    /// <summary>
    /// Window moves, size changes, DPI changes and layout events can arrive several times for one transition:
    /// they are merged into a single relayout on the next render pass instead of one native move per event.
    /// </summary>
    public void RequestRelayout()
    {
        if (relayoutQueued) return;
        relayoutQueued = true;
        Dispatcher.BeginInvoke(new Action(() => { relayoutQueued = false; Relayout(); }), System.Windows.Threading.DispatcherPriority.Render);
    }

    void OnHostMoved(object s, EventArgs e) => RequestRelayout();
    void OnHostState(object s, EventArgs e)
    {
        if (MainWindow.Current.WindowState == WindowState.Minimized) Hide();
        else { if (!IsVisible) Show(); RequestRelayout(); }
    }

    public void Relayout()
    {
        Relayouts++;
        if (!pv.IsLoaded || PresentationSource.FromVisual(pv) == null) return;
        try
        {
            var p = pv.PointToScreen(new Point(0, 0));
            var dpi = VisualTreeHelper.GetDpi(pv);
            int w = (int)Math.Round(pv.ActualWidth * dpi.DpiScaleX), h = (int)Math.Round(pv.ActualHeight * dpi.DpiScaleY);
            var hwnd = new WindowInteropHelper(this).Handle;
            if (hwnd != IntPtr.Zero && ((int)p.X != lastX || (int)p.Y != lastY || w != lastW || h != lastH))
            {
                lastX = (int)p.X; lastY = (int)p.Y; lastW = w; lastH = h;
                WindowMoves++;
                SetWindowPos(hwnd, IntPtr.Zero, lastX, lastY, w, h, 0x0010 /*NOACTIVATE*/ | 0x0004 /*NOZORDER*/);
            }
        }
        catch { }
        LayoutFrame();
    }

    /// <summary>Moves the controls frame to the picture rectangle (no native window changes: safe to call every animation frame)</summary>
    public void LayoutFrame()
    {
        var r = pv.VideoRect;
        if (r.IsEmpty) return;
        // the video rectangle is in the player's DIPs; this window may be on a different DPI: convert so nothing ever overflows
        double k = 1;
        try { k = VisualTreeHelper.GetDpi(pv).DpiScaleX / VisualTreeHelper.GetDpi(this).DpiScaleX; } catch { }
        if (k <= 0) k = 1;
        frame.Margin = new Thickness(r.X * k, r.Y * k, 0, 0);
        frame.Width = r.Width * k; frame.Height = r.Height * k;
        panelArea.Margin = new Thickness(0, (r.Bottom + 18) * k, 0, 0);
    }

    public void CloseChrome()
    {
        tick.Stop(); idle.Stop();
        var w = MainWindow.Current;
        w.LocationChanged -= OnHostMoved; w.SizeChanged -= OnHostMoved; w.StateChanged -= OnHostState; w.Activated -= OnHostMoved;
        Mouse.OverrideCursor = null;
        try { Close(); } catch { }
    }

    // ───────── show / hide

    bool CanHide() => pv.P != null && !pv.P.Paused && openMenu == null && !volPop.IsOpen && pv.ActivePanel == null && !seek.Dragging && errorCard.Visibility != Visibility.Visible;

    public void Poke()
    {
        if (!shown) { shown = true; controls.IsHitTestVisible = true; Motion.Fade(controls, 1, Motion.Fast); }
        Mouse.OverrideCursor = null;
        idle.Stop(); idle.Start();
    }

    void Hide(bool cursor)
    {
        shown = false;
        controls.IsHitTestVisible = false;      // invisible controls never take clicks
        Motion.Fade(controls, 0, Motion.Base);
        if (cursor && IsMouseOver) Mouse.OverrideCursor = Cursors.None;
    }

    // ───────── item / state

    public void SetItem(PlayItem it)
    {
        title.Text = it.Title ?? "";
        sub.Text = it.Live ? Loc.T("LIVE") : it.Sub ?? "";
        sub.Visibility = string.IsNullOrEmpty(sub.Text) ? Visibility.Collapsed : Visibility.Visible;
        errorCard.Visibility = Visibility.Collapsed;
        upNext.Visibility = Visibility.Collapsed; nextDismissed = false;
        backBtn.Visibility = fwdBtn.Visibility = it.Live ? Visibility.Hidden : Visibility.Visible;
        seek.Visibility = elapsed.Visibility = remaining.Visibility = it.Live ? Visibility.Collapsed : Visibility.Visible;
        spinner.Visibility = Visibility.Visible;
        status.Text = Loc.T("Connecting…");
        playBtn.Opacity = 0; playBtn.IsHitTestVisible = false;
        BuildActions();
        Poke();
    }

    public void OnLoaded()
    {
        BuildActions();
        Tick();
    }

    public void Error(string msg)
    {
        spinner.Visibility = Visibility.Collapsed; status.Visibility = Visibility.Collapsed;
        var p = new StackPanel { HorizontalAlignment = HorizontalAlignment.Center };
        var ic = Ds.IF(G.Warning, 26, Dk.White); ic.Margin = new Thickness(0, 0, 0, 10);
        p.Children.Add(ic);
        var t = Ds.TF(msg, 15, Dk.White); t.TextWrapping = TextWrapping.Wrap; t.MaxWidth = 420; t.TextAlignment = TextAlignment.Center;
        p.Children.Add(t);
        var row = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Center, Margin = new Thickness(0, 16, 0, 0) };
        if (pv.Item?.Live == true && pv.Channels?.Count > 1) row.Children.Add(Pill(G.List, Loc.T("Channels"), () => pv.SetPanel("channels")));
        row.Children.Add(Pill(G.Refresh, Loc.T("Retry"), () => { errorCard.Visibility = Visibility.Collapsed; spinner.Visibility = Visibility.Visible; status.Text = Loc.T("Connecting…"); status.Visibility = Visibility.Visible; pv.Reload(); }));
        row.Children.Add(Pill(G.Close, Loc.T("Close"), () => pv.Close()));
        p.Children.Add(row);
        errorCard.Child = p;
        errorCard.Visibility = Visibility.Visible;
        Poke();
    }

    public void Notice(string text)
    {
        ((TextBlock)notice.Child).Text = text;
        Motion.Fade(notice, 1, Motion.Fast);
        var t = new System.Windows.Threading.DispatcherTimer { Interval = TimeSpan.FromSeconds(2.5) };
        t.Tick += (_, _) => { t.Stop(); Motion.Fade(notice, 0); };
        t.Start();
    }

    public void Tick()
    {
        var P = pv.P;
        if (P == null || pv.Item == null) return;
        var st = P.State;
        var waiting = st is Native.PlayState.Connecting or Native.PlayState.Opening or Native.PlayState.Buffering;
        // the transport shows Pause only once playback has really started
        playBtn.Opacity = waiting && st != Native.PlayState.Buffering ? 0 : 1;
        playBtn.IsHitTestVisible = playBtn.Opacity > 0;
        var pg = P.Paused && !waiting ? G.Play : G.Pause;
        if (pg != playGlyph) { playGlyph = pg; playBtn.Content = Ic(pg, 34); }
        playBtn.ToolTip = Loc.T(P.Paused ? "Play" : "Pause");
        if (P.Paused && !shown) Poke();
        spinner.Visibility = waiting && errorCard.Visibility != Visibility.Visible ? Visibility.Visible : Visibility.Collapsed;
        status.Visibility = spinner.Visibility;
        status.Text = st switch { Native.PlayState.Connecting => Loc.T("Connecting…"), Native.PlayState.Opening => Loc.T("Opening…"), _ => Loc.T("Buffering…") };
        if (!pv.Item.Live && P.Duration > 0)
        {
            if (!seek.Dragging) { seek.Value = P.Position; elapsed.Text = Ds.Clock(P.Position); }
            seek.Maximum = P.Duration;
            remaining.Text = "−" + Ds.Clock(Math.Max(0, P.Duration - P.Position));
            UpNextCheck(P);
        }
        var sg = P.Muted || P.VolumeNow <= 0 ? G.Mute : G.Volume;
        if (sg != speakerGlyph) { speakerGlyph = sg; speakerBtn.Content = Ic(sg, 17); }
    }

    void UpNextCheck(Native.MpvPlayer P)
    {
        var left = P.Duration - P.Position;
        if (pv.Item.Type != "episode" || nextDismissed || left > 25 || left <= 0) { if (left > 25) upNext.Visibility = Visibility.Collapsed; return; }
        var n = pv.NextEpisode();
        if (n == null) return;
        if (upNext.Visibility != Visibility.Visible)
        {
            var p = new StackPanel();
            p.Children.Add(Ds.TF(Loc.F("Up Next in {0}", (int)left + "s"), 13, Dk.Text2));
            var t = Ds.TF(Loc.F("S{0} · E{1}", n.Season, n.Num) + (string.IsNullOrWhiteSpace(n.Title) ? "" : " · " + n.Title), 15.5, Dk.White, FontWeights.SemiBold);
            t.MaxWidth = 320; t.Margin = new Thickness(0, 4, 0, 12);
            p.Children.Add(t);
            var row = new StackPanel { Orientation = Orientation.Horizontal };
            var play = Ds.Capsule(G.PlaySmall, Loc.T("Play now"), () => pv.PlayEpisode(n, 0)); play.Height = 40; play.FontSize = 14;
            row.Children.Add(play);
            var cancel = Pill(null, Loc.T("Cancel"), () => { nextDismissed = true; upNext.Visibility = Visibility.Collapsed; });
            cancel.Margin = new Thickness(10, 0, 0, 0);
            row.Children.Add(cancel);
            p.Children.Add(row);
            upNext.Child = p;
            upNext.Visibility = Visibility.Visible;
        }
        else if (upNext.Child is StackPanel sp && sp.Children[0] is TextBlock tb) tb.Text = Loc.F("Up Next in {0}", (int)left + "s");
    }

    public void SetFullscreen(bool on)
    {
        fullBtn.Content = Ic(on ? G.ExitFull : G.Full, 17);
        fullBtn.ToolTip = Loc.T(on ? "Exit fullscreen" : "Fullscreen");
    }

    // ───────── buttons

    string playGlyph, speakerGlyph;

    /// <summary>Player icon in the iOS style when a matching symbol exists, otherwise the Fluent font icon</summary>
    static FrameworkElement Ic(string glyph, double size) => Sf.Ic(glyph, size, Dk.White) ?? Ds.IF(glyph, size, Dk.White);

    static Button GlassSf(string glyph, string tip, Action click, double size = 48, double icon = 17)
    {
        var b = Ds.Btn(Ic(glyph, icon + 2), "Glass", click, tip);
        b.Width = size; b.Height = size;
        return b;
    }

    Button SkipButton(bool fwd)
    {
        var g = Sf.Skip(fwd, 36, Dk.White);
        var b = Ds.Btn(g, "Glass", () => { pv.P?.SeekRelative(fwd ? 10 : -10); Poke(); }, Loc.T(fwd ? "Forward 10 seconds" : "Back 10 seconds"));
        b.Width = b.Height = 60;
        return b;
    }

    static Button Pill(string glyph, string text, Action click)
    {
        var p = new StackPanel { Orientation = Orientation.Horizontal };
        if (glyph != null) { var ic = Ic(glyph, 15); ic.Margin = new Thickness(0, 0, 8, 0); p.Children.Add(ic); }
        p.Children.Add(Ds.TF(text, 13.5, Dk.White, FontWeights.SemiBold));
        var b = new Button { Content = p, Style = Ds.S("Ghost"), Foreground = Dk.White, Padding = new Thickness(14, 9, 14, 9), Background = Dk.Glass, ToolTip = text };
        Ds.AutomationName(b, text);
        b.Click += (_, e) => { e.Handled = true; click(); };
        return b;
    }

    void BuildActions()
    {
        actions.Children.Clear();
        var it = pv.Item;
        void Add(Button b) { if (actions.Children.Count > 0) b.Margin = new Thickness(10, 0, 0, 0); actions.Children.Add(b); }
        if (!it.Live && Store.ContinueWatching().Any(h => h.Key != it.Key)) Add(Pill(G.Continue, Loc.T("Continue Watching"), () => pv.SetPanel("continue")));
        if (it.Type == "episode")
        {
            Add(Pill(G.List, Loc.T("Episodes"), async () => { await pv.EnsureSeasons(); pv.SetPanel("episodes"); }));
            if (pv.NextEpisode() is { } n) Add(Pill(G.Next, Loc.T("Next Episode"), () => pv.PlayEpisode(n, 0)));
        }
        if (it.Live)
        {
            if (pv.Channels?.Count > 1) Add(Pill(G.List, Loc.T("Channels"), () => pv.SetPanel("channels")));
            Add(Pill(G.Refresh, Loc.T("Back to live"), () => pv.BackToLive()));
        }
        Button audio = null, subs = null, speed = null, aspect = null;
        audio = Pill(G.Volume, Loc.T("Audio"), () => TrackMenu(audio, "audio"));
        subs = Pill(G.CC, Loc.T("Subtitles"), () => TrackMenu(subs, "sub"));
        Add(audio); Add(subs);
        if (!it.Live) { speed = Pill(G.Speed, Loc.T("Speed"), () => SpeedMenu(speed)); Add(speed); }
        aspect = Pill(G.Aspect, Loc.T(Store.Data.Aspect == "fill" ? "Fill" : "Fit"), () =>
        {
            Store.Data.Aspect = Store.Data.Aspect == "fill" ? "fit" : "fill"; Store.Save();
            pv.P?.Set("panscan", Store.Data.Aspect == "fill" ? "1.0" : "0.0");
            BuildActions();
        });
        Add(aspect);
    }

    void Menu(FrameworkElement anchor, List<Ds.MenuEntry> items)
    {
        var m = Ds.Menu(items);
        m.FlowDirection = Loc.Flow;
        m.PlacementTarget = anchor; m.Placement = PlacementMode.Top;
        m.Closed += (_, _) => { openMenu = null; Poke(); };
        openMenu = m;
        m.IsOpen = true;
    }

    public bool CloseMenus()
    {
        if (openMenu != null) { openMenu.IsOpen = false; openMenu = null; return true; }
        if (volPop.IsOpen) { volPop.IsOpen = false; return true; }
        return false;
    }

    void TrackMenu(FrameworkElement anchor, string type)
    {
        var P = pv.P; if (P == null) return;
        var tracks = P.Tracks().Where(t => t.Type == type).ToList();
        var items = new List<Ds.MenuEntry>();
        if (type == "sub") items.Add(new(Loc.T("Off"), null, () => P.SelectTrack("sub", -1), tracks.All(t => !t.Selected)));
        foreach (var t in tracks) { var tt = t; items.Add(new(tt.Title, null, () => P.SelectTrack(type, tt.Id), tt.Selected)); }
        if (items.Count == 0) items.Add(new("—", null, null));
        Menu(anchor, items);
    }

    void SpeedMenu(FrameworkElement anchor)
    {
        var P = pv.P; if (P == null) return;
        double.TryParse(P.Get("speed"), System.Globalization.NumberStyles.Float, System.Globalization.CultureInfo.InvariantCulture, out var cur);
        var items = new[] { 0.5, 0.75, 1.0, 1.25, 1.5, 2.0 }.Select(s => new Ds.MenuEntry(s == 1.0 ? Loc.T("Normal") : s.ToString("0.##", System.Globalization.CultureInfo.InvariantCulture) + "×", null,
            () => P.Set("speed", s.ToString(System.Globalization.CultureInfo.InvariantCulture)), Math.Abs(cur - s) < 0.01)).ToList();
        Menu(anchor, items);
    }

    void ShowMore()
    {
        var P = pv.P; if (P == null) return;
        var it = pv.Item;
        var items = new List<Ds.MenuEntry>();
        if (!it.Live && it.Type == "movie" && it.Vod != null)
            items.Add(new(Loc.T("Go to details"), G.Info, () => { pv.Close(); MainWindow.Current.Push(new DetailsView(it.Vod)); }));
        items.Add(new(Loc.T("Playback info"), G.Info, () =>
        {
            string G2(string k) => P.Get(k) ?? "—";
            var info = $"{G2("width")}×{G2("height")} · {G2("video-codec")}\n{Loc.T("Hardware acceleration")}: {G2("hwdec-current")}\n{G2("audio-codec-name")} · {G2("audio-params/channel-count")} ch\ncache: {G2("demuxer-cache-duration")} s";
            Notice(info.Replace("\n", "   ·   "));
        }));
        Menu(info, items);
    }

    // ───────── volume capsule (player volume only — never the system master volume)

    void BuildVolumePopup()
    {
        var row = new StackPanel { Orientation = Orientation.Horizontal };
        var mute = Ds.Btn(Ic(G.Mute, 17), "Plain", () => pv.P?.Command("cycle", "mute"), Loc.T("Mute"));
        mute.Background = Brushes.Transparent; mute.Padding = new Thickness(6);
        row.Children.Add(mute);
        volSlider.Margin = new Thickness(10, 0, 6, 0);
        volSlider.ValueChanged += (_, e) =>
        {
            if (pv.P == null || Math.Abs(e.NewValue - pv.P.VolumeNow) < 0.5) return;
            pv.P.Volume = e.NewValue; Store.Data.Volume = e.NewValue;
            if (pv.P.Muted) pv.P.Set("mute", "no");
        };
        row.Children.Add(volSlider);
        volSlider.Style = Ds.S("MediaSlider");
        volPop.Child = new Border { Background = Dk.GlassStrong, BorderBrush = Dk.GlassStroke, BorderThickness = new Thickness(1), CornerRadius = new CornerRadius(24), Padding = new Thickness(10, 8, 16, 8), Child = row, Margin = new Thickness(0, 8, 0, 0) };
        volPop.PlacementTarget = speakerBtn;
        volPop.HorizontalOffset = -90;
        volPop.Closed += (_, _) => Poke();
    }

    void ToggleVolume()
    {
        if (pv.P != null) volSlider.Value = pv.P.VolumeNow > 0 ? pv.P.VolumeNow : pv.P.Volume;
        volPop.IsOpen = !volPop.IsOpen;
        Poke();
    }

    public void ShowVolume()
    {
        Poke();
        if (pv.P != null) volSlider.Value = pv.P.VolumeNow;
        if (!volPop.IsOpen) { volPop.IsOpen = true; }
        Tick();
    }

    // ───────── panels under the shrunk video

    public void ShowPanel(string name)
    {
        if (name == null)
        {
            Motion.Fade(panelArea, 0, Motion.Base, () => { if (pv.ActivePanel == null) panelArea.Visibility = Visibility.Collapsed; });
            Poke();
            return;
        }
        panelArea.Children.Clear();
        var p = new StackPanel { Margin = new Thickness(40, 0, 40, 0) };
        var head = new Grid { Margin = new Thickness(0, 0, 0, 12) };
        var tt = Ds.TF(Loc.T(name == "continue" ? "Continue Watching" : name == "episodes" ? "Episodes" : "Channels"), 20, Dk.White, FontWeights.SemiBold, true);
        head.Children.Add(tt);
        var x = GlassSf(G.ChevronD, Loc.T("Close"), () => pv.SetPanel(null), 38, 13);
        x.HorizontalAlignment = HorizontalAlignment.Right;
        head.Children.Add(x);
        p.Children.Add(head);
        var shelf = new Shelf();
        if (name == "continue")
        {
            foreach (var h in Store.ContinueWatching().Where(h => h.Key != pv.Item.Key))
            {
                var hh = h;
                shelf.Add(Cards.Continue(hh, 300, () => { pv.SetPanel(null); pv.PlayHistory(hh); }, () => { pv.Close(); }, () => { Store.RemoveHistory(hh.Key); ShowPanel("continue"); }));
            }
        }
        else if (name == "episodes" && pv.Seasons != null)
        {
            var season = pv.Item.Season;
            if (pv.Seasons.TryGetValue(season, out var eps) || pv.Seasons.Count > 0 && (eps = pv.Seasons.Values.First()) != null)
                foreach (var e in eps)
                {
                    var ee = e;
                    var card = new StackPanel { Width = 260 };
                    var art = new Grid { Height = 146 };
                    var bg = new Border { CornerRadius = new CornerRadius(10), Background = Dk.Glass };
                    art.Children.Add(bg);
                    var im = Img.New(); Ds.RoundClip(im, 10); art.Children.Add(im);
                    if (!string.IsNullOrEmpty(e.Image)) Img.Set(im, e.Image, 520);
                    if ("ep:" + e.Id == pv.Item.Key) art.Children.Add(new Border { CornerRadius = new CornerRadius(10), BorderBrush = Dk.Red, BorderThickness = new Thickness(2) });
                    var hist = Store.Find("ep:" + e.Id);
                    if (hist?.Progress > 0) { var pr = Ds.Progress(hist.Progress, 3); pr.Margin = new Thickness(10, 0, 10, 8); art.Children.Add(pr); }
                    card.Children.Add(art);
                    var lbl = Ds.TF($"{e.Num}. {(string.IsNullOrWhiteSpace(e.Title) ? Loc.F("Episode {0}", e.Num) : e.Title)}", 13.5, Dk.White, FontWeights.SemiBold);
                    lbl.Margin = new Thickness(2, 8, 2, 0);
                    card.Children.Add(lbl);
                    var b = Ds.Btn(card, "Plain", () => { pv.SetPanel(null); pv.PlayEpisode(ee); }, lbl.Text);
                    b.Background = Brushes.Transparent;
                    shelf.Add(b);
                }
        }
        else if (name == "channels" && pv.Channels != null)
        {
            var cur = pv.Channels.FindIndex(c => c.Key == pv.Item.Key);
            foreach (var c in pv.Channels.Skip(Math.Max(0, cur - 3)).Take(60))
            {
                var cc = c;
                shelf.Add(Cards.Channel(cc, 220, () => pv.PlayChannel(cc), Guide.Now(cc)));
            }
        }
        p.Children.Add(shelf);
        panelArea.Children.Add(p);
        panelArea.Visibility = Visibility.Visible;
        Motion.Fade(panelArea, 1, Motion.Time.Player);
        Poke();
    }
}
