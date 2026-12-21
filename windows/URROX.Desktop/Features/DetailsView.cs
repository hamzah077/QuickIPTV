using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using Urrox.Services;
using Urrox.Shell;
using Urrox.Ui;

namespace Urrox.Features;

/// <summary>
/// Movie / series details (iPad layout): full-bleed backdrop with teaser, title logo, metadata, Play/Resume capsule,
/// favorite, download, trailer; expandable description; seasons and large landscape episode cards with progress;
/// cast & crew; collection parts found in the library; more like this from the same category.
/// Missing metadata is simply not shown — nothing is invented.
/// </summary>
public class DetailsView : View
{
    readonly Vod v;
    readonly ScrollViewer scroll = new() { VerticalScrollBarVisibility = ScrollBarVisibility.Auto, HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled, Focusable = false };
    readonly StackPanel col = new();
    readonly Grid hero = new() { ClipToBounds = true };
    readonly Image backdrop = Img.New();
    readonly Grid teaserBox = new() { Opacity = 0, IsHitTestVisible = false, ClipToBounds = true };
    readonly Grid teaserPanel = new();
    readonly StackPanel heroText = new() { VerticalAlignment = VerticalAlignment.Bottom, MaxWidth = 640 };
    readonly Grid titleSlot = new() { Height = 110 };
    readonly TextBlock metaLine = Ds.TF("", 14.5, Dk.Text2);
    readonly StackPanel actions = new() { Orientation = Orientation.Horizontal, Margin = new Thickness(0, 22, 0, 0) };
    readonly StackPanel below = new();
    readonly System.Windows.Threading.DispatcherTimer settle = new() { Interval = TimeSpan.FromSeconds(2.2) };
    SortedDictionary<int, List<Episode>> seasons;
    int season = -1;
    Tmdb.Meta meta;
    double pad = 48;
    bool trailerWithSound;

    public DetailsView(Vod v)
    {
        this.v = v;
        SetResourceReference(BackgroundProperty, "Bg");
        scroll.Content = col;
        SmoothScroll.Attach(scroll);
        Children.Add(scroll);

        // ── hero
        hero.Children.Add(backdrop);
        backdrop.VerticalAlignment = VerticalAlignment.Top;
        teaserBox.Children.Add(teaserPanel);
        hero.Children.Add(teaserBox);
        var shade = new Border { IsHitTestVisible = false };
        var shadeB = new Border { IsHitTestVisible = false };
        void Shade()
        {
            var bg = Theme.C("Bg");
            var ink = Color.FromArgb(0xE6, 8, 9, 11); var none = Color.FromArgb(0, 8, 9, 11);
            shade.Background = new LinearGradientBrush(new GradientStopCollection { new(ink, 0), new(Color.FromArgb(0x90, 8, 9, 11), 0.35), new(none, 0.7) }, Loc.Arabic ? 180 : 0);
            shadeB.Background = new LinearGradientBrush(new GradientStopCollection { new(Color.FromArgb(0, bg.R, bg.G, bg.B), 0.5), new(bg, 1) }, 90);
        }
        Shade();
        Theme.Changed += Shade;
        hero.Children.Add(shade); hero.Children.Add(shadeB);
        var tg = new Grid { Margin = new Thickness(56, 0, 56, 40), VerticalAlignment = VerticalAlignment.Bottom, FlowDirection = Loc.Flow };
        tg.Children.Add(heroText);
        heroText.HorizontalAlignment = HorizontalAlignment.Left;
        heroText.Children.Add(titleSlot);
        metaLine.Margin = new Thickness(0, 14, 0, 0);
        heroText.Children.Add(metaLine);
        heroText.Children.Add(actions);
        hero.Children.Add(tg);
        var back = Ds.Glass(Loc.Arabic ? G.Forward : G.Back, Loc.T("Back"), () => MainWindow.Current.GoBack(), 44, 15);
        back.HorizontalAlignment = Loc.Arabic ? HorizontalAlignment.Right : HorizontalAlignment.Left; back.VerticalAlignment = VerticalAlignment.Top;
        back.Margin = new Thickness(24, 20, 24, 0);
        hero.Children.Add(back);
        hero.FlowDirection = FlowDirection.LeftToRight;
        col.Children.Add(hero);
        below.FlowDirection = Loc.Flow;
        col.Children.Add(below);

        settle.Tick += (_, _) => { settle.Stop(); StartTeaser(false); };
        SizeChanged += (_, _) =>
        {
            hero.Height = Math.Clamp(ActualHeight * 0.66, 420, 760);
            pad = ActualWidth > 1400 ? 56 : ActualWidth > 1100 ? 44 : 32;
        };
        Downloads.Changed += OnDownloads;
        Store.Changed += OnStore;
        Load();
    }

    /// <summary>Connected entrance: the backdrop settles first, then title/logo, metadata, actions and the content below follow</summary>
    public override void AnimateIn()
    {
        Motion.Reveal(backdrop, 0, 0, TimeSpan.FromMilliseconds(420));
        Motion.Reveal(titleSlot, 14, 50, TimeSpan.FromMilliseconds(320));
        Motion.Reveal(metaLine, 14, 100, TimeSpan.FromMilliseconds(320));
        Motion.Reveal(actions, 14, 150, TimeSpan.FromMilliseconds(320));
        Motion.Reveal(below, 18, 200, TimeSpan.FromMilliseconds(340));
    }

    async void Load()
    {
        SetTitle(Tmdb.Cached("logo", v.Id, v.Series));
        metaLine.Text = Meta();
        BuildActions();
        Body();

        var bd = Art.Backdrop(v);
        if (string.IsNullOrEmpty(bd)) bd = await Tmdb.Backdrop(v.Id, v.Series, v.Name, v.TmdbId);
        Img.Set(backdrop, string.IsNullOrEmpty(bd) ? Art.Poster(v) : bd, 1920);

        meta = await Tmdb.Details(v.Id, v.Series, v.Name, v.TmdbId);
        metaLine.Text = Meta();
        SetTitle(await Tmdb.Logo(v.Id, v.Series, v.Name, v.TmdbId));
        if (v.Series && Catalog.Api != null)
        {
            try { seasons = (await Catalog.Api.SeriesInfo(v.Id)).seasons; } catch { seasons = new(); }
            var r = Hero.ResumeOf(v);
            season = r != null && seasons.ContainsKey(r.Season) ? r.Season : seasons.Keys.FirstOrDefault(k => k > 0, seasons.Keys.FirstOrDefault());
            BuildActions();
        }
        Body();
        if (IsVisible) settle.Start();
    }

    string Meta()
    {
        var parts = new List<string>();
        var y = !string.IsNullOrEmpty(meta?.Year) ? meta.Year : v.Year;
        if (!string.IsNullOrEmpty(y)) parts.Add(y);
        if (meta?.Runtime > 0) parts.Add(meta.Runtime >= 60 ? $"{meta.Runtime / 60}h {meta.Runtime % 60}m" : $"{meta.Runtime}m");
        var rating = meta?.Vote > 0 ? meta.Vote : double.TryParse(v.Rating, System.Globalization.NumberStyles.Float, System.Globalization.CultureInfo.InvariantCulture, out var rr) ? rr : 0;
        if (rating > 0) parts.Add("★ " + rating.ToString("0.0", System.Globalization.CultureInfo.InvariantCulture));
        if (meta?.Genres?.Count > 0) parts.Add(string.Join(", ", meta.Genres));
        if (v.Series && seasons?.Count > 0) parts.Add(seasons.Keys.Count(k => k > 0) is var n && n > 0 ? $"{n} {Loc.T("Seasons")}" : "");
        return string.Join("  ·  ", parts.Where(p => p.Length > 0));
    }

    string shownTitle;

    void SetTitle(string logo)
    {
        titleSlot.Children.Clear();
        if (!string.IsNullOrEmpty(logo))
        {
            var im = Img.New(Stretch.Uniform);
            im.MaxWidth = 460; im.MaxHeight = 110; im.HorizontalAlignment = HorizontalAlignment.Left; im.VerticalAlignment = VerticalAlignment.Bottom;
            Img.Set(im, logo, 900);
            titleSlot.Children.Add(im);
            return;
        }
        var shown = Tmdb.Display(v);
        var swapped = shownTitle != null && shownTitle != shown;
        shownTitle = shown;
        var t = Ds.TF(shown, 44, Dk.White, FontWeights.Bold, true);
        t.TextWrapping = TextWrapping.Wrap; t.VerticalAlignment = VerticalAlignment.Bottom;
        titleSlot.Children.Add(t);
        if (swapped) { t.Opacity = 0; Motion.Fade(t, 1, Motion.Slow); }   // cleaned server name → official TMDB title
    }

    // ───────── actions

    (Episode ep, HistoryItem h) ResumeEpisode()
    {
        if (seasons == null) return (null, null);
        var flat = seasons.Where(s => s.Key > 0).SelectMany(s => s.Value).ToList();
        if (flat.Count == 0) flat = seasons.SelectMany(s => s.Value).ToList();
        var last = Store.History.FirstOrDefault(h => h.Type == "episode" && h.SeriesId == v.Id);
        if (last != null)
        {
            var i = flat.FindIndex(e => "ep:" + e.Id == last.Key);
            if (i >= 0)
            {
                if (!last.Finished) return (flat[i], last);
                if (i + 1 < flat.Count) return (flat[i + 1], null);     // next episode after a finished one
            }
        }
        return (flat.FirstOrDefault(), null);
    }

    void BuildActions()
    {
        actions.Children.Clear();
        Button play;
        if (v.Series)
        {
            var (ep, h) = ResumeEpisode();
            var label = ep == null ? Loc.T("Play") : Loc.F(h != null ? "Resume S{0} E{1}" : "Play S{0} E{1}", ep.Season, ep.Num);
            play = Ds.Capsule(G.PlaySmall, label, () => { if (ep != null) Play.Episode(v, ep, seasons); });
            play.IsEnabled = ep != null || seasons == null;
        }
        else
        {
            var h = Hero.ResumeOf(v);
            play = Ds.Capsule(G.PlaySmall, Loc.T(h != null ? "Resume" : "Play"), () => Play.Movie(v));
        }
        play.MinWidth = 180;
        actions.Children.Add(play);

        var fav = Store.IsFav(v.Kind, v.Id);
        var favBtn = Ds.Glass(fav ? G.HeartFill : G.Heart, Loc.T(fav ? "Remove from favorites" : "Add to favorites"), () => Store.ToggleFav(v.Kind, v.Id), 50);
        if (fav) favBtn.Content = Ds.IF(G.HeartFill, 17, Dk.Red);
        favBtn.Margin = new Thickness(14, 0, 0, 0);
        actions.Children.Add(favBtn);

        if (!v.Series)
        {
            var d = Downloads.Find("movie:" + v.Id);
            var glyph = d?.State == "done" ? G.Check : G.Download;
            var tip = d == null ? Loc.T("Download") : d.State == "done" ? Loc.T("Downloaded") : Loc.F("Downloading {0}%", (int)(d.Progress * 100));
            var dl = Ds.Glass(glyph, tip, () =>
            {
                if (Downloads.Find("movie:" + v.Id) is { State: "done" }) { MainWindow.Current.Navigate("downloads"); return; }
                Downloads.Add(new DownloadItem { Key = "movie:" + v.Id, Type = "movie", Title = Tmdb.Display(v), Image = Art.Poster(v), Url = Catalog.Api.VodUrl(v.Id, v.Ext) }, v.Ext);
                MainWindow.Current.Toast(Loc.T("Download") + " · " + Tmdb.Display(v), G.Download);
            }, 50);
            dl.Margin = new Thickness(12, 0, 0, 0);
            actions.Children.Add(dl);
        }
        var tr = Ds.Glass(G.Trailer, Loc.T("Trailer"), () => StartTeaser(true), 50);
        tr.Margin = new Thickness(12, 0, 0, 0);
        actions.Children.Add(tr);
    }

    // ───────── body

    void Body()
    {
        below.Children.Clear();
        var wrap = new StackPanel { Margin = new Thickness(pad, 6, pad, 40) };
        below.Children.Add(wrap);

        var plot = !string.IsNullOrWhiteSpace(meta?.Overview) ? meta.Overview : v.Plot;
        if (!string.IsNullOrWhiteSpace(plot))
        {
            var t = Ds.Wrap(Ds.T(plot, 15.5, "Text2"), 3);
            t.MaxWidth = 860; t.HorizontalAlignment = HorizontalAlignment.Left;
            wrap.Children.Add(t);
            var more = Ds.Btn(Ds.T(Loc.T("Show more"), 13.5, "Text", FontWeights.SemiBold), "Ghost", null);
            more.HorizontalAlignment = HorizontalAlignment.Left; more.Margin = new Thickness(-12, 4, 0, 0);
            var open = false;
            more.Click += (_, _) => { open = !open; t.MaxHeight = open ? double.PositiveInfinity : t.FontSize * 1.45 * 3; ((TextBlock)more.Content).Text = Loc.T(open ? "Show less" : "Show more"); };
            wrap.Children.Add(more);
        }

        if (v.Series && seasons != null && seasons.Count > 0) wrap.Children.Add(Episodes());
        if (!v.Series || seasons != null) _ = Extras(wrap);
    }

    FrameworkElement Episodes()
    {
        var p = new StackPanel { Margin = new Thickness(0, 28, 0, 0) };
        var segs = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(0, 0, 0, 16) };
        foreach (var s in seasons.Keys)
        {
            var k = s;
            var rb = new RadioButton { Content = s == 0 ? Loc.T("Extras") : Loc.F("Season {0}", s), Style = Ds.S("Segment"), GroupName = "season" + GetHashCode(), IsChecked = s == season, FontSize = 14 };
            rb.Checked += (_, _) => { if (season == k) return; season = k; Body(); };
            segs.Children.Add(rb);
        }
        var segScroll = new ScrollViewer { Content = segs, HorizontalScrollBarVisibility = ScrollBarVisibility.Hidden, VerticalScrollBarVisibility = ScrollBarVisibility.Disabled, PanningMode = PanningMode.HorizontalOnly };
        Ds.PassWheel(segScroll);
        p.Children.Add(Ds.SectionHeader(Loc.T("Episodes")));
        p.Children.Add(segScroll);
        var shelf = new Shelf();
        if (seasons.TryGetValue(season, out var eps))
        {
            var resume = ResumeEpisode().ep;
            foreach (var e in eps) shelf.Add(EpisodeCard(e, e == resume));
            if (resume != null && eps.Contains(resume))
                shelf.Loaded += (_, _) => (shelf.Items.Children[eps.IndexOf(resume)] as FrameworkElement)?.BringIntoView();
        }
        p.Children.Add(shelf);
        _ = FillEpisodeArt(shelf, eps);
        return p;
    }

    async Task FillEpisodeArt(Shelf shelf, List<Episode> eps)
    {
        if (eps == null || eps.Count == 0) return;
        var tm = await Tmdb.Season(v.Id, v.Name, season);
        for (int i = 0; i < eps.Count && i < shelf.Items.Children.Count; i++)
        {
            if (!tm.TryGetValue(eps[i].Num, out var x)) continue;
            if (shelf.Items.Children[i] is Button b && b.Tag is ValueTuple<Image, TextBlock> tp && tp.Item1 is var im && tp.Item2 is var ov)
            {
                if (!string.IsNullOrEmpty(x.Still) && im.Source == null) Img.Set(im, x.Still, 640);
                if (string.IsNullOrWhiteSpace(ov.Text) && !string.IsNullOrWhiteSpace(x.Overview)) ov.Text = x.Overview;
            }
        }
    }

    Button EpisodeCard(Episode e, bool highlight)
    {
        const double w = 340, h = w * 9 / 16;
        var g = new StackPanel { Width = w };
        var art = new Grid { Height = h };
        var bg = new Border { CornerRadius = new CornerRadius(12) };
        bg.SetResourceReference(Border.BackgroundProperty, "Skeleton");
        art.Children.Add(bg);
        var im = Img.New();
        Ds.RoundClip(im, 12);
        art.Children.Add(im);
        if (!string.IsNullOrEmpty(e.Image)) Img.Set(im, e.Image, 640);
        var hist = Store.Find("ep:" + e.Id);
        if (hist != null && hist.Progress > 0)
        {
            var pr = Ds.Progress(hist.Progress, 4); pr.Margin = new Thickness(12, 0, 12, 10);
            art.Children.Add(pr);
        }
        if (highlight) art.Children.Add(new Border { CornerRadius = new CornerRadius(12), BorderThickness = new Thickness(2), BorderBrush = Dk.Red, IsHitTestVisible = false });
        g.Children.Add(art);
        var title = string.IsNullOrWhiteSpace(e.Title) || e.Title.Contains(v.Name) ? Loc.F("Episode {0}", e.Num) : e.Title;
        var t = Ds.T($"{e.Num}. {title}", 14.5, "Text", FontWeights.SemiBold); t.Margin = new Thickness(2, 10, 2, 2);
        g.Children.Add(t);
        var sub = Ds.T(e.DurationSecs > 0 ? $"{e.DurationSecs / 60}m" + (hist != null && !hist.Finished && hist.Pos > 30 ? " · " + Ds.Left(hist.Pos, hist.Dur) : "") : "", 12.5, "Muted");
        sub.Margin = new Thickness(2, 0, 2, 4);
        g.Children.Add(sub);
        var ov = Ds.Wrap(Ds.T(e.Plot, 12.5, "Text2"), 2); ov.Margin = new Thickness(2, 0, 2, 0);
        g.Children.Add(ov);
        var b = Ds.Btn(g, "Plain", () => Play.Episode(v, e, seasons), t.Text);
        b.Tag = (im, ov);
        b.VerticalAlignment = VerticalAlignment.Top;
        Cards.AttachMenu(b, () => new()
        {
            new(Loc.T("Play"), G.PlaySmall, () => Play.Episode(v, e, seasons)),
            new(Loc.T("Download"), G.Download, () =>
            {
                Downloads.Add(new DownloadItem { Key = "ep:" + e.Id, Type = "episode", Title = Tmdb.Display(v), Sub = Loc.F("S{0} · E{1}", e.Season, e.Num), Image = e.Image, SeriesId = v.Id, Season = e.Season, Ep = e.Num, Url = Catalog.Api.EpisodeUrl(e.Id, e.Ext) }, e.Ext);
                MainWindow.Current.Toast(Loc.T("Download") + " · " + t.Text, G.Download);
            }),
        });
        return b;
    }

    async Task Extras(StackPanel wrap)
    {
        // cast & crew (TMDB)
        var people = await Tmdb.Credits(v.Id, v.Series, v.Name);
        if (people.Count > 0)
        {
            var p = new StackPanel { Margin = new Thickness(0, 30, 0, 0) };
            p.Children.Add(Ds.SectionHeader(Loc.T("Cast & Crew")));
            var shelf = new Shelf();
            foreach (var x in people.Take(18)) shelf.Add(Person(x));
            p.Children.Add(shelf);
            wrap.Children.Add(p);
        }
        var library = await Catalog.Vods(v.Series);
        // collection parts that exist in this library
        if (!v.Series && meta?.CollectionId > 0)
        {
            var parts = await Tmdb.CollectionParts(meta.CollectionId);
            var found = parts.Select(pt => library.FirstOrDefault(x => SameTitle(x, pt.title, pt.year))).Where(x => x != null).Distinct().ToList();
            if (found.Count > 1)
            {
                var p = new StackPanel { Margin = new Thickness(0, 30, 0, 0) };
                p.Children.Add(Ds.SectionHeader(string.IsNullOrEmpty(meta.CollectionName) ? Loc.T("Collection") : meta.CollectionName));
                var shelf = new Shelf();
                foreach (var x in found) { var xx = x; shelf.Add(Cards.Poster(xx, el => { if (xx.Id != v.Id) MainWindow.Current.Push(new DetailsView(xx), el); })); }
                p.Children.Add(shelf);
                wrap.Children.Add(p);
            }
        }
        // more like this: same category, newest first
        var like = library.Where(x => x.CategoryId == v.CategoryId && x.Id != v.Id).OrderByDescending(x => x.Added).Take(18).ToList();
        if (like.Count > 0)
        {
            var p = new StackPanel { Margin = new Thickness(0, 30, 0, 0) };
            p.Children.Add(Ds.SectionHeader(Loc.T("More Like This")));
            var shelf = new Shelf();
            foreach (var x in like) { var xx = x; shelf.Add(Cards.Poster(xx, el => MainWindow.Current.Push(new DetailsView(xx), el))); }
            p.Children.Add(shelf);
            wrap.Children.Add(p);
        }
    }

    static bool SameTitle(Vod x, string title, string year)
    {
        var (n, y) = Tmdb.Clean(x.Name);
        if (!SearchNorm.Norm(n).Equals(SearchNorm.Norm(title), StringComparison.Ordinal)) return false;
        var vy = !string.IsNullOrEmpty(x.Year) ? x.Year : y;
        return string.IsNullOrEmpty(year) || string.IsNullOrEmpty(vy) || vy == year;
    }

    static FrameworkElement Person(Tmdb.Person p)
    {
        var s = new StackPanel { Width = 110 };
        var g = new Grid { Width = 92, Height = 92 };
        var c = new System.Windows.Shapes.Ellipse();
        c.SetResourceReference(System.Windows.Shapes.Shape.FillProperty, "Skeleton");
        g.Children.Add(c);
        var init = Ds.T(p.Name.Length > 0 ? p.Name[..1] : "", 26, "Muted", FontWeights.SemiBold); init.HorizontalAlignment = HorizontalAlignment.Center; init.VerticalAlignment = VerticalAlignment.Center;
        g.Children.Add(init);
        var im = Img.New();
        im.Clip = new EllipseGeometry(new Point(46, 46), 46, 46);
        g.Children.Add(im);
        if (!string.IsNullOrEmpty(p.Photo)) Img.Set(im, p.Photo, 200);
        s.Children.Add(g);
        var n = Ds.T(p.Name, 13, "Text", FontWeights.SemiBold); n.TextAlignment = TextAlignment.Center; n.Margin = new Thickness(0, 10, 0, 0);
        var r = Ds.T(p.Role, 12, "Muted"); r.TextAlignment = TextAlignment.Center;
        s.Children.Add(n); s.Children.Add(r);
        return s;
    }

    // ───────── teaser

    async void StartTeaser(bool withSound)
    {
        if (!IsVisible || Playback.PlayerView.Current != null) return;
        if (!withSound && !Store.Data.HeroTrailer) return;
        var ids = await Tmdb.Trailers(v.Id, v.Series, v.Name, v.TmdbId);
        if (ids.Count == 0) { if (withSound) MainWindow.Current.Toast(Loc.T("Trailer") + " · —", G.Info); return; }
        if (withSound && Teaser.Muted) { trailerWithSound = true; Teaser.SetMuted(false); }
        Teaser.Play(teaserPanel, ids, () => Motion.Fade(teaserBox, 1, Motion.Hero), () => Motion.Fade(teaserBox, 0, Motion.Slow));
    }

    void StopTeaser()
    {
        settle.Stop();
        Teaser.StopIfIn(teaserPanel);
        teaserBox.Opacity = 0;
        if (trailerWithSound) { trailerWithSound = false; Teaser.SetMuted(true); }
    }

    void OnDownloads() { if (!v.Series && IsVisible) BuildActions(); }
    void OnStore() { if (IsVisible) Dispatcher.BeginInvoke(new Action(() => { BuildActions(); })); }

    public override void OnShown() { if (IsLoaded) settle.Start(); }
    public override void OnHidden() => StopTeaser();
    public override void OnClosed()
    {
        StopTeaser();
        Downloads.Changed -= OnDownloads;
        Store.Changed -= OnStore;
    }
}
