using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using Urrox.Services;
using Urrox.Shell;
using Urrox.Ui;

namespace Urrox.Features;

/// <summary>
/// Program guide: time ruler across the top, one virtualized row per channel (logo + programs laid out on the timeline),
/// a red line at the current time, the current program highlighted. 3-hour window, paged with ◀ ▶. Click a channel to
/// watch, a program for its details. Data comes from the loaded XMLTV guide only.
/// </summary>
public class GuideView : View
{
    readonly List<Channel> chans;
    readonly VPage page = new();
    DateTime start;
    const double ChanW = 220, RowH = 68;
    readonly TimeSpan span = TimeSpan.FromHours(3);
    readonly Border detail = new() { Visibility = Visibility.Collapsed, CornerRadius = new CornerRadius(14), Padding = new Thickness(20), Margin = new Thickness(0, 0, 32, 32), HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Bottom, MaxWidth = 420, BorderThickness = new Thickness(1) };

    public GuideView(List<Channel> channels)
    {
        chans = channels;
        var now = DateTime.Now;
        start = new DateTime(now.Year, now.Month, now.Day, now.Hour, now.Minute >= 30 ? 30 : 0, 0).AddMinutes(-30);
        SetResourceReference(BackgroundProperty, "Bg");
        Children.Add(page);
        detail.SetResourceReference(Border.BackgroundProperty, "Menu");
        detail.SetResourceReference(Border.BorderBrushProperty, "Stroke");
        detail.Effect = Ds.Shadow();
        Children.Add(detail);
        SizeChanged += (_, _) => Build();
        Guide.Loaded += Build;
    }

    double TimelineW => Math.Max(300, ActualWidth - ChanW - 64);

    void Build()
    {
        if (ActualWidth <= 0) return;
        var blocks = new List<Block> { new(_ => Header()) };
        if (Guide.ChannelCount == 0)
            blocks.Add(new(_ => Ds.Empty(G.Guide, Loc.T("No program information"), Loc.T("Program guide (XMLTV)"),
                Ds.Btn(Ds.IconText(G.Settings, Loc.T("Settings")), "Soft", () => MainWindow.Current.Navigate("settings")))));
        else foreach (var c in chans) { var cc = c; blocks.Add(new(_ => Row(cc))); }
        page.ItemsSource = blocks;
    }

    FrameworkElement Header()
    {
        var p = new StackPanel { Margin = new Thickness(32, 26, 32, 8) };
        var top = new Grid();
        top.Children.Add(Ds.T(Loc.T("Guide"), Ds.PageTitle, "Text", FontWeights.Bold, true));
        var nav = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Center };
        nav.Children.Add(Ds.Btn(Ds.I(Loc.Arabic ? G.ChevronR : G.ChevronL, 13), "Soft", () => { start -= span; Build(); }, Loc.T("Previous")));
        var nowBtn = Ds.Btn(Ds.T(Loc.T("Now"), 13.5), "Soft", () => { var n = DateTime.Now; start = n.Date.AddHours(n.Hour).AddMinutes(-30); Build(); });
        nowBtn.Margin = new Thickness(8, 0, 8, 0);
        nav.Children.Add(nowBtn);
        nav.Children.Add(Ds.Btn(Ds.I(Loc.Arabic ? G.ChevronL : G.ChevronR, 13), "Soft", () => { start += span; Build(); }, Loc.T("Next")));
        top.Children.Add(nav);
        p.Children.Add(top);
        var day = Ds.T(start.ToString("dddd, d MMMM", Loc.Culture), 13, "Muted"); day.Margin = new Thickness(0, 4, 0, 14);
        p.Children.Add(day);
        // ruler
        var ruler = new Canvas { Height = 22, Margin = new Thickness(ChanW, 0, 0, 0), Width = TimelineW, HorizontalAlignment = HorizontalAlignment.Left, FlowDirection = FlowDirection.LeftToRight };
        for (var t = start; t < start + span; t = t.AddMinutes(30))
        {
            var x = X(t);
            var tb = Ds.T(t.ToString("HH:mm", Loc.Culture), 12, "Text2");
            Canvas.SetLeft(tb, x); ruler.Children.Add(tb);
        }
        p.Children.Add(ruler);
        return p;
    }

    double X(DateTime t) => (t - start).TotalSeconds / span.TotalSeconds * TimelineW;

    FrameworkElement Row(Channel c)
    {
        var g = new Grid { Height = RowH, Margin = new Thickness(32, 0, 32, 4), FlowDirection = FlowDirection.LeftToRight };
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(ChanW) });
        g.ColumnDefinitions.Add(new ColumnDefinition());
        var ch = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center, FlowDirection = Loc.Flow };
        var lb = new Border { Width = 56, Height = 42, CornerRadius = new CornerRadius(8), Padding = new Thickness(5) };
        lb.SetResourceReference(Border.BackgroundProperty, "Card");
        var lg = Img.New(Stretch.Uniform); Img.Set(lg, c.Logo, 120, false); lb.Child = lg;
        ch.Children.Add(lb);
        var nm = Ds.T(c.Name, 13.5, "Text", FontWeights.SemiBold); nm.Margin = new Thickness(10, 0, 8, 0); nm.VerticalAlignment = VerticalAlignment.Center; nm.MaxWidth = ChanW - 80;
        ch.Children.Add(nm);
        var chBtn = Ds.Btn(ch, "Plain", () => Play.Live(c, chans), c.Name);
        chBtn.Background = Brushes.Transparent; chBtn.HorizontalContentAlignment = HorizontalAlignment.Left;
        g.Children.Add(chBtn);

        var lane = new Canvas { ClipToBounds = true, Width = TimelineW, HorizontalAlignment = HorizontalAlignment.Left };
        var now = DateTime.Now;
        foreach (var p in Guide.Programs(c, start, start + span))
        {
            var x1 = Math.Max(0, X(p.Start)); var x2 = Math.Min(TimelineW, X(p.End));
            if (x2 - x1 < 3) continue;
            var live = p.Start <= now && p.End > now;
            var cell = new Border { Width = x2 - x1 - 4, Height = RowH - 8, CornerRadius = new CornerRadius(8), Padding = new Thickness(10, 6, 8, 6), BorderThickness = new Thickness(live ? 1.5 : 1) };
            cell.SetResourceReference(Border.BackgroundProperty, live ? "CardHover" : "Card");
            if (live) cell.BorderBrush = Dk.Red; else cell.SetResourceReference(Border.BorderBrushProperty, "Stroke");
            var col = new StackPanel { FlowDirection = Loc.Flow };
            col.Children.Add(Ds.T(p.Title, 13, "Text", FontWeights.SemiBold));
            col.Children.Add(Ds.T($"{p.Start:HH:mm} – {p.End:HH:mm}", 11.5, "Muted"));
            cell.Child = col;
            var pp = p;
            var b = Ds.Btn(cell, "Plain", () => Detail(c, pp), p.Title);
            b.Background = Brushes.Transparent;
            Canvas.SetLeft(b, x1); Canvas.SetTop(b, 4);
            lane.Children.Add(b);
        }
        if (now > start && now < start + span)
        {
            var line = new Border { Width = 2, Height = RowH, Background = Dk.Red, IsHitTestVisible = false };
            Canvas.SetLeft(line, X(now)); lane.Children.Add(line);
        }
        Grid.SetColumn(lane, 1); g.Children.Add(lane);
        return g;
    }

    void Detail(Channel c, Guide.Prog p)
    {
        var s = new StackPanel { FlowDirection = Loc.Flow };
        s.Children.Add(Ds.T(c.Name, 12.5, "Muted"));
        var t = Ds.Wrap(Ds.T(p.Title, 18, "Text", FontWeights.SemiBold)); t.Margin = new Thickness(0, 4, 0, 2);
        s.Children.Add(t);
        s.Children.Add(Ds.T($"{p.Start:ddd HH:mm} – {p.End:HH:mm}  ·  {(int)(p.End - p.Start).TotalMinutes}m", 12.5, "Text2"));
        if (!string.IsNullOrWhiteSpace(p.Desc)) { var d = Ds.Wrap(Ds.T(p.Desc, 13.5, "Text2"), 6); d.Margin = new Thickness(0, 10, 0, 0); s.Children.Add(d); }
        var row = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(0, 16, 0, 0) };
        if (p.Start <= DateTime.Now && p.End > DateTime.Now) { var w = Ds.Capsule(G.PlaySmall, Loc.T("Watch"), () => Play.Live(c, chans)); w.Height = 40; w.FontSize = 14; row.Children.Add(w); }
        var x = Ds.Btn(Ds.T(Loc.T("Close"), 13.5), "Soft", () => detail.Visibility = Visibility.Collapsed); x.Margin = new Thickness(row.Children.Count > 0 ? 10 : 0, 0, 0, 0);
        row.Children.Add(x);
        s.Children.Add(row);
        detail.Child = s;
        detail.Visibility = Visibility.Visible;
    }

    public override bool HandleKey(System.Windows.Input.KeyEventArgs e)
    {
        if (e.Key == System.Windows.Input.Key.Escape && detail.Visibility == Visibility.Visible) { detail.Visibility = Visibility.Collapsed; return true; }
        return false;
    }

    public override void OnClosed() => Guide.Loaded -= Build;
}
