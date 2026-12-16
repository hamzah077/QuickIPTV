using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Animation;
using Urrox.Services;
using Urrox.Shell;
using Urrox.Ui;

namespace Urrox.Features;

/// <summary>Hero items + selected index. Lives in the page so the selection survives virtualization and navigation.</summary>
public class HeroState
{
    public List<Vod> Items = new();
    public int Index;
}

/// <summary>
/// Cinematic hero: full-bleed backdrop (gentle Ken Burns drift), adaptive shading into the page, TMDB title logo,
/// "Movie · Genre · Year", short overview, white Play/Resume capsule + glass favorite, page dots, auto-rotation,
/// top-trailing glass toolbar (search, teaser sound, account). After the hero settles the official teaser fades in on
/// the trailing side; the artwork stays until playback is confirmed.
/// </summary>
public class Hero : Grid
{
    readonly HeroState st;
    readonly Image back = Img.New(), backB = Img.New();
    readonly ScaleTransform drift = new(1, 1);
    readonly Grid teaserBox = new() { HorizontalAlignment = HorizontalAlignment.Right, Opacity = 0, IsHitTestVisible = false };
    readonly Grid teaserPanel = new();
    readonly StackPanel text = new() { VerticalAlignment = VerticalAlignment.Bottom };
    readonly TextBlock meta = Ds.TF("", 15, Dk.Text2);
    readonly Grid titleSlot = new() { Height = 120, HorizontalAlignment = HorizontalAlignment.Left };
    readonly TextBlock overview = Ds.Wrap(Ds.TF("", 16, Dk.Text2), 2);
    readonly StackPanel actions = new() { Orientation = Orientation.Horizontal, Margin = new Thickness(0, 26, 0, 0) };
    readonly StackPanel dots = new() { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Bottom, Margin = new Thickness(0, 0, 0, 22) };
    readonly Button soundBtn;
    readonly Border shadeLeft = new(), shadeBottom = new();
    readonly System.Windows.Threading.DispatcherTimer rotate = new() { Interval = TimeSpan.FromSeconds(9) };
    readonly System.Windows.Threading.DispatcherTimer settle = new() { Interval = TimeSpan.FromSeconds(2.5) };
    bool frontIsA = true;
    int shownIndex = -1;
    CancellationTokenSource cts;

    public Hero(HeroState state)
    {
        st = state;
        ClipToBounds = true;
        Focusable = true;
        FocusVisualStyle = null;
        System.Windows.Automation.AutomationProperties.SetName(this, "Featured");
        FlowDirection = FlowDirection.LeftToRight;      // artwork is never mirrored; text side follows the language below

        foreach (var im in new[] { backB, back })
        {
            im.HorizontalAlignment = HorizontalAlignment.Stretch;
            im.RenderTransformOrigin = new Point(0.7, 0.3);
            im.RenderTransform = drift;
            Children.Add(im);
        }
        backB.Opacity = 0;

        // teaser on the trailing side, 16:9 at full hero height, feathered into the artwork
        teaserBox.Children.Add(teaserPanel);
        teaserBox.Children.Add(new Border { Background = Feather(0, 0.18), IsHitTestVisible = false, RenderTransformOrigin = new Point(0.5, 0.5), RenderTransform = new ScaleTransform(Loc.Arabic ? -1 : 1, 1) });
        teaserBox.HorizontalAlignment = Loc.Arabic ? HorizontalAlignment.Left : HorizontalAlignment.Right;
        teaserBox.Children.Add(new Border { Background = new LinearGradientBrush(new GradientStopCollection { new(Color.FromArgb(0, 8, 9, 11), 0.7), new(Color.FromArgb(0xFF, 8, 9, 11), 1) }, 90), IsHitTestVisible = false });
        Children.Add(teaserBox);
        SizeChanged += (_, _) => teaserBox.Width = ActualHeight * 16 / 9;

        Children.Add(shadeLeft);
        Children.Add(shadeBottom);
        Theme.Changed += Shade;
        Shade();

        // text block (leading side)
        var tb = new Grid { Margin = new Thickness(56, 0, 56, 62), VerticalAlignment = VerticalAlignment.Bottom, MaxWidth = 620 };
        tb.Children.Add(text);
        text.Children.Add(meta);
        titleSlot.Margin = new Thickness(0, 10, 0, 14);
        text.Children.Add(titleSlot);
        overview.MaxWidth = 520;
        text.Children.Add(overview);
        text.Children.Add(actions);
        Children.Add(tb);
        tb.HorizontalAlignment = Loc.Arabic ? HorizontalAlignment.Right : HorizontalAlignment.Left;
        text.FlowDirection = Loc.Flow;

        Children.Add(dots);

        // prev/next on hover
        var prev = Ds.Glass(G.ChevronL, Loc.T("Previous"), () => Go(st.Index - 1), 40, 14);
        var next = Ds.Glass(G.ChevronR, Loc.T("Next"), () => Go(st.Index + 1), 40, 14);
        prev.HorizontalAlignment = HorizontalAlignment.Left; next.HorizontalAlignment = HorizontalAlignment.Right;
        prev.Margin = next.Margin = new Thickness(12, 0, 12, 0);
        prev.Opacity = next.Opacity = 0;
        Children.Add(prev); Children.Add(next);
        MouseEnter += (_, _) => { Motion.Fade(prev, 1, Motion.Fast); Motion.Fade(next, 1, Motion.Fast); rotate.Stop(); };
        MouseLeave += (_, _) => { Motion.Fade(prev, 0, Motion.Fast); Motion.Fade(next, 0, Motion.Fast); if (!Teaser.Playing) rotate.Start(); };

        // top-trailing toolbar
        var bar = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Top, Margin = new Thickness(0, 20, 28, 0) };
        bar.Children.Add(Ds.Glass(G.Search, Loc.T("Search"), () => MainWindow.Current.OpenSearch()));
        soundBtn = Ds.Glass(Teaser.Muted ? G.Mute : G.Volume, Loc.T(Teaser.Muted ? "Teaser sound on" : "Teaser sound off"), () => Teaser.SetMuted(!Teaser.Muted));
        soundBtn.Margin = new Thickness(14, 0, 0, 0);
        bar.Children.Add(soundBtn);
        var acct = AccountButton.Create();
        acct.Margin = new Thickness(14, 0, 0, 0);
        bar.Children.Add(acct);
        Children.Add(bar);
        Teaser.MuteChanged += OnMute;

        rotate.Tick += (_, _) => { if (!Teaser.Playing && !IsMouseOver) Go(st.Index + 1); };
        settle.Tick += (_, _) => { settle.Stop(); StartTeaser(); };
        Loaded += (_, _) => { Show(st.Index, false); rotate.Start(); StartDrift(); };
        Unloaded += (_, _) => Halt();
        KeyDown += (_, e) =>
        {
            var fwd = Loc.Arabic ? Key.Left : Key.Right;
            var bwd = Loc.Arabic ? Key.Right : Key.Left;
            if (e.Key == fwd) { Go(st.Index + 1); e.Handled = true; }
            else if (e.Key == bwd) { Go(st.Index - 1); e.Handled = true; }
        };
    }

    public static double HeightFor(double pageHeight) => Math.Clamp(pageHeight * 0.56, 380, 640);

    void OnMute()
    {
        soundBtn.Content = Ds.IF(Teaser.Muted ? G.Mute : G.Volume, 17, Dk.White);
        soundBtn.ToolTip = Loc.T(Teaser.Muted ? "Teaser sound on" : "Teaser sound off");
    }

    static Brush Feather(double a, double b) => new LinearGradientBrush(new GradientStopCollection
        { new(Color.FromArgb(0xFF, 8, 9, 11), a), new(Color.FromArgb(0, 8, 9, 11), b) }, 0);

    void Shade()
    {
        var bg = Theme.C("Bg");
        var t = Color.FromArgb(0, bg.R, bg.G, bg.B);
        // leading side darkens for the text (dark scrim even in light theme: text over art is always white)
        var ink = Color.FromArgb(0xF0, 8, 9, 11); var none = Color.FromArgb(0, 8, 9, 11);
        shadeLeft.Background = Loc.Arabic
            ? new LinearGradientBrush(new GradientStopCollection { new(none, 0.35), new(ink, 1.0) }, 0)
            : new LinearGradientBrush(new GradientStopCollection { new(ink, 0), new(Color.FromArgb(0xB0, 8, 9, 11), 0.32), new(none, 0.68) }, 0);
        shadeLeft.IsHitTestVisible = false;
        // blend into the page below
        shadeBottom.Background = new LinearGradientBrush(new GradientStopCollection { new(t, 0.55), new(Color.FromArgb(0xC0, bg.R, bg.G, bg.B), 0.86), new(bg, 1) }, 90);
        shadeBottom.IsHitTestVisible = false;
    }

    void StartDrift()
    {
        if (Motion.Reduced) return;
        var a = new DoubleAnimation(1.0, 1.06, TimeSpan.FromSeconds(22)) { AutoReverse = true, RepeatBehavior = RepeatBehavior.Forever, EasingFunction = Motion.InOut };
        drift.BeginAnimation(ScaleTransform.ScaleXProperty, a);
        drift.BeginAnimation(ScaleTransform.ScaleYProperty, a);
    }

    void Halt()
    {
        rotate.Stop(); settle.Stop(); cts?.Cancel();
        Teaser.StopIfIn(teaserPanel);
        Teaser.MuteChanged -= OnMute;
        Theme.Changed -= Shade;
        drift.BeginAnimation(ScaleTransform.ScaleXProperty, null);
        drift.BeginAnimation(ScaleTransform.ScaleYProperty, null);
    }

    /// <summary>The page went to the background (navigation, player): stop the teaser and the rotation</summary>
    public void Pause() { rotate.Stop(); settle.Stop(); Teaser.StopIfIn(teaserPanel); Motion.Fade(teaserBox, 0, Motion.Fast); }
    public void Resume() { if (IsLoaded) { rotate.Start(); settle.Start(); } }

    void Go(int i)
    {
        if (st.Items.Count == 0) return;
        st.Index = ((i % st.Items.Count) + st.Items.Count) % st.Items.Count;
        Show(st.Index, true);
    }

    async void Show(int i, bool animate)
    {
        if (st.Items.Count == 0) return;
        i = Math.Clamp(i, 0, st.Items.Count - 1);
        if (i == shownIndex) return;
        shownIndex = i;
        cts?.Cancel(); cts = new CancellationTokenSource();
        var ct = cts.Token;
        settle.Stop();
        Teaser.StopIfIn(teaserPanel);
        Motion.Fade(teaserBox, 0, Motion.Fast);
        BuildDots();
        var v = st.Items[i];

        // text (cached data first, TMDB fills in)
        meta.Text = MetaLine(v, null);
        overview.Text = v.Plot ?? "";
        SetTitle(v, Tmdb.Cached("logo", v.Id, v.Series));
        BuildActions(v);
        if (animate) { text.Opacity = 0; Motion.Fade(text, 1, Motion.Slow); }

        // artwork: cross-fade between two images so loading never flashes black
        var front = frontIsA ? back : backB; var rear = frontIsA ? backB : back;
        var bd = Art.Backdrop(v);
        if (string.IsNullOrEmpty(bd)) bd = await Tmdb.Backdrop(v.Id, v.Series, v.Name, v.TmdbId);
        if (ct.IsCancellationRequested) return;
        var url = string.IsNullOrEmpty(bd) ? Art.Poster(v) : bd;
        var bmp = await Img.Get(url, 1600);
        if (ct.IsCancellationRequested) return;
        rear.Source = bmp;
        rear.Stretch = Stretch.UniformToFill;
        rear.VerticalAlignment = VerticalAlignment.Top;
        Motion.Fade(rear, 1, animate ? Motion.Hero : TimeSpan.Zero);
        Motion.Fade(front, 0, animate ? Motion.Hero : TimeSpan.Zero);
        frontIsA = !frontIsA;

        var meta2 = await Tmdb.Details(v.Id, v.Series, v.Name, v.TmdbId);
        if (ct.IsCancellationRequested) return;
        if (meta2 != null)
        {
            meta.Text = MetaLine(v, meta2);
            if (!string.IsNullOrWhiteSpace(meta2.Overview)) overview.Text = meta2.Overview;
        }
        var logo = await Tmdb.Logo(v.Id, v.Series, v.Name, v.TmdbId);
        if (ct.IsCancellationRequested) return;
        SetTitle(v, logo);
        settle.Start();
    }

    static string MetaLine(Vod v, Tmdb.Meta m)
    {
        var parts = new List<string> { Loc.T(v.Series ? "Series" : "Movie") };
        if (m?.Genres?.Count > 0) parts.Add(m.Genres[0]);
        var y = !string.IsNullOrEmpty(m?.Year) ? m.Year : v.Year;
        if (!string.IsNullOrEmpty(y)) parts.Add(y);
        return string.Join(" · ", parts);
    }

    void SetTitle(Vod v, string logo)
    {
        titleSlot.Children.Clear();
        if (!string.IsNullOrEmpty(logo))
        {
            var im = Img.New(Stretch.Uniform);
            im.MaxWidth = 440; im.MaxHeight = 120; im.HorizontalAlignment = Loc.Arabic ? HorizontalAlignment.Right : HorizontalAlignment.Left;
            im.VerticalAlignment = VerticalAlignment.Bottom;
            Img.Set(im, logo, 880);
            titleSlot.Children.Add(im);
            return;
        }
        var name = Tmdb.Clean(v.Name).name;
        if (string.IsNullOrEmpty(name)) name = v.Name;
        var t = Ds.TF(name.ToUpperInvariant(), name.Length > 18 ? 38 : 54, Dk.White, FontWeights.Light, true);
        t.VerticalAlignment = VerticalAlignment.Bottom;
        t.TextWrapping = TextWrapping.Wrap; t.MaxWidth = 600;
        if (!Loc.Arabic && name.Length <= 12) TextBlockSpacing(t);
        titleSlot.Children.Add(t);
    }

    /// <summary>Wide letter-spacing for short Latin titles (the reference's "H O R I Z O N" look)</summary>
    static void TextBlockSpacing(TextBlock t) => t.Text = string.Join(" ", t.Text.ToCharArray()).Replace("   ", "  ");

    void BuildActions(Vod v)
    {
        actions.Children.Clear();
        var resume = ResumeOf(v);
        var play = Ds.Capsule(G.PlaySmall, Loc.T(resume != null ? "Resume" : "Play"), () => Play.Vod(v, (FrameworkElement)this));
        play.MinWidth = 190;
        actions.Children.Add(play);
        var fav = Store.IsFav(v.Kind, v.Id);
        Button favBtn = null;
        favBtn = Ds.Glass(fav ? G.HeartFill : G.Heart, Loc.T(fav ? "Remove from favorites" : "Add to favorites"), () =>
        {
            Store.ToggleFav(v.Kind, v.Id);
            var on = Store.IsFav(v.Kind, v.Id);
            favBtn.Content = Ds.IF(on ? G.HeartFill : G.Heart, 17, on ? Dk.Red : Dk.White);
        }, 50);
        if (fav) favBtn.Content = Ds.IF(G.HeartFill, 17, Dk.Red);
        favBtn.Margin = new Thickness(16, 0, 0, 0);
        actions.Children.Add(favBtn);
        var info = Ds.Glass(G.Info, Loc.T("More info"), () => MainWindow.Current.Push(new DetailsView(v), this), 50);
        info.Margin = new Thickness(12, 0, 0, 0);
        actions.Children.Add(info);
    }

    public static HistoryItem ResumeOf(Vod v)
    {
        if (!v.Series) { var h = Store.Find("movie:" + v.Id); return h != null && !h.Finished && h.Pos > 30 ? h : null; }
        return Store.History.FirstOrDefault(h => h.Type == "episode" && h.SeriesId == v.Id && !h.Finished);
    }

    void BuildDots()
    {
        dots.Children.Clear();
        if (st.Items.Count < 2) return;
        for (int k = 0; k < st.Items.Count; k++)
        {
            var on = k == st.Index;
            var d = new Border { Width = on ? 22 : 14, Height = 5, CornerRadius = new CornerRadius(2.5), Margin = new Thickness(4, 0, 4, 0), Background = on ? Dk.White : Dk.Track };
            var idx = k;
            var b = Ds.Btn(d, "Plain", () => Go(idx), $"{k + 1} / {st.Items.Count}");
            b.Padding = new Thickness(0, 8, 0, 8);
            dots.Children.Add(b);
        }
    }

    async void StartTeaser()
    {
        if (!Store.Data.HeroTrailer || !IsVisible || st.Items.Count == 0 || Playback.PlayerView.Current != null) return;
        var v = st.Items[st.Index];
        var key = shownIndex;
        var ids = await Tmdb.Trailers(v.Id, v.Series, v.Name, v.TmdbId);
        if (key != shownIndex || ids.Count == 0 || !IsVisible) return;
        rotate.Stop();
        Teaser.Play(teaserPanel, ids,
            started: () => Motion.Fade(teaserBox, 1, Motion.Hero),
            ended: () => { Motion.Fade(teaserBox, 0, Motion.Slow); if (!IsMouseOver) rotate.Start(); });
    }
}

/// <summary>Round avatar with the account's initial; opens the account menu (switch / add / settings)</summary>
public static class AccountButton
{
    public static Button Create()
    {
        var a = Store.Current;
        var name = string.IsNullOrWhiteSpace(a?.Name) ? a?.Username ?? "?" : a.Name;
        var g = new Grid { Height = 48 };
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var circle = new Grid { Width = 48, Height = 48 };
        circle.Children.Add(new System.Windows.Shapes.Ellipse
        {
            Fill = new LinearGradientBrush(Color.FromRgb(0x3A, 0x3D, 0x45), Color.FromRgb(0x1B, 0x1D, 0x22), 45),
            Stroke = Dk.GlassStroke, StrokeThickness = 1,
        });
        circle.Children.Add(Ds.TF(name.Length > 0 ? name[..1].ToUpperInvariant() : "?", 19, Dk.White, FontWeights.SemiBold));
        ((TextBlock)circle.Children[1]).HorizontalAlignment = HorizontalAlignment.Center;
        ((TextBlock)circle.Children[1]).VerticalAlignment = VerticalAlignment.Center;
        g.Children.Add(circle);
        var ch = Ds.IF(G.ChevronD, 11, Dk.White); ch.Margin = new Thickness(8, 0, 0, 0);
        Grid.SetColumn(ch, 1); g.Children.Add(ch);
        var b = Ds.Btn(g, "Plain", null, Loc.T("Account") + " · " + name);
        b.Background = Brushes.Transparent;
        b.Click += (_, _) => Ds.ShowMenu(b, Entries());
        return b;
    }

    static List<Ds.MenuEntry> Entries()
    {
        var list = new List<Ds.MenuEntry>();
        foreach (var acc in Store.Data.Accounts)
        {
            var label = string.IsNullOrWhiteSpace(acc.Name) ? acc.Username : acc.Name;
            var cur = acc.Id == Store.Current?.Id;
            list.Add(new(label, G.Account, () =>
            {
                if (cur) return;
                Store.Data.CurrentId = acc.Id; Store.Save();
                MainWindow.Current.AccountChanged();
            }, cur));
        }
        list.Add(Ds.Sep);
        list.Add(new(Loc.T("Add account"), G.Add, () => MainWindow.Current.Push(new LoginView(null))));
        list.Add(new(Loc.T("Account"), G.Info, () => MainWindow.Current.Push(new AccountView(Store.Current))));
        list.Add(new(Loc.T("Settings"), G.Settings, () => MainWindow.Current.Navigate("settings")));
        return list;
    }
}
