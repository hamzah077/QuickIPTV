using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using Urrox.Services;
using Urrox.Shell;
using Urrox.Ui;

namespace Urrox.Features;

/// <summary>Page header used by library pages: large title, optional subtitle and trailing actions</summary>
static class PageHead
{
    public static FrameworkElement Make(string title, string sub, double pad, params UIElement[] actions)
    {
        var g = new Grid { Margin = new Thickness(pad, 30, pad, 20) };
        g.ColumnDefinitions.Add(new ColumnDefinition());
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var l = new StackPanel();
        l.Children.Add(Ds.T(title, Ds.PageTitle, "Text", FontWeights.Bold, true));
        if (!string.IsNullOrEmpty(sub)) { var s = Ds.T(sub, 13.5, "Text2"); s.Margin = new Thickness(0, 4, 0, 0); l.Children.Add(s); }
        g.Children.Add(l);
        var a = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Bottom };
        foreach (var x in actions) { if (x is FrameworkElement f && a.Children.Count > 0) f.Margin = new Thickness(10, 0, 0, 0); a.Children.Add(x); }
        Grid.SetColumn(a, 1); g.Children.Add(a);
        return g;
    }
    public static double Pad(double w) => w > 1400 ? 56 : w > 1100 ? 44 : 32;
}

/// <summary>Favorites: movies, series and channels; filter + sort; poster grid (channels as cards)</summary>
public class FavoritesView : View
{
    readonly VPage page = new();
    string filter = "all", sort = "recent";

    public FavoritesView()
    {
        Children.Add(page);
        Store.Changed += Rebuild;
        SizeChanged += (_, _) => Rebuild();
    }

    async void Rebuild()
    {
        if (ActualWidth <= 0) return;
        var pad = PageHead.Pad(ActualWidth);
        var movies = await Catalog.Movies(); var series = await Catalog.Series(); var live = await Catalog.Live();
        var vods = new List<Vod>();
        if (filter is "all" or "movies") vods.AddRange(Store.Favs("movie").Select(id => movies.FirstOrDefault(v => v.Id == id)).Where(v => v != null));
        if (filter is "all" or "series") vods.AddRange(Store.Favs("series").Select(id => series.FirstOrDefault(v => v.Id == id)).Where(v => v != null));
        if (sort == "title") vods = vods.OrderBy(v => Tmdb.Clean(v.Name).name).ToList();
        var chans = filter is "all" or "channels" ? Store.Favs("live").Select(id => live.FirstOrDefault(c => c.Id == id)).Where(c => c != null).ToList() : new();

        var seg = new StackPanel { Orientation = Orientation.Horizontal };
        foreach (var (k, t) in new[] { ("all", "All"), ("movies", "Movies"), ("series", "Series"), ("channels", "Channels") })
        {
            var rb = new RadioButton { Content = Loc.T(t), Style = Ds.S("Segment"), GroupName = "favf" + GetHashCode(), IsChecked = filter == k };
            var key = k; rb.Checked += (_, _) => { if (filter != key) { filter = key; Rebuild(); } };
            seg.Children.Add(rb);
        }
        var sortBtn = Ds.Btn(Ds.IconText(G.List, Loc.T(sort == "title" ? "Title" : "Recently added"), 13.5), "Soft", null, Loc.T("Sort"));
        sortBtn.Click += (_, _) => Ds.ShowMenu(sortBtn, new()
        {
            new(Loc.T("Recently added"), null, () => { sort = "recent"; Rebuild(); }, sort == "recent"),
            new(Loc.T("Title"), null, () => { sort = "title"; Rebuild(); }, sort == "title"),
        });
        var blocks = new List<Block> { new(_ => PageHead.Make(Loc.T("Favorites"), null, pad, Ds.Card(seg, 10, new Thickness(3)), sortBtn)) };
        if (vods.Count == 0 && chans.Count == 0)
            blocks.Add(new(_ => Ds.Empty(G.Heart, Loc.T("Nothing here yet"))));
        const double gap = 18;
        var avail = ActualWidth - pad * 2;
        var cols = Math.Max(2, (int)((avail + gap) / (Cards.PosterW + gap)));
        var w = (avail - gap * (cols - 1)) / cols;
        for (int i = 0; i < vods.Count; i += cols)
        {
            var row = vods.Skip(i).Take(cols).ToList();
            blocks.Add(new(_ =>
            {
                var p = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(pad, 0, pad, gap) };
                foreach (var v in row) { var vv = v; var c = Cards.Poster(vv, el => MainWindow.Current.Push(new DetailsView(vv), el), w); if (p.Children.Count > 0) c.Margin = new Thickness(gap, 0, 0, 0); p.Children.Add(c); }
                return p;
            }));
        }
        if (chans.Count > 0)
        {
            var cw = 240.0; var ccols = Math.Max(1, (int)((avail + gap) / (cw + gap)));
            blocks.Add(new(_ => { var t = Ds.T(Loc.T("Channels"), Ds.Section, "Text", FontWeights.SemiBold, true); t.Margin = new Thickness(pad, 14, pad, 12); return t; }));
            for (int i = 0; i < chans.Count; i += ccols)
            {
                var row = chans.Skip(i).Take(ccols).ToList();
                blocks.Add(new(_ =>
                {
                    var p = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(pad, 0, pad, gap) };
                    foreach (var c in row) { var cc = c; var b = Cards.Channel(cc, cw, () => Play.Live(cc, chans), Guide.Now(cc)); if (p.Children.Count > 0) b.Margin = new Thickness(gap, 0, 0, 0); p.Children.Add(b); }
                    return p;
                }));
            }
        }
        page.ItemsSource = blocks;
    }

    public override void OnClosed() => Store.Changed -= Rebuild;
}

/// <summary>History: chronological, landscape thumbnails, progress, resume, remove one, clear all</summary>
public class HistoryView : View
{
    readonly VPage page = new();

    public HistoryView()
    {
        Children.Add(page);
        Store.Changed += Rebuild;
        SizeChanged += (_, _) => Rebuild();
    }

    void Rebuild()
    {
        if (ActualWidth <= 0) return;
        var pad = PageHead.Pad(ActualWidth);
        var list = Store.History.ToList();
        var clear = Ds.Btn(Ds.IconText(G.Delete, Loc.T("Clear history"), 13.5), "Soft", () =>
        {
            if (MessageBox.Show(Loc.T("Clear history") + "?", "URROX", MessageBoxButton.OKCancel) == MessageBoxResult.OK) Store.ClearHistory();
        });
        clear.IsEnabled = list.Count > 0;
        var blocks = new List<Block> { new(_ => PageHead.Make(Loc.T("History"), null, pad, clear)) };
        if (list.Count == 0) blocks.Add(new(_ => Ds.Empty(G.History, Loc.T("Nothing here yet"))));
        string lastDay = null;
        foreach (var h in list)
        {
            var day = DateTimeOffset.FromUnixTimeMilliseconds(h.Ts).LocalDateTime.ToString("dddd, d MMMM", Loc.Culture);
            if (day != lastDay) { lastDay = day; var d = day; blocks.Add(new(_ => { var t = Ds.T(d, 14, "Text2", FontWeights.SemiBold); t.Margin = new Thickness(pad, 18, pad, 8); return t; })); }
            var hh = h;
            blocks.Add(new(_ => Row(hh, pad)));
        }
        page.ItemsSource = blocks;
    }

    static FrameworkElement Row(HistoryItem h, double pad)
    {
        var g = new Grid { Height = 104, Margin = new Thickness(pad, 0, pad, 6), MaxWidth = 1000, HorizontalAlignment = HorizontalAlignment.Left };
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(170) });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var art = new Grid { Width = 156, Height = 88, HorizontalAlignment = HorizontalAlignment.Left };
        var bg = new Border { CornerRadius = new CornerRadius(10) }; bg.SetResourceReference(Border.BackgroundProperty, "Skeleton");
        art.Children.Add(bg);
        var im = Img.New(h.Type == "live" ? Stretch.Uniform : Stretch.UniformToFill); Ds.RoundClip(im, 10);
        if (h.Type == "live") im.Margin = new Thickness(24, 12, 24, 12);
        var id = h.Type == "episode" ? h.SeriesId : h.Key.Split(':').LastOrDefault() ?? "";
        var bd = h.Type == "live" ? null : Tmdb.Cached("bd", id, h.Type == "episode");
        Img.Set(im, string.IsNullOrEmpty(bd) ? h.Image : bd, 320, false);
        art.Children.Add(im);
        if (h.Type != "live" && h.Dur > 0) { var pr = Ds.Progress(h.Progress, 3); pr.Margin = new Thickness(8, 0, 8, 7); art.Children.Add(pr); }
        g.Children.Add(art);
        var col = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(6, 0, 12, 0) };
        col.Children.Add(Ds.T(h.Title, 15.5, "Text", FontWeights.SemiBold));
        var meta = h.Type switch
        {
            "live" => Loc.T("Live TV"),
            "episode" => (h.Season > 0 ? Loc.F("S{0} · E{1}", h.Season, h.Ep) : h.Sub) + (h.Finished ? "" : h.Dur > 0 ? " · " + Ds.Left(h.Pos, h.Dur) : ""),
            _ => Loc.T("Movie") + (h.Finished ? "" : h.Dur > 0 ? " · " + Ds.Left(h.Pos, h.Dur) : ""),
        };
        col.Children.Add(Ds.T(meta, 13, "Text2"));
        col.Children.Add(Ds.T(DateTimeOffset.FromUnixTimeMilliseconds(h.Ts).LocalDateTime.ToString("HH:mm", Loc.Culture), 12, "Muted"));
        Grid.SetColumn(col, 1); g.Children.Add(col);
        var acts = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
        var play = Ds.Btn(Ds.I(G.PlaySmall, 14), "Soft", () => Play.History(h), Loc.T(h.Type == "live" ? "Watch" : "Resume"));
        var rm = Ds.Btn(Ds.I(G.Delete, 14, "Text2"), "Ghost", () => Store.RemoveHistory(h.Key), Loc.T("Remove"));
        rm.Margin = new Thickness(8, 0, 0, 0);
        acts.Children.Add(play); acts.Children.Add(rm);
        Grid.SetColumn(acts, 2); g.Children.Add(acts);
        return g;
    }

    public override void OnClosed() => Store.Changed -= Rebuild;
}

/// <summary>Downloads: artwork, progress + speed, pause/resume/cancel/retry/delete, offline play, storage info</summary>
public class DownloadsView : View
{
    readonly ScrollViewer scroll = new() { VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
    readonly StackPanel col = new();

    public DownloadsView()
    {
        scroll.Content = col;
        SmoothScroll.Attach(scroll);
        Children.Add(scroll);
        Downloads.Changed += Rebuild;
        SizeChanged += (_, _) => Rebuild();
    }

    void Rebuild()
    {
        if (ActualWidth <= 0) return;
        var pad = PageHead.Pad(ActualWidth);
        col.Children.Clear();
        string storage = null;
        try { var di = new DriveInfo(Path.GetPathRoot(Downloads.Dir)); storage = Loc.F("{0} free on {1}", Ds.Size(di.AvailableFreeSpace), di.Name.TrimEnd('\\')); } catch { }
        var open = Ds.Btn(Ds.IconText(G.Folder, Loc.T("Open folder"), 13.5), "Soft", () => { try { System.Diagnostics.Process.Start("explorer.exe", Downloads.Dir); } catch { } });
        col.Children.Add(PageHead.Make(Loc.T("Downloads"), storage, pad, open));
        if (Downloads.Items.Count == 0) { col.Children.Add(Ds.Empty(G.Download, Loc.T("Nothing here yet"))); return; }
        foreach (var d in Downloads.Items.ToList()) col.Children.Add(Row(d, pad));
    }

    FrameworkElement Row(DownloadItem d, double pad)
    {
        var g = new Grid { Margin = new Thickness(pad, 0, pad, 10), MaxWidth = 1000, HorizontalAlignment = HorizontalAlignment.Left, MinHeight = 96 };
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(76) });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star), MinWidth = 300 });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var art = new Border { Width = 60, Height = 90, CornerRadius = new CornerRadius(8), HorizontalAlignment = HorizontalAlignment.Left };
        art.SetResourceReference(Border.BackgroundProperty, "Skeleton");
        var im = Img.New(); Ds.RoundClip(im, 8); art.Child = im;
        Img.Set(im, d.Image, 140, false);
        g.Children.Add(art);
        var c = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(4, 0, 16, 0) };
        c.Children.Add(Ds.T(d.Title, 15.5, "Text", FontWeights.SemiBold));
        if (!string.IsNullOrEmpty(d.Sub)) c.Children.Add(Ds.T(d.Sub, 13, "Text2"));
        string status = d.State switch
        {
            "running" => $"{(int)(d.Progress * 100)}% · {Ds.Size(d.Got)} / {(d.Size > 0 ? Ds.Size(d.Size) : "?")}" + (d.Speed > 0 ? $" · {Ds.Size((long)d.Speed)}/s" : ""),
            "queued" => Downloads.Held ? Loc.T("Waiting: playback is using the connection") : Loc.T("Queued"),
            "paused" => Loc.T("Paused") + (d.Size > 0 ? $" · {(int)(d.Progress * 100)}%" : ""),
            "failed" => Loc.T("Failed") + (string.IsNullOrEmpty(d.Error) ? "" : " · " + d.Error),
            "done" => Loc.T("Done") + " · " + Ds.Size(d.Size),
            _ => d.State,
        };
        var st = Ds.T(status, 12.5, d.State == "failed" ? "Accent" : "Muted"); st.Margin = new Thickness(0, 4, 0, 6);
        c.Children.Add(st);
        if (d.State is "running" or "paused" or "queued") c.Children.Add(Ds.Progress(d.Progress, 4, false));
        Grid.SetColumn(c, 1); g.Children.Add(c);
        var a = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
        void Btn(string glyph, string tip, Action act) { var b = Ds.Btn(Ds.I(glyph, 14), "Soft", act, Loc.T(tip)); if (a.Children.Count > 0) b.Margin = new Thickness(8, 0, 0, 0); a.Children.Add(b); }
        switch (d.State)
        {
            case "done": Btn(G.PlaySmall, "Play", () => Play.Download(d)); break;
            case "running": case "queued": Btn(G.Pause, "Pause", () => Downloads.Pause(d)); break;
            case "paused": Btn(G.PlaySmall, "Resume", () => Downloads.Resume(d)); break;
            case "failed": Btn(G.Refresh, "Retry", () => Downloads.Resume(d)); break;
        }
        Btn(d.State == "done" ? G.Delete : G.Close, d.State == "done" ? "Delete" : "Cancel", () => Downloads.Remove(d));
        Grid.SetColumn(a, 2); g.Children.Add(a);
        return g;
    }

    public override void OnClosed() => Downloads.Changed -= Rebuild;
}
