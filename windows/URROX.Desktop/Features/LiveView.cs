using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using Urrox.Services;
using Urrox.Shell;
using Urrox.Ui;

namespace Urrox.Features;

/// <summary>
/// Live TV: categories │ channels (virtualized, searchable, numbers, logos, now + progress, favorites) │ channel info
/// (now/next, description, Watch, Guide). Browsing never opens a stream — nothing plays until Watch.
/// </summary>
public class LiveView : View
{
    List<Channel> all = new();
    List<Category> cats = new();
    string cat = "all";
    readonly ListBox catList = new();
    readonly ListBox chList = new();
    readonly TextBox search = new();
    readonly Border infoPane = new();
    Channel selected;
    List<Channel> shown = new();

    public LiveView()
    {
        ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(250) });
        ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1.25, GridUnitType.Star) });
        ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star), MinWidth = 320 });

        // categories
        var left = new DockPanel { Margin = new Thickness(28, 28, 8, 0) };
        var h = Ds.T(Loc.T("Live TV"), Ds.PageTitle, "Text", FontWeights.Bold, true); h.Margin = new Thickness(6, 0, 0, 18);
        DockPanel.SetDock(h, Dock.Top); left.Children.Add(h);
        StyleList(catList);
        catList.SelectionChanged += (_, _) => { if (catList.SelectedItem is ListBoxItem i && i.Tag is string k && k != cat) { cat = k; Filter(); } };
        left.Children.Add(catList);
        Children.Add(left);

        // channels
        var mid = new DockPanel { Margin = new Thickness(8, 28, 8, 0) };
        search.Style = Ds.S("Field"); search.Tag = Loc.T("Search channels");
        search.Margin = new Thickness(0, 4, 0, 14);
        search.TextChanged += (_, _) => Debounce();
        DockPanel.SetDock(search, Dock.Top); mid.Children.Add(search);
        StyleList(chList);
        VirtualizingPanel.SetIsVirtualizing(chList, true);
        VirtualizingPanel.SetVirtualizationMode(chList, VirtualizationMode.Recycling);
        chList.ItemTemplate = new DataTemplate { VisualTree = new FrameworkElementFactory(typeof(ChannelRow)) };
        chList.SelectionChanged += (_, _) => { if (chList.SelectedItem is Channel c) Select(c); };
        chList.MouseDoubleClick += (_, _) => { if (selected != null) Watch(selected); };
        chList.KeyDown += (_, e) => { if (e.Key == Key.Enter && selected != null) { Watch(selected); e.Handled = true; } };
        mid.Children.Add(chList);
        Grid.SetColumn(mid, 1); Children.Add(mid);

        // info
        infoPane.Margin = new Thickness(8, 28, 28, 28);
        Grid.SetColumn(infoPane, 2); Children.Add(infoPane);

        Guide.Loaded += OnGuide;
        Load();
    }

    static void StyleList(ListBox l)
    {
        l.Background = Brushes.Transparent; l.BorderThickness = new Thickness(0);
        l.ItemContainerStyle = Ds.S("BareItem");
        l.HorizontalContentAlignment = HorizontalAlignment.Stretch;
        ScrollViewer.SetHorizontalScrollBarVisibility(l, ScrollBarVisibility.Disabled);
        VirtualizingPanel.SetScrollUnit(l, ScrollUnit.Pixel);
    }

    async void Load()
    {
        all = await Catalog.Live();
        cats = await Catalog.LiveCats();
        catList.Items.Clear();
        void Add(string key, string text, int n)
        {
            var row = new Grid { Height = 40 };
            row.ColumnDefinitions.Add(new ColumnDefinition());
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            var t = Ds.T(text, 14); t.VerticalAlignment = VerticalAlignment.Center; t.Margin = new Thickness(12, 0, 8, 0);
            row.Children.Add(t);
            if (n >= 0) { var c = Ds.T(n.ToString(), 12, "Muted"); c.VerticalAlignment = VerticalAlignment.Center; c.Margin = new Thickness(0, 0, 12, 0); Grid.SetColumn(c, 1); row.Children.Add(c); }
            var item = new ListBoxItem { Content = row, Tag = key, Cursor = Cursors.Hand };
            item.Style = SelStyle();
            catList.Items.Add(item);
        }
        Add("all", Loc.T("All"), all.Count);
        Add("fav", Loc.T("Favorites"), Store.Favs("live").Count);
        Add("recent", Loc.T("History"), -1);
        var counts = all.GroupBy(c => c.CategoryId ?? "").ToDictionary(g => g.Key, g => g.Count());
        foreach (var c in cats) if (counts.TryGetValue(c.Id ?? "", out var n)) Add("c:" + c.Id, c.Name, n);
        catList.SelectedIndex = 0;
        Filter();
    }

    /// <summary>Selected row: soft fill (same language as the sidebar)</summary>
    static Style SelStyle()
    {
        var s = new Style(typeof(ListBoxItem));
        var t = new ControlTemplate(typeof(ListBoxItem));
        var b = new FrameworkElementFactory(typeof(Border), "b");
        b.SetValue(Border.CornerRadiusProperty, new CornerRadius(9));
        b.SetValue(Border.BackgroundProperty, Brushes.Transparent);
        b.SetValue(MarginProperty, new Thickness(0, 0, 0, 3));
        b.AppendChild(new FrameworkElementFactory(typeof(ContentPresenter)));
        t.VisualTree = b;
        var sel = new Trigger { Property = ListBoxItem.IsSelectedProperty, Value = true };
        sel.Setters.Add(new Setter(Border.BackgroundProperty, Theme.B("AccentSoft"), "b"));
        var hov = new Trigger { Property = IsMouseOverProperty, Value = true };
        hov.Setters.Add(new Setter(Border.BackgroundProperty, Theme.B("Hover"), "b"));
        t.Triggers.Add(hov); t.Triggers.Add(sel);
        s.Setters.Add(new Setter(Control.TemplateProperty, t));
        s.Setters.Add(new Setter(FocusVisualStyleProperty, null));
        s.Setters.Add(new Setter(Control.ForegroundProperty, Theme.B("Text")));
        return s;
    }

    System.Windows.Threading.DispatcherTimer deb;
    void Debounce()
    {
        deb ??= new System.Windows.Threading.DispatcherTimer { Interval = TimeSpan.FromMilliseconds(180) };
        deb.Stop(); deb.Tick -= DebTick; deb.Tick += DebTick; deb.Start();
    }
    void DebTick(object s, EventArgs e) { deb.Stop(); Filter(); }

    void Filter()
    {
        IEnumerable<Channel> src = cat switch
        {
            "fav" => Store.Favs("live").Select(id => all.FirstOrDefault(c => c.Id == id)).Where(c => c != null),
            "recent" => Store.History.Where(h => h.Type == "live").Select(h => all.FirstOrDefault(c => c.Key == h.Key)).Where(c => c != null),
            "all" => all,
            _ => all.Where(c => "c:" + c.CategoryId == cat),
        };
        var q = search.Text.Trim();
        if (q.Length > 0)
        {
            var words = SearchNorm.Words(q);
            var num = int.TryParse(q, out var n) ? n : -1;
            src = src.Where(c => c.Num == num || SearchNorm.Match(Catalog.N(c.Name), words));
        }
        shown = src.ToList();
        chList.ItemsSource = shown;
        if (selected == null || !shown.Contains(selected)) { if (shown.Count > 0) chList.SelectedIndex = 0; else Info(null); }
    }

    void Select(Channel c) { selected = c; Info(c); }

    void Info(Channel c)
    {
        if (c == null) { infoPane.Child = Ds.Empty(G.Live, Loc.T("Nothing here yet")); return; }
        var p = new StackPanel();
        var logoBox = new Grid { Height = 150 };
        var bg = new Border { CornerRadius = new CornerRadius(16), BorderThickness = new Thickness(1) };
        bg.SetResourceReference(Border.BackgroundProperty, "Card"); bg.SetResourceReference(Border.BorderBrushProperty, "Stroke");
        logoBox.Children.Add(bg);
        var logo = Img.New(Stretch.Uniform); logo.Margin = new Thickness(40, 24, 40, 24);
        Img.Set(logo, c.Logo, 360);
        logoBox.Children.Add(logo);
        p.Children.Add(logoBox);
        var nm = Ds.T(c.Name, 22, "Text", FontWeights.Bold, true); nm.Margin = new Thickness(0, 18, 0, 2); nm.TextWrapping = TextWrapping.Wrap;
        p.Children.Add(nm);
        if (c.Num > 0) p.Children.Add(Ds.T(Loc.F("Channel {0}", c.Num), 13, "Muted"));

        var progs = Guide.Programs(c, DateTime.Now.AddMinutes(-1), DateTime.Now.AddHours(8));
        if (progs.Count == 0)
        {
            var t = Ds.T(Loc.T("No program information"), 13.5, "Text2"); t.Margin = new Thickness(0, 18, 0, 0);
            p.Children.Add(t);
        }
        else
        {
            var now = progs[0];
            var lbl = Ds.T(Loc.T("Now").ToUpperInvariant(), 11.5, "Accent", FontWeights.Bold); lbl.Margin = new Thickness(0, 22, 0, 4);
            p.Children.Add(lbl);
            p.Children.Add(Ds.Wrap(Ds.T(now.Title, 16, "Text", FontWeights.SemiBold)));
            p.Children.Add(Ds.T($"{now.Start:HH:mm} – {now.End:HH:mm}", 12.5, "Muted"));
            var pr = Ds.Progress((DateTime.Now - now.Start).TotalSeconds / Math.Max(1, (now.End - now.Start).TotalSeconds), 4, false); pr.Margin = new Thickness(0, 8, 0, 8);
            p.Children.Add(pr);
            if (!string.IsNullOrWhiteSpace(now.Desc)) p.Children.Add(Ds.Wrap(Ds.T(now.Desc, 13.5, "Text2"), 4));
            if (progs.Count > 1)
            {
                var nx = Ds.T(Loc.T("Up next").ToUpperInvariant(), 11.5, "Muted", FontWeights.Bold); nx.Margin = new Thickness(0, 18, 0, 6);
                p.Children.Add(nx);
                foreach (var x in progs.Skip(1).Take(4))
                {
                    var row = Ds.T($"{x.Start:HH:mm}   {x.Title}", 13.5, "Text2"); row.Margin = new Thickness(0, 2, 0, 2);
                    p.Children.Add(row);
                }
            }
        }
        var acts = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(0, 24, 0, 0) };
        var watch = Ds.Capsule(G.PlaySmall, Loc.T("Watch"), () => Watch(c));
        watch.Height = 44; watch.FontSize = 15;
        acts.Children.Add(watch);
        var fav = Store.IsFav("live", c.Id);
        var fb = Ds.Btn(Ds.I(fav ? G.HeartFill : G.Heart, 16, fav ? "Accent" : "Text"), "Soft", () => { Store.ToggleFav("live", c.Id); Info(c); }, Loc.T(fav ? "Remove from favorites" : "Add to favorites"));
        fb.Margin = new Thickness(10, 0, 0, 0);
        acts.Children.Add(fb);
        var gb = Ds.Btn(Ds.IconText(G.Guide, Loc.T("Guide")), "Soft", () => MainWindow.Current.Push(new GuideView(shown.Count > 0 ? shown : all)), Loc.T("Guide"));
        gb.Margin = new Thickness(10, 0, 0, 0);
        acts.Children.Add(gb);
        p.Children.Add(acts);
        infoPane.Child = new ScrollViewer { Content = p, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
    }

    void Watch(Channel c) => Play.Live(c, shown.Count > 0 ? shown : all);

    void OnGuide() { if (selected != null) Info(selected); chList.Items.Refresh(); }
    public override void OnClosed() => Guide.Loaded -= OnGuide;
}

/// <summary>Channel row (recycled): number, logo, name, now playing + progress</summary>
public class ChannelRow : Border
{
    readonly Image logo = Img.New(Stretch.Uniform);
    readonly TextBlock num = Ds.T("", 12.5, "Muted"), name = Ds.T("", 14.5, "Text", FontWeights.SemiBold), now = Ds.T("", 12.5, "Text2");
    readonly Grid prog = new() { Height = 3 };

    public ChannelRow()
    {
        Height = 62; CornerRadius = new CornerRadius(10); Padding = new Thickness(10, 0, 12, 0); Margin = new Thickness(0, 0, 0, 2);
        Cursor = Cursors.Hand;
        var g = new Grid();
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(38) });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(64) });
        g.ColumnDefinitions.Add(new ColumnDefinition());
        num.VerticalAlignment = VerticalAlignment.Center;
        g.Children.Add(num);
        var lb = new Border { CornerRadius = new CornerRadius(8), Width = 52, Height = 40, Padding = new Thickness(5) };
        lb.SetResourceReference(BackgroundProperty, "Card");
        lb.Child = logo;
        Grid.SetColumn(lb, 1); g.Children.Add(lb);
        var col = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
        col.Children.Add(name); col.Children.Add(now);
        prog.Margin = new Thickness(0, 5, 40, 0);
        col.Children.Add(prog);
        Grid.SetColumn(col, 2); g.Children.Add(col);
        Child = g;
        Background = Brushes.Transparent;
        MouseEnter += (_, _) => SetResourceReference(BackgroundProperty, "Hover");
        MouseLeave += (_, _) => Background = Brushes.Transparent;
        DataContextChanged += (_, _) => Bind(DataContext as Channel);
    }

    void Bind(Channel c)
    {
        if (c == null) return;
        num.Text = c.Num > 0 ? c.Num.ToString() : "";
        name.Text = c.Name;
        Img.Set(logo, c.Logo, 120, false);
        var n = Guide.Now(c);
        now.Text = n?.t ?? "";
        now.Visibility = n == null ? Visibility.Collapsed : Visibility.Visible;
        prog.Children.Clear();
        if (n is { } x) prog.Children.Add(Ds.Progress((DateTime.Now - x.s).TotalSeconds / Math.Max(1, (x.e - x.s).TotalSeconds), 3, false));
    }
}
