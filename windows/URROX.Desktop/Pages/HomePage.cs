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
    readonly Image heroBg = Img.New(), heroBg2 = Img.New(), heroLogo = Img.New(Stretch.Uniform);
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

    public override string Section => "home";

    public HomePage()
    {
        // الخلفية: صورتين فوق بعض عشان التبديل يكون بتلاشي ناعم
        hero.ClipToBounds = true;
        hero.Children.Add(heroBg);
        hero.Children.Add(heroBg2);
        hero.Children.Add(new Border { Background = new LinearGradientBrush(new GradientStopCollection { new GradientStop(Color.FromArgb(0xF2, 0x0F, 0x0F, 0x11), 0), new GradientStop(Color.FromArgb(0x80, 0x0F, 0x0F, 0x11), 0.45), new GradientStop(Color.FromArgb(0, 0, 0, 0), 0.8) }, new Point(0, 0), new Point(1, 0)) { } });
        hero.Children.Add(new Border { Background = new LinearGradientBrush(new GradientStopCollection { new GradientStop(Color.FromArgb(0, 0x0F, 0x0F, 0x11), 0.55), new GradientStop(Color.FromArgb(0xFF, 0x0F, 0x0F, 0x11), 1) }, new Point(0, 0), new Point(0, 1)) });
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
        var movies = await Catalog.Movies();
        var series = await Catalog.Series();
        if (my != stamp) return;
        if (movies.Count == 0 && series.Count == 0)
        {
            shelves.Children.Clear();
            shelves.Children.Add(U.Empty("", "ما قدر يجيب القوائم من السيرفر", "تأكد من النت أو من الاشتراك، وجرب تحديث القوائم من قائمة الحساب"));
            return;
        }
        BuildShelves(movies, series);
        if (!built)
        {
            // الواجهة: أحدث المضاف من الأفلام والمسلسلات (اللي لها خلفية بموقع TMDB)
            picks = movies.OrderByDescending(m => m.Added).Take(6).Concat(series.OrderByDescending(m => m.Added).Take(6))
                .OrderByDescending(m => m.Added).Take(8).ToList();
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
    }

    void BuildShelves(List<Vod> movies, List<Vod> series)
    {
        shelves.Children.Clear();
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

    async void AddChannels(List<string> ids)
    {
        var all = await Catalog.Live();
        var list = ids.Select(id => all.FirstOrDefault(c => c.Id == id)).Where(c => c != null).Take(30).ToList();
        if (list.Count > 0) shelves.Children.Insert(Math.Min(1, shelves.Children.Count), U.Shelf("قنواتي", list.Select(c => (UIElement)new ChannelCard(c)), () => Nav.Go("live")));
    }

    async void ShowHero(int i)
    {
        if (picks.Count == 0) return;
        i = ((i % picks.Count) + picks.Count) % picks.Count;
        heroIdx = i;
        var v = picks[i];
        var my = stamp;
        for (int k = 0; k < heroDots.Children.Count; k++)
            if (((Button)heroDots.Children[k]).Content is Border b) { b.Width = k == i ? 18 : 6; b.Background = k == i ? Brushes.White : U.Faint; }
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
        heroBg2.Source = bmp; heroBg2.Opacity = 0;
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
