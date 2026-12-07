using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Threading;
using Urrox.Services;
using Urrox.Ui;

namespace Urrox.Player;

/// <summary>نافذة الأزرار الشفافة فوق الفيديو: العنوان، شريط التقديم، الأزرار، قائمة الحلقات، والحلقة التالية</summary>
public class Overlay : Window
{
    readonly PlayerWindow pw;
    readonly Grid root = new();
    readonly Grid chrome = new();               // كل الأزرار (تختفي مع بعض)
    readonly TextBlock title = U.T("", 18, null, FontWeights.SemiBold);
    readonly TextBlock sub = U.T("", 13, Dk.Text2);
    readonly TextBlock status = U.T("", 15, Dk.Text2, null, 3);
    readonly Border statusBox;
    readonly SeekBar seek = new();
    readonly TextBlock tCur = U.T("0:00", 13, Dk.Text2), tLeft = U.T("0:00", 13, Dk.Text2);
    readonly Button playBtn, nextBtn, liveBtn, skipBtn, epBtn, back10, fwd10, volBtn, fullBtn, pipBtn, tracksBtn, speedBtn;
    readonly SeekBar vol = new() { Width = 90 };
    readonly Border epPanel;
    readonly StackPanel epList = new();
    readonly StackPanel epSeasons = new() { Orientation = Orientation.Horizontal };
    readonly Border nextCard;
    readonly TextBlock nextText = U.T("", 14, null, FontWeights.SemiBold);
    readonly TextBlock nextCount = U.T("", 12, Dk.Muted);
    readonly Image nextImg = Img.New();
    readonly Border flash;                       // أيقونة تشغيل/إيقاف بالنص تومض
    readonly TextBlock flashIcon = new() { FontFamily = U.Icons, FontSize = 34, Foreground = Brushes.White, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center, FlowDirection = FlowDirection.LeftToRight };
    readonly DispatcherTimer hide = new() { Interval = TimeSpan.FromMilliseconds(2600) };
    readonly DispatcherTimer ui = new() { Interval = TimeSpan.FromMilliseconds(250) };
    readonly DispatcherTimer click = new() { Interval = TimeSpan.FromMilliseconds(230) };
    bool shown = true, loaded, isSeries, nextDismissed;
    int epSeason = -1;

    public Overlay(PlayerWindow pw)
    {
        this.pw = pw;
        WindowStyle = WindowStyle.None; AllowsTransparency = true; ResizeMode = ResizeMode.NoResize;
        ShowInTaskbar = false; ShowActivated = false;
        Background = new SolidColorBrush(Color.FromArgb(1, 0, 0, 0));   // شبه شفاف: عشان يستقبل الماوس فوق الفيديو
        FlowDirection = FlowDirection.RightToLeft;
        FontFamily = U.Font;
        UseLayoutRounding = true;
        Resources = Theme.DarkDictionary();       // المشغل دايم غامق
        Foreground = Brushes.White;

        // ── فوق: تدرج + رجوع + العنوان
        var topG = new Border { VerticalAlignment = VerticalAlignment.Top, Height = 120, IsHitTestVisible = false,
            Background = new LinearGradientBrush(Color.FromArgb(0xB3, 0, 0, 0), Color.FromArgb(0, 0, 0, 0), 90) };
        chrome.Children.Add(topG);
        var top = new DockPanel { VerticalAlignment = VerticalAlignment.Top, Margin = new Thickness(18, 14, 18, 0) };
        var close = IconBtn("", () => pw.Close(), "رجوع (Esc)");
        close.FlowDirection = FlowDirection.RightToLeft;
        DockPanel.SetDock(close, Dock.Left);
        top.Children.Add(close);
        var tt = new StackPanel { Margin = new Thickness(10, 2, 0, 0) };
        tt.Children.Add(title); tt.Children.Add(sub);
        top.Children.Add(tt);
        chrome.Children.Add(top);

        // ── تحت: تدرج + شريط التقديم + الأزرار (من اليسار لليمين مثل كل المشغلات)
        var botG = new Border { VerticalAlignment = VerticalAlignment.Bottom, Height = 190, IsHitTestVisible = false,
            Background = new LinearGradientBrush(Color.FromArgb(0, 0, 0, 0), Color.FromArgb(0xD9, 0, 0, 0), 90) };
        chrome.Children.Add(botG);
        var bot = new StackPanel { VerticalAlignment = VerticalAlignment.Bottom, Margin = new Thickness(22, 0, 22, 14), FlowDirection = FlowDirection.LeftToRight };
        var sr = new DockPanel();
        tCur.Width = 64; tLeft.Width = 64; tLeft.TextAlignment = TextAlignment.Right;
        tCur.VerticalAlignment = VerticalAlignment.Center; tLeft.VerticalAlignment = VerticalAlignment.Center;
        DockPanel.SetDock(tCur, Dock.Left); DockPanel.SetDock(tLeft, Dock.Right);
        sr.Children.Add(tCur); sr.Children.Add(tLeft); sr.Children.Add(seek);
        bot.Children.Add(sr);
        var br = new DockPanel { Margin = new Thickness(0, 4, 0, 0) };
        var leftG = new StackPanel { Orientation = Orientation.Horizontal };
        playBtn = IconBtn("", () => { pw.Do(Key.Space); }, "تشغيل/إيقاف (مسافة)", 22);
        back10 = IconBtn("", () => Seek(-10), "رجوع ١٠ ثواني (←)");
        fwd10 = IconBtn("", () => Seek(10), "تقديم ١٠ ثواني (→)");
        nextBtn = IconBtn("", () => pw.Do(Key.N), "الحلقة التالية (N)");
        volBtn = IconBtn("", () => pw.Do(Key.M), "كتم (M)");
        vol.Margin = new Thickness(4, 0, 0, 0); vol.VerticalAlignment = VerticalAlignment.Center;
        vol.SeekTo += f => { var p = pw.Player(); if (p != null) { p.Volume = Math.Round(f * 100); p.Set("mute", "no"); } Tick(); };
        foreach (var b in new UIElement[] { playBtn, back10, fwd10, nextBtn, volBtn, vol }) leftG.Children.Add(b);
        DockPanel.SetDock(leftG, Dock.Left);
        br.Children.Add(leftG);
        var rightG = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right };
        liveBtn = Pill("● مباشر", () => pw.BackToLive(), "الرجوع للبث المباشر");
        skipBtn = Pill("تخطي المقدمة", () => Seek(85), null);
        epBtn = IconBtn("", ToggleEpisodes, "الحلقات (E)");
        tracksBtn = IconBtn("", TracksMenu, "الصوت والترجمة");
        speedBtn = IconBtn("", SpeedMenu, "السرعة");
        pipBtn = IconBtn("", () => pw.TogglePip(), "صورة داخل صورة (P)");
        fullBtn = IconBtn("", () => pw.ToggleFullscreen(), "ملء الشاشة (F)");
        foreach (var b in new UIElement[] { liveBtn, skipBtn, epBtn, tracksBtn, speedBtn, pipBtn, fullBtn }) rightG.Children.Add(b);
        br.Children.Add(rightG);
        bot.Children.Add(br);
        chrome.Children.Add(bot);
        seek.SeekTo += f => { var p = pw.Player(); if (p != null && p.Duration > 0) p.SeekAbsolute(f * p.Duration); Poke(); };

        // ── الحلقة التالية
        var ng = new Grid();
        ng.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(150) });
        ng.ColumnDefinitions.Add(new ColumnDefinition());
        var ni = new Grid { Width = 150, Height = 84, Clip = new RectangleGeometry(new Rect(0, 0, 150, 84), 6, 6) };
        ni.Children.Add(new Border { Background = Dk.Card }); ni.Children.Add(nextImg);
        ng.Children.Add(ni);
        var nt = new StackPanel { Margin = new Thickness(14, 0, 0, 0), VerticalAlignment = VerticalAlignment.Center };
        Grid.SetColumn(nt, 1);
        nt.Children.Add(U.T("الحلقة التالية", 12, Dk.Muted));
        nt.Children.Add(nextText);
        nt.Children.Add(nextCount);
        var nb = U.Row(8,
            U.Btn("شغّل الحين", "Primary", (_, _) => { var n = pw.NextEpisode(); if (n != null) pw.PlayEpisode(n, 0); }),
            U.Btn("إلغاء", "Soft", (_, _) => { nextDismissed = true; nextCard.Visibility = Visibility.Collapsed; }));
        nb.Margin = new Thickness(0, 8, 0, 0);
        foreach (Button b in nb.Children) { b.MinHeight = 32; b.FontSize = 13; }
        nt.Children.Add(nb);
        ng.Children.Add(nt);
        nextCard = new Border
        {
            Child = ng, Background = U.B("#E61C1D21"), CornerRadius = new CornerRadius(10), Padding = new Thickness(12), BorderBrush = Dk.Line, BorderThickness = new Thickness(1),
            HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Bottom, Margin = new Thickness(24, 0, 24, 130), Width = 460,
            Visibility = Visibility.Collapsed, Effect = U.Shadow(30, 0.5),
        };

        // ── قائمة الحلقات (جنب)
        var ep = new DockPanel();
        var eh = new DockPanel { Margin = new Thickness(18, 16, 12, 8) };
        var ex = IconBtn("", () => CloseEpisodes(), "إغلاق");
        DockPanel.SetDock(ex, Dock.Right);
        eh.Children.Add(ex);
        eh.Children.Add(U.T("الحلقات", 18, null, FontWeights.SemiBold));
        DockPanel.SetDock(eh, Dock.Top);
        ep.Children.Add(eh);
        var ss = new ScrollViewer { HorizontalScrollBarVisibility = ScrollBarVisibility.Auto, VerticalScrollBarVisibility = ScrollBarVisibility.Disabled, Content = epSeasons, Margin = new Thickness(14, 0, 14, 8) };
        DockPanel.SetDock(ss, Dock.Top);
        ep.Children.Add(ss);
        ep.Children.Add(new ScrollViewer { VerticalScrollBarVisibility = ScrollBarVisibility.Auto, Content = epList, Padding = new Thickness(10, 0, 10, 10) });
        epPanel = new Border
        {
            Width = 400, HorizontalAlignment = HorizontalAlignment.Left, Background = U.B("#F2141518"), BorderBrush = Dk.Line, BorderThickness = new Thickness(0, 0, 1, 0),
            Child = ep, Visibility = Visibility.Collapsed,
        };

        // ── النص (تحميل / خطأ) + الوميض
        statusBox = new Border { Background = U.B("#B3000000"), CornerRadius = new CornerRadius(10), Padding = new Thickness(18, 12, 18, 12), Child = status, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center, IsHitTestVisible = false };
        status.TextAlignment = TextAlignment.Center; status.Text = "جاري التحميل…";
        flash = new Border { Width = 76, Height = 76, CornerRadius = new CornerRadius(38), Background = U.B("#99000000"), Child = flashIcon, Opacity = 0, IsHitTestVisible = false, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };

        root.Children.Add(chrome);
        root.Children.Add(statusBox);
        root.Children.Add(flash);
        root.Children.Add(nextCard);
        root.Children.Add(epPanel);
        Content = root;

        hide.Tick += (_, _) => { hide.Stop(); HideChrome(); };
        ui.Tick += (_, _) => Update();
        click.Tick += (_, _) => { click.Stop(); pw.Do(Key.Space); Flash(); };
        MouseMove += (_, _) => Poke();
        MouseLeftButtonDown += OnDown;
        MouseWheel += (_, e) => { Volume(e.Delta > 0 ? 5 : -5); e.Handled = true; };
        PreviewKeyDown += (_, e) => { if (pw.HandleKey(e)) e.Handled = true; };
        Loaded += (_, _) => { ui.Start(); Poke(); };
        Closed += (_, _) => { ui.Stop(); hide.Stop(); };
        SetSeries(false);
    }

    Button IconBtn(string glyph, Action a, string tip, double size = 18)
    {
        var b = U.Btn(U.I(glyph, size), "Ghost", (_, _) => { a(); Poke(); }, tip);
        b.Width = 44; b.MinHeight = 42; b.Padding = new Thickness(0);
        return b;
    }

    Button Pill(string text, Action a, string tip)
    {
        var b = U.Btn(U.T(text, 13, null, FontWeights.SemiBold), "Soft", (_, _) => { a(); Poke(); }, tip);
        b.MinHeight = 34; b.Margin = new Thickness(0, 0, 8, 0); b.Visibility = Visibility.Collapsed;
        return b;
    }

    void Seek(double s) { if (pw.Item?.Live == true) return; pw.Player()?.SeekRelative(s); }

    // ── إظهار وإخفاء الأزرار

    public void Poke()
    {
        if (!shown) { shown = true; Fade(chrome, 1); Cursor = null; }
        hide.Stop();
        var p = pw.Player();
        if (p != null && !p.Paused && loaded && epPanel.Visibility != Visibility.Visible && !seek.Dragging && !IsMenuOpen()) hide.Start();
    }

    bool IsMenuOpen() => (tracksBtn.ContextMenu?.IsOpen ?? false) || (speedBtn.ContextMenu?.IsOpen ?? false);

    void HideChrome()
    {
        var p = pw.Player();
        if (p == null || p.Paused || !loaded || chrome.IsMouseOver && IsMouseOverControls() || IsMenuOpen()) { hide.Start(); return; }
        shown = false;
        Fade(chrome, 0);
        Cursor = Cursors.None;
    }

    bool IsMouseOverControls()
    {
        var pos = Mouse.GetPosition(this);
        return pos.Y > ActualHeight - 130 || pos.Y < 70;
    }

    static void Fade(UIElement e, double to)
    {
        var a = new DoubleAnimation(to, TimeSpan.FromMilliseconds(to > 0 ? 140 : 320));
        e.BeginAnimation(OpacityProperty, a);
        e.IsHitTestVisible = to > 0;
    }

    void Flash()
    {
        var p = pw.Player();
        if (p == null) return;
        flashIcon.Text = p.Paused ? "" : "";
        var a = new DoubleAnimationUsingKeyFrames { Duration = TimeSpan.FromMilliseconds(600) };
        a.KeyFrames.Add(new LinearDoubleKeyFrame(1, KeyTime.FromTimeSpan(TimeSpan.FromMilliseconds(60))));
        a.KeyFrames.Add(new LinearDoubleKeyFrame(0, KeyTime.FromTimeSpan(TimeSpan.FromMilliseconds(600))));
        flash.BeginAnimation(OpacityProperty, a);
    }

    void OnDown(object s, MouseButtonEventArgs e)
    {
        if (e.OriginalSource is DependencyObject d && IsInside(d, epPanel, nextCard)) return;
        if (e.OriginalSource is DependencyObject d2 && FindButton(d2)) return;
        if (pw.IsPip)
        {
            // سحب نافذة الصورة داخل صورة
            if (e.ClickCount == 2) { pw.TogglePip(); return; }
            ReleaseCapture();
            SendMessage(new WindowInteropHelper(pw).Handle, 0xA1, (IntPtr)2, IntPtr.Zero);
            return;
        }
        if (e.ClickCount == 2) { click.Stop(); pw.ToggleFullscreen(); return; }
        if (epPanel.Visibility == Visibility.Visible) { CloseEpisodes(); return; }
        click.Start();
    }

    static bool FindButton(DependencyObject d)
    {
        while (d != null) { if (d is ButtonBase || d is SeekBar) return true; d = d is Visual || d is System.Windows.Media.Media3D.Visual3D ? VisualTreeHelper.GetParent(d) : LogicalTreeHelper.GetParent(d); }
        return false;
    }

    static bool IsInside(DependencyObject d, params FrameworkElement[] parents)
    {
        while (d != null) { if (parents.Any(p => p == d)) return true; d = d is Visual || d is System.Windows.Media.Media3D.Visual3D ? VisualTreeHelper.GetParent(d) : LogicalTreeHelper.GetParent(d); }
        return false;
    }

    [DllImport("user32.dll")] static extern bool ReleaseCapture();
    [DllImport("user32.dll")] static extern IntPtr SendMessage(IntPtr h, int msg, IntPtr w, IntPtr l);

    // ── الحالة

    public void SetItem(PlayItem it)
    {
        title.Text = it.Title; sub.Text = it.Sub ?? (it.Live ? "مباشر" : "");
        loaded = false; nextDismissed = false;
        nextCard.Visibility = Visibility.Collapsed;
        status.Text = it.Live ? "جاري فتح القناة…" : "جاري التحميل…";
        statusBox.Visibility = Visibility.Visible;
        seek.Visibility = it.Live ? Visibility.Hidden : Visibility.Visible;
        tCur.Visibility = tLeft.Visibility = it.Live ? Visibility.Hidden : Visibility.Visible;
        back10.Visibility = fwd10.Visibility = it.Live ? Visibility.Collapsed : Visibility.Visible;
        liveBtn.Visibility = it.Live ? Visibility.Visible : Visibility.Collapsed;
        nextBtn.ToolTip = it.Live ? "القناة التالية (N)" : "الحلقة التالية (N)";
        nextBtn.Visibility = it.Live || isSeries ? Visibility.Visible : Visibility.Collapsed;
        if (epPanel.Visibility == Visibility.Visible) RenderEpisodes();
        Poke();
    }

    public void SetSeries(bool s)
    {
        isSeries = s;
        epBtn.Visibility = s ? Visibility.Visible : Visibility.Collapsed;
        nextBtn.Visibility = s || pw.Item?.Live == true ? Visibility.Visible : Visibility.Collapsed;
    }

    public void OnFileLoaded()
    {
        loaded = true;
        statusBox.Visibility = Visibility.Collapsed;
        Update(); Poke();
    }

    public void Error(string msg)
    {
        status.Text = msg;
        statusBox.Visibility = Visibility.Visible;
        Poke();
    }

    public void SetFullscreen(bool on) => ((TextBlock)fullBtn.Content).Text = on ? "" : "";
    public void SetPip(bool on)
    {
        // بالنافذة الصغيرة: نخفي الأزرار الثانوية
        foreach (var b in new UIElement[] { tracksBtn, speedBtn, epBtn, back10, fwd10, vol, volBtn }) b.Visibility = on ? Visibility.Collapsed : Visibility.Visible;
        if (!on) SetItem(pw.Item); else { title.FontSize = 13; sub.Visibility = Visibility.Collapsed; }
        if (!on) { title.FontSize = 18; sub.Visibility = Visibility.Visible; SetSeries(isSeries); }
        ((TextBlock)pipBtn.Content).Text = on ? "" : "";
    }

    public void Tick() { /* التحديث بالمؤقت كل ربع ثانية */ }

    void Update()
    {
        var p = pw.Player();
        if (p == null) return;
        ((TextBlock)playBtn.Content).Text = p.Paused ? "" : "";
        if (loaded && p.Buffering && !p.Paused) { status.Text = "جاري التحميل…"; statusBox.Visibility = Visibility.Visible; }
        else if (loaded && statusBox.Visibility == Visibility.Visible && status.Text == "جاري التحميل…") statusBox.Visibility = Visibility.Collapsed;
        double v = p.Volume;
        var muted = p.Get("mute") == "yes";
        ((TextBlock)volBtn.Content).Text = muted || v <= 0 ? "" : v < 34 ? "" : v < 67 ? "" : "";
        if (!vol.Dragging) vol.Set(muted ? 0 : v / 100.0, 0);
        if (pw.Item?.Live == true || p.Duration <= 0) return;
        seek.Duration = p.Duration;
        double cache = 0;
        if (double.TryParse(p.Get("demuxer-cache-time"), System.Globalization.NumberStyles.Float, System.Globalization.CultureInfo.InvariantCulture, out var ct)) cache = ct;
        seek.Set(p.Position / p.Duration, cache / p.Duration);
        tCur.Text = U.Time(p.Position);
        tLeft.Text = "-" + U.Time(p.Duration - p.Position);
        // تخطي المقدمة: أول دقيقتين ونص بالحلقات
        skipBtn.Visibility = isSeries && !pw.IsPip && p.Position > 15 && p.Position < 150 && p.Duration > 900 ? Visibility.Visible : Visibility.Collapsed;
        // الحلقة التالية: آخر ٣٠ ثانية
        var next = pw.NextEpisode();
        var left = p.Duration - p.Position;
        if (next != null && left < 30 && left > 0.5 && !nextDismissed && !pw.IsPip)
        {
            if (nextCard.Visibility != Visibility.Visible)
            {
                nextText.Text = $"الموسم {next.Season} · الحلقة {next.Num}";
                Img.Set(nextImg, next.Image, 300);
                nextCard.Visibility = Visibility.Visible;
                U.FadeIn(nextCard);
            }
            nextCount.Text = Store.Data.AutoNext ? $"تبدأ بعد {Math.Ceiling(left)} ثانية" : "";
        }
        else if (nextCard.Visibility == Visibility.Visible && (left >= 30 || next == null)) nextCard.Visibility = Visibility.Collapsed;
    }

    public void Volume(int d)
    {
        var p = pw.Player();
        if (p == null) return;
        p.Set("mute", "no");
        p.Volume = Math.Clamp(p.Volume + d, 0, 130);
        Update(); Poke();
    }

    // ── القوائم

    void TracksMenu()
    {
        var p = pw.Player();
        if (p == null) return;
        var m = new ContextMenu { PlacementTarget = tracksBtn, Placement = PlacementMode.Top };
        var tracks = p.Tracks();
        m.Items.Add(new MenuItem { Header = "الصوت", IsEnabled = false, FontWeight = FontWeights.SemiBold });
        foreach (var t in tracks.Where(t => t.Type == "audio"))
        {
            var tr = t;
            var it = new MenuItem { Header = tr.Title, IsCheckable = true, IsChecked = tr.Selected };
            it.Click += (_, _) => p.SelectTrack("audio", tr.Id);
            m.Items.Add(it);
        }
        m.Items.Add(new Separator());
        m.Items.Add(new MenuItem { Header = "الترجمة", IsEnabled = false, FontWeight = FontWeights.SemiBold });
        var none = new MenuItem { Header = "بدون", IsCheckable = true, IsChecked = !tracks.Any(t => t.Type == "sub" && t.Selected) };
        none.Click += (_, _) => p.SelectTrack("sub", -1);
        m.Items.Add(none);
        foreach (var t in tracks.Where(t => t.Type == "sub"))
        {
            var tr = t;
            var it = new MenuItem { Header = tr.Title, IsCheckable = true, IsChecked = tr.Selected };
            it.Click += (_, _) => p.SelectTrack("sub", tr.Id);
            m.Items.Add(it);
        }
        m.Closed += (_, _) => Poke();
        tracksBtn.ContextMenu = m;
        m.IsOpen = true;
    }

    void SpeedMenu()
    {
        var p = pw.Player();
        if (p == null) return;
        var m = new ContextMenu { PlacementTarget = speedBtn, Placement = PlacementMode.Top };
        double.TryParse(p.Get("speed"), System.Globalization.NumberStyles.Float, System.Globalization.CultureInfo.InvariantCulture, out var cur);
        foreach (var s in new[] { 0.5, 0.75, 1.0, 1.25, 1.5, 2.0 })
        {
            var sp = s;
            var it = new MenuItem { Header = sp == 1 ? "عادي" : sp.ToString(System.Globalization.CultureInfo.InvariantCulture) + "×", IsCheckable = true, IsChecked = Math.Abs(cur - sp) < 0.01 };
            it.Click += (_, _) => p.Set("speed", sp.ToString(System.Globalization.CultureInfo.InvariantCulture));
            m.Items.Add(it);
        }
        m.Closed += (_, _) => Poke();
        speedBtn.ContextMenu = m;
        m.IsOpen = true;
    }

    // ── الحلقات

    public void ToggleEpisodes()
    {
        if (!isSeries || pw.Seasons == null) return;
        if (epPanel.Visibility == Visibility.Visible) { CloseEpisodes(); return; }
        epSeason = pw.Item?.Season ?? pw.Seasons.Keys.First();
        if (!pw.Seasons.ContainsKey(epSeason)) epSeason = pw.Seasons.Keys.First();
        RenderEpisodes();
        epPanel.Visibility = Visibility.Visible;
        U.FadeIn(epPanel, 160);
        hide.Stop();
    }

    public bool CloseEpisodes()
    {
        if (epPanel.Visibility != Visibility.Visible) return false;
        epPanel.Visibility = Visibility.Collapsed;
        Poke();
        return true;
    }

    void RenderEpisodes()
    {
        var seasons = pw.Seasons;
        if (seasons == null) return;
        epSeasons.Children.Clear();
        foreach (var s in seasons.Keys)
        {
            var k = s;
            var b = U.Btn(s == 0 ? "إضافات" : "الموسم " + s, "Ghost", (_, _) => { epSeason = k; RenderEpisodes(); });
            b.MinHeight = 30; b.FontSize = 13; b.Margin = new Thickness(0, 0, 4, 0);
            if (s == epSeason) { b.Background = Brushes.White; b.Foreground = U.B("#FF111111"); }
            epSeasons.Children.Add(b);
        }
        epList.Children.Clear();
        if (!seasons.TryGetValue(epSeason, out var list)) return;
        FrameworkElement cur = null;
        foreach (var e in list)
        {
            var ep = e;
            var isCur = pw.Item?.Key == "ep:" + e.Id;
            var b = new Button { Style = (Style)Application.Current.Resources["Ghost"], HorizontalContentAlignment = HorizontalAlignment.Stretch, Padding = new Thickness(8), Margin = new Thickness(0, 0, 0, 4) };
            if (isCur) { b.Background = U.B("#1FFFFFFF"); cur = b; }
            var g = new DockPanel();
            var art = new Grid { Width = 128, Height = 72, Clip = new RectangleGeometry(new Rect(0, 0, 128, 72), 5, 5) };
            art.Children.Add(new Border { Background = Dk.Card });
            art.Children.Add(new TextBlock { Text = e.Num.ToString(), FontSize = 22, FontWeight = FontWeights.Bold, Foreground = Dk.Faint, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center });
            var img = Img.New(); art.Children.Add(img);
            Img.Set(img, e.Image, 260);
            var h = Store.Find("ep:" + e.Id);
            if (h != null && h.Dur > 0) { var pb = U.ProgressBar(h.Finished ? 1 : h.Progress, 3); pb.VerticalAlignment = VerticalAlignment.Bottom; pb.Margin = new Thickness(6, 0, 6, 6); art.Children.Add(pb); }
            g.Children.Add(art);
            var tx = new StackPanel { Margin = new Thickness(12, 0, 0, 0), VerticalAlignment = VerticalAlignment.Center };
            tx.Children.Add(U.T("الحلقة " + e.Num + (isCur ? "  ·  تشتغل الحين" : ""), 14, null, FontWeights.SemiBold));
            if (!string.IsNullOrWhiteSpace(e.Plot)) tx.Children.Add(U.T(e.Plot, 12, Dk.Muted, null, 2));
            g.Children.Add(tx);
            b.Content = g;
            b.Click += (_, _) => { if (pw.Item?.Key != "ep:" + ep.Id) pw.PlayEpisode(ep); CloseEpisodes(); };
            epList.Children.Add(b);
        }
        if (cur != null) Dispatcher.BeginInvoke(new Action(() => cur.BringIntoView()), DispatcherPriority.Loaded);
    }
}
