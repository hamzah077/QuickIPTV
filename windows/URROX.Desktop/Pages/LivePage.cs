using System.Collections.Concurrent;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using Urrox.Native;
using Urrox.Services;
using Urrox.Ui;

namespace Urrox.Pages;

/// <summary>دليل البرامج: كاش بسيط (5 دقايق) + حد للطلبات مع بعض</summary>
public static class Epg
{
    static readonly ConcurrentDictionary<string, (DateTime at, List<(DateTime start, DateTime end, string title)> list)> cache = new();
    static readonly SemaphoreSlim gate = new(4);

    public static async Task<List<(DateTime start, DateTime end, string title)>> Get(string id)
    {
        if (cache.TryGetValue(id, out var c) && DateTime.Now - c.at < TimeSpan.FromMinutes(5)) return c.list;
        await gate.WaitAsync();
        try
        {
            var l = await Catalog.Api.ShortEpg(id, 8);
            cache[id] = (DateTime.Now, l);
            return l;
        }
        catch { return new(); }
        finally { gate.Release(); }
    }

    public static (DateTime start, DateTime end, string title)? Now(List<(DateTime start, DateTime end, string title)> l)
    {
        var n = DateTime.Now;
        foreach (var x in l) if (x.start <= n && x.end > n) return x;
        return null;
    }
}

/// <summary>سطر قناة: الشعار + الرقم + الاسم + البرنامج الحالي وتقدمه</summary>
public class ChannelRowView : Grid
{
    readonly Image logo = Img.New(Stretch.Uniform);
    readonly TextBlock name = U.T("", 14, null, FontWeights.SemiBold);
    readonly TextBlock now = U.T("", 12, U.Muted);
    readonly TextBlock num = U.T("", 12, U.Faint);
    readonly TextBlock fav = new() { Text = "", FontFamily = U.Icons, FontSize = 11, Foreground = U.Red, VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(6, 0, 0, 0) };
    readonly Border bar = new() { Height = 2, Background = Brushes.White, HorizontalAlignment = HorizontalAlignment.Left, CornerRadius = new CornerRadius(1) };
    readonly Border track;
    Channel ch;

    public ChannelRowView()
    {
        Height = 52;
        ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(34) });
        ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(56) });
        ColumnDefinitions.Add(new ColumnDefinition());
        num.VerticalAlignment = VerticalAlignment.Center;
        Children.Add(num);
        var lb = new Border { Width = 46, Height = 34, CornerRadius = new CornerRadius(5), Background = U.B("#0FFFFFFF"), Padding = new Thickness(4), Child = logo };
        SetColumn(lb, 1);
        Children.Add(lb);
        var tx = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(6, 0, 4, 0) };
        SetColumn(tx, 2);
        var nr = new DockPanel();
        DockPanel.SetDock(fav, Dock.Right);
        nr.Children.Add(fav); nr.Children.Add(name);
        tx.Children.Add(nr);
        tx.Children.Add(now);
        track = new Border { Height = 2, Background = U.B("#26FFFFFF"), Margin = new Thickness(0, 4, 30, 0), Child = bar, FlowDirection = FlowDirection.LeftToRight, Visibility = Visibility.Collapsed };
        tx.Children.Add(track);
        Children.Add(tx);
        DataContextChanged += (_, e) => { if (e.NewValue is Channel c) Bind(c); };
    }

    async void Bind(Channel c)
    {
        ch = c;
        name.Text = c.Name;
        num.Text = c.Num > 0 ? c.Num.ToString() : "";
        fav.Visibility = Store.IsFav("live", c.Id) ? Visibility.Visible : Visibility.Collapsed;
        now.Text = ""; track.Visibility = Visibility.Collapsed;
        Img.Set(logo, c.Logo, 96, false);
        // البرنامج الحالي بعد ما يوقف التمرير شوي
        await Task.Delay(350);
        if (ch != c || !IsVisible) return;
        var l = await Epg.Get(c.Id);
        if (ch != c) return;
        var n = Epg.Now(l);
        if (n == null) return;
        now.Text = n.Value.title;
        var frac = (DateTime.Now - n.Value.start).TotalSeconds / Math.Max(1, (n.Value.end - n.Value.start).TotalSeconds);
        track.Visibility = Visibility.Visible;
        track.UpdateLayout();
        bar.Width = Math.Clamp(frac, 0, 1) * Math.Max(1, track.ActualWidth);
    }
}

/// <summary>المباشر: ٣ أعمدة — التصنيفات، القنوات، والمعاينة + دليل البرامج</summary>
public class LivePage : View
{
    readonly ListBox cats = new() { Style = (Style)Application.Current.Resources["Plain"] };
    readonly ListBox chans = new() { Style = (Style)Application.Current.Resources["Plain"] };
    readonly TextBox filter = new();
    readonly TextBlock filterHint = U.T("فلترة القنوات", 13, U.Muted);
    readonly Grid previewBox = new() { Background = Brushes.Black };
    readonly TextBlock pvName = U.T("", 20, null, FontWeights.SemiBold);
    readonly TextBlock pvState = U.T("اختر قناة", 13, U.Muted);
    readonly StackPanel epgList = new();
    readonly Button favBtn;
    MpvHost host;
    List<Channel> all = new();
    List<Category> categories = new();
    string catId = "*";
    Channel current;
    bool loaded, active;
    Channel pendingSelect;

    public override string Section => "live";

    public LivePage()
    {
        var g = new Grid();
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(230) });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star), MinWidth = 300 });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1.25, GridUnitType.Star) });

        var c1 = new DockPanel { Margin = new Thickness(12, 18, 8, 10) };
        var t1 = U.T("التصنيفات", 13, U.Muted, FontWeights.SemiBold); t1.Margin = new Thickness(10, 0, 0, 10);
        DockPanel.SetDock(t1, Dock.Top); c1.Children.Add(t1);
        cats.ItemTemplate = U.Template<CatRowView>();
        c1.Children.Add(cats);
        g.Children.Add(new Border { BorderBrush = U.Line, BorderThickness = new Thickness(0, 0, 1, 0), Child = c1 });

        var c2 = new DockPanel { Margin = new Thickness(10, 14, 10, 10) };
        Grid.SetColumn(c2, 1);
        var fg = new Grid { Margin = new Thickness(0, 0, 0, 10) };
        fg.Children.Add(filter);
        filterHint.Margin = new Thickness(12, 0, 0, 0); filterHint.VerticalAlignment = VerticalAlignment.Center; filterHint.IsHitTestVisible = false;
        fg.Children.Add(filterHint);
        DockPanel.SetDock(fg, Dock.Top); c2.Children.Add(fg);
        chans.ItemTemplate = U.Template<ChannelRowView>();
        c2.Children.Add(chans);
        g.Children.Add(new Border { BorderBrush = U.Line, BorderThickness = new Thickness(0, 0, 1, 0), Child = c2 });
        Grid.SetColumn((UIElement)g.Children[1], 1);

        var c3 = new DockPanel { Margin = new Thickness(18, 18, 18, 12) };
        Grid.SetColumn(c3, 2);
        var pvFrame = new Border { CornerRadius = new CornerRadius(8), BorderBrush = U.Line, BorderThickness = new Thickness(1), Background = Brushes.Black, Child = previewBox, ClipToBounds = true };
        // نخلي المعاينة ١٦:٩
        var holder = new Grid();
        holder.SizeChanged += (_, _) => { pvFrame.Height = Math.Max(120, holder.ActualWidth * 9 / 16); };
        holder.Children.Add(pvFrame);
        DockPanel.SetDock(holder, Dock.Top);
        c3.Children.Add(holder);
        var hr = new DockPanel { Margin = new Thickness(0, 14, 0, 0) };
        var full = U.Btn(U.IconText("", "ملء الشاشة"), "Primary", (_, _) => OpenFull());
        favBtn = U.Btn(U.I("", 15), "Soft", (_, _) => { if (current == null) return; Store.ToggleFav("live", current.Id); FavUi(); chans.Items.Refresh(); }, "المفضلة");
        favBtn.Padding = new Thickness(12, 0, 12, 0);
        var btns = U.Row(8, favBtn, full);
        DockPanel.SetDock(btns, Dock.Right);
        hr.Children.Add(btns);
        var nm = new StackPanel();
        nm.Children.Add(pvName); nm.Children.Add(pvState);
        hr.Children.Add(nm);
        DockPanel.SetDock(hr, Dock.Top);
        c3.Children.Add(hr);
        var et = U.T("دليل البرامج", 13, U.Muted, FontWeights.SemiBold); et.Margin = new Thickness(0, 18, 0, 8);
        DockPanel.SetDock(et, Dock.Top);
        c3.Children.Add(et);
        c3.Children.Add(new ScrollViewer { VerticalScrollBarVisibility = ScrollBarVisibility.Auto, Content = epgList });
        g.Children.Add(c3);
        previewBox.Children.Add(new TextBlock { Text = "", FontFamily = U.Icons, FontSize = 40, Foreground = U.Faint, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center });
        Content = g;

        cats.SelectionChanged += (_, _) => { if (cats.SelectedItem is Category c) { catId = c.Id; ApplyFilter(); } };
        filter.TextChanged += (_, _) => { filterHint.Visibility = filter.Text.Length > 0 ? Visibility.Collapsed : Visibility.Visible; ApplyFilter(); };
        chans.SelectionChanged += (_, _) => { if (chans.SelectedItem is Channel c && c != current) Play(c); };
        chans.MouseDoubleClick += (_, e) => { if (chans.SelectedItem is Channel) OpenFull(); };
        chans.KeyDown += (_, e) => { if (e.Key == Key.Enter) { OpenFull(); e.Handled = true; } };
        previewBox.MouseLeftButtonDown += (_, e) => { if (e.ClickCount == 2) OpenFull(); };
    }

    void FavUi()
    {
        var on = current != null && Store.IsFav("live", current.Id);
        favBtn.Content = U.I(on ? "" : "", 15, on ? U.Red : null);
    }

    public override async void Shown()
    {
        active = true;
        if (!loaded)
        {
            chans.ItemsSource = null;
            all = await Catalog.Live();
            categories = await Catalog.LiveCats();
            loaded = true;
            var counts = all.GroupBy(c => c.CategoryId ?? "").ToDictionary(x => x.Key, x => x.Count());
            foreach (var c in categories) c.Count = counts.TryGetValue(c.Id ?? "", out var n) ? n : 0;
            var items = new List<Category> { new() { Id = "*", Name = "كل القنوات", Count = all.Count } };
            if (Store.Favs("live").Count > 0) items.Add(new Category { Id = "fav", Name = "المفضلة" });
            items.AddRange(categories.Where(c => counts.ContainsKey(c.Id ?? "")));
            cats.ItemsSource = items;
            cats.SelectedIndex = 0;
        }
        if (!active) return;
        if (pendingSelect != null) { var p = pendingSelect; pendingSelect = null; Select(p); }
        else if (current != null) Play(current, true);
    }

    public override void Hidden()
    {
        // مغادرة المباشر: المعاينة توقف (أغلب الاشتراكات تسمح باتصال واحد)
        active = false;
        StopPreview();
    }

    void StopPreview()
    {
        if (host != null) { previewBox.Children.Remove(host); host.Dispose(); host = null; }
    }

    void ApplyFilter()
    {
        IEnumerable<Channel> q = catId switch
        {
            "*" => all,
            "fav" => all.Where(c => Store.IsFav("live", c.Id)),
            _ => all.Where(c => c.CategoryId == catId),
        };
        var w = SearchNorm.Words(filter.Text);
        if (w.Length > 0) q = q.Where(c => SearchNorm.Match(Catalog.N(c.Name), w));
        chans.ItemsSource = q.ToList();
    }

    public async void Select(Channel c)
    {
        if (!loaded) { pendingSelect = c; return; }
        if (catId != "*" && c.CategoryId != catId) { cats.SelectedIndex = 0; }
        filter.Text = "";
        await Dispatcher.InvokeAsync(() => { }, System.Windows.Threading.DispatcherPriority.Background);
        chans.SelectedItem = (chans.ItemsSource as List<Channel>)?.FirstOrDefault(x => x.Id == c.Id);
        if (chans.SelectedItem != null) chans.ScrollIntoView(chans.SelectedItem);
        if (current != c) Play(c);
    }

    void Play(Channel c, bool force = false)
    {
        if (!active) return;
        current = c;
        pvName.Text = c.Name;
        pvState.Text = "جاري التشغيل…";
        FavUi();
        Store.Record(new HistoryItem { Key = c.Key, Type = "live", Title = c.Name, Image = c.Logo, Url = Catalog.Api.LiveUrl(c.Id) });
        if (host == null)
        {
            host = new MpvHost(live: true);
            host.Created += () =>
            {
                if (host?.Player == null) return;
                if (host.Player.Error != null) { pvState.Text = host.Player.Error; return; }
                host.Player.FileLoaded += () => pvState.Text = "مباشر";
                host.Player.Ended += ok => { if (!ok) pvState.Text = "القناة ما اشتغلت"; };
                if (current != null) host.Player.Load(Catalog.Api.LiveUrl(current.Id));
            };
            previewBox.Children.Add(host);
        }
        else if (host.Player != null) host.Player.Load(Catalog.Api.LiveUrl(c.Id));
        LoadEpg(c);
    }

    async void LoadEpg(Channel c)
    {
        epgList.Children.Clear();
        var l = await Epg.Get(c.Id);
        if (current != c) return;
        epgList.Children.Clear();
        if (l.Count == 0) { epgList.Children.Add(U.T("ما فيه دليل برامج لهذي القناة", 13, U.Muted)); return; }
        var now = DateTime.Now;
        foreach (var x in l.Where(x => x.end > now))
        {
            var on = x.start <= now;
            var row = new DockPanel { Margin = new Thickness(0, 0, 0, 2) };
            var tm = U.T(x.start.ToString("h:mm tt"), 13, on ? Brushes.White : U.Muted);
            tm.Width = 80; tm.FlowDirection = FlowDirection.LeftToRight; tm.TextAlignment = TextAlignment.Right;
            DockPanel.SetDock(tm, Dock.Left);
            row.Children.Add(tm);
            var st = new StackPanel { Margin = new Thickness(14, 0, 0, 0) };
            st.Children.Add(U.T(x.title, 14, on ? Brushes.White : U.Text2, on ? FontWeights.SemiBold : FontWeights.Normal));
            if (on)
            {
                var pb = U.ProgressBar((now - x.start).TotalSeconds / Math.Max(1, (x.end - x.start).TotalSeconds), 3);
                pb.Margin = new Thickness(0, 6, 0, 0); pb.MaxWidth = 260; pb.HorizontalAlignment = HorizontalAlignment.Left;
                st.Children.Add(pb);
            }
            row.Children.Add(st);
            epgList.Children.Add(new Border { Padding = new Thickness(10, 9, 10, 9), CornerRadius = new CornerRadius(6), Background = on ? U.B("#14FFFFFF") : Brushes.Transparent, Child = row });
        }
    }

    void OpenFull()
    {
        if (current == null) return;
        var list = chans.ItemsSource as List<Channel> ?? all;
        StopPreview();
        Player.PlayerWindow.PlayLive(current, list, c => { current = c; pvName.Text = c.Name; });
    }

    /// <summary>بعد ما يقفل المشغل نرجع المعاينة</summary>
    public void Resume()
    {
        if (active && current != null) Play(current, true);
    }
}
