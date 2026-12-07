using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using Urrox.Services;

namespace Urrox.Ui;

/// <summary>بطاقة بوستر (فيلم/مسلسل): صورة TMDB أول (بدون كتابة)، ولو ما فيه صورة السيرفر</summary>
public class PosterCard : Button
{
    public const double W = 158, H = 237;
    readonly Image img = Img.New();
    readonly TextBlock title = U.T("", 13, U.Text2);
    readonly TextBlock fallback = U.T("", 14, U.Muted, FontWeights.SemiBold, 3);
    readonly Border favDot;
    Vod vod;

    public PosterCard()
    {
        Style = (Style)Application.Current.Resources["Bare"];
        Width = W; Margin = new Thickness(0, 0, 14, 0);
        VerticalAlignment = VerticalAlignment.Top;
        var art = new Grid { Width = W, Height = H, ClipToBounds = true };
        fallback.TextAlignment = TextAlignment.Center; fallback.Margin = new Thickness(12);
        fallback.VerticalAlignment = VerticalAlignment.Center; fallback.HorizontalAlignment = HorizontalAlignment.Center;
        art.Children.Add(fallback);
        art.Children.Add(img);
        favDot = new Border
        {
            Width = 26, Height = 26, CornerRadius = new CornerRadius(13), Background = U.B("#99000000"),
            HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Top, Margin = new Thickness(8),
            Child = new TextBlock { Text = "", FontFamily = U.Icons, FontSize = 12, Foreground = U.Red, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center },
            Visibility = Visibility.Collapsed,
        };
        art.Children.Add(favDot);
        var frame = new Border
        {
            CornerRadius = new CornerRadius(8), Background = U.Card, Child = art, BorderBrush = U.Line, BorderThickness = new Thickness(1),
            Effect = U.Shadow(18, 0.35),
        };
        art.Clip = new RectangleGeometry(new Rect(0, 0, W, H), 8, 8);
        U.HoverZoom(frame, 1.045);
        title.Margin = new Thickness(2, 8, 2, 0);
        var sp = new StackPanel();
        sp.Children.Add(frame); sp.Children.Add(title);
        Content = sp;
        Click += (_, _) => { if (vod != null) Nav.Details(vod); };
        DataContextChanged += (_, e) => { if (e.NewValue is Vod v) Bind(v); };
        var menu = new ContextMenu();
        var fav = new MenuItem();
        fav.Click += (_, _) => { if (vod != null) { Store.ToggleFav(vod.Kind, vod.Id); favDot.Visibility = Store.IsFav(vod.Kind, vod.Id) ? Visibility.Visible : Visibility.Collapsed; } };
        menu.Items.Add(fav);
        menu.Opened += (_, _) => fav.Header = vod != null && Store.IsFav(vod.Kind, vod.Id) ? "إزالة من المفضلة" : "إضافة للمفضلة";
        ContextMenu = menu;
    }

    public PosterCard(Vod v) : this() { Bind(v); }

    public async void Bind(Vod v)
    {
        vod = v;
        title.Text = v.Name;
        fallback.Text = Tmdb.Clean(v.Name).name;
        favDot.Visibility = Store.IsFav(v.Kind, v.Id) ? Visibility.Visible : Visibility.Collapsed;
        var cached = Tmdb.Cached("poster", v.Id, v.Series);
        if (cached != null) { Img.Set(img, cached.Length > 0 ? cached : v.Icon, 320); return; }
        img.Tag = "wait:" + v.Key; img.Source = null;
        // نستنى صورة الموقع شوي (ما نعرض صورة السيرفر وبعدين نبدلها)
        var t = Tmdb.Poster(v.Id, v.Series, v.Name, v.TmdbId);
        var done = await Task.WhenAny(t, Task.Delay(1500));
        if (vod != v) return;
        string url = done == t ? t.Result : null;
        Img.Set(img, string.IsNullOrEmpty(url) ? v.Icon : url, 320);
        if (done != t)
        {
            var late = await t;
            if (vod == v && !string.IsNullOrEmpty(late) && img.Source == null) Img.Set(img, late, 320);
        }
    }
}

/// <summary>بطاقة عريضة لمتابعة المشاهدة: صورة + شريط تقدم + اسم الحلقة</summary>
public class ContinueCard : Button
{
    public ContinueCard(HistoryItem h, Action open, Action remove)
    {
        Style = (Style)Application.Current.Resources["Bare"];
        Width = 300; Margin = new Thickness(0, 0, 14, 0); VerticalAlignment = VerticalAlignment.Top;
        var art = new Grid { Width = 300, Height = 169 };
        art.Clip = new RectangleGeometry(new Rect(0, 0, 300, 169), 8, 8);
        art.Children.Add(new Border { Background = U.Card });
        var img = Img.New();
        art.Children.Add(img);
        art.Children.Add(new Border
        {
            Background = new LinearGradientBrush(Colors.Transparent, Color.FromArgb(0xCC, 0, 0, 0), 90),
            Height = 70, VerticalAlignment = VerticalAlignment.Bottom,
        });
        var play = new Border
        {
            Width = 44, Height = 44, CornerRadius = new CornerRadius(22), Background = U.B("#B3000000"),
            Child = new TextBlock { Text = "", FontFamily = U.Icons, FontSize = 18, Foreground = U.White, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center, FlowDirection = FlowDirection.LeftToRight },
            Opacity = 0,
        };
        art.Children.Add(play);
        var pb = U.ProgressBar(h.Progress, 4);
        pb.VerticalAlignment = VerticalAlignment.Bottom; pb.Margin = new Thickness(12, 0, 12, 10);
        art.Children.Add(pb);
        var left = U.T(h.Dur > 0 ? $"باقي {Math.Max(1, (h.Dur - h.Pos) / 60)} د" : "", 12, U.Text2);
        left.VerticalAlignment = VerticalAlignment.Bottom; left.Margin = new Thickness(12, 0, 12, 20);
        art.Children.Add(left);
        var frame = new Border { CornerRadius = new CornerRadius(8), Child = art, BorderBrush = U.Line, BorderThickness = new Thickness(1), Effect = U.Shadow(18, 0.35) };
        U.HoverZoom(frame, 1.03);
        MouseEnter += (_, _) => play.Opacity = 1; MouseLeave += (_, _) => play.Opacity = 0;
        var sp = new StackPanel();
        sp.Children.Add(frame);
        var t1 = U.T(h.Title, 14, null, FontWeights.SemiBold); t1.Margin = new Thickness(2, 8, 2, 0);
        sp.Children.Add(t1);
        if (!string.IsNullOrEmpty(h.Sub)) { var t2 = U.T(h.Sub, 12, U.Muted); t2.Margin = new Thickness(2, 2, 2, 0); sp.Children.Add(t2); }
        Content = sp;
        Click += (_, _) => open();
        var menu = new ContextMenu();
        var rm = new MenuItem { Header = "إزالة من متابعة المشاهدة" };
        rm.Click += (_, _) => remove();
        menu.Items.Add(rm);
        ContextMenu = menu;
        Img.Set(img, h.Image, 600);
    }
}

/// <summary>بطاقة قناة صغيرة (للرئيسية والمفضلة)</summary>
public class ChannelCard : Button
{
    public ChannelCard(Channel c)
    {
        Style = (Style)Application.Current.Resources["Bare"];
        Width = 190; Margin = new Thickness(0, 0, 14, 0); VerticalAlignment = VerticalAlignment.Top;
        var box = new Border
        {
            Height = 107, CornerRadius = new CornerRadius(8), Background = U.Card, BorderBrush = U.Line, BorderThickness = new Thickness(1),
            Padding = new Thickness(26, 18, 26, 18),
        };
        var img = Img.New(Stretch.Uniform);
        box.Child = img;
        U.HoverZoom(box, 1.04);
        var sp = new StackPanel();
        sp.Children.Add(box);
        var t = U.T(c.Name, 13, U.Text2); t.Margin = new Thickness(2, 8, 2, 0);
        sp.Children.Add(t);
        Content = sp;
        Click += (_, _) => Nav.Live(c);
        Img.Set(img, c.Logo, 200);
    }
}
