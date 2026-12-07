using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Shell;
using System.Windows.Threading;
using Urrox.Pages;
using Urrox.Services;
using Urrox.Ui;

namespace Urrox;

/// <summary>النافذة الرئيسية: شريط عنوان خاص + بحث بالنص + القائمة الجانبية يمين + الصفحات</summary>
public class MainWindow : Window
{
    readonly Grid root = new();
    readonly ContentControl host = new() { Focusable = false };
    readonly Border nav;
    readonly StackPanel navItems = new();
    readonly Dictionary<string, RadioButton> navBtn = new();
    readonly Dictionary<string, View> sections = new();
    readonly Stack<View> stack = new();
    readonly TextBox search = new() { Width = 420 };
    readonly TextBlock searchHint = U.T("ابحث عن فيلم، مسلسل أو قناة", 14, U.Muted);
    readonly Button backBtn;
    readonly TextBlock accName = U.T("", 13, null, FontWeights.SemiBold);
    readonly TextBlock accSub = U.T("", 11, U.Muted);
    View current;
    string section = "home";
    readonly DispatcherTimer searchDebounce = new() { Interval = TimeSpan.FromMilliseconds(260) };

    public MainWindow()
    {
        Title = "URROX Player";
        Width = 1360; Height = 860; MinWidth = 980; MinHeight = 620;
        WindowStartupLocation = WindowStartupLocation.CenterScreen;
        Background = (Brush)Application.Current.Resources["Bg"];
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
        root.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(232) });
        root.ColumnDefinitions.Add(new ColumnDefinition());

        // ── شريط العنوان
        var bar = new Grid { Background = (Brush)Application.Current.Resources["Chrome"] };
        Grid.SetColumnSpan(bar, 2);
        bar.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(232) });
        bar.ColumnDefinitions.Add(new ColumnDefinition());
        bar.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var brand = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(14, 0, 0, 0) };
        backBtn = U.Btn(U.I("", 14), "Ghost", (_, _) => Back(), "رجوع (Alt+←)");
        backBtn.MinHeight = 32; backBtn.Width = 36; backBtn.Padding = new Thickness(0);
        backBtn.FlowDirection = FlowDirection.RightToLeft;
        WindowChrome.SetIsHitTestVisibleInChrome(backBtn, true);
        brand.Children.Add(backBtn);
        var logo = new Border { Width = 22, Height = 22, CornerRadius = new CornerRadius(5), Background = Brushes.White, Margin = new Thickness(8, 0, 0, 0),
            Child = new TextBlock { Text = "U", FontWeight = FontWeights.Black, FontSize = 13, Foreground = Brushes.Black, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center } };
        brand.Children.Add(logo);
        var bt = U.T("URROX Player", 13, U.Text2, FontWeights.SemiBold); bt.Margin = new Thickness(10, 0, 0, 0); bt.VerticalAlignment = VerticalAlignment.Center;
        brand.Children.Add(bt);
        bar.Children.Add(brand);

        var sg = new Grid { HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
        search.Padding = new Thickness(34, 0, 60, 0); search.MinHeight = 32;
        WindowChrome.SetIsHitTestVisibleInChrome(search, true);
        sg.Children.Add(search);
        var mag = U.I("", 13, U.Muted); mag.HorizontalAlignment = HorizontalAlignment.Left; mag.Margin = new Thickness(12, 0, 0, 0); mag.IsHitTestVisible = false;
        sg.Children.Add(mag);
        searchHint.Margin = new Thickness(36, 0, 0, 0); searchHint.VerticalAlignment = VerticalAlignment.Center; searchHint.IsHitTestVisible = false;
        sg.Children.Add(searchHint);
        var kbd = new Border { Background = U.B("#14FFFFFF"), CornerRadius = new CornerRadius(4), Padding = new Thickness(6, 1, 6, 1), HorizontalAlignment = HorizontalAlignment.Right, Margin = new Thickness(0, 0, 8, 0), VerticalAlignment = VerticalAlignment.Center, IsHitTestVisible = false,
            Child = new TextBlock { Text = "Ctrl K", FontSize = 11, Foreground = U.Muted, FlowDirection = FlowDirection.LeftToRight } };
        sg.Children.Add(kbd);
        Grid.SetColumn(sg, 1);
        bar.Children.Add(sg);
        search.TextChanged += (_, _) => { searchHint.Visibility = search.Text.Length > 0 ? Visibility.Collapsed : Visibility.Visible; searchDebounce.Stop(); searchDebounce.Start(); };
        searchDebounce.Tick += (_, _) => { searchDebounce.Stop(); if (search.IsKeyboardFocused || search.Text.Length > 0) OpenSearch(search.Text, false); };
        search.GotKeyboardFocus += (_, _) => { if (search.Text.Length == 0 && Store.Current != null) OpenSearch("", false); };
        search.KeyDown += (_, e) =>
        {
            if (e.Key == Key.Escape) { search.Text = ""; Keyboard.Focus(host); if (current is SearchPage) Back(); e.Handled = true; }
            if (e.Key == Key.Enter) { Store.AddRecentSearch(search.Text); e.Handled = true; }
        };

        var caps = new StackPanel { Orientation = Orientation.Horizontal, FlowDirection = FlowDirection.LeftToRight };
        caps.Children.Add(Cap("", () => WindowState = WindowState.Minimized));
        var max = Cap("", () => WindowState = WindowState == WindowState.Maximized ? WindowState.Normal : WindowState.Maximized);
        caps.Children.Add(max);
        var close = Cap("", Close);
        close.MouseEnter += (_, _) => close.Background = U.B("#FFC42B1C");
        close.MouseLeave += (_, _) => close.Background = Brushes.Transparent;
        caps.Children.Add(close);
        Grid.SetColumn(caps, 2);
        bar.Children.Add(caps);
        StateChanged += (_, _) =>
        {
            ((TextBlock)max.Content).Text = WindowState == WindowState.Maximized ? "" : "";
            root.Margin = WindowState == WindowState.Maximized ? new Thickness(7) : new Thickness(0);
        };
        root.Children.Add(bar);

        // ── القائمة الجانبية
        nav = new Border { Background = (Brush)Application.Current.Resources["Chrome"], BorderBrush = U.Line, BorderThickness = new Thickness(0, 0, 1, 0) };
        Grid.SetRow(nav, 1);
        var navDock = new DockPanel { Margin = new Thickness(10, 8, 10, 10) };
        var acc = BuildAccount();
        DockPanel.SetDock(acc, Dock.Bottom);
        navDock.Children.Add(acc);
        AddNav("home", "", "الرئيسية");
        AddNav("live", "", "مباشر");
        AddNav("movies", "", "أفلام");
        AddNav("series", "", "مسلسلات", "");
        navItems.Children.Add(new Border { Height = 1, Background = U.Line, Margin = new Thickness(10, 10, 10, 10) });
        AddNav("favorites", "", "المفضلة");
        AddNav("history", "", "السجل");
        AddNav("settings", "", "الإعدادات");
        navDock.Children.Add(navItems);
        nav.Child = navDock;
        root.Children.Add(nav);

        Grid.SetRow(host, 1); Grid.SetColumn(host, 1);
        root.Children.Add(host);
        Content = root;

        PreviewKeyDown += OnKey;
        MouseDown += (_, e) => { if (e.ChangedButton == MouseButton.XButton1) { Back(); e.Handled = true; } };
        Store.Changed += () => Dispatcher.BeginInvoke(new Action(UpdateAccount));
        Sync.Synced += () => Dispatcher.BeginInvoke(new Action(() => { if (current is HomePage h) h.Shown(); }));
        Loaded += (_, _) => Start();
        Closing += (_, _) => { current?.Hidden(); Player.PlayerWindow.CloseAll(); };
    }

    Button Cap(string glyph, Action a)
    {
        var b = new Button { Style = (Style)Application.Current.Resources["Bare"], Width = 46, Height = 44, Background = Brushes.Transparent,
            Content = new TextBlock { Text = glyph, FontFamily = U.Icons, FontSize = 10, Foreground = Brushes.White, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center } };
        b.Template = BareSquare();
        b.Click += (_, _) => a();
        b.MouseEnter += (_, _) => { if (b.Background is SolidColorBrush s && s.Color.R == 0xC4) return; b.Background = U.B("#14FFFFFF"); };
        b.MouseLeave += (_, _) => b.Background = Brushes.Transparent;
        WindowChrome.SetIsHitTestVisibleInChrome(b, true);
        return b;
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

    void AddNav(string key, string glyph, string text, string glyphOverride = null)
    {
        var rb = new RadioButton { Style = (Style)Application.Current.Resources["Nav"], GroupName = "nav", Content = U.IconText(glyphOverride ?? glyph, text) };
        rb.Checked += (_, _) => { if (section != key || stack.Count > 0 || current == null || current is SearchPage) Go(key); };
        navBtn[key] = rb;
        navItems.Children.Add(rb);
    }

    FrameworkElement BuildAccount()
    {
        var b = new Button { Style = (Style)Application.Current.Resources["Ghost"], HorizontalContentAlignment = HorizontalAlignment.Stretch, Padding = new Thickness(8), MinHeight = 52 };
        var g = new DockPanel { LastChildFill = true };
        var av = new Border { Width = 34, Height = 34, CornerRadius = new CornerRadius(17), Background = U.B("#33FFFFFF"), Child = U.I("", 15) };
        ((TextBlock)av.Child).HorizontalAlignment = HorizontalAlignment.Center;
        g.Children.Add(av);
        var tx = new StackPanel { Margin = new Thickness(10, 0, 0, 0), VerticalAlignment = VerticalAlignment.Center };
        tx.Children.Add(accName); tx.Children.Add(accSub);
        g.Children.Add(tx);
        b.Content = g;
        b.Click += (_, _) => AccountMenu(b);
        UpdateAccount();
        return b;
    }

    void UpdateAccount()
    {
        var a = Store.Current;
        accName.Text = a == null ? "بدون حساب" : (string.IsNullOrEmpty(a.Name) ? a.Username : a.Name);
        try { accSub.Text = a == null ? "" : new Uri(Xtream.NormalizeServer(a.Server)).Host; } catch { accSub.Text = a?.Server ?? ""; }
    }

    void AccountMenu(FrameworkElement anchor)
    {
        var m = new ContextMenu { PlacementTarget = anchor, Placement = PlacementMode.Top };
        foreach (var a in Store.Data.Accounts)
        {
            var acc = a;
            var it = new MenuItem { Header = (string.IsNullOrEmpty(a.Name) ? a.Username : a.Name), IsCheckable = true, IsChecked = a.Id == Store.Current?.Id };
            it.Click += (_, _) => SwitchAccount(acc);
            m.Items.Add(it);
        }
        m.Items.Add(new Separator());
        var add = new MenuItem { Header = "إضافة حساب" };
        add.Click += (_, _) => ShowLogin(true);
        m.Items.Add(add);
        var refresh = new MenuItem { Header = "تحديث القوائم من السيرفر" };
        refresh.Click += (_, _) => { Catalog.Refresh(); sections.Clear(); Go(section); };
        m.Items.Add(refresh);
        if (Store.Current != null)
        {
            var rm = new MenuItem { Header = "تسجيل خروج من هذا الحساب" };
            rm.Click += (_, _) =>
            {
                if (MessageBox.Show(this, "تبي تحذف الحساب من هذا الجهاز؟", "URROX", MessageBoxButton.YesNo) != MessageBoxResult.Yes) return;
                Store.RemoveAccount(Store.Current);
                Start();
            };
            m.Items.Add(rm);
        }
        m.IsOpen = true;
    }

    public void SwitchAccount(Account a)
    {
        Store.Data.CurrentId = a.Id; Store.Save();
        Start();
    }

    /// <summary>بداية التطبيق أو بعد تغيير الحساب</summary>
    public void Start()
    {
        current?.Hidden(); current = null;
        stack.Clear(); sections.Clear();
        var a = Store.Current;
        Catalog.Use(a);
        UpdateAccount();
        if (a == null) { ShowLogin(false); return; }
        nav.Visibility = Visibility.Visible;
        search.IsEnabled = true;
        Sync.Kick(800);
        // نسخن القوائم بالخلفية عشان الأقسام تفتح فوراً
        _ = Catalog.Live(); _ = Catalog.Movies(); _ = Catalog.Series();
        section = "";
        navBtn["home"].IsChecked = false;
        navBtn["home"].IsChecked = true;
        if (current == null) Go("home");
    }

    void ShowLogin(bool adding)
    {
        current?.Hidden();
        stack.Clear();
        var lp = new LoginPage(adding);
        if (!adding) { nav.Visibility = Visibility.Collapsed; search.IsEnabled = false; }
        Grid.SetColumn(host, adding ? 1 : 0); Grid.SetColumnSpan(host, adding ? 1 : 2);
        if (adding && current != null) stack.Push(current);
        Show(lp);
    }

    public void LoginDone(Account a)
    {
        Grid.SetColumn(host, 1); Grid.SetColumnSpan(host, 1);
        Store.AddAccount(a);
        Store.Data.CurrentId = a.Id; Store.Save();
        Start();
    }

    View Section(string key)
    {
        if (sections.TryGetValue(key, out var v)) return v;
        v = key switch
        {
            "live" => new LivePage(),
            "movies" => new LibraryPage(false),
            "series" => new LibraryPage(true),
            "favorites" => new FavoritesPage(),
            "history" => new HistoryPage(),
            "settings" => new SettingsPage(),
            _ => new HomePage(),
        };
        sections[key] = v;
        return v;
    }

    public void Go(string key)
    {
        stack.Clear();
        section = key;
        if (navBtn.TryGetValue(key, out var rb) && rb.IsChecked != true) rb.IsChecked = true;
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
            if (current is SearchPage) { search.Text = ""; Go(section); }
            return;
        }
        var v = stack.Pop();
        if (v is LoginPage) { Back(); return; }
        Grid.SetColumn(host, 1); Grid.SetColumnSpan(host, 1);
        Show(v);
    }

    void Show(View v)
    {
        if (current == v) { v.Shown(); return; }
        current?.Hidden();
        current = v;
        host.Content = v;
        U.FadeIn(v, 160);
        v.Shown();
        backBtn.Visibility = stack.Count > 0 || v is SearchPage ? Visibility.Visible : Visibility.Hidden;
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
        if (e.Key == Key.K && Keyboard.Modifiers == ModifierKeys.Control) { search.Focus(); search.SelectAll(); e.Handled = true; return; }
        if (e.Key == Key.F && Keyboard.Modifiers == ModifierKeys.Control) { search.Focus(); search.SelectAll(); e.Handled = true; return; }
        if ((e.SystemKey == Key.Left && Keyboard.Modifiers == ModifierKeys.Alt) || (e.Key == Key.Back && !typing) || (e.Key == Key.Escape && !typing && stack.Count > 0))
        { Back(); e.Handled = true; return; }
        if (!typing && Keyboard.Modifiers == ModifierKeys.Control)
        {
            var k = e.Key switch { Key.D1 => "home", Key.D2 => "live", Key.D3 => "movies", Key.D4 => "series", Key.D5 => "favorites", _ => null };
            if (k != null) { Go(k); e.Handled = true; }
        }
    }
}
