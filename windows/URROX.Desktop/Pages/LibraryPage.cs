using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using Urrox.Services;
using Urrox.Ui;

namespace Urrox.Pages;

/// <summary>صف من البوسترات (القائمة الافتراضية تعيد استخدامه وقت التمرير)</summary>
public class PosterRowView : StackPanel
{
    public PosterRowView()
    {
        Orientation = Orientation.Horizontal;
        Margin = new Thickness(0, 0, 0, 22);
        DataContextChanged += (_, e) => Bind(e.NewValue as List<Vod>);
    }

    void Bind(List<Vod> row)
    {
        if (row == null) return;
        while (Children.Count < row.Count) Children.Add(new PosterCard());
        for (int i = 0; i < Children.Count; i++)
        {
            var c = (PosterCard)Children[i];
            if (i < row.Count) { c.Visibility = Visibility.Visible; c.Bind(row[i]); }
            else c.Visibility = Visibility.Hidden;
        }
    }
}

/// <summary>الأفلام أو المسلسلات: التصنيفات يمين والشبكة جنبها، مع ترتيب</summary>
public class LibraryPage : View
{
    readonly bool series;
    readonly ListBox cats = new() { Style = (Style)Application.Current.Resources["Plain"] };
    readonly ListBox grid = new();
    readonly TextBlock title = U.T("", 26, null, FontWeights.SemiBold);
    readonly TextBlock count = U.T("", 13, U.Muted);
    readonly Button sort;
    int sortIdx;
    readonly Grid main = new();
    readonly ContentControl overlay = new();
    List<Vod> all = new(), shown = new();
    List<Category> categories = new();
    string catId = "*";
    int perRow = 5;
    bool loaded;

    public override string Section => series ? "series" : "movies";

    readonly string startCat;

    public LibraryPage(bool series, string category = null)
    {
        this.series = series;
        startCat = category;
        main.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(250) });
        main.ColumnDefinitions.Add(new ColumnDefinition());

        var left = new DockPanel { Margin = new Thickness(16, 22, 8, 10) };
        var ct = U.T("التصنيفات", 13, U.Muted, FontWeights.SemiBold); ct.Margin = new Thickness(10, 0, 0, 10);
        DockPanel.SetDock(ct, Dock.Top);
        left.Children.Add(ct);
        cats.ItemTemplate = U.Template<CatRowView>();
        left.Children.Add(cats);
        var leftB = new Border { BorderBrush = U.Line, BorderThickness = new Thickness(0, 0, 1, 0), Child = left };
        main.Children.Add(leftB);

        var right = new DockPanel();
        Grid.SetColumn(right, 1);
        var head = new DockPanel { Margin = new Thickness(32, 22, 32, 16) };
        sort = U.Picker("الترتيب", new[] { "المضاف حديثاً", "الاسم (أ-ي)", "التقييم", "سنة الإصدار" }, 0, i => { sortIdx = i; Apply(); });
        sort.VerticalAlignment = VerticalAlignment.Center;
        DockPanel.SetDock(sort, Dock.Right);
        head.Children.Add(sort);
        var hs = new StackPanel { Orientation = Orientation.Horizontal };
        hs.Children.Add(title);
        count.VerticalAlignment = VerticalAlignment.Bottom; count.Margin = new Thickness(12, 0, 0, 5);
        hs.Children.Add(count);
        head.Children.Add(hs);
        DockPanel.SetDock(head, Dock.Top);
        right.Children.Add(head);

        grid.Background = Brushes.Transparent; grid.BorderThickness = new Thickness(0);
        grid.Padding = new Thickness(32, 0, 16, 0);
        grid.FocusVisualStyle = null;
        ScrollViewer.SetHorizontalScrollBarVisibility(grid, ScrollBarVisibility.Disabled);
        VirtualizingPanel.SetIsVirtualizing(grid, true);
        VirtualizingPanel.SetVirtualizationMode(grid, VirtualizationMode.Recycling);
        VirtualizingPanel.SetScrollUnit(grid, ScrollUnit.Pixel);
        VirtualizingPanel.SetCacheLength(grid, new VirtualizationCacheLength(2));
        VirtualizingPanel.SetCacheLengthUnit(grid, VirtualizationCacheLengthUnit.Page);
        grid.ItemTemplate = U.Template<PosterRowView>();
        grid.ItemContainerStyle = RowItemStyle();
        var g2 = new Grid();
        g2.Children.Add(grid);
        g2.Children.Add(overlay);
        right.Children.Add(g2);
        main.Children.Add(right);
        Content = main;

        cats.SelectionChanged += (_, _) => { if (cats.SelectedItem is Category c) { catId = c.Id; Apply(); } };
        grid.SizeChanged += (_, _) => { var n = PerRow(); if (n != perRow) { perRow = n; Chunk(); } };
        title.Text = series ? "مسلسلات" : "أفلام";
    }

    static Style RowItemStyle()
    {
        var s = new Style(typeof(ListBoxItem));
        s.Setters.Add(new Setter(Control.TemplateProperty, NoChrome()));
        s.Setters.Add(new Setter(FocusVisualStyleProperty, null));
        s.Setters.Add(new Setter(Control.FocusableProperty, false));
        return s;
    }

    static ControlTemplate NoChrome()
    {
        var t = new ControlTemplate(typeof(ListBoxItem));
        t.VisualTree = new FrameworkElementFactory(typeof(ContentPresenter));
        return t;
    }

    int PerRow() => Math.Max(1, (int)((grid.ActualWidth - 32 - 16 - 10) / (PosterCard.W + 14)));

    public override async void Shown()
    {
        if (loaded) return;
        overlay.Content = U.Loading();
        all = await Catalog.Vods(series);
        categories = await Catalog.Cats(series ? "series" : "movie");
        loaded = true;
        overlay.Content = null;
        var counts = all.GroupBy(v => v.CategoryId ?? "").ToDictionary(g => g.Key, g => g.Count());
        foreach (var c in categories) c.Count = counts.TryGetValue(c.Id ?? "", out var n) ? n : 0;
        var items = new List<Category> { new() { Id = "*", Name = "الكل", Count = all.Count } };
        if (Store.Favs(series ? "series" : "movie").Count > 0) items.Add(new Category { Id = "fav", Name = "المفضلة" });
        items.AddRange(categories.Where(c => counts.ContainsKey(c.Id ?? "")));
        cats.ItemsSource = items;
        var sel = startCat == null ? null : items.FirstOrDefault(c => c.Id == startCat);
        if (sel != null) { cats.SelectedItem = sel; cats.ScrollIntoView(sel); } else cats.SelectedIndex = 0;
        if (all.Count == 0) overlay.Content = U.Empty("", "ما فيه محتوى", "ما وصل شي من السيرفر");
    }

    void Apply()
    {
        IEnumerable<Vod> q = catId switch
        {
            "*" => all,
            "fav" => all.Where(v => Store.IsFav(v.Kind, v.Id)),
            _ => all.Where(v => v.CategoryId == catId),
        };
        q = sortIdx switch
        {
            1 => q.OrderBy(v => Tmdb.Clean(v.Name).name, StringComparer.CurrentCultureIgnoreCase),
            2 => q.OrderByDescending(v => double.TryParse(v.Rating, System.Globalization.NumberStyles.Float, System.Globalization.CultureInfo.InvariantCulture, out var r) ? r : 0),
            3 => q.OrderByDescending(v => int.TryParse(v.Year, out var y) ? y : int.TryParse(Tmdb.Clean(v.Name).year, out var y2) ? y2 : 0),
            _ => q.OrderByDescending(v => v.Added),
        };
        shown = q.ToList();
        count.Text = shown.Count.ToString("N0") + (series ? " مسلسل" : " فيلم");
        if (cats.SelectedItem is Category c && c.Id != "*") title.Text = c.Name; else title.Text = series ? "مسلسلات" : "أفلام";
        Chunk();
        if (grid.Items.Count > 0) grid.ScrollIntoView(grid.Items[0]);
    }

    void Chunk()
    {
        var rows = new List<List<Vod>>();
        for (int i = 0; i < shown.Count; i += perRow) rows.Add(shown.GetRange(i, Math.Min(perRow, shown.Count - i)));
        grid.ItemsSource = rows;
    }
}

/// <summary>سطر تصنيف: الاسم والعدد</summary>
public class CatRowView : DockPanel
{
    readonly TextBlock name = U.T("", 14, U.Text2);
    readonly TextBlock num = U.T("", 12, U.Faint);

    public CatRowView()
    {
        DockPanel.SetDock(num, Dock.Right);
        num.VerticalAlignment = VerticalAlignment.Center;
        num.Margin = new Thickness(8, 0, 0, 0);
        Children.Add(num); Children.Add(name);
        DataContextChanged += (_, e) =>
        {
            if (e.NewValue is not Category c) return;
            name.Text = c.Name;
            num.Text = c.Count >= 0 ? c.Count.ToString("N0") : "";
        };
    }
}
