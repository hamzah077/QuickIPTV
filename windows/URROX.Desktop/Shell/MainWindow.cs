using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Shell;
using Urrox.Features;
using Urrox.Native;
using Urrox.Playback;
using Urrox.Services;
using Urrox.Ui;

namespace Urrox.Shell;

/// <summary>
/// The single application window: thin native-style title bar, permanent sidebar, content area with per-section
/// navigation stacks, and layers above the content for the poster→details transition and the player.
/// </summary>
public class MainWindow : Window
{
    public static MainWindow Current { get; private set; }

    readonly Grid root = new();
    readonly Grid titleBar = new() { Height = 36 };
    readonly Grid body = new();
    readonly Border sidebar = new();
    readonly Grid content = new() { ClipToBounds = true };
    public Canvas TransitionLayer { get; } = new() { IsHitTestVisible = false };
    public Grid PlayerLayer { get; } = new() { Visibility = Visibility.Collapsed };
    readonly StackPanel toasts = new() { VerticalAlignment = VerticalAlignment.Bottom, HorizontalAlignment = HorizontalAlignment.Center, Margin = new Thickness(0, 0, 0, 28) };
    readonly ColumnDefinition sideCol = new() { Width = new GridLength(240) };
    Button maxBtn;

    // navigation: one stack per section, all kept alive (hidden) so their state survives
    readonly Dictionary<string, List<View>> stacks = new();
    readonly Dictionary<string, RadioButton> navButtons = new();
    public string Section { get; private set; } = "home";
    bool compact;
    bool fullscreen;

    public MainWindow()
    {
        Current = this;
        Title = "URROX Player";
        Icon = new BitmapImage(new Uri("pack://application:,,,/URROX;component/Assets/urrox.ico"));
        MinWidth = 960; MinHeight = 600;
        var wa = SystemParameters.WorkArea;
        Width = Math.Min(1500, wa.Width * 0.86); Height = Math.Min(940, wa.Height * 0.88);
        WindowStartupLocation = WindowStartupLocation.CenterScreen;
        FontFamily = Ds.UiFont;
        UseLayoutRounding = true;
        TextOptions.SetTextFormattingMode(this, TextFormattingMode.Ideal);

        WindowChrome.SetWindowChrome(this, new WindowChrome
        {
            CaptionHeight = 36, ResizeBorderThickness = new Thickness(6), CornerRadius = new CornerRadius(0),
            GlassFrameThickness = Dwm.BackdropSupported ? new Thickness(-1) : new Thickness(0), UseAeroCaptionButtons = false,
        });
        if (Dwm.BackdropSupported) Background = Brushes.Transparent; else SetResourceReference(BackgroundProperty, "SidebarSolid");

        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        root.RowDefinitions.Add(new RowDefinition());
        BuildTitleBar();
        Grid.SetRow(titleBar, 0); root.Children.Add(titleBar);

        body.ColumnDefinitions.Add(sideCol);
        body.ColumnDefinitions.Add(new ColumnDefinition());
        sidebar.SetResourceReference(Border.BackgroundProperty, Dwm.BackdropSupported ? "Sidebar" : "SidebarSolid");
        body.Children.Add(sidebar);
        content.SetResourceReference(Panel.BackgroundProperty, "Bg");
        Grid.SetColumn(content, 1); body.Children.Add(content);
        Grid.SetRow(body, 1); root.Children.Add(body);

        // layers above the body
        foreach (var layer in new UIElement[] { TransitionLayer, PlayerLayer, toasts })
        {
            Grid.SetRow(layer, 1); root.Children.Add(layer);
        }
        Content = root;

        SourceInitialized += (_, _) => { Dwm.Apply(this, Theme.Dark); Dwm.HideSystemCaptionButtons(this); HwndSource.FromHwnd(new WindowInteropHelper(this).Handle)?.AddHook(WndProc); };
        Theme.Changed += () => { Dwm.Apply(this, Theme.Dark); Dwm.HideSystemCaptionButtons(this); };
        ContentRendered += (_, _) => Dwm.HideSystemCaptionButtons(this);
        Loc.Changed += Rebuild;
        StateChanged += (_, _) => OnStateChanged();
        SizeChanged += (_, _) => AutoCompact();
        PreviewKeyDown += OnKey;
        PreviewMouseDown += (_, e) =>
        {
            if (e.ChangedButton == MouseButton.XButton1) { e.Handled = true; GoBack(); }
        };
        Closing += (_, _) => { PlayerView.Current?.Close(); };
        FlowDirection = Loc.Flow;
        Start();
    }

    // ───────── title bar

    void BuildTitleBar()
    {
        titleBar.Children.Clear();
        titleBar.ColumnDefinitions.Clear();
        titleBar.FlowDirection = FlowDirection.LeftToRight;      // caption buttons stay on the right like every Windows app
        titleBar.ColumnDefinitions.Add(new ColumnDefinition());
        titleBar.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var logo = new Image { Source = new BitmapImage(new Uri("pack://application:,,,/URROX;component/Assets/logo.png")), Width = 16, Height = 16, Margin = new Thickness(14, 0, 9, 0) };
        RenderOptions.SetBitmapScalingMode(logo, BitmapScalingMode.HighQuality);
        var left = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
        left.Children.Add(logo);
        left.Children.Add(Ds.T("URROX Player", 12, "Text"));
        titleBar.Children.Add(left);

        var caps = new StackPanel { Orientation = Orientation.Horizontal };
        Button Cap(string glyph, string tip, Action a, bool close = false)
        {
            var b = new Button { Width = 46, Height = 36, Style = Ds.S("Plain"), Content = CapIcon(glyph), ToolTip = tip };
            Ds.AutomationName(b, tip);
            b.Template = CaptionTemplate(close);
            b.Background = new SolidColorBrush(Colors.Transparent);
            b.MouseEnter += (_, _) => CapHover(b, true, close);
            b.MouseLeave += (_, _) => CapHover(b, false, close);
            WindowChrome.SetIsHitTestVisibleInChrome(b, true);
            b.Click += (_, _) => a();
            if (close)
            {
                b.MouseEnter += (_, _) => { if (b.Content is System.Windows.Shapes.Shape s) s.Stroke = Brushes.White; };
                b.MouseLeave += (_, _) => { if (b.Content is System.Windows.Shapes.Shape s) s.SetResourceReference(System.Windows.Shapes.Shape.StrokeProperty, "Text"); };
            }
            return b;
        }
        caps.Children.Add(Cap("min", Loc.T("Minimize"), () => WindowState = WindowState.Minimized));
        maxBtn = Cap("max", Loc.T("Maximize"), ToggleMax);
        caps.Children.Add(maxBtn);
        caps.Children.Add(Cap("close", Loc.T("Close"), Close, true));
        Grid.SetColumn(caps, 1);
        titleBar.Children.Add(caps);
    }

    /// <summary>Caption glyphs are drawn (not font glyphs) so they look identical on every Windows version and DPI</summary>
    static FrameworkElement CapIcon(string kind)
    {
        var d = kind switch
        {
            "min" => "M0,5.5 H10",
            "max" => "M0.5,0.5 H9.5 V9.5 H0.5 Z",
            "restore" => "M0.5,2.5 H7.5 V9.5 H0.5 Z M2.5,2.5 V0.5 H9.5 V7.5 H7.5",
            _ => "M0,0 L10,10 M10,0 L0,10",
        };
        var p = new System.Windows.Shapes.Path
        {
            Data = Geometry.Parse(d), StrokeThickness = 1, Width = 10, Height = 10, Stretch = Stretch.None,
            SnapsToDevicePixels = true, UseLayoutRounding = true, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center,
        };
        p.SetResourceReference(System.Windows.Shapes.Shape.StrokeProperty, "Text");
        return p;
    }

    /// <summary>Caption button hover: the fill fades in/out instead of snapping</summary>
    static void CapHover(Button b, bool on, bool close)
    {
        if (b.Background is not SolidColorBrush br || br.IsFrozen) { br = new SolidColorBrush(Colors.Transparent); b.Background = br; }
        var hot = close ? Color.FromRgb(0xC4, 0x2B, 0x1C) : Color.FromArgb(0x30, 0x80, 0x80, 0x80);
        var cold = Color.FromArgb(0, hot.R, hot.G, hot.B);
        br.BeginAnimation(SolidColorBrush.ColorProperty, new System.Windows.Media.Animation.ColorAnimation(on ? hot : cold, TimeSpan.FromMilliseconds(on ? 120 : 220)) { EasingFunction = Motion.Out });
    }

    bool maxHot;
    static ControlTemplate CaptionTemplate(bool close)
    {
        var t = new ControlTemplate(typeof(Button));
        var b = new FrameworkElementFactory(typeof(Border), "b");
        b.SetValue(Border.BackgroundProperty, new TemplateBindingExtension(Control.BackgroundProperty));
        var cp = new FrameworkElementFactory(typeof(ContentPresenter));
        cp.SetValue(HorizontalAlignmentProperty, HorizontalAlignment.Center);
        cp.SetValue(VerticalAlignmentProperty, VerticalAlignment.Center);
        b.AppendChild(cp);
        t.VisualTree = b;
        return t;
    }

    void ToggleMax() => WindowState = WindowState == WindowState.Maximized ? WindowState.Normal : WindowState.Maximized;

    void OnStateChanged()
    {
        Dwm.HideSystemCaptionButtons(this);   // WPF re-applies window styles on state changes
        // a maximized borderless window overhangs the monitor by the frame thickness
        var dpi = VisualTreeHelper.GetDpi(this).DpiScaleX;
        root.Margin = WindowState == WindowState.Maximized && !fullscreen ? new Thickness(Dwm.MaximizedOverhang / dpi) : new Thickness(0);
        if (maxBtn != null)
        {
            maxBtn.Content = CapIcon(WindowState == WindowState.Maximized ? "restore" : "max");
            maxBtn.ToolTip = Loc.T(WindowState == WindowState.Maximized ? "Restore" : "Maximize");
        }
    }

    // Snap Layouts: Windows shows the layout flyout only when the maximize button reports HTMAXBUTTON
    IntPtr WndProc(IntPtr hwnd, int msg, IntPtr wParam, IntPtr lParam, ref bool handled)
    {
        const int WM_NCHITTEST = 0x84, WM_NCLBUTTONDOWN = 0xA1, WM_NCLBUTTONUP = 0xA2, HTMAXBUTTON = 9, WM_GETMINMAXINFO = 0x24, WM_WINDOWPOSCHANGED = 0x47;
        if (msg == WM_GETMINMAXINFO && fullscreen) { FillMinMax(hwnd, lParam); handled = true; return IntPtr.Zero; }
        if (msg == WM_WINDOWPOSCHANGED) nativeSizeEvents++;
        if (fullscreen || maxBtn == null || !maxBtn.IsVisible) return IntPtr.Zero;
        if (msg == WM_NCHITTEST)
        {
            var x = (short)(lParam.ToInt64() & 0xFFFF); var y = (short)((lParam.ToInt64() >> 16) & 0xFFFF);
            try
            {
                var p = maxBtn.PointFromScreen(new Point(x, y));
                if (p.X >= 0 && p.Y >= 0 && p.X < maxBtn.ActualWidth && p.Y < maxBtn.ActualHeight)
                {
                    handled = true;
                    if (!maxHot) { maxHot = true; CapHover(maxBtn, true, false); }
                    return new IntPtr(HTMAXBUTTON);
                }
                if (maxHot) { maxHot = false; CapHover(maxBtn, false, false); }
            }
            catch { }
        }
        else if (msg == WM_NCLBUTTONDOWN && wParam.ToInt32() == HTMAXBUTTON) { handled = true; }
        else if (msg == WM_NCLBUTTONUP && wParam.ToInt32() == HTMAXBUTTON) { handled = true; ToggleMax(); }
        return IntPtr.Zero;
    }

    // ───────── startup / account

    void Start()
    {
        stacks.Clear();
        foreach (var c in content.Children.OfType<View>().ToList()) c.OnClosed();
        content.Children.Clear();
        if (Store.Current == null)
        {
            sideCol.Width = new GridLength(0);
            sidebar.Visibility = Visibility.Collapsed;
            var login = new LoginView(null);
            content.Children.Add(login);
            return;
        }
        sidebar.Visibility = Visibility.Visible;
        Catalog.Use(Store.Current);
        BuildSidebar();
        AutoCompact();
        Navigate(Section);
        Sync.Kick(1500);
        Sync.StartPolling();
        if (!Store.Data.SyncIntroShown)
        {
            Store.Data.SyncIntroShown = true; Store.Save();
            Dispatcher.BeginInvoke(new Action(() =>
            {
                if (MessageBox.Show(this, Loc.T("Sync is now live between all your devices: any delete, add or watch moves instantly.") + "\n" + Loc.T("Sync now so your old watch history moves to the new system?"), Loc.T("Live sync"), MessageBoxButton.YesNo) == MessageBoxResult.Yes)
                { Store.Data.SyncOn = true; Sync.Kick(0); }
            }), System.Windows.Threading.DispatcherPriority.Background);
        }
        _ = RefreshAccountInfo();
        _ = Guide.Load();
    }

    static async Task RefreshAccountInfo()
    {
        // the connection limit + expiry are refreshed at most once a day (one login call) — no other startup requests
        var a = Store.Current;
        if (a == null || Catalog.Api == null) return;
        if (Store.Data.AccInfo.TryGetValue(a.Id, out var i) && DateTimeOffset.Now.ToUnixTimeSeconds() - i.Fetched < 86400) return;
        try { await Catalog.Api.Info(); } catch { }
    }

    /// <summary>Account added / switched / removed: rebuild everything for the new library</summary>
    public void AccountChanged()
    {
        PlayerView.Current?.Close();
        Section = "home";
        Start();
    }

    void Rebuild()
    {
        FlowDirection = Loc.Flow;
        BuildTitleBar();
        var sec = Section;
        Start();
        Navigate(sec);
    }

    // ───────── sidebar

    void BuildSidebar()
    {
        navButtons.Clear();
        var g = new DockPanel { LastChildFill = true, Margin = new Thickness(compact ? 10 : 16, 14, compact ? 10 : 16, 16) };

        // header: logo + wordmark + collapse
        var head = new Grid { Margin = new Thickness(compact ? 0 : 4, 6, 0, 26) };
        var logoImg = new Image { Source = new BitmapImage(new Uri("pack://application:,,,/URROX;component/Assets/logo.png")), Width = 40, Height = 40 };
        RenderOptions.SetBitmapScalingMode(logoImg, BitmapScalingMode.HighQuality);
        var collapse = Ds.Btn(Ds.I(G.Menu, 15, "Text2"), "Ghost", ToggleCompact, Loc.T(compact ? "Expand sidebar" : "Collapse sidebar"));
        collapse.Padding = new Thickness(8);
        if (compact)
        {
            var col = new StackPanel { HorizontalAlignment = HorizontalAlignment.Center };
            col.Children.Add(collapse);
            logoImg.Margin = new Thickness(0, 14, 0, 0);
            col.Children.Add(logoImg);
            head.Children.Add(col);
        }
        else
        {
            var brand = new StackPanel { Orientation = Orientation.Horizontal, FlowDirection = FlowDirection.LeftToRight, HorizontalAlignment = Loc.Arabic ? HorizontalAlignment.Right : HorizontalAlignment.Left };
            brand.Children.Add(logoImg);
            var words = new StackPanel { Margin = new Thickness(10, 0, 0, 0), VerticalAlignment = VerticalAlignment.Center };
            words.Children.Add(Ds.T("URROX", 23, "Text", FontWeights.Bold, true));
            var pl = Ds.T("PLAYER", 9.5, "Text2", FontWeights.SemiBold); pl.Margin = new Thickness(2, -3, 0, 0);
            pl.SetValue(TextBlock.TextProperty, "P L A Y E R");
            words.Children.Add(pl);
            brand.Children.Add(words);
            head.Children.Add(brand);
            collapse.HorizontalAlignment = HorizontalAlignment.Right; collapse.VerticalAlignment = VerticalAlignment.Center;
            head.Children.Add(collapse);
        }
        DockPanel.SetDock(head, Dock.Top);
        g.Children.Add(head);

        var settings = NavItem("settings", G.Settings, Loc.T("Settings"));
        var bottom = new StackPanel();
        bottom.Children.Add(Ds.Divider(10));
        bottom.Children.Add(settings);
        DockPanel.SetDock(bottom, Dock.Bottom);
        g.Children.Add(bottom);

        var list = new StackPanel();
        foreach (var (k, gl, t) in new[] { ("home", G.Home, "Home"), ("live", G.Live, "Live TV"), ("movies", G.Movies, "Movies"), ("series", G.Series, "Series"), ("search", G.Search, "Search") })
        {
            var b = NavItem(k, gl, Loc.T(t)); b.Margin = new Thickness(0, 0, 0, 6); list.Children.Add(b);
        }
        list.Children.Add(Ds.Divider(14));
        if (!compact)
        {
            var lib = Ds.T(Loc.T("Library"), 13, "Muted"); lib.Margin = new Thickness(12, 0, 0, 10);
            list.Children.Add(lib);
        }
        foreach (var (k, gl, t) in new[] { ("favorites", G.Heart, "Favorites"), ("history", G.History, "History"), ("downloads", G.Download, "Downloads") })
        {
            var b = NavItem(k, gl, Loc.T(t)); b.Margin = new Thickness(0, 0, 0, 6); list.Children.Add(b);
        }
        g.Children.Add(new ScrollViewer { Content = list, VerticalScrollBarVisibility = ScrollBarVisibility.Auto });
        sidebar.Child = g;
        if (navButtons.TryGetValue(Section, out var cur)) cur.IsChecked = true;
    }

    RadioButton NavItem(string key, string glyph, string text)
    {
        var p = new StackPanel { Orientation = Orientation.Horizontal };
        var ic = Ds.I(glyph, 18, "Text"); ic.Width = 22;
        p.Children.Add(ic);
        if (!compact) { var t = Ds.T(text, 15, "Text"); t.Margin = new Thickness(14, 0, 0, 0); t.VerticalAlignment = VerticalAlignment.Center; p.Children.Add(t); }
        var b = new RadioButton { Content = p, Style = Ds.S("Nav"), GroupName = "nav", ToolTip = compact ? text : null };
        if (compact) { b.Width = 48; b.HorizontalAlignment = HorizontalAlignment.Center; }
        Ds.AutomationName(b, text);
        b.Checked += (_, _) => { if (Section != key || !stacks.ContainsKey(key)) Navigate(key); };
        // clicking the current section again returns to its root (like tab bars)
        b.PreviewMouseLeftButtonUp += (_, _) => { if (Section == key) PopToRoot(); };
        navButtons[key] = b;
        return b;
    }

    void ToggleCompact()
    {
        compact = !compact;
        Store.Data.SidebarCompact = compact; Store.Save();
        ApplySidebarWidth(true);
    }

    void AutoCompact()
    {
        if (Store.Current == null) return;
        var want = Store.Data.SidebarCompact || ActualWidth > 0 && ActualWidth < 1120;
        if (want == compact && sideCol.Width.Value > 0) return;
        compact = want;
        ApplySidebarWidth(false);
    }

    void ApplySidebarWidth(bool animate)
    {
        var to = compact ? 76 : 240;
        BuildSidebar();
        if (!animate || Motion.Reduced) { sideCol.Width = new GridLength(to); return; }
        var from = sideCol.Width.Value;
        _ = new Motion.Tween(Motion.Time.Sidebar, v => sideCol.Width = new GridLength(Motion.Lerp(from, to, v)));
    }

    // ───────── navigation

    public View TopView => stacks.TryGetValue(Section, out var s) && s.Count > 0 ? s[^1] : null;

    public void Navigate(string section)
    {
        if (Store.Current == null) return;
        if (fullscreen) return;
        var prev = TopView;
        Section = section;
        if (!stacks.TryGetValue(section, out var stack) || stack.Count == 0)
        {
            stack = new List<View> { Create(section) };
            stacks[section] = stack;
            content.Children.Add(stack[0]);
        }
        foreach (var v in content.Children.OfType<View>()) v.Visibility = Visibility.Collapsed;
        var top = stack[^1];
        if (prev != null && prev != top) prev.OnHidden();
        top.Visibility = Visibility.Visible;
        top.OnShown();
        if (prev != top) Motion.PageIn(top, 24, Motion.Time.Page);
        else top.Opacity = 1;
        if (navButtons.TryGetValue(section, out var b) && b.IsChecked != true) b.IsChecked = true;
    }

    static View Create(string section) => section switch
    {
        "live" => new LiveView(),
        "movies" => new HomeView("movies"),
        "series" => new HomeView("series"),
        "search" => new SearchView(),
        "favorites" => new FavoritesView(),
        "history" => new HistoryView(),
        "downloads" => new DownloadsView(),
        "settings" => new SettingsView(),
        _ => new HomeView(null),
    };

    /// <summary>Open a view on top of the current section (details, see-all, guide…). origin = the poster that was clicked.</summary>
    public void Push(View v, FrameworkElement origin = null)
    {
        if (!stacks.TryGetValue(Section, out var stack)) return;
        var under = stack[^1];
        stack.Add(v);
        content.Children.Add(v);
        under.OnHidden();
        Transitions.Open(this, content, under, v);
        v.OnShown();
    }

    public bool GoBack()
    {
        if (PlayerView.Current != null) return PlayerView.Current.Back();
        if (!stacks.TryGetValue(Section, out var stack) || stack.Count < 2) return false;
        var top = stack[^1];
        stack.RemoveAt(stack.Count - 1);
        var under = stack[^1];
        under.Visibility = Visibility.Visible;
        under.OnShown();
        top.OnHidden();
        Transitions.Close(this, content, top, under, () => { content.Children.Remove(top); top.OnClosed(); });
        return true;
    }

    void PopToRoot()
    {
        while (stacks.TryGetValue(Section, out var s) && s.Count > 1) { var t = s[^1]; s.RemoveAt(s.Count - 1); content.Children.Remove(t); t.OnHidden(); t.OnClosed(); }
        if (TopView is View v) { v.Visibility = Visibility.Visible; v.Opacity = 1; v.OnShown(); }
    }

    /// <summary>Search: Ctrl+K / Ctrl+F or the hero's search button</summary>
    public void OpenSearch()
    {
        Navigate("search");
        PopToRoot();
        (TopView as SearchView)?.Activate();
    }

    // ───────── keyboard

    void OnKey(object s, KeyEventArgs e)
    {
        var typing = Keyboard.FocusedElement is TextBox or PasswordBox;
        if (PlayerView.Current != null && PlayerView.Current.HandleKey(e, typing)) { e.Handled = true; return; }
        if (Keyboard.Modifiers == ModifierKeys.Control && (e.Key == Key.K || e.Key == Key.F)) { e.Handled = true; OpenSearch(); return; }
        if (TopView?.HandleKey(e) == true) { e.Handled = true; return; }
        if (e.Key == Key.Escape || (e.Key == Key.Back && !typing) || (e.Key == Key.Left && Keyboard.Modifiers == ModifierKeys.Alt))
        {
            if (GoBack()) e.Handled = true;
        }
        if (e.Key == Key.F11) { e.Handled = true; SetFullscreen(!fullscreen); }
    }

    // ───────── fullscreen (used by the player; never recreates the video surface)

    public bool Fullscreen => fullscreen;

    // The old implementation changed the window geometry 3–5 times per toggle (restore from maximized, move, size, size, topmost, state),
    // each one a visible step with its own layout pass, GPU swap-chain resize and controls relayout. Now it is ONE native change:
    //  • normal window → WindowState.Maximized, with WM_GETMINMAXINFO reporting the whole monitor: Windows (DWM) animates that
    //    itself, composited on the GPU, independent of the UI thread and of the video child window (airspace);
    //  • already-maximized window (or "Animation effects" off) → one SetWindowPos to the monitor / work-area rectangle.
    // The video window, mpv session and IPTV connection are untouched; controls follow through one coalesced relayout.
    bool wasMaximized, usedCover;
    RECT savedRect;
    int nativeSizeEvents;
    long fsStamp;

    public void SetFullscreen(bool on)
    {
        if (on == fullscreen) return;
        var hwnd = new WindowInteropHelper(this).Handle;
        if (hwnd == IntPtr.Zero) return;
        nativeSizeEvents = 0; fsStamp = System.Diagnostics.Stopwatch.GetTimestamp();
        Chrome.ResetCounters();
        if (on)
        {
            wasMaximized = WindowState == WindowState.Maximized;
            GetWindowRect(hwnd, out savedRect);
            fullscreen = true;                                   // makes WM_GETMINMAXINFO report the full monitor
            titleBar.Visibility = Visibility.Collapsed;
            body.Visibility = Visibility.Hidden;
            root.Margin = new Thickness(0);
            Dwm.Corners(this, false);                            // no rounded corners on a screen-sized window
            SetWindowPos(hwnd, new IntPtr(-1) /*TOPMOST*/, 0, 0, 0, 0, 0x0002 | 0x0001 | 0x0010 /*NOMOVE|NOSIZE|NOACTIVATE*/);
            // Always ONE SetWindowPos to the exact monitor rectangle. A "maximized" window is clamped to the work area, which leaves the taskbar
            // on top; a topmost, foreground window that covers the whole monitor is what makes Windows hide the taskbar.
            usedCover = true;
            CoverMonitor(hwnd, false);
            Activate();
            SetForegroundWindow(hwnd);
        }
        else
        {
            fullscreen = false;
            titleBar.Visibility = Visibility.Visible;
            body.Visibility = Visibility.Visible;
            Dwm.Corners(this, true);
            if (wasMaximized) CoverMonitor(hwnd, true);
            else SetWindowPos(hwnd, new IntPtr(-2) /*NOTOPMOST*/, savedRect.L, savedRect.T, savedRect.Rr - savedRect.L, savedRect.B - savedRect.T, 0x0010);
        }
        OnStateChanged();
        // measurement: how many native size changes / controls relayouts one toggle really costs (target: 1 / 1)
        var t = new System.Windows.Threading.DispatcherTimer { Interval = TimeSpan.FromMilliseconds(900) };
        t.Tick += (_, _) =>
        {
            t.Stop();
            Diag.Step($"fullscreen {(fullscreen ? "on" : "off")} (single SetWindowPos): native size changes {nativeSizeEvents} · controls relayouts {Chrome.Relayouts} · controls window moves {Chrome.WindowMoves}");
        };
        t.Start();
    }

    /// <summary>One native move+resize to the monitor (fullscreen) or to its work area (back to maximized), in device pixels</summary>
    void CoverMonitor(IntPtr hwnd, bool workArea)
    {
        var mi = new MonitorInfo { Size = Marshal.SizeOf<MonitorInfo>() };
        var h = MonitorFromWindow(hwnd, 2);
        if (!GetMonitorInfo(h, ref mi)) return;
        var r = workArea ? mi.Work : mi.Monitor;
        // a maximized window overhangs the work area by its frame (the shell compensates with root.Margin)
        int ov = workArea ? Dwm.MaximizedOverhang : 0;
        SetWindowPos(hwnd, workArea ? new IntPtr(-2) : new IntPtr(-1), r.L - ov, r.T - ov, r.Rr - r.L + 2 * ov, r.B - r.T + 2 * ov, workArea ? 0x0010u : 0x0040u /*NOACTIVATE on exit, SHOWWINDOW on entry*/);
    }

    void FillMinMax(IntPtr hwnd, IntPtr lParam)
    {
        var mi = new MonitorInfo { Size = Marshal.SizeOf<MonitorInfo>() };
        if (!GetMonitorInfo(MonitorFromWindow(hwnd, 2), ref mi)) return;
        var mm = Marshal.PtrToStructure<MINMAXINFO>(lParam);
        mm.ptMaxPosition = new PT { X = mi.Monitor.L - mi.Monitor.L, Y = 0 };       // relative to the monitor's own origin
        mm.ptMaxSize = new PT { X = mi.Monitor.Rr - mi.Monitor.L, Y = mi.Monitor.B - mi.Monitor.T };
        mm.ptMaxTrackSize = mm.ptMaxSize;
        Marshal.StructureToPtr(mm, lParam, false);
    }

    [StructLayout(LayoutKind.Sequential)] struct PT { public int X, Y; }
    [StructLayout(LayoutKind.Sequential)] struct MINMAXINFO { public PT ptReserved, ptMaxSize, ptMaxPosition, ptMinTrackSize, ptMaxTrackSize; }
    [StructLayout(LayoutKind.Sequential)] struct RECT { public int L, T, Rr, B; }
    [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr h);
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr h, out RECT r);
    [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int w, int hh, uint flags);

    [DllImport("user32.dll")] static extern IntPtr MonitorFromWindow(IntPtr h, int flags);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern bool GetMonitorInfo(IntPtr m, ref MonitorInfo mi);
    [StructLayout(LayoutKind.Sequential)] struct R { public int L, T, Rr, B; }
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)] struct MonitorInfo { public int Size; public R Monitor, Work; public int Flags; }

    /// <summary>Bounds of the monitor the window is on, in device-independent units (multi-monitor + per-monitor DPI)</summary>
    Rect MonitorRect()
    {
        var mi = new MonitorInfo { Size = Marshal.SizeOf<MonitorInfo>() };
        var h = MonitorFromWindow(new WindowInteropHelper(this).Handle, 2);
        if (!GetMonitorInfo(h, ref mi)) return new Rect(0, 0, SystemParameters.PrimaryScreenWidth, SystemParameters.PrimaryScreenHeight);
        var dpi = VisualTreeHelper.GetDpi(this);
        return new Rect(mi.Monitor.L / dpi.DpiScaleX, mi.Monitor.T / dpi.DpiScaleY, (mi.Monitor.Rr - mi.Monitor.L) / dpi.DpiScaleX, (mi.Monitor.B - mi.Monitor.T) / dpi.DpiScaleY);
    }

    // ───────── toasts / errors

    public void Toast(string text, string glyph = null)
    {
        var b = new Border { CornerRadius = new CornerRadius(12), Padding = new Thickness(16, 11, 16, 11), Margin = new Thickness(0, 8, 0, 0), BorderThickness = new Thickness(1), Effect = Ds.Shadow(20, 4, 0.3) };
        b.SetResourceReference(Border.BackgroundProperty, "Menu");
        b.SetResourceReference(Border.BorderBrushProperty, "Stroke");
        b.Child = glyph == null ? Ds.T(text, 13.5) : Ds.IconText(glyph, text, 13.5);
        toasts.Children.Add(b);
        Motion.Reveal(b, 16, 0, TimeSpan.FromMilliseconds(320));
        var t = new System.Windows.Threading.DispatcherTimer { Interval = TimeSpan.FromSeconds(3.5) };
        t.Tick += (_, _) => { t.Stop(); Motion.Fade(b, 0, Motion.Base, () => toasts.Children.Remove(b)); };
        t.Start();
    }

    public void ShowError(Exception e)
    {
        // show where it failed so a screenshot is enough to find it (full trace is in %AppData%\URROX\errors.log)
        var at = e.StackTrace?.Split('\n').Select(l => l.Trim()).FirstOrDefault(l => l.Contains("Urrox.")) ?? "";
        Toast(Loc.T("Something went wrong on this screen.") + "\n" + e.GetType().Name + ": " + e.Message + "\n" + at, G.Warning);
    }
}
