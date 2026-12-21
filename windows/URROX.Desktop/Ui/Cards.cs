using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using Urrox.Services;

namespace Urrox.Ui;

/// <summary>Artwork choice: cached TMDB art first, the provider's image second. Never fetches from the IPTV server.</summary>
public static class Art
{
    public static string Poster(Vod v)
    {
        var p = Tmdb.Cached("poster", v.Id, v.Series);
        return string.IsNullOrEmpty(p) ? v.Icon : p;
    }
    public static string Backdrop(Vod v) => Tmdb.Cached("bd", v.Id, v.Series);
}

/// <summary>Cards used by shelves and grids</summary>
public static class Cards
{
    public const double PosterW = 150, PosterH = 225;

    /// <summary>2:3 portrait poster with rounded corners, hover lift and context menu</summary>
    public static Button Poster(Vod v, Action<FrameworkElement> open, double w = PosterW, Action<FrameworkElement> menu = null)
    {
        var h = w * 1.5;
        var g = new Grid { Width = w, Height = h };
        var bg = new Border { CornerRadius = new CornerRadius(10) };
        bg.SetResourceReference(Border.BackgroundProperty, "Skeleton");
        g.Children.Add(bg);
        // fallback title (visible until/unless artwork loads)
        var fb = Ds.Wrap(Ds.T(Tmdb.Display(v), 13, "Text2", FontWeights.SemiBold), 4);
        fb.Margin = new Thickness(12); fb.VerticalAlignment = VerticalAlignment.Bottom; fb.TextAlignment = TextAlignment.Center;
        g.Children.Add(fb);
        var img = Img.New();
        g.Children.Add(img);
        Ds.RoundClip(img, 10);
        var stroke = new Border { CornerRadius = new CornerRadius(10), BorderThickness = new Thickness(1), BorderBrush = new SolidColorBrush(Color.FromArgb(0x1A, 0xFF, 0xFF, 0xFF)), IsHitTestVisible = false };
        g.Children.Add(stroke);
        var url = Art.Poster(v);
        g.Loaded += (_, _) => { if (img.Source == null) Img.Set(img, url, (int)(w * 1.6)); };
        var b = Ds.Btn(g, "Plain", null, Tmdb.Display(v));
        b.Click += (_, _) => open(b);
        Motion.HoverLift(b, 1.04);
        Panel.SetZIndex(b, 0);
        b.MouseEnter += (_, _) => Panel.SetZIndex(b, 1);
        b.MouseLeave += (_, _) => Panel.SetZIndex(b, 0);
        AttachMenu(b, () => PosterMenu(v, b, open));
        return b;
    }

    static List<Ds.MenuEntry> PosterMenu(Vod v, FrameworkElement b, Action<FrameworkElement> open)
    {
        var fav = Store.IsFav(v.Kind, v.Id);
        return new()
        {
            new(Loc.T("Go to details"), G.Info, () => open(b)),
            new(Loc.T(fav ? "Remove from favorites" : "Add to favorites"), fav ? G.HeartFill : G.Heart, () => Store.ToggleFav(v.Kind, v.Id)),
        };
    }

    public static void AttachMenu(FrameworkElement e, Func<List<Ds.MenuEntry>> items)
    {
        e.ContextMenuOpening += (_, a) =>
        {
            a.Handled = true;
            var m = Ds.Menu(items());
            m.PlacementTarget = e;
            m.Placement = System.Windows.Controls.Primitives.PlacementMode.MousePoint;
            m.IsOpen = true;
        };
        e.ContextMenu = new ContextMenu();       // required for ContextMenuOpening to fire
    }

    /// <summary>
    /// Continue Watching: wide 16:9 thumbnail, play glyph, title, "S1 · E4 · 28m left", red progress, ⋯ menu.
    /// </summary>
    public static Button Continue(HistoryItem h, double w, Action resume, Action details, Action remove)
    {
        var ht = w * 9 / 16;
        var g = new Grid { Width = w, Height = ht };
        var bg = new Border { CornerRadius = new CornerRadius(12) };
        bg.SetResourceReference(Border.BackgroundProperty, "Skeleton");
        g.Children.Add(bg);
        var img = Img.New();
        g.Children.Add(img);
        Ds.RoundClip(img, 12);
        // bottom shade for text
        g.Children.Add(new Border
        {
            CornerRadius = new CornerRadius(12), IsHitTestVisible = false,
            Background = new LinearGradientBrush(new GradientStopCollection
            {
                new(Color.FromArgb(0, 0, 0, 0), 0.35), new(Color.FromArgb(0xC8, 0, 0, 0), 1),
            }, 90),
        });
        g.Children.Add(new Border { CornerRadius = new CornerRadius(12), BorderThickness = new Thickness(1), BorderBrush = new SolidColorBrush(Color.FromArgb(0x1A, 0xFF, 0xFF, 0xFF)), IsHitTestVisible = false });

        var info = new Grid { Margin = new Thickness(13, 0, 13, 11), VerticalAlignment = VerticalAlignment.Bottom };
        info.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        info.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        info.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        info.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        var play = new Grid { Width = 34, Height = 34, HorizontalAlignment = HorizontalAlignment.Left, Margin = new Thickness(0, 0, 0, 10) };
        play.Children.Add(new System.Windows.Shapes.Ellipse { Stroke = Dk.White, StrokeThickness = 1.8, Fill = new SolidColorBrush(Color.FromArgb(0x33, 0, 0, 0)) });
        var pg = Ds.IF(G.PlaySmall, 13, Dk.White); pg.Margin = new Thickness(2, 0, 0, 0);
        play.Children.Add(pg);
        info.Children.Add(play);
        var title = Ds.TF(h.Type == "episode" && !string.IsNullOrEmpty(h.Title) ? h.Title : h.Title, 15.5, Dk.White, FontWeights.SemiBold);
        Grid.SetRow(title, 1); info.Children.Add(title);
        var sub = h.Type == "episode" && h.Season > 0 ? Loc.F("S{0} · E{1}", h.Season, h.Ep) + " · " + Ds.Left(h.Pos, h.Dur) : Ds.Left(h.Pos, h.Dur);
        var st = Ds.TF(sub, 12.5, Dk.Text2); st.Margin = new Thickness(0, 2, 0, 8);
        Grid.SetRow(st, 2); info.Children.Add(st);
        var bottom = new Grid();
        bottom.ColumnDefinitions.Add(new ColumnDefinition());
        bottom.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var pr = Ds.Progress(h.Progress, 3.5); pr.VerticalAlignment = VerticalAlignment.Center; pr.Margin = new Thickness(0, 0, 14, 0);
        bottom.Children.Add(pr);
        var moreBtn = Ds.Btn(Ds.IF(G.More, 15, Dk.White), "Plain", null, Loc.T("More"));
        moreBtn.Background = Brushes.Transparent;
        Grid.SetColumn(moreBtn, 1); bottom.Children.Add(moreBtn);
        Grid.SetRow(bottom, 3); info.Children.Add(bottom);
        g.Children.Add(info);

        // artwork: TMDB backdrop (cached) → saved image (episode still / poster)
        g.Loaded += (_, _) =>
        {
            if (img.Source != null) return;
            var id = h.Type == "episode" ? h.SeriesId : h.Key.Split(':').LastOrDefault();
            var bd = Tmdb.Cached("bd", id ?? "", h.Type == "episode");
            Img.Set(img, string.IsNullOrEmpty(bd) ? h.Image : bd, (int)(w * 1.5));
        };

        var b = Ds.Btn(g, "Plain", resume, h.Title + " · " + sub);
        List<Ds.MenuEntry> Menu() => new()
        {
            new(Loc.T("Resume"), G.PlaySmall, resume),
            new(Loc.T("Go to details"), G.Info, details),
            Ds.Sep,
            new(Loc.T("Remove from Continue Watching"), G.Delete, remove),
        };
        moreBtn.Click += (_, e) => { e.Handled = true; Ds.ShowMenu(moreBtn, Menu()); };
        AttachMenu(b, Menu);
        // subtle feedback: brighten, no enlargement
        b.MouseEnter += (_, _) => img.Opacity = 0.85;
        b.MouseLeave += (_, _) => img.Opacity = 1;
        return b;
    }

    /// <summary>Live channel card: logo, name, now-playing title and its progress</summary>
    public static Button Channel(Services.Channel c, double w, Action play, (DateTime s, DateTime e, string t)? now = null)
    {
        var g = new Grid { Width = w, Height = w * 9 / 16 };
        var bg = new Border { CornerRadius = new CornerRadius(12), BorderThickness = new Thickness(1) };
        bg.SetResourceReference(Border.BackgroundProperty, "Card");
        bg.SetResourceReference(Border.BorderBrushProperty, "Stroke");
        g.Children.Add(bg);
        var logo = Img.New(Stretch.Uniform);
        logo.Margin = new Thickness(w * 0.2, 16, w * 0.2, 54);
        g.Children.Add(logo);
        g.Loaded += (_, _) => { if (logo.Source == null) Img.Set(logo, c.Logo, 240); };
        var live = new Border { Background = Dk.Red, CornerRadius = new CornerRadius(4), Padding = new Thickness(6, 2, 6, 2), HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Top, Margin = new Thickness(10) };
        live.Child = Ds.TF(Loc.T("LIVE"), 10, Dk.White, FontWeights.Bold);
        g.Children.Add(live);
        var info = new StackPanel { VerticalAlignment = VerticalAlignment.Bottom, Margin = new Thickness(12, 0, 12, 10) };
        info.Children.Add(Ds.T(c.Name, 13.5, "Text", FontWeights.SemiBold));
        if (now is { } n)
        {
            info.Children.Add(Ds.T(n.t, 12, "Text2"));
            var p = (DateTime.Now - n.s).TotalSeconds / Math.Max(1, (n.e - n.s).TotalSeconds);
            var pr = Ds.Progress(p, 3, false); pr.Margin = new Thickness(0, 6, 0, 0);
            info.Children.Add(pr);
        }
        g.Children.Add(info);
        var b = Ds.Btn(g, "Plain", play, c.Name);
        Motion.HoverLift(b, 1.03);
        return b;
    }
}
