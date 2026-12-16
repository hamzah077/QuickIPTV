using System.Globalization;
using System.Windows;
using System.Windows.Controls;
using Urrox.Services;
using Urrox.Shell;
using Urrox.Ui;

namespace Urrox.Features;

/// <summary>
/// "See All": adaptive, virtualized poster grid with sorting (recently added / title / release year / rating).
/// Only rows on screen exist; columns follow the window width.
/// </summary>
public class GridView : View
{
    readonly string title;
    readonly List<Vod> all;
    readonly bool series;
    readonly VPage page = new();
    string sort = "added";
    int cols;
    double pad = 44;
    const double Gap = 18;

    public GridView(string title, List<Vod> items, bool series)
    {
        this.title = title; all = items; this.series = series;
        Children.Add(page);
        SizeChanged += (_, _) => Relayout(false);
    }

    void Relayout(bool force)
    {
        pad = ActualWidth > 1400 ? 56 : ActualWidth > 1100 ? 44 : 32;
        var avail = ActualWidth - pad * 2;
        var c = Math.Max(2, (int)((avail + Gap) / (Cards.PosterW + Gap)));
        if (c == cols && !force) return;
        cols = c;
        var w = (avail - Gap * (c - 1)) / c;
        var sorted = Sorted();
        var blocks = new List<Block> { new(_ => Header(sorted.Count)) };
        for (int i = 0; i < sorted.Count; i += c)
        {
            var row = sorted.Skip(i).Take(c).ToList();
            blocks.Add(new(_ => Row(row, w)));
        }
        blocks.Add(new(_ => new Border { Height = 40 }));
        page.ItemsSource = blocks;
    }

    List<Vod> Sorted() => sort switch
    {
        "title" => all.OrderBy(v => Tmdb.Clean(v.Name).name, StringComparer.Create(CultureInfo.CurrentCulture, true)).ToList(),
        // release year ≠ date added: uses the provider's year (or the year in the name), unknown years last
        "year" => all.OrderByDescending(v => Year(v)).ThenByDescending(v => v.Added).ToList(),
        "rating" => all.OrderByDescending(v => double.TryParse(v.Rating, NumberStyles.Float, CultureInfo.InvariantCulture, out var r) ? r : -1).ToList(),
        _ => all.OrderByDescending(v => v.Added).ToList(),
    };

    static int Year(Vod v)
    {
        if (int.TryParse(v.Year, out var y) && y > 1900) return y;
        return int.TryParse(Tmdb.Clean(v.Name).year, out var y2) ? y2 : 0;
    }

    FrameworkElement Header(int count)
    {
        var g = new Grid { Margin = new Thickness(pad, 28, pad, 22) };
        g.ColumnDefinitions.Add(new ColumnDefinition());
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var left = new StackPanel();
        left.Children.Add(Ds.T(title, Ds.PageTitle, "Text", FontWeights.Bold, true));
        var c = Ds.T(Loc.F("{0} titles", count), Ds.Meta, "Text2"); c.Margin = new Thickness(0, 4, 0, 0);
        left.Children.Add(c);
        g.Children.Add(left);
        var seg = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Bottom };
        var segBox = Ds.Card(seg, 10, new Thickness(3));
        foreach (var (k, t) in new[] { ("added", "Recently added"), ("title", "Title"), ("year", "Release year"), ("rating", "Rating") })
        {
            var rb = new RadioButton { Content = Loc.T(t), Style = Ds.S("Segment"), GroupName = "sort" + GetHashCode(), IsChecked = sort == k };
            var key = k;
            rb.Checked += (_, _) => { if (sort == key) return; sort = key; Relayout(true); };
            seg.Children.Add(rb);
        }
        Grid.SetColumn(segBox, 1);
        g.Children.Add(segBox);
        return g;
    }

    FrameworkElement Row(List<Vod> row, double w)
    {
        var p = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(pad, 0, pad, Gap) };
        foreach (var v in row)
        {
            var vv = v;
            var card = Cards.Poster(vv, el => MainWindow.Current.Push(new DetailsView(vv), el), w);
            if (p.Children.Count > 0) card.Margin = new Thickness(Gap, 0, 0, 0);
            p.Children.Add(card);
        }
        return p;
    }
}
