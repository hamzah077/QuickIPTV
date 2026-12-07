using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Threading;
using Urrox.Services;
using Urrox.Ui;

namespace Urrox.Pages;

/// <summary>الرئيسية: واجهة كبيرة (خلفية TMDB + شعار الاسم) تتبدل كل شوي، وتحتها الصفوف</summary>
public class HomePage : View
{
    readonly ScrollViewer scroll = new() { VerticalScrollBarVisibility = ScrollBarVisibility.Auto, PanningMode = PanningMode.VerticalOnly };
    readonly StackPanel body = new();
    readonly Grid hero = new() { Height = 520 };
    readonly Image heroBg = Img.New(), heroBg2 = Img.New(), heroLogo = Img.New(Stretch.Uniform), heroBlur = U.TitleBlur();
    readonly TextBlock heroTitle = U.T("", 42, null, FontWeights.Bold, 2);
    readonly TextBlock heroMeta = U.T("", 13, U.Text2);
    readonly TextBlock heroPlot = U.T("", 14, U.Text2, null, 3);
    readonly StackPanel heroDots = new() { Orientation = Orientation.Horizontal };
    readonly DispatcherTimer rotate = new() { Interval = TimeSpan.FromSeconds(9) };
    readonly StackPanel shelves = new();
    List<Vod> picks = new();
    int heroIdx = -1;
    bool built;
    long stamp;

    /// <summary>null = الرئيسية، "movies" أو "series" = صفحة الأفلام/المسلسلات (نفس تصميم الآيباد: واجهة كبيرة + رفوف بالتصنيفات)</summary>
    readonly string kind;
    public override string Section => kind ?? "home";

    static Color Bgc(byte a) { var c = Theme.C("Bg"); return Color.FromArgb(a, c.R, c.G, c.B); }

    public HomePage(string kind = null)
    {
        this.kind = kind;
        // الخلفية: صورتين فوق بعض عشان التبديل يكون بتلاشي ناعم
        hero.ClipToBounds = true;
        hero.Children.Add(heroBg);
        hero.Children.Add(heroBg2);
        hero.Children.Add(teaserHost);   // التيزر فوق الصورة
        hero.Children.Add(heroBlur);     // بلر تحت جهة العنوان، والظل والعنوان فوقه
        hero.Children.Add(new Border { Background = new LinearGradientBrush(new GradientStopCollection { new GradientStop(Bgc(0xF2), 0), new GradientStop(Bgc(0x80), 0.45), new GradientStop(Bgc(0), 0.8) }, new Point(0, 0), new Point(1, 0)) { } });
        hero.Children.Add(new Border { Background = new LinearGradientBrush(new GradientStopCollection { new GradientStop(Bgc(0), 0.55), new GradientStop(Bgc(0xFF), 1) }, new Point(0, 0), new Point(0, 1)) });
        // ملاحظة: التدرج من اليمين (بداية الكتابة العربية) — الواجهة كلها RTL فالنقطة 0 يمين
        var info = new StackPanel { VerticalAlignment = VerticalAlignment.Bottom, HorizontalAlignment = HorizontalAlignment.Left, Margin = new Thickness(40, 0, 40, 56), MaxWidth = 560 };
        heroLogo.MaxHeight = 120; heroLogo.MaxWidth = 420; heroLogo.HorizontalAlignment = HorizontalAlignment.Left;
        heroLogo.Margin = new Thickness(0, 0, 0, 14);
        info.Children.Add(heroLogo);
        heroTitle.Margin = new Thickness(0, 0, 0, 10); heroTitle.Opacity = 0;
        info.Children.Add(heroTitle);
        info.Children.Add(heroMeta);
        heroPlot.Margin = new Thickness(0, 10, 0, 18);
        info.Children.Add(heroPlot);
        var play = U.Btn(U.IconText("", "تشغيل"), "Primary", (_, _) => { var v = Cur(); if (v != null) Play(v); });
        var more = U.Btn(U.IconText("", "التفاصيل"), "Soft", (_, _) => { var v = Cur(); if (v != null) Nav.Details(v); });
        var fav = U.Btn(U.I("", 15), "Soft", null, "المفضلة");
        fav.Click += (_, _) => { var v = Cur(); if (v == null) return; Store.ToggleFav(v.Kind, v.Id); FavIcon(fav, v); };
        fav.Padding = new Thickness(12, 0, 12, 0);
        favBtn = fav;
        info.Children.Add(U.Row(10, play, more, fav));
        heroDots.Margin = new Thickness(0, 22, 0, 0);
        info.Children.Add(heroDots);
        hero.Children.Add(info);
        muteHost.HorizontalAlignment = HorizontalAlignment.Right; muteHost.VerticalAlignment = VerticalAlignment.Bottom; muteHost.Margin = new Thickness(0, 0, 40, 60);
        hero.Children.Add(muteHost);
        body.Children.Add(hero);
        shelves.Margin = new Thickness(0, -20, 0, 20);
        body.Children.Add(shelves);
        scroll.Content = body;
        Content = scroll;
        rotate.Tick += (_, _) => ShowHero(heroIdx + 1);
        hero.MouseEnter += (_, _) => rotate.Stop();
        hero.MouseLeave += (_, _) => { if (IsVisible) rotate.Start(); };
    }

    readonly Button favBtn;
    Vod Cur() => heroIdx >= 0 && heroIdx < picks.Count ? picks[heroIdx] : null;

    static void FavIcon(Button b, Vod v)
    {
        var on = Store.IsFav(v.Kind, v.Id);
        b.Content = U.I(on ? "" : "", 15, on ? U.Red : null);
    }

    static void Play(Vod v)
    {
        if (v.Series) Nav.Details(v);
        else Player.PlayerWindow.PlayMovie(v, Store.ResumePoint(v.Key));
    }

    public override async void Shown()
    {
        var my = ++stamp;
        if (!built)
        {
            shelves.Children.Clear();
            shelves.Children.Add(U.Loading());
        }
        Diag.Step("الرئيسية: تحميل القوائم");
        var movies = await Catalog.Movies();
        Diag.Step("أفلام: " + movies.Count);
        var series = await Catalog.Series();
        Diag.Step("مسلسلات: " + series.Count);
        if (my != stamp) return;
        if (movies.Count == 0 && series.Count == 0)
        {
            shelves.Children.Clear();
            shelves.Children.Add(U.Empty("", "ما قدر يجيب القوائم من السيرفر", "تأكد من النت أو من الاشتراك، وجرب تحديث القوائم من قائمة الحساب"));
            return;
        }
        if (kind == null || !built) BuildShelves(movies, series);     // صفحات الأفلام/المسلسلات تنبني مرة (ثقيلة)
        Diag.Step("الرفوف جاهزة");
        if (!built)
        {
            // الواجهة: أحدث المضاف من الأفلام والمسلسلات (اللي لها خلفية بموقع TMDB)
            picks = kind == "movies" ? movies.OrderByDescending(m => m.Added).Take(8).ToList()
                : kind == "series" ? series.OrderByDescending(m => m.Added).Take(8).ToList()
                : movies.OrderByDescending(m => m.Added).Take(6).Concat(series.OrderByDescending(m => m.Added).Take(6)).OrderByDescending(m => m.Added).Take(8).ToList();
            heroDots.Children.Clear();
            for (int i = 0; i < picks.Count; i++)
            {
                var k = i;
                var d = new Button { Style = (Style)Application.Current.Resources["Bare"], Width = 22, Height = 14, Content = new Border { Width = 6, Height = 6, CornerRadius = new CornerRadius(3), Background = U.Faint } };
                d.Click += (_, _) => ShowHero(k);
                heroDots.Children.Add(d);
            }
            built = true;
            ShowHero(0);
        }
        rotate.Start();
    }

    public override void Hidden()
    {
        // مغادرة الرئيسية: كل شي يوقف
        stamp++;
        rotate.Stop();
        StopTeaser();
    }

    void BuildShelves(List<Vod> movies, List<Vod> series)
    {
        shelves.Children.Clear();
        if (kind != null) { BuildKind(kind == "series" ? series : movies, kind == "series"); return; }
        var cw = Store.ContinueWatching();
        if (cw.Count > 0)
            shelves.Children.Add(U.Shelf("متابعة المشاهدة", cw.Select(h => (UIElement)new ContinueCard(h, () => Nav.Resume(h), () => { Store.RemoveHistory(h.Key); Shown(); }))));
        var favM = Store.Favs("movie").Select(id => movies.FirstOrDefault(m => m.Id == id)).Where(x => x != null);
        var favS = Store.Favs("series").Select(id => series.FirstOrDefault(m => m.Id == id)).Where(x => x != null);
        var favs = favS.Concat(favM).Take(30).ToList();
        if (favs.Count > 0) shelves.Children.Add(U.Shelf("مفضلتي", favs.Select(v => (UIElement)new PosterCard(v)), () => Nav.Go("favorites")));
        shelves.Children.Add(U.Shelf("أفلام مضافة حديثاً", movies.OrderByDescending(m => m.Added).Take(30).Select(v => (UIElement)new PosterCard(v)), () => Nav.Go("movies")));
        shelves.Children.Add(U.Shelf("مسلسلات مضافة حديثاً", series.OrderByDescending(m => m.Added).Take(30).Select(v => (UIElement)new PosterCard(v)), () => Nav.Go("series")));
        // الأكثر مشاهدة عندك: من السجل
        var watched = Store.History.Where(h => h.Type != "live").GroupBy(h => h.Type == "episode" ? "series:" + h.SeriesId : h.Key).Take(30).Select(g => g.Key).ToList();
        var top = watched.Select(k => k.StartsWith("series:") ? series.FirstOrDefault(s => "series:" + s.Id == k) : movies.FirstOrDefault(m => m.Key == k)).Where(x => x != null).ToList();
        if (top.Count >= 3) shelves.Children.Add(U.Shelf("شاهدتها مؤخراً", top.Select(v => (UIElement)new PosterCard(v))));
        var rated = movies.Where(m => double.TryParse(m.Rating, System.Globalization.NumberStyles.Float, System.Globalization.CultureInfo.InvariantCulture, out var r) && r >= 7.5)
            .OrderByDescending(m => m.Added).Take(30).ToList();
        if (rated.Count >= 5) shelves.Children.Add(U.Shelf("أفلام بتقييم عالي", rated.Select(v => (UIElement)new PosterCard(v))));
        var favCh = Store.Favs("live");
        if (favCh.Count > 0) AddChannels(favCh);
    }

    /// <summary>الأفلام أو المسلسلات: كمل مشاهدة، المفضلة، المضاف حديثاً، وبعدها رف لكل تصنيف</summary>
    async void BuildKind(List<Vod> all, bool isSeries)
    {
        // زر التصنيفات (يفتح الشبكة مع الترتيب) — مثل زر "التصنيفات" بالآيباد
        var bar = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(40, 0, 40, 22) };
        var browse = U.Btn(U.IconText("\uE8FD", "التصنيفات"), "Soft", (_, _) => Nav.Main.Push(new LibraryPage(isSeries)));
        var rnd = U.Btn(U.IconText("\uE8B1", "اقترح لي"), "Soft", (_, _) => { if (all.Count > 0) Nav.Details(all[Random.Shared.Next(all.Count)]); });
        rnd.Margin = new Thickness(8, 0, 0, 0);
        bar.Children.Add(browse); bar.Children.Add(rnd);
        shelves.Children.Add(bar);
        var cw = Store.ContinueWatching().Where(h => isSeries ? h.Type == "episode" : h.Type == "movie").ToList();
        if (cw.Count > 0) shelves.Children.Add(U.Shelf("متابعة المشاهدة", cw.Select(h => (UIElement)new ContinueCard(h, () => Nav.Resume(h), () => { Store.RemoveHistory(h.Key); Shown(); }))));
        var favs = Store.Favs(isSeries ? "series" : "movie").Select(id => all.FirstOrDefault(m => m.Id == id)).Where(x => x != null).Take(30).ToList();
        if (favs.Count > 0) shelves.Children.Add(U.Shelf("المفضلة", favs.Select(v => (UIElement)new PosterCard(v))));
        shelves.Children.Add(U.Shelf("أضيف حديثاً", all.OrderByDescending(m => m.Added).Take(30).Select(v => (UIElement)new PosterCard(v)), () => Nav.Main.Push(new LibraryPage(isSeries))));
        var cats = await Catalog.Cats(isSeries ? "series" : "movie");
        var by = all.GroupBy(v => v.CategoryId ?? "").ToDictionary(g => g.Key, g => g.OrderByDescending(v => v.Added).ToList());
        int n = 0;
        foreach (var c in cats)
        {
            if (!by.TryGetValue(c.Id ?? "", out var items) || items.Count < 3) continue;
            var cat = c;
            shelves.Children.Add(U.Shelf(c.Name, items.Take(24).Select(v => (UIElement)new PosterCard(v)), () => Nav.Main.Push(new LibraryPage(isSeries, cat.Id))));
            // نخلي الصفحة خفيفة: أول ٢٠ تصنيف، والباقي من زر التصنيفات
            if (++n >= 20) break;
            if (n % 4 == 0) await Dispatcher.InvokeAsync(() => { }, System.Windows.Threading.DispatcherPriority.Background);
        }
    }

    async void AddChannels(List<string> ids)
    {
        var all = await Catalog.Live();
        var list = ids.Select(id => all.FirstOrDefault(c => c.Id == id)).Where(c => c != null).Take(30).ToList();
        if (list.Count > 0) shelves.Children.Insert(Math.Min(1, shelves.Children.Count), U.Shelf("قنواتي", list.Select(c => (UIElement)new ChannelCard(c)), () => Nav.Go("live")));
    }

    // ── التيزر (مثل الآيباد): بعد ما تثبت الواجهة على عمل ثانيتين ونص يشتغل إعلانه بالخلفية بدون صوت
    readonly Grid teaserHost = new() { IsHitTestVisible = false };
    readonly ContentControl muteHost = new();
    Urrox.Native.Teaser teaser;
    Button mute;
    int teaserFor = -1;

    void EnsureTeaser()
    {
        if (teaser != null) return;
        if (!Store.Data.HeroTrailer || !Urrox.Native.Teaser.Available) { Diag.Step("التيزر طافي: " + (Urrox.Native.Teaser.Available ? "من الإعدادات" : "yt-dlp.exe مو موجود جنب البرنامج")); return; }
        teaser = new Urrox.Native.Teaser();
        if (!teaser.Ready) { teaser.Dispose(); teaser = null; return; }
        teaserHost.Children.Add(teaser.View);
        mute = U.MuteChip(teaser);
        muteHost.Content = mute;
        teaser.Started += () =>
        {
            rotate.Stop();
            mute.Visibility = Visibility.Visible;
            heroBlur.BeginAnimation(OpacityProperty, new DoubleAnimation(0, TimeSpan.FromMilliseconds(500)));
        };
        teaser.Ended += () =>
        {
            mute.Visibility = Visibility.Collapsed;
            heroBlur.BeginAnimation(OpacityProperty, new DoubleAnimation(1, TimeSpan.FromMilliseconds(400)));
            if (IsVisible) ShowHero(heroIdx + 1);
        };
        Player.PlayerWindow.NowChanged += () => Dispatcher.BeginInvoke(new Action(() => { if (Player.PlayerWindow.Now != null) StopTeaser(); }));
    }

    void StopTeaser()
    {
        teaserFor = -1;
        if (teaser == null) return;
        teaser.Stop();
        mute.Visibility = Visibility.Collapsed;
        heroBlur.BeginAnimation(OpacityProperty, new DoubleAnimation(1, TimeSpan.FromMilliseconds(300)));
    }

    async void CueTeaser(int i, Vod v)
    {
        EnsureTeaser();
        if (teaser == null) return;
        teaserFor = i;
        await Task.Delay(2500);
        if (teaserFor != i || heroIdx != i || !IsVisible || Player.PlayerWindow.Now != null) return;
        var ids = await Tmdb.Trailers(v.Id, v.Series, v.Name, v.TmdbId);
        Diag.Step($"التيزر: {v.Name} — {ids.Count} إعلان");
        if (teaserFor != i || heroIdx != i || !IsVisible || ids.Count == 0) return;
        teaser.Play(ids[0]);
    }

    async void ShowHero(int i)
    {
        StopTeaser();
        if (picks.Count == 0) return;
        i = ((i % picks.Count) + picks.Count) % picks.Count;
        heroIdx = i;
        var v = picks[i];
        CueTeaser(i, v);
        var my = stamp;
        for (int k = 0; k < heroDots.Children.Count; k++)
            if (((Button)heroDots.Children[k]).Content is Border b) { b.Width = k == i ? 18 : 6; b.Background = k == i ? U.Fg : U.Faint; }
        FavIcon(favBtn, v);
        var (clean, year) = Tmdb.Clean(v.Name);
        heroMeta.Text = string.Join("  ·  ", new[] { v.Series ? "مسلسل" : "فيلم", year ?? v.Year, string.IsNullOrEmpty(v.Rating) || v.Rating == "0" ? null : "★ " + v.Rating }.Where(x => !string.IsNullOrEmpty(x)));
        heroPlot.Text = v.Plot ?? "";
        // الشعار أول: لا نعرض الاسم العادي إلا لو ما فيه شعار (بعد مهلة قصيرة)
        heroTitle.Text = clean.Length > 0 ? clean : v.Name;
        heroTitle.BeginAnimation(OpacityProperty, null); heroTitle.Opacity = 0; heroTitle.Visibility = Visibility.Visible;
        heroLogo.Source = null; heroLogo.Visibility = Visibility.Visible;
        var logoT = Tmdb.Logo(v.Id, v.Series, v.Name, v.TmdbId);
        var bdT = Tmdb.Backdrop(v.Id, v.Series, v.Name, v.TmdbId);
        var ovT = Tmdb.Overview(v.Id, v.Series, v.Name);
        _ = Task.Delay(1200).ContinueWith(_ => Dispatcher.BeginInvoke(new Action(() =>
        {
            if (heroIdx == i && my == stamp && heroLogo.Source == null) { heroLogo.Visibility = Visibility.Collapsed; heroTitle.BeginAnimation(OpacityProperty, new DoubleAnimation(1, TimeSpan.FromMilliseconds(220))); }
        })));
        var bd = await bdT;
        if (heroIdx != i) return;
        var url = string.IsNullOrEmpty(bd) ? v.Icon : bd;
        var bmp = await Img.Get(url, 1600);
        if (heroIdx != i) return;
        // تلاشي: الصورة الجديدة فوق، وبعدين تصير هي التحتية
        heroBg2.Source = bmp; heroBg2.Opacity = 0; heroBlur.Source = bmp;
        var a = new DoubleAnimation(1, TimeSpan.FromMilliseconds(500));
        a.Completed += (_, _) => { if (heroBg2.Source == bmp) { heroBg.Source = bmp; heroBg2.BeginAnimation(OpacityProperty, null); heroBg2.Opacity = 0; } };
        heroBg2.BeginAnimation(OpacityProperty, a);
        var logo = await logoT;
        if (heroIdx != i) return;
        if (!string.IsNullOrEmpty(logo))
        {
            var lb = await Img.Get(logo, 840);
            if (heroIdx != i || lb == null) return;
            heroTitle.BeginAnimation(OpacityProperty, null); heroTitle.Opacity = 0; heroTitle.Visibility = Visibility.Collapsed;
            heroLogo.Visibility = Visibility.Visible; heroLogo.Source = lb; U.FadeIn(heroLogo, 220);
        }
        else heroTitle.Visibility = Visibility.Visible;
        var ov = await ovT;
        if (heroIdx == i && !string.IsNullOrWhiteSpace(ov)) heroPlot.Text = ov;
    }
}
