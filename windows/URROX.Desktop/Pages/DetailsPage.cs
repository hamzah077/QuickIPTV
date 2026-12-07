using System.Diagnostics;
using System.Text.Json.Nodes;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using Urrox.Services;
using Urrox.Ui;

namespace Urrox.Pages;

/// <summary>صفحة الفيلم/المسلسل: خلفية TMDB + البوستر + الشعار + القصة + الأزرار، وللمسلسل المواسم والحلقات بصورها</summary>
public class DetailsPage : View
{
    readonly Vod v;
    readonly StackPanel body = new();
    readonly Grid top = new() { MinHeight = 500 };
    readonly Image bgBlur = U.TitleBlur();
    readonly Image bg = Img.New(), poster = Img.New(), logo = Img.New(Stretch.Uniform);
    readonly TextBlock title = U.T("", 38, null, FontWeights.Bold, 2);
    readonly WrapPanel meta = new() { Margin = new Thickness(0, 12, 0, 0) };
    readonly TextBlock plot = U.T("", 15, U.Text2, null, 5);
    readonly StackPanel buttons = new() { Orientation = Orientation.Horizontal, Margin = new Thickness(0, 22, 0, 0) };
    readonly StackPanel seasonTabs = new() { Orientation = Orientation.Horizontal };
    readonly StackPanel episodes = new();
    readonly StackPanel extra = new();
    SortedDictionary<int, List<Episode>> seasons;
    int season = -1;
    string ext = "mp4";
    bool loaded;
    bool alive;

    static Color Bgc(byte a) { var c = Theme.C("Bg"); return Color.FromArgb(a, c.R, c.G, c.B); }

    public DetailsPage(Vod v)
    {
        this.v = v;
        top.ClipToBounds = true;
        top.Children.Add(new Border { Background = U.Card });
        bg.Opacity = 0;
        top.Children.Add(bg);
        top.Children.Add(teaserHost);
        top.Children.Add(bgBlur);
        top.Children.Add(new Border { Background = new LinearGradientBrush(new GradientStopCollection { new GradientStop(Bgc(0xF5), 0), new GradientStop(Bgc(0xB3), 0.5), new GradientStop(Bgc(0x33), 1) }, new Point(0, 0), new Point(1, 0)) });
        top.Children.Add(new Border { Background = new LinearGradientBrush(new GradientStopCollection { new GradientStop(Bgc(0), 0.5), new GradientStop(Bgc(0xFF), 1) }, new Point(0, 0), new Point(0, 1)) });

        var row = new Grid { Margin = new Thickness(40, 40, 40, 34) };
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        row.ColumnDefinitions.Add(new ColumnDefinition());
        var pf = new Border
        {
            Width = 250, Height = 375, CornerRadius = new CornerRadius(10), Background = U.Card, BorderBrush = U.Line, BorderThickness = new Thickness(1),
            Effect = U.Shadow(40, 0.6), VerticalAlignment = VerticalAlignment.Top,
        };
        var pg = new Grid { Clip = new RectangleGeometry(new Rect(0, 0, 250, 375), 10, 10) };
        pg.Children.Add(poster);
        pf.Child = pg;
        row.Children.Add(pf);
        var info = new StackPanel { Margin = new Thickness(36, 6, 0, 0), MaxWidth = 720, HorizontalAlignment = HorizontalAlignment.Left };
        Grid.SetColumn(info, 1);
        logo.MaxHeight = 130; logo.MaxWidth = 460; logo.HorizontalAlignment = HorizontalAlignment.Left;
        info.Children.Add(logo);
        title.Visibility = Visibility.Collapsed;
        info.Children.Add(title);
        info.Children.Add(meta);
        plot.Margin = new Thickness(0, 16, 0, 0); plot.LineHeight = 23;
        info.Children.Add(plot);
        info.Children.Add(buttons);
        row.Children.Add(info);
        top.Children.Add(row);
        muteHost.HorizontalAlignment = HorizontalAlignment.Right; muteHost.VerticalAlignment = VerticalAlignment.Bottom; muteHost.Margin = new Thickness(0, 0, 40, 30);
        top.Children.Add(muteHost);
        body.Children.Add(top);

        if (v.Series)
        {
            var sh = new DockPanel { Margin = new Thickness(40, 6, 40, 14) };
            var st = U.T("الحلقات", 20, null, FontWeights.SemiBold);
            DockPanel.SetDock(st, Dock.Left);
            sh.Children.Add(st);
            seasonTabs.Margin = new Thickness(24, 0, 0, 0);
            sh.Children.Add(U.HScroll(seasonTabs));
            body.Children.Add(sh);
            episodes.Margin = new Thickness(40, 0, 40, 20);
            body.Children.Add(episodes);
        }
        body.Children.Add(extra);
        Content = new ScrollViewer { VerticalScrollBarVisibility = ScrollBarVisibility.Auto, Content = body, PanningMode = PanningMode.VerticalOnly };
    }

    public override void Hidden()
    {
        alive = false;
        // كل صفحة لها مشغل، فنقفله وقت المغادرة (يرجع ينبني لو رجعت)
        teaser?.Dispose(); teaser = null;
        teaserHost.Children.Clear(); muteHost.Content = null;
        bgBlur.BeginAnimation(OpacityProperty, null); bgBlur.Opacity = 1;
    }

    // ── التيزر بصفحة الفيلم/المسلسل (مثل الآيباد): يبدأ بعد ثانيتين ونص، بدون صوت، وزر للصوت
    readonly Grid teaserHost = new() { IsHitTestVisible = false };
    readonly ContentControl muteHost = new();
    Urrox.Native.Teaser teaser;
    Button mute;

    async void CueTeaser()
    {
        if (!Store.Data.HeroTrailer || !Urrox.Native.Teaser.Available) return;
        await Task.Delay(2500);
        if (!alive || Player.PlayerWindow.Now != null) return;
        var ids = await Tmdb.Trailers(v.Id, v.Series, v.Name, v.TmdbId);
        if (!alive || ids.Count == 0) return;
        if (teaser == null)
        {
            teaser = new Urrox.Native.Teaser();
            if (!teaser.Ready) { teaser.Dispose(); teaser = null; return; }
            teaserHost.Children.Add(teaser.View);
            mute = U.MuteChip(teaser);
            muteHost.Content = mute;
            teaser.Started += () => { mute.Visibility = Visibility.Visible; bgBlur.BeginAnimation(OpacityProperty, new System.Windows.Media.Animation.DoubleAnimation(0, TimeSpan.FromMilliseconds(500))); };
            teaser.Ended += () => { mute.Visibility = Visibility.Collapsed; bgBlur.BeginAnimation(OpacityProperty, new System.Windows.Media.Animation.DoubleAnimation(1, TimeSpan.FromMilliseconds(400))); };
            Player.PlayerWindow.NowChanged += () => Dispatcher.BeginInvoke(new Action(() => { if (Player.PlayerWindow.Now != null) teaser?.Stop(); }));
        }
        teaser.Play(ids[0]);
    }

    public override async void Shown()
    {
        alive = true;
        if (loaded) { RenderButtons(); if (season >= 0) RenderEpisodes(); CueTeaser(); return; }
        loaded = true;
        var (clean, year) = Tmdb.Clean(v.Name);
        title.Text = clean.Length > 0 ? clean : v.Name;
        plot.Text = v.Plot ?? "";
        Meta(year ?? v.Year, null, null);
        RenderButtons();

        // الصور والشعار من TMDB أول
        var cachedPoster = Tmdb.Cached("poster", v.Id, v.Series);
        Img.Set(poster, !string.IsNullOrEmpty(cachedPoster) ? cachedPoster : null, 500);
        _ = LoadArt(clean);

        if (v.Series)
        {
            episodes.Children.Add(U.Loading("جاري تحميل الحلقات…"));
            try
            {
                var (inf, s) = await Catalog.Api.SeriesInfo(v.Id);
                seasons = s;
                if (string.IsNullOrWhiteSpace(plot.Text)) plot.Text = Str(inf, "plot");
                Meta(year ?? Str(inf, "releaseDate").Split('-')[0], Str(inf, "genre"), null);
                episodes.Children.Clear();
                if (seasons.Count == 0) { episodes.Children.Add(U.Empty("", "ما فيه حلقات")); }
                else
                {
                    // نفتح الموسم اللي وقف عنده
                    var last = Store.History.FirstOrDefault(h => h.Type == "episode" && h.SeriesId == v.Id);
                    var startSeason = last != null && seasons.ContainsKey(last.Season) ? last.Season : seasons.Keys.First();
                    RenderTabs();
                    SelectSeason(startSeason);
                }
            }
            catch { episodes.Children.Clear(); episodes.Children.Add(U.Empty("", "ما قدر يجيب الحلقات", "تأكد من النت وجرب مرة ثانية")); }
            RenderButtons();
        }
        else
        {
            try
            {
                var n = await Catalog.Api.VodInfo(v.Id);
                var inf = n?["info"];
                ext = Str(n?["movie_data"], "container_extension") is { Length: > 0 } e ? e : (v.Ext ?? "mp4");
                if (string.IsNullOrWhiteSpace(plot.Text)) plot.Text = Str(inf, "plot");
                Meta(year ?? Str(inf, "releasedate").Split('-')[0], Str(inf, "genre"), Str(inf, "duration"));
            }
            catch { }
        }
        CueTeaser();
        _ = LoadCast();
        AddSimilar();
    }

    static string Str(JsonNode n, string k)
    {
        try { var x = n?[k]; return x == null ? "" : x.GetValueKind() == System.Text.Json.JsonValueKind.String ? x.GetValue<string>() : x.ToJsonString().Trim('"'); } catch { return ""; }
    }

    void Meta(string year, string genre, string duration)
    {
        meta.Children.Clear();
        meta.Children.Add(U.Chip(v.Series ? "مسلسل" : "فيلم"));
        if (!string.IsNullOrWhiteSpace(year)) meta.Children.Add(U.Chip(year));
        if (!string.IsNullOrEmpty(v.Rating) && v.Rating != "0") meta.Children.Add(U.Chip("★ " + v.Rating));
        if (!string.IsNullOrWhiteSpace(duration)) meta.Children.Add(U.Chip(duration));
        if (seasons != null && seasons.Count > 0) meta.Children.Add(U.Chip(seasons.Count + (seasons.Count == 1 ? " موسم" : " مواسم")));
        if (!string.IsNullOrWhiteSpace(genre)) foreach (var g in genre.Split(',', '/', '،').Select(x => x.Trim()).Where(x => x.Length > 0).Take(3)) meta.Children.Add(U.Chip(g));
    }

    async Task LoadArt(string clean)
    {
        var pT = Tmdb.Poster(v.Id, v.Series, v.Name, v.TmdbId);
        var bT = Tmdb.Backdrop(v.Id, v.Series, v.Name, v.TmdbId);
        var lT = Tmdb.Logo(v.Id, v.Series, v.Name, v.TmdbId);
        var oT = Tmdb.Overview(v.Id, v.Series, v.Name);
        // الاسم العادي ما يطلع إلا لو ما فيه شعار (أو تأخر)
        _ = Task.Delay(1200).ContinueWith(_ => Dispatcher.BeginInvoke(new Action(() => { if (logo.Source == null) { title.Visibility = Visibility.Visible; U.FadeIn(title); } })));
        var p = await pT;
        if (poster.Source == null || !string.IsNullOrEmpty(p)) Img.Set(poster, string.IsNullOrEmpty(p) ? v.Icon : p, 500);
        var b = await bT;
        var bmp = await Img.Get(string.IsNullOrEmpty(b) ? v.Icon : b, 1600);
        if (bmp != null)
        {
            bg.Source = bmp; if (!string.IsNullOrEmpty(b)) bgBlur.Source = bmp;
            if (string.IsNullOrEmpty(b)) bg.Effect = new System.Windows.Media.Effects.BlurEffect { Radius = 40 };
            bg.BeginAnimation(OpacityProperty, new System.Windows.Media.Animation.DoubleAnimation(string.IsNullOrEmpty(b) ? 0.5 : 1, TimeSpan.FromMilliseconds(400)));
        }
        var l = await lT;
        if (!string.IsNullOrEmpty(l))
        {
            var lb = await Img.Get(l, 920);
            if (lb != null) { logo.Source = lb; title.Visibility = Visibility.Collapsed; logo.Margin = new Thickness(0, 0, 0, 4); U.FadeIn(logo); }
        }
        var ov = await oT;
        if (!string.IsNullOrWhiteSpace(ov)) plot.Text = ov;
    }

    void RenderButtons()
    {
        buttons.Children.Clear();
        if (v.Series)
        {
            // تكملة آخر حلقة، أو أول حلقة
            var last = Store.History.FirstOrDefault(h => h.Type == "episode" && h.SeriesId == v.Id);
            Episode target = null; double start = 0; string label = "تشغيل";
            if (seasons != null && seasons.Count > 0)
            {
                var flat = seasons.SelectMany(s => s.Value).ToList();
                if (last != null)
                {
                    var idx = flat.FindIndex(e => "ep:" + e.Id == last.Key);
                    if (idx >= 0)
                    {
                        if (last.Finished && idx + 1 < flat.Count) { target = flat[idx + 1]; label = $"الحلقة التالية  م{target.Season} ح{target.Num}"; }
                        else { target = flat[idx]; start = Store.ResumePoint(last.Key); label = start > 0 ? $"كمّل  م{target.Season} ح{target.Num}" : $"تشغيل  م{target.Season} ح{target.Num}"; }
                    }
                }
                target ??= flat[0];
            }
            var play = U.Btn(U.IconText("", label), "Primary", (_, _) => { if (target != null) _ = Player.PlayerWindow.PlaySeries(v, target.Id, start, seasons); });
            play.IsEnabled = target != null;
            buttons.Children.Add(play);
        }
        else
        {
            var resume = Store.ResumePoint(v.Key);
            var play = U.Btn(U.IconText("", resume > 0 ? "كمّل من " + U.Time(resume) : "تشغيل"), "Primary", (_, _) => Player.PlayerWindow.PlayMovie(v, resume, ext));
            buttons.Children.Add(play);
            if (resume > 0)
            {
                var again = U.Btn(U.IconText("", "من البداية"), "Soft", (_, _) => Player.PlayerWindow.PlayMovie(v, 0, ext));
                again.Margin = new Thickness(10, 0, 0, 0);
                buttons.Children.Add(again);
            }
        }
        var tr = U.Btn(U.IconText("", "الإعلان"), "Soft", async (_, _) =>
        {
            var ids = await Tmdb.Trailers(v.Id, v.Series, v.Name, v.TmdbId);
            if (ids.Count == 0) { MessageBox.Show(Window.GetWindow(this), "ما لقيت إعلان لهذا العمل", "URROX"); return; }
            try { Process.Start(new ProcessStartInfo("https://www.youtube.com/watch?v=" + ids[0]) { UseShellExecute = true }); } catch { }
        });
        tr.Margin = new Thickness(10, 0, 0, 0);
        buttons.Children.Add(tr);
        if (!v.Series)
        {
            var dl = U.Btn(null, "Soft", null, "تحميل للمشاهدة بدون نت");
            void DlUi()
            {
                var d = Downloads.Find(v.Key);
                dl.Content = U.IconText(d?.State == "done" ? "\uE73E" : "\uE896", d == null ? "تحميل" : d.State == "done" ? "محمّل" : d.State == "failed" ? "إعادة التحميل" : "بالتحميلات");
            }
            dl.Click += (_, _) =>
            {
                var d = Downloads.Find(v.Key);
                if (d != null && d.State != "failed") { Nav.Go("downloads"); return; }
                Downloads.Add(new DownloadItem { Key = v.Key, Type = "movie", Title = Tmdb.Clean(v.Name).name is { Length: > 0 } n ? n : v.Name, Image = Tmdb.Cached("bd", v.Id, false) is { Length: > 0 } bd ? bd : v.Icon, Url = Catalog.Api.VodUrl(v.Id, ext) }, ext);
                DlUi();
            };
            DlUi();
            dl.Margin = new Thickness(10, 0, 0, 0);
            buttons.Children.Add(dl);
        }
        var fav = U.Btn(null, "Soft", null, "المفضلة");
        void FavUi() { var on = Store.IsFav(v.Kind, v.Id); fav.Content = U.IconText(on ? "" : "", on ? "بالمفضلة" : "المفضلة"); }
        fav.Click += (_, _) => { Store.ToggleFav(v.Kind, v.Id); FavUi(); };
        FavUi();
        fav.Margin = new Thickness(10, 0, 0, 0);
        buttons.Children.Add(fav);
    }

    void RenderTabs()
    {
        seasonTabs.Children.Clear();
        foreach (var s in seasons.Keys)
        {
            var k = s;
            var b = U.Btn(s == 0 ? "إضافات" : "الموسم " + s, "Ghost", (_, _) => SelectSeason(k));
            b.Tag = s; b.MinHeight = 34; b.Margin = new Thickness(0, 0, 6, 0);
            seasonTabs.Children.Add(b);
        }
    }

    void SelectSeason(int s)
    {
        season = s;
        foreach (Button b in seasonTabs.Children)
        {
            var on = (int)b.Tag == s;
            b.Background = on ? Theme.B("PrimaryBg") : Brushes.Transparent;
            b.Foreground = on ? Theme.B("PrimaryFg") : U.Fg;
            b.FontWeight = on ? FontWeights.SemiBold : FontWeights.Normal;
        }
        RenderEpisodes();
    }

    async void RenderEpisodes()
    {
        var s = season;
        if (seasons == null || !seasons.TryGetValue(s, out var list)) return;
        episodes.Children.Clear();
        var rows = new Dictionary<int, EpisodeRow>();
        foreach (var e in list)
        {
            var r = new EpisodeRow(v, e, () => _ = Player.PlayerWindow.PlaySeries(v, e.Id, Store.ResumePoint("ep:" + e.Id), seasons));
            rows[e.Num] = r;
            episodes.Children.Add(r);
        }
        // صور اللقطات والوصف من TMDB
        var tm = await Tmdb.Season(v.Id, v.Name, s);
        if (season != s) return;
        foreach (var kv in tm) if (rows.TryGetValue(kv.Key, out var r)) r.Apply(kv.Value);
        foreach (var r in rows.Values) r.NoMoreTmdb();
    }

    async Task LoadCast()
    {
        var people = await Tmdb.Credits(v.Id, v.Series, v.Name);
        if (people.Count == 0) return;
        extra.Children.Insert(0, U.Shelf("الطاقم", people.Take(16).Select(p => (UIElement)PersonCard(p))));
    }

    static FrameworkElement PersonCard(Tmdb.Person p)
    {
        var sp = new StackPanel { Width = 110, Margin = new Thickness(0, 0, 16, 0) };
        var g = new Grid { Width = 96, Height = 96, HorizontalAlignment = HorizontalAlignment.Center, Clip = new EllipseGeometry(new Point(48, 48), 48, 48) };
        g.Children.Add(new Border { Background = U.Card });
        g.Children.Add(new TextBlock { Text = "", FontFamily = U.Icons, FontSize = 30, Foreground = U.Faint, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center });
        var img = Img.New();
        g.Children.Add(img);
        Img.Set(img, p.Photo, 200);
        sp.Children.Add(g);
        var n = U.T(p.Name, 13, null, FontWeights.SemiBold); n.HorizontalAlignment = HorizontalAlignment.Center; n.Margin = new Thickness(0, 8, 0, 0);
        var r = U.T(p.Role, 12, U.Muted); r.HorizontalAlignment = HorizontalAlignment.Center;
        sp.Children.Add(n); sp.Children.Add(r);
        return sp;
    }

    async void AddSimilar()
    {
        var all = await Catalog.Vods(v.Series);
        var sim = all.Where(x => x.CategoryId == v.CategoryId && x.Id != v.Id).OrderByDescending(x => x.Added).Take(24).ToList();
        if (sim.Count > 0) extra.Children.Add(U.Shelf("أعمال مشابهة", sim.Select(x => (UIElement)new PosterCard(x))));
    }
}

/// <summary>سطر حلقة: صورة اللقطة + رقم واسم + وصف + المدة + تقدم المشاهدة</summary>
public class EpisodeRow : Button
{
    readonly Image still = Img.New();
    readonly TextBlock name, desc, dur;
    readonly Episode e;
    readonly TextBlock fallbackNum;

    public EpisodeRow(Vod series, Episode e, Action play)
    {
        this.e = e;
        Style = (Style)Application.Current.Resources["Ghost"];
        HorizontalContentAlignment = HorizontalAlignment.Stretch;
        Padding = new Thickness(10); Margin = new Thickness(0, 0, 0, 6);
        var g = new Grid();
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(240) });
        g.ColumnDefinitions.Add(new ColumnDefinition());
        var art = new Grid { Width = 240, Height = 135, Clip = new RectangleGeometry(new Rect(0, 0, 240, 135), 6, 6) };
        art.Children.Add(new Border { Background = U.Card });
        fallbackNum = new TextBlock { Text = e.Num.ToString(), FontSize = 34, FontWeight = FontWeights.Bold, Foreground = U.Faint, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
        art.Children.Add(fallbackNum);
        art.Children.Add(still);
        var h = Store.Find("ep:" + e.Id);
        if (h != null && h.Dur > 0)
        {
            var pb = U.ProgressBar(h.Finished ? 1 : h.Progress, 4);
            pb.VerticalAlignment = VerticalAlignment.Bottom; pb.Margin = new Thickness(8, 0, 8, 8);
            art.Children.Add(pb);
        }
        var playIcon = new Border { Width = 40, Height = 40, CornerRadius = new CornerRadius(20), Background = U.B("#B3000000"), Opacity = 0,
            Child = new TextBlock { Text = "", FontFamily = U.Icons, FontSize = 16, Foreground = Brushes.White, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center, FlowDirection = FlowDirection.LeftToRight } };
        art.Children.Add(playIcon);
        MouseEnter += (_, _) => playIcon.Opacity = 1; MouseLeave += (_, _) => playIcon.Opacity = 0;
        g.Children.Add(art);
        var tx = new StackPanel { Margin = new Thickness(18, 4, 8, 0) };
        Grid.SetColumn(tx, 1);
        var head = new DockPanel();
        dur = U.T(e.DurationSecs > 0 ? (e.DurationSecs / 60) + " د" : "", 12, U.Muted);
        DockPanel.SetDock(dur, Dock.Right);
        head.Children.Add(dur);
        name = U.T($"{e.Num}. {EpTitle(series, e)}", 15, null, FontWeights.SemiBold);
        head.Children.Add(name);
        tx.Children.Add(head);
        desc = U.T(e.Plot ?? "", 13, U.Muted, null, 3);
        desc.Margin = new Thickness(0, 6, 0, 0); desc.LineHeight = 20;
        tx.Children.Add(desc);
        if (h != null && h.Finished) { var w = U.T("✓ شاهدتها", 12, U.Muted); w.Margin = new Thickness(0, 6, 0, 0); tx.Children.Add(w); }
        g.Children.Add(tx);
        // زر التحميل للحلقة
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var dl = U.Btn(U.I(Downloads.Find("ep:" + e.Id) is { State: "done" } ? "\uE73E" : "\uE896", 14), "Ghost", null, "تحميل الحلقة");
        dl.Width = 38; dl.Padding = new Thickness(0); dl.VerticalAlignment = VerticalAlignment.Top;
        Grid.SetColumn(dl, 2);
        dl.Click += (_, ev) =>
        {
            ev.Handled = true;
            var d = Downloads.Find("ep:" + e.Id);
            if (d != null && d.State != "failed") { Nav.Go("downloads"); return; }
            var sn = Tmdb.Clean(series.Name).name;
            Downloads.Add(new DownloadItem
            {
                Key = "ep:" + e.Id, Type = "episode", Title = sn.Length > 0 ? sn : series.Name, Sub = $"الموسم {e.Season} · الحلقة {e.Num}",
                Image = string.IsNullOrEmpty(e.Image) ? series.Icon : e.Image, Url = Catalog.Api.EpisodeUrl(e.Id, e.Ext), SeriesId = series.Id, Season = e.Season, Ep = e.Num,
            }, e.Ext);
            ((TextBlock)dl.Content).Text = "\uE73E";
        };
        g.Children.Add(dl);
        Content = g;
        Click += (_, _) => play();
        if (!string.IsNullOrEmpty(e.Image)) pending = e.Image;
    }

    string pending;

    static string EpTitle(Vod s, Episode e)
    {
        var t = e.Title ?? "";
        // أسماء السيرفر غالباً "اسم المسلسل S01E02" — نختصرها
        if (t.Length == 0 || t.Contains(Tmdb.Clean(s.Name).name, StringComparison.OrdinalIgnoreCase) || System.Text.RegularExpressions.Regex.IsMatch(t, @"(?i)s\d+\s*e\d+")) return "الحلقة " + e.Num;
        return t;
    }

    public void Apply(Tmdb.Ep ep)
    {
        if (!string.IsNullOrEmpty(ep.Still)) { Img.Set(still, ep.Still, 480); pending = null; }
        if (!string.IsNullOrWhiteSpace(ep.Overview)) desc.Text = ep.Overview;
        if (!string.IsNullOrWhiteSpace(ep.Name) && !System.Text.RegularExpressions.Regex.IsMatch(ep.Name, @"^(Episode|الحلقة)\s*\d+$")) name.Text = $"{e.Num}. {ep.Name}";
        if (ep.Runtime > 0 && e.DurationSecs == 0) dur.Text = ep.Runtime + " د";
    }

    public void NoMoreTmdb()
    {
        if (pending != null) { Img.Set(still, pending, 480); pending = null; }
    }
}
