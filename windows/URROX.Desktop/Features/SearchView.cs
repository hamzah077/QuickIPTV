using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using Urrox.Services;
using Urrox.Shell;
using Urrox.Ui;

namespace Urrox.Features;

/// <summary>Local search index over the downloaded library (built once in the background, no server requests).</summary>
public static class SearchIndex
{
    public record Entry(string Norm, string[] Tokens, string Kind, Vod Vod, Channel Channel);
    static Task<List<Entry>> built;
    static Account forAccount;

    public static Task<List<Entry>> Get()
    {
        if (built != null && forAccount == Store.Current) return built;
        forAccount = Store.Current;
        return built = Task.Run(async () =>
        {
            var list = new List<Entry>();
            foreach (var v in await Catalog.Movies()) { var n = Catalog.N(v.Name); list.Add(new(n, n.Split(' '), "movie", v, null)); }
            foreach (var v in await Catalog.Series()) { var n = Catalog.N(v.Name); list.Add(new(n, n.Split(' '), "series", v, null)); }
            foreach (var c in await Catalog.Live()) { var n = Catalog.N(c.Name); list.Add(new(n, n.Split(' '), "live", null, c)); }
            return list;
        });
    }

    public static void Reset() => built = null;

    /// <summary>Ranked: whole-name prefix → a word starts with the query → contains; numbers match channel numbers;
    /// with few hits, one-letter typos in words of 4+ letters are tolerated.</summary>
    public static List<Entry> Query(List<Entry> idx, string q, CancellationToken ct, int max = 60)
    {
        var words = SearchNorm.Words(q);
        if (words.Length == 0) return new();
        var nq = string.Join(' ', words);
        int.TryParse(q.Trim(), out var num);
        var scored = new List<(Entry e, int s)>();
        foreach (var e in idx)
        {
            if (ct.IsCancellationRequested) return new();
            int s;
            if (num > 0 && e.Channel?.Num == num) s = 0;
            else if (e.Norm.StartsWith(nq, StringComparison.Ordinal)) s = 1;
            else if (SearchNorm.Match(e.Norm, words)) s = words.All(w => e.Tokens.Any(t => t.StartsWith(w, StringComparison.Ordinal))) ? 2 : 3;
            else continue;
            scored.Add((e, s * 1000 + Math.Min(999, e.Norm.Length)));
        }
        if (scored.Count < 5 && words.Any(w => w.Length >= 4))
        {
            foreach (var e in idx)
            {
                if (ct.IsCancellationRequested) return new();
                if (scored.Any(x => x.e == e)) continue;
                if (words.All(w => e.Tokens.Any(t => t.StartsWith(w, StringComparison.Ordinal) || w.Length >= 4 && Near(t, w))))
                    scored.Add((e, 4000 + Math.Min(999, e.Norm.Length)));
                if (scored.Count > max) break;
            }
        }
        return scored.OrderBy(x => x.s).Take(max).Select(x => x.e).ToList();
    }

    /// <summary>Edit distance ≤ 1 (prefix-aware)</summary>
    static bool Near(string token, string w)
    {
        var t = token.Length > w.Length + 1 ? token[..(w.Length + 1)] : token;
        if (Math.Abs(t.Length - w.Length) > 1) return false;
        int i = 0, j = 0, d = 0;
        while (i < t.Length && j < w.Length)
        {
            if (t[i] == w[j]) { i++; j++; continue; }
            if (++d > 1) return false;
            if (t.Length > w.Length) i++; else if (w.Length > t.Length) j++; else { i++; j++; }
        }
        return d + (t.Length - i) + (w.Length - j) <= 1 || t.StartsWith(w[..^1], StringComparison.Ordinal);
    }
}

/// <summary>
/// Apple TV–style search. At rest: large title, wide rounded field, a grid of the library's real categories, each showing
/// the poster of its most recently ADDED title (provider timestamp — not the release year), cached TMDB poster first.
/// Active (click / Ctrl+K / typing): recent searches + suggestions, instant ranked results in compact rows with ⋯.
/// </summary>
public class SearchView : View
{
    readonly TextBox box = new();
    readonly Grid body = new();
    readonly VPage browse = new();
    readonly ScrollViewer activeScroll = new() { VerticalScrollBarVisibility = ScrollBarVisibility.Auto, Visibility = Visibility.Collapsed };
    readonly StackPanel active = new();
    readonly Button closeBtn;
    CancellationTokenSource cts;
    System.Windows.Threading.DispatcherTimer deb;
    double pad = 48;

    public SearchView()
    {
        RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        RowDefinitions.Add(new RowDefinition());
        var head = new StackPanel { Margin = new Thickness(48, 30, 48, 18) };
        head.Children.Add(Ds.T(Loc.T("Search"), 40, "Text", FontWeights.Bold, true));
        var fieldRow = new Grid { Margin = new Thickness(0, 18, 0, 0), MaxWidth = 900, HorizontalAlignment = HorizontalAlignment.Left };
        fieldRow.ColumnDefinitions.Add(new ColumnDefinition());
        fieldRow.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        box.Style = Ds.S("Field"); box.Height = 52; box.FontSize = 17; box.Tag = Loc.T("Movies, series and channels");
        box.Padding = new Thickness(48, 0, 16, 0);
        System.Windows.Automation.AutomationProperties.SetName(box, Loc.T("Search"));
        var fieldGrid = new Grid();
        fieldGrid.Children.Add(box);
        var ic = Ds.I(G.Search, 17, "Text2"); ic.HorizontalAlignment = HorizontalAlignment.Left; ic.Margin = new Thickness(18, 0, 0, 0); ic.IsHitTestVisible = false;
        fieldGrid.Children.Add(ic);
        var kbd = Ds.T("Ctrl K", 12, "Muted"); kbd.HorizontalAlignment = HorizontalAlignment.Right; kbd.VerticalAlignment = VerticalAlignment.Center; kbd.Margin = new Thickness(0, 0, 16, 0); kbd.IsHitTestVisible = false;
        fieldGrid.Children.Add(kbd);
        box.TextChanged += (_, _) => kbd.Visibility = box.Text.Length == 0 ? Visibility.Visible : Visibility.Collapsed;
        fieldRow.Children.Add(fieldGrid);
        closeBtn = Ds.Btn(Ds.T(Loc.T("Cancel"), 14.5, "Text"), "Ghost", Deactivate);
        closeBtn.Margin = new Thickness(10, 0, 0, 0); closeBtn.Visibility = Visibility.Collapsed;
        Grid.SetColumn(closeBtn, 1); fieldRow.Children.Add(closeBtn);
        head.Children.Add(fieldRow);
        Children.Add(head);

        activeScroll.Content = active;
        SmoothScroll.Attach(activeScroll);
        body.Children.Add(browse);
        body.Children.Add(activeScroll);
        Grid.SetRow(body, 1); Children.Add(body);

        box.GotKeyboardFocus += (_, _) => SetActive(true);
        box.TextChanged += (_, _) => { SetActive(true); Debounce(); };
        box.PreviewKeyDown += (_, e) =>
        {
            if (e.Key == Key.Escape) { e.Handled = true; Deactivate(); }
            else if (e.Key == Key.Enter) { Store.AddRecentSearch(box.Text); e.Handled = true; }
            else if (e.Key == Key.Down) { e.Handled = true; active.Children.OfType<FrameworkElement>().FirstOrDefault()?.MoveFocus(new TraversalRequest(FocusNavigationDirection.First)); }
        };
        SizeChanged += (_, _) => { pad = ActualWidth > 1400 ? 56 : ActualWidth > 1100 ? 44 : 32; head.Margin = new Thickness(pad, 30, pad, 18); BuildBrowse(); };
        _ = SearchIndex.Get();          // warm the index in the background (local data only)
    }

    public void Activate() { Dispatcher.BeginInvoke(new Action(() => { box.Focus(); Keyboard.Focus(box); box.SelectAll(); }), System.Windows.Threading.DispatcherPriority.Input); }

    void SetActive(bool on)
    {
        var showActive = on;
        if (showActive == (activeScroll.Visibility == Visibility.Visible)) { if (on) Render(); return; }
        closeBtn.Visibility = on ? Visibility.Visible : Visibility.Collapsed;
        if (on)
        {
            activeScroll.Visibility = Visibility.Visible; activeScroll.Opacity = 0;
            Motion.Fade(activeScroll, 1, Motion.Time.Page); Motion.Fade(browse, 0, Motion.Time.Button, () => browse.Visibility = Visibility.Hidden);
            Render();
        }
        else
        {
            browse.Visibility = Visibility.Visible;
            Motion.Fade(browse, 1, Motion.Time.Page); Motion.Fade(activeScroll, 0, Motion.Time.Button, () => activeScroll.Visibility = Visibility.Collapsed);
        }
    }

    void Deactivate()
    {
        box.Text = "";
        Keyboard.ClearFocus();
        Focus();
        SetActive(false);
    }

    void Debounce()
    {
        deb ??= new System.Windows.Threading.DispatcherTimer { Interval = TimeSpan.FromMilliseconds(120) };
        deb.Stop(); deb.Tick -= Tick; deb.Tick += Tick; deb.Start();
    }
    void Tick(object s, EventArgs e) { deb.Stop(); Render(); }

    // ───────── browse grid (categories)

    async void BuildBrowse()
    {
        if (ActualWidth <= 0) return;
        var movies = await Catalog.Movies(); var series = await Catalog.Series();
        var mc = await Catalog.MovieCats(); var sc = await Catalog.SeriesCats();
        var tiles = await Task.Run(() =>
        {
            var outp = new List<(string name, List<Vod> items, bool s)>();
            void Add(List<Category> cats, List<Vod> lib, bool s)
            {
                var by = lib.GroupBy(v => v.CategoryId ?? "").ToDictionary(g => g.Key, g => g.OrderByDescending(v => v.Added).ToList());
                foreach (var c in cats) if (by.TryGetValue(c.Id ?? "", out var l) && l.Count > 0) outp.Add((c.Name, l, s));
            }
            Add(mc, movies, false); Add(sc, series, true);
            return outp;
        });
        const double gap = 18;
        var avail = ActualWidth - pad * 2;
        var cols = Math.Max(2, (int)((avail + gap) / (200 + gap)));
        var w = (avail - gap * (cols - 1)) / cols;
        var blocks = new List<Block> { new(_ => { var t = Ds.T(Loc.T("Browse categories"), Ds.Section, "Text", FontWeights.SemiBold, true); t.Margin = new Thickness(pad, 6, pad, 16); return t; }) };
        for (int i = 0; i < tiles.Count; i += cols)
        {
            var row = tiles.Skip(i).Take(cols).ToList();
            blocks.Add(new(_ =>
            {
                var p = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(pad, 0, pad, gap) };
                foreach (var t in row) { var tile = CategoryTile(t.name, t.items, t.s, w); if (p.Children.Count > 0) tile.Margin = new Thickness(gap, 0, 0, 0); p.Children.Add(tile); }
                return p;
            }));
        }
        blocks.Add(new(_ => new Border { Height = 40 }));
        browse.ItemsSource = blocks;
    }

    static Button CategoryTile(string name, List<Vod> items, bool series, double w)
    {
        var h = w * 1.25;
        var g = new Grid { Width = w, Height = h };
        var bg = new Border { CornerRadius = new CornerRadius(14) };
        bg.SetResourceReference(Border.BackgroundProperty, "Skeleton");
        g.Children.Add(bg);
        var img = Img.New(); Ds.RoundClip(img, 14);
        g.Children.Add(img);
        g.Children.Add(new Border
        {
            CornerRadius = new CornerRadius(14), IsHitTestVisible = false,
            Background = new LinearGradientBrush(new GradientStopCollection { new(Color.FromArgb(0, 0, 0, 0), 0.45), new(Color.FromArgb(0xE0, 0, 0, 0), 1) }, 90),
        });
        var t = Ds.TF(name, 17, Dk.White, FontWeights.Bold, true);
        t.TextWrapping = TextWrapping.Wrap; t.MaxHeight = 50; t.Margin = new Thickness(14, 0, 14, 14); t.VerticalAlignment = VerticalAlignment.Bottom;
        g.Children.Add(t);
        // newest added item with usable artwork: cached TMDB poster → provider poster → next newest
        g.Loaded += (_, _) =>
        {
            if (img.Source != null) return;
            var pick = items.Take(6).Select(Art.Poster).FirstOrDefault(u => !string.IsNullOrEmpty(u));
            Img.Set(img, pick, (int)(w * 1.6));
        };
        var b = Ds.Btn(g, "Plain", () => MainWindow.Current.Push(new GridView(name, items, series)), name);
        Motion.HoverLift(b, 1.03);
        return b;
    }

    // ───────── active: suggestions + results

    async void Render()
    {
        cts?.Cancel(); cts = new CancellationTokenSource();
        var ct = cts.Token;
        var q = box.Text;
        active.Children.Clear();
        active.Margin = new Thickness(pad, 0, pad, 40);
        if (q.Trim().Length == 0)
        {
            if (Store.Data.RecentSearches.Count > 0)
            {
                var hd = new Grid { Margin = new Thickness(0, 4, 0, 8), MaxWidth = 900, HorizontalAlignment = HorizontalAlignment.Left };
                hd.Children.Add(Ds.T(Loc.T("Recent searches"), 15, "Text2", FontWeights.SemiBold));
                var clr = Ds.Btn(Ds.T(Loc.T("Clear"), 13, "Text2"), "Ghost", () => { Store.Data.RecentSearches.Clear(); Store.Save(); Render(); });
                clr.HorizontalAlignment = HorizontalAlignment.Right; hd.Children.Add(clr);
                active.Children.Add(hd);
                foreach (var r in Store.Data.RecentSearches) { var rr = r; active.Children.Add(SuggestRow(G.History, rr, () => { box.Text = rr; box.CaretIndex = rr.Length; })); }
            }
            return;
        }
        var idx = await SearchIndex.Get();
        var res = await Task.Run(() => SearchIndex.Query(idx, q, ct), ct).ContinueWith(t => t.IsCompletedSuccessfully ? t.Result : new());
        if (ct.IsCancellationRequested || box.Text != q) return;
        active.Children.Clear();
        if (res.Count == 0)
        {
            var e = Ds.T(Loc.F("No results for “{0}”", q.Trim()), 16, "Text2"); e.Margin = new Thickness(0, 20, 0, 0);
            active.Children.Add(e);
            return;
        }
        // suggestions: distinct cleaned titles of the best matches
        var sugg = res.Take(5).Select(r => r.Vod != null ? Tmdb.Clean(r.Vod.Name).name : r.Channel?.Name).Where(s => !string.IsNullOrWhiteSpace(s)).Distinct().Take(4).ToList();
        if (sugg.Count > 0)
        {
            var lbl = Ds.T(Loc.T("Suggestions"), 15, "Text2", FontWeights.SemiBold); lbl.Margin = new Thickness(0, 0, 0, 6);
            active.Children.Add(lbl);
            foreach (var s in sugg) { var ss = s; active.Children.Add(SuggestRow(G.Search, ss, () => { Store.AddRecentSearch(ss); box.Text = ss; box.CaretIndex = ss.Length; })); }
        }
        var top = Ds.T(Loc.T("Top results"), 15, "Text2", FontWeights.SemiBold); top.Margin = new Thickness(0, 22, 0, 6);
        active.Children.Add(top);
        foreach (var r in res) active.Children.Add(ResultRow(r, q));
    }

    FrameworkElement SuggestRow(string glyph, string text, Action click)
    {
        var b = Ds.Btn(Ds.IconText(glyph, text, 15, "Text"), "Ghost", click, text);
        b.HorizontalAlignment = HorizontalAlignment.Left; b.Margin = new Thickness(-12, 0, 0, 0);
        return b;
    }

    FrameworkElement ResultRow(SearchIndex.Entry r, string q)
    {
        var g = new Grid { Height = 92, MaxWidth = 900 };
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(r.Channel != null ? 110 : 56) });
        g.ColumnDefinitions.Add(new ColumnDefinition());
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var art = new Border { CornerRadius = new CornerRadius(8), Width = r.Channel != null ? 96 : 52, Height = r.Channel != null ? 56 : 78, HorizontalAlignment = HorizontalAlignment.Left };
        art.SetResourceReference(Border.BackgroundProperty, "Skeleton");
        var im = Img.New(r.Channel != null ? Stretch.Uniform : Stretch.UniformToFill);
        if (r.Channel != null) im.Margin = new Thickness(8);
        Ds.RoundClip(im, 8);
        art.Child = im;
        Img.Set(im, r.Vod != null ? Art.Poster(r.Vod) : r.Channel.Logo, 160, false);
        g.Children.Add(art);
        var col = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(14, 0, 10, 0) };
        col.Children.Add(Ds.T(r.Vod?.Name ?? r.Channel.Name, 15, "Text", FontWeights.SemiBold));
        var meta = r.Kind switch
        {
            "movie" => string.Join(" · ", new[] { Loc.T("Movie"), r.Vod.Year }.Where(x => !string.IsNullOrEmpty(x))),
            "series" => string.Join(" · ", new[] { Loc.T("Series"), r.Vod.Year }.Where(x => !string.IsNullOrEmpty(x))),
            _ => Loc.T("Live TV") + (r.Channel.Num > 0 ? " · " + r.Channel.Num : ""),
        };
        col.Children.Add(Ds.T(meta, 13, "Muted"));
        Grid.SetColumn(col, 1); g.Children.Add(col);
        var more = Ds.Btn(Ds.I(G.More, 15, "Text2"), "Ghost", null, Loc.T("More"));
        more.VerticalAlignment = VerticalAlignment.Center;
        Grid.SetColumn(more, 2); g.Children.Add(more);
        var sep = new Border { Height = 1, VerticalAlignment = VerticalAlignment.Bottom, Margin = new Thickness(r.Channel != null ? 110 : 70, 0, 0, 0) };
        sep.SetResourceReference(Border.BackgroundProperty, "Stroke");
        Grid.SetColumnSpan(sep, 3); g.Children.Add(sep);

        void Open(FrameworkElement el)
        {
            Store.AddRecentSearch(q);
            if (r.Vod != null) MainWindow.Current.Push(new DetailsView(r.Vod), el);
            else Play.Live(r.Channel, new List<Channel> { r.Channel });
        }
        var b = Ds.Btn(g, "Plain", null, r.Vod?.Name ?? r.Channel.Name);
        b.Background = Brushes.Transparent; b.HorizontalAlignment = HorizontalAlignment.Left; b.HorizontalContentAlignment = HorizontalAlignment.Stretch;
        b.Click += (_, _) => Open(art);
        List<Ds.MenuEntry> Menu()
        {
            var kind = r.Kind; var id = r.Vod?.Id ?? r.Channel.Id;
            var fav = Store.IsFav(kind, id);
            return new()
            {
                new(Loc.T(r.Channel != null ? "Watch" : "Go to details"), r.Channel != null ? G.PlaySmall : G.Info, () => Open(art)),
                new(Loc.T(fav ? "Remove from favorites" : "Add to favorites"), fav ? G.HeartFill : G.Heart, () => Store.ToggleFav(kind, id)),
            };
        }
        more.Click += (_, e) => { e.Handled = true; Ds.ShowMenu(more, Menu()); };
        Cards.AttachMenu(b, Menu);
        b.MouseEnter += (_, _) => g.SetResourceReference(Panel.BackgroundProperty, "Hover");
        b.MouseLeave += (_, _) => g.Background = null;
        return b;
    }

    public override void OnShown() { if (browse.ItemsSource == null) BuildBrowse(); }
}
