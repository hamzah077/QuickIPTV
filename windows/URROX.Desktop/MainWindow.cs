using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Shell;
using System.Windows.Threading;
using Urrox.Pages;
using Urrox.Services;
using Urrox.Ui;

namespace Urrox;

/// <summary>
/// النافذة الرئيسية بأسلوب الآيباد: قائمة جانبية (اسم التطبيق فوق، الأقسام بنفس ترتيب الآيباد، واللي يشتغل الحين تحت)،
/// والبحث بشريط العنوان (Ctrl+K). الحسابات بالإعدادات مثل الآيباد.
/// </summary>
public class MainWindow : Window
{
    // نفس ترتيب الآيباد: المشاهدة أول، بعدها مكتبتك، والإعدادات آخر شي
    static readonly (string key, string glyph, string title)[] Order =
    {
        ("home", "", "الرئيسية"), ("live", "", "المباشر"), ("movies", "", "الأفلام"), ("series", "", "المسلسلات"),
        ("history", "", "السجل"), ("downloads", "", "التحميلات"), ("settings", "", "الإعدادات"),
    };

    readonly Grid root = new();
    readonly ContentControl host = new() { Focusable = false };
    readonly Grid hostGrid = new();
    readonly Border errBox = new() { Visibility = Visibility.Collapsed, VerticalAlignment = VerticalAlignment.Bottom, Margin = new Thickness(20), Padding = new Thickness(14, 10, 14, 10), CornerRadius = new CornerRadius(8), BorderThickness = new Thickness(1) };
    readonly Border nav;
    readonly StackPanel navItems = new();
    readonly Dictionary<string, RadioButton> navBtn = new();
    readonly Dictionary<string, View> sections = new();
    readonly Stack<View> stack = new();
    readonly TextBox search = new() { Width = 420 };
    readonly TextBlock searchHint = U.T("ابحث عن فيلم، مسلسل أو قناة", 14);
    readonly Button backBtn;
    readonly Border nowPlaying = new() { Visibility = Visibility.Collapsed, CornerRadius = new CornerRadius(10), Padding = new Thickness(8), Margin = new Thickness(0, 8, 0, 0) };
    readonly Image npImg = Img.New();
    readonly TextBlock npTitle = U.T("", 12);
    Button npPlay;
    View current;
    public View CurrentView => current;
    string section = "home";
    readonly DispatcherTimer searchDebounce = new() { Interval = TimeSpan.FromMilliseconds(260) };

    public MainWindow()
    {
        Title = "URROX Player";
        // الحجم حسب الشاشة: ٨٥٪ من المساحة المتاحة (لابتوب صغير ما يطلع برا الشاشة)
        var wa = SystemParameters.WorkArea;
        Width = Math.Min(1360, Math.Round(wa.Width * 0.85)); Height = Math.Min(860, Math.Round(wa.Height * 0.85));
        MinWidth = Math.Min(860, wa.Width - 40); MinHeight = Math.Min(540, wa.Height - 40);
        WindowStartupLocation = WindowStartupLocation.CenterScreen;
        SetResourceReference(BackgroundProperty, "Bg");
        SetResourceReference(ForegroundProperty, "Text");
        FlowDirection = FlowDirection.RightToLeft;
        FontFamily = U.Font;
        UseLayoutRounding = true;
        WindowChrome.SetWindowChrome(this, new WindowChrome
        {
            CaptionHeight = 44, ResizeBorderThickness = new Thickness(6), GlassFrameThickness = new Thickness(0, 0, 0, 1),
            CornerRadius = new CornerRadius(0), UseAeroCaptionButtons = false,
        });

        root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(44) });
        root.RowDefinitions.Add(new RowDefinition());
        root.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(240) });
        root.ColumnDefinitions.Add(new ColumnDefinition());

        // ── شريط العنوان: البحث بالنص + أزرار النافذة يمين (ترتيب ويندوز العادي: تصغير، تكبير، إغلاق)
        var bar = new Grid { FlowDirection = FlowDirection.LeftToRight };
        bar.SetResourceReference(Panel.BackgroundProperty, "Chrome");
        Grid.SetColumnSpan(bar, 2);
        bar.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(138) });
        bar.ColumnDefinitions.Add(new ColumnDefinition());
        bar.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(138) });
        // زر الرجوع: عائم فوق الصفحة (مو بشريط العنوان)
        backBtn = U.Btn(U.I("\uE72A", 14), "Ghost", (_, _) => Back(), "رجوع (Esc)");
        backBtn.Width = 38; backBtn.MinHeight = 38; backBtn.Height = 38; backBtn.Padding = new Thickness(0);
        backBtn.HorizontalAlignment = HorizontalAlignment.Left; backBtn.VerticalAlignment = VerticalAlignment.Top; backBtn.Margin = new Thickness(16, 14, 16, 0);
        backBtn.SetResourceReference(BackgroundProperty, "MenuBg");
        backBtn.Effect = U.Shadow(14, 0.25);
        backBtn.Template = Round();
        backBtn.Visibility = Visibility.Collapsed;

        var sg = new Grid { HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center, FlowDirection = FlowDirection.RightToLeft };
        search.Padding = new Thickness(34, 0, 60, 0); search.MinHeight = 32;
        WindowChrome.SetIsHitTestVisibleInChrome(search, true);
        sg.Children.Add(search);
        var mag = U.I("", 13); mag.SetResourceReference(TextBlock.ForegroundProperty, "Muted");
        mag.HorizontalAlignment = HorizontalAlignment.Left; mag.Margin = new Thickness(12, 0, 0, 0); mag.IsHitTestVisible = false;
        sg.Children.Add(mag);
        searchHint.SetResourceReference(TextBlock.ForegroundProperty, "Muted");
        searchHint.Margin = new Thickness(36, 0, 0, 0); searchHint.VerticalAlignment = VerticalAlignment.Center; searchHint.IsHitTestVisible = false;
        sg.Children.Add(searchHint);
        var kt = new TextBlock { Text = "Ctrl K", FontSize = 11, FlowDirection = FlowDirection.LeftToRight };
        kt.SetResourceReference(TextBlock.ForegroundProperty, "Muted");
        var kbd = new Border { CornerRadius = new CornerRadius(4), Padding = new Thickness(6, 1, 6, 1), HorizontalAlignment = HorizontalAlignment.Right, Margin = new Thickness(0, 0, 8, 0), VerticalAlignment = VerticalAlignment.Center, IsHitTestVisible = false, Child = kt };
        kbd.SetResourceReference(Border.BackgroundProperty, "Kbd");
        sg.Children.Add(kbd);
        Grid.SetColumn(sg, 1);
        bar.Children.Add(sg);
        search.TextChanged += (_, _) => { searchHint.Visibility = search.Text.Length > 0 ? Visibility.Collapsed : Visibility.Visible; searchDebounce.Stop(); searchDebounce.Start(); };
        searchDebounce.Tick += (_, _) => { searchDebounce.Stop(); if (search.IsKeyboardFocused || search.Text.Length > 0) OpenSearch(search.Text, false); };
        search.PreviewMouseLeftButtonDown += (_, _) => { if (search.Text.Length == 0 && Store.Current != null && current is not SearchPage) OpenSearch("", false); };
        search.KeyDown += (_, e) =>
        {
            if (e.Key == Key.Escape) { search.Text = ""; Keyboard.Focus(host); if (current is SearchPage) Back(); e.Handled = true; }
            if (e.Key == Key.Enter) { Store.AddRecentSearch(search.Text); e.Handled = true; }
        };

        var caps = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right };
        caps.Children.Add(Cap("", () => WindowState = WindowState.Minimized, false));
        var max = Cap("", () => WindowState = WindowState == WindowState.Maximized ? WindowState.Normal : WindowState.Maximized, false);
        caps.Children.Add(max);
        caps.Children.Add(Cap("", Close, true));
        Grid.SetColumn(caps, 2);
        bar.Children.Add(caps);
        StateChanged += (_, _) =>
        {
            ((TextBlock)max.Content).Text = WindowState == WindowState.Maximized ? "" : "";
            root.Margin = WindowState == WindowState.Maximized ? new Thickness(7) : new Thickness(0);
        };
        root.Children.Add(bar);

        // ── القائمة الجانبية
        nav = new Border { BorderThickness = new Thickness(0, 0, 1, 0) };
        nav.SetResourceReference(Border.BackgroundProperty, "Chrome");
        nav.SetResourceReference(Border.BorderBrushProperty, "Stroke");
        Grid.SetRow(nav, 1);
        var navDock = new DockPanel { Margin = new Thickness(12, 6, 12, 12) };
        var head = U.T("URROX", 24, null, FontWeights.Bold);
        head.Margin = new Thickness(10, 2, 0, 14);
        DockPanel.SetDock(head, Dock.Top);
        navDock.Children.Add(head);
        BuildNowPlaying();
        // سطر تشخيص صغير (آخر خطوة) — يساعدنا لو صار شي
        var diag = U.T("", 10); diag.SetResourceReference(TextBlock.ForegroundProperty, "Faint");
        diag.Margin = new Thickness(10, 6, 0, 0); diag.TextWrapping = TextWrapping.Wrap;
        DockPanel.SetDock(diag, Dock.Bottom);
        navDock.Children.Add(diag);
        Diag.Stepped += s => Dispatcher.BeginInvoke(new Action(() => diag.Text = s));
        DockPanel.SetDock(nowPlaying, Dock.Bottom);
        navDock.Children.Add(nowPlaying);
        foreach (var (key, glyph, title) in Order) AddNav(key, glyph, title);
        navDock.Children.Add(navItems);
        nav.Child = navDock;
        root.Children.Add(nav);

        Grid.SetRow(hostGrid, 1); Grid.SetColumn(hostGrid, 1);
        hostGrid.Children.Add(host);
        hostGrid.Children.Add(backBtn);
        hostGrid.Children.Add(errBox);
        root.Children.Add(hostGrid);
        Content = root;

        PreviewKeyDown += OnKey;
        MouseDown += (_, e) => { if (e.ChangedButton == MouseButton.XButton1) { Back(); e.Handled = true; } };
        Sync.Synced += () => Dispatcher.BeginInvoke(new Action(() => { if (current is HomePage h) h.Shown(); }));
        Theme.Changed += () => Dispatcher.BeginInvoke(new Action(Rebuild));
        Player.PlayerWindow.NowChanged += () => Dispatcher.BeginInvoke(new Action(UpdateNowPlaying));
        Loaded += (_, _) => { Diag.Step("النافذة ظهرت"); try { Start(); } catch (Exception e) { Diag.Error("Start", e); ShowError(e); } };
        Closing += (_, _) => { current?.Hidden(); Player.PlayerWindow.CloseAll(); };
    }

    Button Cap(string glyph, Action a, bool danger)
    {
        var t = new TextBlock { Text = glyph, FontFamily = U.Icons, FontSize = 10, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
        var b = new Button { Style = (Style)Application.Current.Resources["Bare"], Width = 46, Height = 44, Background = Brushes.Transparent, Content = t };
        b.Template = BareSquare();
        b.Click += (_, _) => a();
        b.MouseEnter += (_, _) => { if (danger) { b.Background = U.B("#FFC42B1C"); t.Foreground = Brushes.White; } else b.SetResourceReference(BackgroundProperty, "Hover"); };
        b.MouseLeave += (_, _) => { b.Background = Brushes.Transparent; t.ClearValue(TextBlock.ForegroundProperty); };
        WindowChrome.SetIsHitTestVisibleInChrome(b, true);
        return b;
    }

    static ControlTemplate Round()
    {
        var t = new ControlTemplate(typeof(Button));
        var bd = new FrameworkElementFactory(typeof(Border));
        bd.SetValue(Border.CornerRadiusProperty, new CornerRadius(19));
        bd.SetValue(Border.BorderThicknessProperty, new Thickness(1));
        bd.SetResourceReference(Border.BorderBrushProperty, "Stroke");
        bd.SetBinding(Border.BackgroundProperty, new System.Windows.Data.Binding("Background") { RelativeSource = System.Windows.Data.RelativeSource.TemplatedParent });
        var cp = new FrameworkElementFactory(typeof(ContentPresenter));
        cp.SetValue(ContentPresenter.HorizontalAlignmentProperty, HorizontalAlignment.Center);
        cp.SetValue(ContentPresenter.VerticalAlignmentProperty, VerticalAlignment.Center);
        bd.AppendChild(cp);
        t.VisualTree = bd;
        return t;
    }

    /// <summary>لو صار خطأ: يطلع تحت بنص واضح (وينحفظ بـ errors.log) بدل ما تبقى الصفحة فاضية</summary>
    public void ShowError(Exception e)
    {
        errBox.SetResourceReference(Border.BackgroundProperty, "MenuBg");
        errBox.SetResourceReference(Border.BorderBrushProperty, "Red");
        var d = new DockPanel();
        var x = U.Btn(U.I("\uE711", 11), "Ghost", (_, _) => errBox.Visibility = Visibility.Collapsed);
        x.Width = 30; x.MinHeight = 30; x.Padding = new Thickness(0);
        var cp = U.Btn("نسخ", "Soft", (_, _) => { try { Clipboard.SetText(e.ToString()); } catch { } });
        cp.MinHeight = 30; cp.Margin = new Thickness(8, 0, 0, 0);
        DockPanel.SetDock(x, Dock.Right); DockPanel.SetDock(cp, Dock.Right);
        d.Children.Add(x); d.Children.Add(cp);
        var t = U.T("صار خطأ: " + e.GetType().Name + " — " + e.Message, 13, U.Red, null, 3);
        t.VerticalAlignment = VerticalAlignment.Center;
        d.Children.Add(t);
        errBox.Child = d;
        errBox.Visibility = Visibility.Visible;
    }

    static ControlTemplate BareSquare()
    {
        var t = new ControlTemplate(typeof(Button));
        var bd = new FrameworkElementFactory(typeof(Border));
        bd.SetBinding(Border.BackgroundProperty, new System.Windows.Data.Binding("Background") { RelativeSource = System.Windows.Data.RelativeSource.TemplatedParent });
        var cp = new FrameworkElementFactory(typeof(ContentPresenter));
        cp.SetValue(ContentPresenter.HorizontalAlignmentProperty, HorizontalAlignment.Center);
        cp.SetValue(ContentPresenter.VerticalAlignmentProperty, VerticalAlignment.Center);
        bd.AppendChild(cp);
        t.VisualTree = bd;
        return t;
    }

    void AddNav(string key, string glyph, string text)
    {
        var rb = new RadioButton { Style = (Style)Application.Current.Resources["Nav"], GroupName = "nav", Content = U.IconText(glyph, text) };
        rb.Checked += (_, _) => { if (section != key || stack.Count > 0 || current == null || current is SearchPage) Go(key); };
        navBtn[key] = rb;
        navItems.Children.Add(rb);
    }

    // ── اللي يشتغل الحين (أسفل القائمة، مثل الآيباد): إيقاف مؤقت، و✕ يقفله

    void BuildNowPlaying()
    {
        nowPlaying.SetResourceReference(Border.BackgroundProperty, "SoftBg");
        var d = new DockPanel();
        var art = new Grid { Width = 54, Height = 32, Clip = new RectangleGeometry(new Rect(0, 0, 54, 32), 6, 6) };
        var ab = new Border(); ab.SetResourceReference(Border.BackgroundProperty, "Card");
        art.Children.Add(ab); art.Children.Add(npImg);
        d.Children.Add(art);
        var close = U.Btn(U.I("", 11), "Ghost", (_, _) => Player.PlayerWindow.CloseAll(), "إغلاق وإيقاف التشغيل");
        close.Width = 30; close.MinHeight = 30; close.Padding = new Thickness(0);
        npPlay = U.Btn(U.I("", 12), "Ghost", (_, _) => Player.PlayerWindow.Now?.Do(Key.Space), "تشغيل/إيقاف");
        npPlay.Width = 30; npPlay.MinHeight = 30; npPlay.Padding = new Thickness(0);
        DockPanel.SetDock(close, Dock.Right); DockPanel.SetDock(npPlay, Dock.Right);
        d.Children.Add(close); d.Children.Add(npPlay);
        var tx = new StackPanel { Margin = new Thickness(8, 0, 4, 0), VerticalAlignment = VerticalAlignment.Center };
        tx.Children.Add(U.T("يشغل الآن", 12, null, FontWeights.SemiBold));
        npTitle.SetResourceReference(TextBlock.ForegroundProperty, "Muted");
        tx.Children.Add(npTitle);
        d.Children.Add(tx);
        nowPlaying.Child = d;
        nowPlaying.Cursor = Cursors.Hand;
        nowPlaying.MouseLeftButtonUp += (_, _) => Player.PlayerWindow.Now?.Activate();
    }

    void UpdateNowPlaying()
    {
        var p = Player.PlayerWindow.Now;
        if (p?.Item == null) { nowPlaying.Visibility = Visibility.Collapsed; return; }
        nowPlaying.Visibility = Visibility.Visible;
        npTitle.Text = p.Item.Title + (string.IsNullOrEmpty(p.Item.Sub) ? "" : " · " + p.Item.Sub);
        if (!Equals(npImg.Tag, p.Item.Image)) Img.Set(npImg, p.Item.Image, 120);
        ((TextBlock)npPlay.Content).Text = p.IsPaused ? "" : "";
    }

    // ── بداية التطبيق أو بعد تغيير الحساب

    public void Start()
    {
        current?.Hidden(); current = null;
        stack.Clear(); sections.Clear();
        var a = Store.Current;
        Diag.Step("Start: " + (a == null ? "بدون حساب" : "حساب " + a.Username));
        Catalog.Use(a);
        if (a == null) { ShowLogin(null); return; }
        nav.Visibility = Visibility.Visible;
        search.IsEnabled = true;
        Grid.SetColumn(hostGrid, 1); Grid.SetColumnSpan(hostGrid, 1);
        Sync.Kick(800);
        Sync.StartPolling();
        if (!Store.Data.SyncIntroShown)
        {
            Store.Data.SyncIntroShown = true; Store.Save();
            Dispatcher.BeginInvoke(new Action(() =>
            {
                if (MessageBox.Show(this, "صارت المزامنة مباشرة بين كل أجهزتك: أي حذف أو إضافة أو مشاهدة ينتقل فوراً.\nتزامن الحين عشان ينتقل سجل المشاهدة القديم للنظام الجديد؟", "مزامنة مباشرة", MessageBoxButton.YesNo) == MessageBoxResult.Yes)
                { Store.Data.SyncOn = true; Sync.Kick(0); }
            }), DispatcherPriority.Background);
        }
        // نسخن القوائم بالخلفية عشان الأقسام تفتح فوراً
        _ = Catalog.Live(); _ = Catalog.Movies(); _ = Catalog.Series();
        section = "";
        Go("home");
        if (BackupUi.Pending != null) { var b = BackupUi.Pending; BackupUi.Pending = null; Dispatcher.BeginInvoke(new Action(() => { BackupUi.Restore(this, b, false); Rebuild(); }), DispatcherPriority.Background); }
    }

    /// <summary>بعد تبديل الفاتح/الليلي: الصفحات تنبني من جديد (والقسم نفسه يبقى مفتوح)</summary>
    void Rebuild()
    {
        if (Store.Current == null) { ShowLogin(null); return; }
        var keep = section;
        current?.Hidden(); current = null;
        stack.Clear(); sections.Clear();
        section = "";
        Go(string.IsNullOrEmpty(keep) ? "home" : keep);
    }

    /// <summary>تسجيل دخول: حساب جديد (edit=null) أو تعديل حساب موجود</summary>
    public void ShowLogin(Account edit, bool adding = false)
    {
        var first = Store.Current == null;
        var lp = new LoginPage(edit, adding || edit != null);
        if (first) { nav.Visibility = Visibility.Collapsed; search.IsEnabled = false; Grid.SetColumn(hostGrid, 0); Grid.SetColumnSpan(hostGrid, 2); }
        if (!first && current != null) { stack.Push(current); }
        Show(lp);
    }

    public void LoginDone(Account a)
    {
        Store.AddAccount(a);
        Store.Data.CurrentId = a.Id; Store.Save();
        Start();
    }

    public void SwitchAccount(Account a)
    {
        Store.Data.CurrentId = a.Id; Store.Save();
        Start();
    }

    View Section(string key)
    {
        if (sections.TryGetValue(key, out var v)) return v;
        v = key switch
        {
            "live" => new LivePage(),
            "movies" => new HomePage("movies"),
            "series" => new HomePage("series"),
            "favorites" => new FavoritesPage(),
            "history" => new HistoryPage(),
            "downloads" => new DownloadsPage(),
            "settings" => new SettingsPage(),
            _ => new HomePage(),
        };
        sections[key] = v;
        return v;
    }

    public void Go(string key)
    {
        Diag.Step("Go " + key);
        stack.Clear();
        section = key;
        if (navBtn.TryGetValue(key, out var rb)) { if (rb.IsChecked != true) rb.IsChecked = true; }
        else foreach (var b in navBtn.Values) b.IsChecked = false;
        Show(Section(key));
    }

    public void Push(View v)
    {
        if (current != null) stack.Push(current);
        Show(v);
    }

    public void Back()
    {
        if (stack.Count == 0)
        {
            if (current is SearchPage) { search.Text = ""; Keyboard.Focus(host); Go(section); }
            return;
        }
        var v = stack.Pop();
        Show(v);
    }

    void Show(View v)
    {
        if (current == v) { v.Shown(); return; }
        try { current?.Hidden(); } catch (Exception e) { ShowError(e); }
        current = v;
        host.Content = v;
        U.FadeIn(v, 160);
        try { v.Shown(); Diag.Step("Shown " + v.GetType().Name); } catch (Exception e) { Diag.Error("Shown", e); ShowError(e); }
        backBtn.Visibility = stack.Count > 0 && v is not LoginPage ? Visibility.Visible : Visibility.Collapsed;
    }

    public void OpenLive(Channel c)
    {
        Go("live");
        ((LivePage)Section("live")).Select(c);
    }

    public void ResumeLivePreview()
    {
        if (current is LivePage lp) lp.Resume();
    }

    public void OpenSearch(string q, bool focus = true)
    {
        if (Store.Current == null) return;
        if (q != null && search.Text != q) search.Text = q;
        if (!sections.TryGetValue("search", out var sp)) sections["search"] = sp = new SearchPage();
        if (current != sp) Push(sp);
        ((SearchPage)sp).Query(search.Text);
        if (focus) { search.Focus(); search.SelectAll(); }
    }

    void OnKey(object s, KeyEventArgs e)
    {
        var typing = Keyboard.FocusedElement is TextBox || Keyboard.FocusedElement is PasswordBox;
        if ((e.Key == Key.K || e.Key == Key.F) && Keyboard.Modifiers == ModifierKeys.Control && search.IsEnabled) { OpenSearch(null); e.Handled = true; return; }
        if ((e.SystemKey == Key.Left && Keyboard.Modifiers == ModifierKeys.Alt) || (e.Key == Key.Back && !typing) || (e.Key == Key.Escape && !typing && stack.Count > 0))
        { Back(); e.Handled = true; return; }
        if (!typing && Keyboard.Modifiers == ModifierKeys.Control && Store.Current != null)
        {
            var i = e.Key - Key.D1;
            if (i >= 0 && i < Order.Length) { Go(Order[i].key); e.Handled = true; }
        }
    }
}
