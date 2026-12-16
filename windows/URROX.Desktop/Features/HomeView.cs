using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using Urrox.Services;
using Urrox.Shell;
using Urrox.Ui;

namespace Urrox.Features;

/// <summary>
/// Home (kind = null), Movies ("movies") and Series ("series"): cinematic hero, then shelves.
/// Home: Continue Watching → Live Now → Latest Movies → Latest Series → Favorites → category shelves.
/// Movies/Series: Continue Watching (that kind) → Latest → Favorites → every category with "See All".
/// Everything comes from the library already on the device — opening a page sends nothing to the IPTV server.
/// </summary>
public class HomeView : View
{
    readonly string kind;
    readonly VPage page = new();
    readonly HeroState hero = new();
    readonly Grid loading = new();
    Hero heroView;
    double pad = 48;

    public HomeView(string kind)
    {
        this.kind = kind;
        Children.Add(page);
        loading.Children.Add(Ds.Spinner(30));
        Children.Add(loading);
        Store.Changed += OnStoreChanged;
        Load();
    }

    public override FrameworkElement TransitionTarget => heroView;

    async void Load()
    {
        var movies = kind != "series" ? await Catalog.Movies() : new List<Vod>();
        var series = kind != "movies" ? await Catalog.Series() : new List<Vod>();
        var mCats = kind != "series" ? await Catalog.MovieCats() : new List<Category>();
        var sCats = kind != "movies" ? await Catalog.SeriesCats() : new List<Category>();
        var live = kind == null ? await Catalog.Live() : new List<Services.Channel>();

        // heavy grouping off the UI thread
        var data = await Task.Run(() =>
        {
            var latestM = movies.OrderByDescending(v => v.Added).Take(24).ToList();
            var latestS = series.OrderByDescending(v => v.Added).Take(24).ToList();
            var byCatM = movies.GroupBy(v => v.CategoryId ?? "").ToDictionary(g => g.Key, g => g.OrderByDescending(v => v.Added).ToList());
            var byCatS = series.GroupBy(v => v.CategoryId ?? "").ToDictionary(g => g.Key, g => g.OrderByDescending(v => v.Added).ToList());
            return (latestM, latestS, byCatM, byCatS);
        });

        // hero: something to resume first, then the newest titles
        var heroItems = new List<Vod>();
        foreach (var h in Store.ContinueWatching())
        {
            if (kind == "movies" && h.Type != "movie" || kind == "series" && h.Type != "episode") continue;
            var v = h.Type == "movie" ? movies.FirstOrDefault(x => "movie:" + x.Id == h.Key) : series.FirstOrDefault(x => x.Id == h.SeriesId);
            if (v != null) { heroItems.Add(v); break; }
        }
        IEnumerable<Vod> fresh = kind switch
        {
            "movies" => data.latestM,
            "series" => data.latestS,
            _ => data.latestM.Take(3).Zip(data.latestS.Take(3), (a, b) => new[] { a, b }).SelectMany(x => x).Concat(data.latestM.Skip(3)),
        };
        foreach (var v in fresh) { if (heroItems.Count >= 6) break; if (!heroItems.Contains(v)) heroItems.Add(v); }
        hero.Items = heroItems;

        var blocks = new List<Block> { new(_ => BuildHero(), "hero") };
        blocks.Add(new(_ => ContinueShelf(), "continue"));
        if (kind == null)
        {
            var recentLive = Store.History.Where(h => h.Type == "live").Select(h => live.FirstOrDefault(c => c.Key == h.Key)).Where(c => c != null)
                .Concat(Store.Favs("live").Select(id => live.FirstOrDefault(c => c.Id == id)).Where(c => c != null)).Distinct().Take(14).ToList();
            if (recentLive.Count > 0) blocks.Add(new(b => LiveShelf(b, recentLive, live), "live"));
        }
        if (data.latestM.Count > 0) blocks.Add(new(b => PosterShelf(b, Loc.T("Latest Movies"), data.latestM, () => SeeAll(Loc.T("Movies"), movies, false))));
        if (data.latestS.Count > 0) blocks.Add(new(b => PosterShelf(b, Loc.T("Latest Series"), data.latestS, () => SeeAll(Loc.T("Series"), series, true))));
        blocks.Add(new(b => FavShelf(b, movies, series), "favs"));
        void Cats(List<Category> cats, Dictionary<string, List<Vod>> by, bool s, List<Vod> all)
        {
            foreach (var c in cats)
            {
                if (!by.TryGetValue(c.Id ?? "", out var items) || items.Count == 0) continue;
                var cat = c;
                blocks.Add(new(b => PosterShelf(b, cat.Name, items.Take(20).ToList(), () => SeeAll(cat.Name, items, s, cat))));
            }
        }
        Cats(mCats, data.byCatM, false, movies);
        Cats(sCats, data.byCatS, true, series);
        blocks.Add(new(_ => new Border { Height = 40 }));
        page.ItemsSource = blocks;
        loading.Visibility = Visibility.Collapsed;
        if (movies.Count == 0 && series.Count == 0 && live.Count == 0)
            Children.Add(Ds.Empty(G.Warning, Loc.T("Nothing here yet"), Loc.T("Could not reach the server."),
                Ds.Btn(Ds.IconText(G.Refresh, Loc.T("Refresh lists")), "Soft", () => { Catalog.Refresh(); MainWindow.Current.AccountChanged(); })));
    }

    FrameworkElement BuildHero()
    {
        var h = new Hero(hero) { Height = Hero.HeightFor(ActualHeight > 0 ? ActualHeight : 820) };
        heroView = h;
        h.Margin = new Thickness(0, 0, 0, 10);
        return h;
    }

    // ───────── shelves

    FrameworkElement Section(string title, Action seeAll, FrameworkElement body)
    {
        var p = new StackPanel { Margin = new Thickness(0, 14, 0, 18) };
        var head = Ds.SectionHeader(title, seeAll);
        ((FrameworkElement)head).Margin = new Thickness(pad, 0, pad, 6);
        p.Children.Add(head);
        p.Children.Add(body);
        return p;
    }

    FrameworkElement PosterShelf(Block b, string title, List<Vod> items, Action seeAll)
    {
        var shelf = new Shelf(b, pad - 4);
        foreach (var v in items)
        {
            var vv = v;
            shelf.Add(Cards.Poster(vv, el => MainWindow.Current.Push(new DetailsView(vv), el)));
        }
        return Section(title, seeAll, shelf);
    }

    FrameworkElement ContinueShelf()
    {
        var list = Store.ContinueWatching().Where(h => kind == null || (kind == "movies" ? h.Type == "movie" : h.Type == "episode")).ToList();
        if (list.Count == 0) return new Border { Height = 0 };
        var shelf = new Shelf(null, pad - 4);
        var w = Math.Clamp((ActualWidth - pad * 2 - 16 * 3) / 4, 250, 340);
        foreach (var h in list)
        {
            var hh = h;
            shelf.Add(Cards.Continue(hh, w,
                resume: () => Play.History(hh),
                details: () => OpenDetailsFor(hh),
                remove: () => Store.RemoveHistory(hh.Key)));
        }
        return Section(Loc.T("Continue Watching"), null, shelf);
    }

    async void OpenDetailsFor(HistoryItem h)
    {
        var v = h.Type == "episode" ? await Catalog.FindVod(true, h.SeriesId) : await Catalog.FindVod(false, h.Key.Split(':')[1]);
        if (v != null) MainWindow.Current.Push(new DetailsView(v));
    }

    FrameworkElement LiveShelf(Block b, List<Services.Channel> chans, List<Services.Channel> all)
    {
        var shelf = new Shelf(b, pad - 4);
        foreach (var c in chans)
        {
            var cc = c;
            var now = Guide.Now(cc);
            shelf.Add(Cards.Channel(cc, 250, () => Play.Live(cc, chans), now));
        }
        return Section(Loc.T("Live Now"), () => MainWindow.Current.Navigate("live"), shelf);
    }

    FrameworkElement FavShelf(Block b, List<Vod> movies, List<Vod> series)
    {
        var ids = (kind != "series" ? Store.Favs("movie").Select(id => movies.FirstOrDefault(v => v.Id == id)) : Enumerable.Empty<Vod>())
            .Concat(kind != "movies" ? Store.Favs("series").Select(id => series.FirstOrDefault(v => v.Id == id)) : Enumerable.Empty<Vod>())
            .Where(v => v != null).Take(24).ToList();
        if (ids.Count == 0) return new Border { Height = 0 };
        return PosterShelf(b, Loc.T("Favorites"), ids, () => MainWindow.Current.Navigate("favorites"));
    }

    void SeeAll(string title, List<Vod> items, bool series, Category cat = null) =>
        MainWindow.Current.Push(new GridView(title, items, series));

    // ───────── lifecycle

    bool dirty;
    void OnStoreChanged()
    {
        // history/favorites changed: rebuild shelves now if visible (a ⋯ action), otherwise when the page comes back
        if (!IsVisible) { dirty = true; return; }
        Dispatcher.BeginInvoke(new Action(RefreshBlocks), System.Windows.Threading.DispatcherPriority.Background);
    }

    void RefreshBlocks()
    {
        dirty = false;
        if (page.ItemsSource == null) return;
        var keep = page.Scroller?.VerticalOffset ?? 0;
        page.Items.Refresh();
        page.Scroller?.ScrollToVerticalOffset(keep);
    }

    public override void OnShown() { if (dirty) RefreshBlocks(); heroView?.Resume(); }
    public override void OnHidden() { heroView?.Pause(); }
    public override void OnClosed() { Store.Changed -= OnStoreChanged; heroView?.Pause(); }

    protected override void OnRenderSizeChanged(SizeChangedInfo s)
    {
        base.OnRenderSizeChanged(s);
        pad = ActualWidth > 1400 ? 56 : ActualWidth > 1100 ? 44 : 32;
        if (heroView != null) heroView.Height = Hero.HeightFor(ActualHeight);
    }
}
