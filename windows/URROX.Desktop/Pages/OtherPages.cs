using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using Urrox.Services;
using Urrox.Ui;

namespace Urrox.Pages;

/// <summary>البحث (Ctrl+K): أفلام ومسلسلات وقنوات، مع توحيد الحروف العربية</summary>
public class SearchPage : View
{
    readonly StackPanel body = new() { Margin = new Thickness(0, 26, 0, 20) };
    long stamp;

    public SearchPage()
    {
        Content = new ScrollViewer { VerticalScrollBarVisibility = ScrollBarVisibility.Auto, Content = body, PanningMode = PanningMode.VerticalOnly };
    }

    public async void Query(string q)
    {
        var my = ++stamp;
        body.Children.Clear();
        var w = SearchNorm.Words(q ?? "");
        if (w.Length == 0)
        {
            var h = U.T("عمليات بحث سابقة", 18, null, FontWeights.SemiBold); h.Margin = new Thickness(40, 0, 40, 12);
            if (Store.Data.RecentSearches.Count == 0) { body.Children.Add(U.Empty("", "اكتب اسم فيلم أو مسلسل أو قناة")); return; }
            body.Children.Add(h);
            var wp = new WrapPanel { Margin = new Thickness(40, 0, 40, 0) };
            foreach (var r in Store.Data.RecentSearches)
            {
                var b = U.Btn(U.IconText("", r, 13), "Soft", (_, _) => Nav.Search(r));
                b.Margin = new Thickness(0, 0, 8, 8); b.MinHeight = 34;
                wp.Children.Add(b);
            }
            body.Children.Add(wp);
            return;
        }
        var movies = await Catalog.Movies();
        var series = await Catalog.Series();
        var live = await Catalog.Live();
        if (my != stamp) return;
        var (m, s, l) = await Task.Run(() =>
        {
            List<Vod> F(List<Vod> src) => src.Where(v => SearchNorm.Match(Catalog.N(v.Name), w))
                .OrderByDescending(v => Catalog.N(v.Name).StartsWith(w[0]) ? 1 : 0).ThenByDescending(v => v.Added).Take(60).ToList();
            var ch = live.Where(c => SearchNorm.Match(Catalog.N(c.Name), w)).Take(40).ToList();
            return (F(movies), F(series), ch);
        });
        if (my != stamp) return;
        body.Children.Clear();
        if (m.Count + s.Count + l.Count == 0) { body.Children.Add(U.Empty("", "ما لقيت شي باسم \"" + q.Trim() + "\"", "جرب كلمة ثانية أو اكتب جزء من الاسم")); return; }
        if (m.Count > 0) body.Children.Add(Tiles("أفلام", m));
        if (s.Count > 0) body.Children.Add(Tiles("مسلسلات", s));
        if (l.Count > 0) body.Children.Add(U.Shelf("قنوات", l.Select(c => (UIElement)new ChannelCard(c))));
    }

    static FrameworkElement Tiles(string title, List<Vod> list)
    {
        var sp = new StackPanel { Margin = new Thickness(40, 0, 40, 26) };
        var t = U.T(title + "  ·  " + list.Count, 18, null, FontWeights.SemiBold); t.Margin = new Thickness(0, 0, 0, 12);
        sp.Children.Add(t);
        var wp = new WrapPanel();
        foreach (var v in list) { var c = new PosterCard(v); c.Margin = new Thickness(0, 0, 14, 20); wp.Children.Add(c); }
        sp.Children.Add(wp);
        return sp;
    }
}

/// <summary>المفضلة: مسلسلات، أفلام، قنوات</summary>
public class FavoritesPage : View
{
    readonly StackPanel body = new() { Margin = new Thickness(0, 26, 0, 20) };
    public override string Section => "favorites";
    public FavoritesPage() { Content = new ScrollViewer { VerticalScrollBarVisibility = ScrollBarVisibility.Auto, Content = body }; }

    public override async void Shown()
    {
        body.Children.Clear();
        var h = U.T("المفضلة", 26, null, FontWeights.SemiBold); h.Margin = new Thickness(40, 0, 40, 18);
        body.Children.Add(h);
        var movies = await Catalog.Movies(); var series = await Catalog.Series(); var live = await Catalog.Live();
        var s = Store.Favs("series").Select(id => series.FirstOrDefault(x => x.Id == id)).Where(x => x != null).ToList();
        var m = Store.Favs("movie").Select(id => movies.FirstOrDefault(x => x.Id == id)).Where(x => x != null).ToList();
        var c = Store.Favs("live").Select(id => live.FirstOrDefault(x => x.Id == id)).Where(x => x != null).ToList();
        if (s.Count + m.Count + c.Count == 0) { body.Children.Add(U.Empty("", "ما عندك شي بالمفضلة", "اضغط زر القلب بأي فيلم أو مسلسل أو قناة")); return; }
        if (c.Count > 0) body.Children.Add(U.Shelf("قنوات", c.Select(x => (UIElement)new ChannelCard(x))));
        if (s.Count > 0) body.Children.Add(U.Shelf("مسلسلات", s.Select(x => (UIElement)new PosterCard(x))));
        if (m.Count > 0) body.Children.Add(U.Shelf("أفلام", m.Select(x => (UIElement)new PosterCard(x))));
    }
}

/// <summary>السجل: كل اللي شاهدته مع التقدم، وإمكانية الحذف</summary>
public class HistoryPage : View
{
    readonly StackPanel list = new() { Margin = new Thickness(40, 0, 40, 30) };
    public override string Section => "history";

    public HistoryPage()
    {
        var root = new StackPanel { Margin = new Thickness(0, 26, 0, 0) };
        var head = new DockPanel { Margin = new Thickness(40, 0, 40, 18) };
        var clear = U.Btn(U.IconText("", "مسح السجل", 13), "Soft", (_, _) =>
        {
            if (MessageBox.Show(Window.GetWindow(this), "تبي تمسح كل السجل؟", "URROX", MessageBoxButton.YesNo) != MessageBoxResult.Yes) return;
            foreach (var h in Store.History.ToList()) Store.RemoveHistory(h.Key);
            Shown();
        });
        DockPanel.SetDock(clear, Dock.Right);
        head.Children.Add(clear);
        head.Children.Add(U.T("السجل", 26, null, FontWeights.SemiBold));
        root.Children.Add(head);
        root.Children.Add(list);
        Content = new ScrollViewer { VerticalScrollBarVisibility = ScrollBarVisibility.Auto, Content = root };
    }

    public override void Shown()
    {
        list.Children.Clear();
        var items = Store.History.Take(200).ToList();
        if (items.Count == 0) { list.Children.Add(U.Empty("", "السجل فاضي")); return; }
        string lastDay = null;
        foreach (var h in items)
        {
            var d = DateTimeOffset.FromUnixTimeMilliseconds(h.Ts).LocalDateTime.Date;
            var day = d == DateTime.Today ? "اليوم" : d == DateTime.Today.AddDays(-1) ? "أمس" : d.ToString("dddd d MMMM", new System.Globalization.CultureInfo("ar-AE"));
            if (day != lastDay) { var t = U.T(day, 13, U.Muted, FontWeights.SemiBold); t.Margin = new Thickness(4, 14, 0, 8); list.Children.Add(t); lastDay = day; }
            list.Children.Add(Row(h));
        }
    }

    FrameworkElement Row(HistoryItem h)
    {
        var b = new Button { Style = (Style)Application.Current.Resources["Ghost"], HorizontalContentAlignment = HorizontalAlignment.Stretch, Padding = new Thickness(8), Margin = new Thickness(0, 0, 0, 4) };
        var g = new DockPanel();
        var art = new Grid { Width = h.Type == "live" ? 80 : 140, Height = h.Type == "live" ? 56 : 79, Clip = new RectangleGeometry(new Rect(0, 0, h.Type == "live" ? 80 : 140, h.Type == "live" ? 56 : 79), 5, 5) };
        art.Children.Add(new Border { Background = U.Card });
        var img = Img.New(h.Type == "live" ? Stretch.Uniform : Stretch.UniformToFill);
        art.Children.Add(img);
        Img.Set(img, h.Image, 280);
        g.Children.Add(art);
        var rm = U.Btn(U.I("", 12), "Ghost", (_, _) => { Store.RemoveHistory(h.Key); Shown(); }, "حذف من السجل");
        rm.MinHeight = 30; rm.Width = 34; rm.Padding = new Thickness(0);
        DockPanel.SetDock(rm, Dock.Right);
        g.Children.Add(rm);
        var tx = new StackPanel { Margin = new Thickness(14, 0, 0, 0), VerticalAlignment = VerticalAlignment.Center };
        tx.Children.Add(U.T(h.Title, 14, null, FontWeights.SemiBold));
        var sub = h.Type == "live" ? "مباشر" : (h.Sub ?? "");
        if (h.Dur > 0) sub += (sub.Length > 0 ? "  ·  " : "") + (h.Finished ? "شاهدتها" : $"{U.Time(h.Pos)} من {U.Time(h.Dur)}");
        tx.Children.Add(U.T(sub, 12, U.Muted));
        if (h.Dur > 0 && !h.Finished) { var pb = U.ProgressBar(h.Progress, 3); pb.Margin = new Thickness(0, 7, 0, 0); pb.Width = 220; pb.HorizontalAlignment = HorizontalAlignment.Left; tx.Children.Add(pb); }
        g.Children.Add(tx);
        b.Content = g;
        b.Click += (_, _) => Nav.Resume(h);
        return b;
    }
}

/// <summary>الإعدادات</summary>
public class SettingsPage : View
{
    readonly StackPanel body = new() { Margin = new Thickness(40, 26, 40, 30), MaxWidth = 760, HorizontalAlignment = HorizontalAlignment.Left };
    public override string Section => "settings";
    public SettingsPage() { Content = new ScrollViewer { VerticalScrollBarVisibility = ScrollBarVisibility.Auto, Content = body }; }

    public override void Shown()
    {
        body.Children.Clear();
        var h = U.T("الإعدادات", 26, null, FontWeights.SemiBold); h.Margin = new Thickness(0, 0, 0, 20);
        body.Children.Add(h);
        body.Children.Add(Group("التشغيل",
            Toggle("الحلقة التالية تلقائياً", "يشغل الحلقة اللي بعدها لما تخلص", Store.Data.AutoNext, v => Store.Data.AutoNext = v),
            Choice("لغة الترجمة المفضلة", new[] { "العربية", "الإنجليزية", "بدون" }, Store.Data.SubLang switch { "en" => 1, "no" => 2, _ => 0 }, i => Store.Data.SubLang = i switch { 1 => "en", 2 => "no", _ => "ar" })));
        body.Children.Add(Group("المزامنة",
            Toggle("مزامنة السجل والمفضلة", "نفس الحساب على الجوال والتلفزيون والآيفون يشوف نفس متابعة المشاهدة", Store.Data.SyncOn, v => { Store.Data.SyncOn = v; if (v) Sync.Kick(200); }),
            Act("مزامنة الحين", "", async b => { b.IsEnabled = false; var ok = await Sync.Run(); b.IsEnabled = true; MessageBox.Show(Window.GetWindow(this), ok ? "تمت المزامنة" : "ما قدر يزامن — تأكد من النت", "URROX"); })));
        body.Children.Add(Group("البيانات",
            Act("تحديث القوائم من السيرفر", "", _ => { Catalog.Refresh(); Nav.Main.Start(); }),
            Act("مسح الصور المحفوظة", "", _ =>
            {
                try { foreach (var f in Directory.GetFiles(Path.Combine(Store.Dir, "img"))) File.Delete(f); } catch { }
                MessageBox.Show(Window.GetWindow(this), "انمسحت", "URROX");
            })));
        body.Children.Add(Group("اختصارات لوحة المفاتيح",
            Info("Ctrl+K", "بحث"), Info("Ctrl+1..5", "الأقسام"), Info("Alt+← / Backspace", "رجوع"),
            Info("مسافة", "تشغيل/إيقاف بالمشغل"), Info("← →", "١٠ ثواني"), Info("↑ ↓", "الصوت"), Info("F", "ملء الشاشة"),
            Info("P", "صورة داخل صورة"), Info("N", "الحلقة التالية"), Info("E", "قائمة الحلقات"), Info("M", "كتم"), Info("Esc", "خروج")));
        var ver = U.T("URROX Player لويندوز — النسخة " + (typeof(SettingsPage).Assembly.GetName().Version?.ToString(3) ?? "1.0.0"), 12, U.Faint);
        ver.Margin = new Thickness(4, 10, 0, 0);
        body.Children.Add(ver);
    }

    static FrameworkElement Group(string title, params FrameworkElement[] rows)
    {
        var sp = new StackPanel { Margin = new Thickness(0, 0, 0, 22) };
        var t = U.T(title, 13, U.Muted, FontWeights.SemiBold); t.Margin = new Thickness(4, 0, 0, 8);
        sp.Children.Add(t);
        var box = new StackPanel();
        for (int i = 0; i < rows.Length; i++)
        {
            box.Children.Add(rows[i]);
            if (i < rows.Length - 1) box.Children.Add(new Border { Height = 1, Background = U.Line, Margin = new Thickness(16, 0, 16, 0) });
        }
        sp.Children.Add(new Border { Background = U.B("#FF1A1B1F"), CornerRadius = new CornerRadius(8), BorderBrush = U.Line, BorderThickness = new Thickness(1), Child = box });
        return sp;
    }

    static DockPanel Line(string title, string sub, UIElement right)
    {
        var d = new DockPanel { Margin = new Thickness(16, 12, 16, 12), MinHeight = 32 };
        if (right != null) { DockPanel.SetDock(right, Dock.Right); d.Children.Add(right); }
        var tx = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
        tx.Children.Add(U.T(title, 14));
        if (sub != null) tx.Children.Add(U.T(sub, 12, U.Muted, null, 2));
        d.Children.Add(tx);
        return d;
    }

    static FrameworkElement Toggle(string title, string sub, bool on, Action<bool> set)
    {
        var b = new Button { Style = (Style)Application.Current.Resources["Bare"], Width = 44, Height = 24 };
        var track = new Border { Width = 44, Height = 24, CornerRadius = new CornerRadius(12), BorderThickness = new Thickness(1) };
        var knob = new Border { Width = 16, Height = 16, CornerRadius = new CornerRadius(8), Margin = new Thickness(4, 0, 4, 0), VerticalAlignment = VerticalAlignment.Center };
        track.Child = knob;
        track.FlowDirection = FlowDirection.LeftToRight;
        void Ui()
        {
            track.Background = on ? Brushes.White : Brushes.Transparent;
            track.BorderBrush = on ? Brushes.White : U.Muted;
            knob.Background = on ? U.B("#FF111111") : U.Text2;
            knob.HorizontalAlignment = on ? HorizontalAlignment.Right : HorizontalAlignment.Left;
        }
        b.Content = track;
        b.Click += (_, _) => { on = !on; set(on); Store.Save(); Ui(); };
        Ui();
        return Line(title, sub, b);
    }

    static FrameworkElement Choice(string title, string[] options, int sel, Action<int> set) =>
        Line(title, null, U.Picker("الحالي", options, sel, i => { set(i); Store.Save(); }));

    static FrameworkElement Act(string title, string glyph, Action<Button> act)
    {
        Button b = null;
        b = U.Btn(U.I(glyph, 14), "Soft", (_, _) => act(b));
        b.Padding = new Thickness(12, 0, 12, 0); b.MinHeight = 34;
        return Line(title, null, b);
    }

    static FrameworkElement Info(string key, string what)
    {
        var k = new Border { Background = U.B("#14FFFFFF"), CornerRadius = new CornerRadius(4), Padding = new Thickness(8, 3, 8, 3), Child = new TextBlock { Text = key, FontSize = 12, Foreground = U.Text2, FlowDirection = FlowDirection.LeftToRight } };
        var d = Line(what, null, k);
        d.Margin = new Thickness(16, 7, 16, 7); d.MinHeight = 0;
        return d;
    }
}
