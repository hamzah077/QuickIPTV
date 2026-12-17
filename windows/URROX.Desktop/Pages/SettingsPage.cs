using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using Urrox.Services;
using Urrox.Ui;

namespace Urrox.Pages;

/// <summary>أدوات صفحات الإعدادات: مجموعات بإطار، وسطور بأيقونة ملونة (مثل إعدادات الآيباد)</summary>
public static class Rows
{
    public static FrameworkElement Group(string title, params FrameworkElement[] rows) => Group(title, null, rows);

    public static FrameworkElement Group(string title, string footer, params FrameworkElement[] rows)
    {
        var sp = new StackPanel { Margin = new Thickness(0, 0, 0, 24) };
        if (title != null) { var t = U.T(title, 13, U.Muted, FontWeights.SemiBold); t.Margin = new Thickness(6, 0, 0, 8); sp.Children.Add(t); }
        var box = new StackPanel();
        for (int i = 0; i < rows.Length; i++)
        {
            if (rows[i] == null) continue;
            if (box.Children.Count > 0) box.Children.Add(new Border { Height = 1, Background = U.Line, Margin = new Thickness(58, 0, 0, 0) });
            box.Children.Add(rows[i]);
        }
        sp.Children.Add(new Border { Background = U.Surface, CornerRadius = new CornerRadius(10), BorderBrush = U.Line, BorderThickness = new Thickness(1), Child = box, Padding = new Thickness(0, 2, 0, 2) });
        if (footer != null) { var f = U.T(footer, 12, U.Muted, null, 3); f.Margin = new Thickness(6, 8, 0, 0); sp.Children.Add(f); }
        return sp;
    }

    /// <summary>أيقونة بيضاء داخل مربع ملون (زي إعدادات الآيفون)</summary>
    public static Border Icon(string glyph, string color)
    {
        return new Border
        {
            Width = 28, Height = 28, CornerRadius = new CornerRadius(7), Background = U.B(color),
            Child = new TextBlock { Text = glyph, FontFamily = U.Icons, FontSize = 14, Foreground = Brushes.White, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center, FlowDirection = FlowDirection.LeftToRight },
        };
    }

    /// <summary>سطر: أيقونة + عنوان (+وصف) + شي بالطرف. لو فيه click يصير زر كامل</summary>
    public static FrameworkElement Line(FrameworkElement icon, string title, string sub, UIElement trailing, Action click = null, bool chevron = false, Brush titleColor = null)
    {
        var d = new DockPanel { MinHeight = 34 };
        if (icon != null) { icon.Margin = new Thickness(0, 0, 14, 0); icon.VerticalAlignment = VerticalAlignment.Center; d.Children.Add(icon); }
        if (chevron)
        {
            var c = U.I("", 11, U.Faint); c.Margin = new Thickness(10, 0, 0, 0);
            DockPanel.SetDock(c, Dock.Right); d.Children.Add(c);
        }
        if (trailing != null) { DockPanel.SetDock(trailing, Dock.Right); d.Children.Add(trailing); }
        var tx = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
        tx.Children.Add(U.T(title, 14, titleColor));
        if (sub != null) tx.Children.Add(U.T(sub, 12, U.Muted, null, 2));
        d.Children.Add(tx);
        if (click == null) return new Border { Padding = new Thickness(14, 9, 14, 9), Child = d };
        var b = U.Btn(d, "Ghost", (_, _) => click());
        b.HorizontalContentAlignment = HorizontalAlignment.Stretch; b.Padding = new Thickness(14, 9, 14, 9);
        b.Margin = new Thickness(4, 0, 4, 0);
        return b;
    }

    public static FrameworkElement Toggle(string glyph, string color, string title, string sub, bool on, Action<bool> set)
    {
        var b = new Button { Style = (Style)Application.Current.Resources["Bare"], Width = 44, Height = 24 };
        var track = new Border { Width = 44, Height = 24, CornerRadius = new CornerRadius(12), BorderThickness = new Thickness(1), FlowDirection = FlowDirection.LeftToRight };
        var knob = new Border { Width = 16, Height = 16, CornerRadius = new CornerRadius(8), Margin = new Thickness(4, 0, 4, 0), VerticalAlignment = VerticalAlignment.Center };
        track.Child = knob;
        void Ui()
        {
            track.Background = on ? U.Green : Brushes.Transparent;
            track.BorderBrush = on ? U.Green : U.Muted;
            knob.Background = on ? Brushes.White : U.Muted;
            knob.HorizontalAlignment = on ? HorizontalAlignment.Right : HorizontalAlignment.Left;
        }
        b.Content = track;
        b.Click += (_, _) => { on = !on; set(on); Store.Save(); Ui(); };
        Ui();
        return Line(glyph == null ? null : Icon(glyph, color), title, sub, b);
    }

    public static FrameworkElement Choice(string glyph, string color, string title, string[] options, int sel, Action<int> set) =>
        Line(Icon(glyph, color), title, null, U.Picker("", options, sel, i => { set(i); Store.Save(); }));

    public static FrameworkElement Value(string title, string value, bool ltr = false)
    {
        var v = U.T(value, 14, U.Muted);
        if (ltr) v.FlowDirection = FlowDirection.LeftToRight;
        return Line(null, title, null, v);
    }

    public static StackPanel Page(out ScrollViewer sv, double maxWidth = 720)
    {
        var body = new StackPanel { Margin = new Thickness(40, 26, 40, 30), MaxWidth = maxWidth, HorizontalAlignment = HorizontalAlignment.Stretch };
        sv = new ScrollViewer { VerticalScrollBarVisibility = ScrollBarVisibility.Auto, Content = body };
        return body;
    }

    public static TextBlock Title(string s)
    {
        var h = U.T(s, 28, null, FontWeights.Bold); h.Margin = new Thickness(4, 0, 0, 22);
        return h;
    }
}

/// <summary>الإعدادات بنفس تقسيم الآيباد: الحسابات، المكتبة، القوائم، المزامنة، التشغيل، المظهر، عن التطبيق</summary>
public class SettingsPage : View
{
    readonly StackPanel body;
    public override string Section => "settings";

    public SettingsPage()
    {
        body = Rows.Page(out var sv);
        Content = sv;
    }

    static string Host(Account a)
    {
        try { var u = new Uri(Xtream.NormalizeServer(a.Server)); return u.IsDefaultPort ? u.Host : u.Host + ":" + u.Port; } catch { return a.Server; }
    }

    public override void Shown()
    {
        body.Children.Clear();
        body.Children.Add(Rows.Title("الإعدادات"));

        // الحسابات: الضغط يفتح بيانات الحساب، والزر اليمين: تعديل / استخدام / حذف
        var accs = new List<FrameworkElement>();
        foreach (var a in Store.Data.Accounts)
        {
            var acc = a;
            var av = new Border { Width = 34, Height = 34, CornerRadius = new CornerRadius(17), Background = U.B("#FFAF52DE"),
                Child = new TextBlock { Text = ((string.IsNullOrEmpty(a.Name) ? a.Username : a.Name) + "?").Substring(0, 1).ToUpperInvariant(), Foreground = Brushes.White, FontWeight = FontWeights.SemiBold, FontSize = 15, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center } };
            UIElement mark = a.Id == Store.Current?.Id ? U.I("", 14, U.Green) : null;
            var sub = Host(a);
            if (Store.Data.AccInfo.TryGetValue(a.Id, out var inf)) sub += inf.Expired ? "  ·  منتهي" : inf.DaysLeft is int d ? $"  ·  باقي {d} يوم" : "";
            var row = Rows.Line(av, string.IsNullOrEmpty(a.Name) ? a.Username : a.Name, sub, mark, () => Nav.Main.Push(new AccountPage(acc)), true);
            var m = new ContextMenu();
            var e1 = new MenuItem { Header = "تعديل" }; e1.Click += (_, _) => Nav.Main.ShowLogin(acc); m.Items.Add(e1);
            if (a.Id != Store.Current?.Id) { var e2 = new MenuItem { Header = "استخدام هذا الحساب" }; e2.Click += (_, _) => Nav.Main.SwitchAccount(acc); m.Items.Add(e2); }
            var e3 = new MenuItem { Header = "حذف" }; e3.Click += (_, _) => AccountPage.Delete(acc, Window.GetWindow(this)); m.Items.Add(e3);
            row.ContextMenu = m;
            accs.Add(row);
        }
        accs.Add(Rows.Line(Rows.Icon("", "#FF34C759"), "إضافة حساب", null, null, () => Nav.Main.ShowLogin(null, true)));
        body.Children.Add(Rows.Group("الحسابات", accs.ToArray()));

        body.Children.Add(Rows.Group("المكتبة",
            Rows.Line(Rows.Icon("", "#FF0A84FF"), "التحميلات", null, null, () => Nav.Go("downloads"), true),
            Rows.Line(Rows.Icon("", "#FFFF9F0A"), "سجل المشاهدة", null, null, () => Nav.Go("history"), true),
            Rows.Line(Rows.Icon("", "#FFFF375F"), "المفضلة", null, null, () => Nav.Go("favorites"), true),
            Rows.Line(Rows.Icon("", "#FF34C759"), "النسخة الاحتياطية", "السجل والمفضلة والحساب بملف واحد", null, () => Nav.Main.Push(new BackupPage()), true)));

        var days = new[] { 0, 1, 2, 3, 7, 30 };
        var idx = Math.Max(0, Array.IndexOf(days, Store.Data.AutoUpdDays));
        body.Children.Add(Rows.Group("القوائم",
            Rows.Line(Rows.Icon("", "#FF5856D6"), "تحديث القوائم", "يجيب القنوات والأفلام والمسلسلات من جديد من السيرفر", null, () => { Catalog.Refresh(); Nav.Main.Start(); }),
            Rows.Choice("", "#FF5856D6", "التحديث التلقائي للقوائم", new[] { "إيقاف", "كل يوم", "كل يومين", "كل 3 أيام", "كل أسبوع", "كل شهر" }, idx, i => Store.Data.AutoUpdDays = days[i])));

        body.Children.Add(Rows.Group("المزامنة",
            "نفس الحساب على الجوال والتلفزيون والآيفون والويندوز يشوف نفس متابعة المشاهدة والمفضلة.",
            Rows.Toggle("", "#FF30B0C7", "مزامنة السجل والمفضلة", null, Store.Data.SyncOn, v => { Store.Data.SyncOn = v; if (v) Sync.Kick(200); }),
            Rows.Line(Rows.Icon("", "#FF30B0C7"), "مزامنة الحين", null, null, async () =>
            {
                var ok = await Sync.Run();
                MessageBox.Show(Window.GetWindow(this), ok ? "تمت المزامنة" : "ما قدر يزامن — تأكد من النت", "URROX");
            }),
            Rows.Line(Rows.Icon("", "#FFFF3B30"), "حذف سجل المشاهدة", "من هذا الجهاز ومن المزامنة (باقي الأجهزة)", null, () =>
            {
                if (MessageBox.Show(Window.GetWindow(this), "حذف سجل المشاهدة كامل؟\nما يمكن التراجع، وينحذف من المزامنة أيضاً.", "URROX", MessageBoxButton.YesNo, MessageBoxImage.Warning) == MessageBoxResult.Yes)
                    Store.ClearHistory();
            })));

        body.Children.Add(Rows.Group("التشغيل",
            Rows.Toggle("", "#FFFF3B30", "الحلقة التالية تلقائياً", "يشغل الحلقة اللي بعدها لما تخلص", Store.Data.AutoNext, v => Store.Data.AutoNext = v),
            Rows.Choice("", "#FFFF3B30", "لغة الترجمة المفضلة", new[] { "العربية", "الإنجليزية", "بدون" }, Store.Data.SubLang switch { "en" => 1, "no" => 2, _ => 0 }, i => Store.Data.SubLang = i switch { 1 => "en", 2 => "no", _ => "ar" }),
            Rows.Line(Rows.Icon("", "#FF0A84FF"), "مجلد التحميلات", Downloads.Dir, null, () =>
            {
                var d = new Microsoft.Win32.OpenFolderDialog { Title = "اختر مجلد التحميلات", InitialDirectory = Downloads.Dir };
                if (d.ShowDialog(Window.GetWindow(this)) == true) { Store.Data.DownloadDir = d.FolderName; Store.Save(); Shown(); }
            }, true)));

        var ap = Store.Data.Appearance switch { "light" => 1, "dark" => 2, _ => 0 };
        body.Children.Add(Rows.Group("المظهر",
            Rows.Choice("", "#FF8E8E93", "المظهر", new[] { "تلقائي (مثل ويندوز)", "فاتح", "ليلي" }, ap, i =>
            {
                Store.Data.Appearance = i switch { 1 => "light", 2 => "dark", _ => "auto" };
                Store.Save();
                Theme.Apply();
            })));

        body.Children.Add(Rows.Group("اختصارات لوحة المفاتيح",
            Key("Ctrl+K", "بحث"), Key("Ctrl+1 … 7", "الأقسام"), Key("Alt+← / Backspace", "رجوع"),
            Key("مسافة", "تشغيل / إيقاف"), Key("← →", "١٠ ثواني (Shift = دقيقة)"), Key("↑ ↓", "الصوت"), Key("F", "ملء الشاشة"),
            Key("P", "صورة داخل صورة"), Key("N", "الحلقة / القناة التالية"), Key("E", "قائمة الحلقات"), Key("M", "كتم"), Key("Esc", "خروج")));

        body.Children.Add(Rows.Group("URROX PLAYER",
            Rows.Value("الإصدار", typeof(SettingsPage).Assembly.GetName().Version?.ToString(3) ?? "1.0.0", true),
            Rows.Value("المطور", "Hamzah Aldini", true)));
    }

    static FrameworkElement Key(string key, string what)
    {
        var t = new TextBlock { Text = key, FontSize = 12, FlowDirection = FlowDirection.LeftToRight };
        t.SetResourceReference(TextBlock.ForegroundProperty, "Text2");
        var k = new Border { CornerRadius = new CornerRadius(4), Padding = new Thickness(8, 3, 8, 3), Child = t };
        k.SetResourceReference(Border.BackgroundProperty, "Kbd");
        return Rows.Line(null, what, null, k);
    }
}

/// <summary>صفحة الحساب (مثل الآيفون): الاشتراك ومتى ينتهي، الاتصالات، بيانات الدخول، تعديل وحذف</summary>
public class AccountPage : View
{
    readonly Account a;
    readonly StackPanel body;
    bool showPass, loading, failed;

    public AccountPage(Account a)
    {
        this.a = a;
        body = Rows.Page(out var sv, 640);
        Content = sv;
    }

    public override async void Shown()
    {
        Render();
        loading = true; failed = false;
        try { await new Xtream(a).Info(); }
        catch { failed = true; }
        loading = false;
        if (IsVisible) Render();
    }

    public static void Delete(Account a, Window owner)
    {
        if (MessageBox.Show(owner, $"حذف {(string.IsNullOrEmpty(a.Name) ? a.Username : a.Name)}؟\nيحذف من التطبيق فقط (ما يتأثر اشتراكك).", "URROX", MessageBoxButton.YesNo, MessageBoxImage.Warning) != MessageBoxResult.Yes) return;
        var wasCurrent = a.Id == Store.Current?.Id;
        Store.RemoveAccount(a);
        Store.Data.AccInfo.Remove(a.Id); Store.Save();
        if (wasCurrent) Nav.Main.Start(); else if (Nav.Main.CurrentView is AccountPage) Nav.Back(); else Nav.Main.CurrentView?.Shown();
    }

    void Render()
    {
        if (!Store.Data.Accounts.Contains(a)) { body.Children.Clear(); return; }
        body.Children.Clear();
        Store.Data.AccInfo.TryGetValue(a.Id, out var i);
        var current = a.Id == Store.Current?.Id;
        var name = string.IsNullOrEmpty(a.Name) ? a.Username : a.Name;

        // فوق: الحرف الأول + الاسم + الحالة + زر التعديل
        var top = new StackPanel { HorizontalAlignment = HorizontalAlignment.Center, Margin = new Thickness(0, 0, 0, 22) };
        var av = new Border { Width = 72, Height = 72, CornerRadius = new CornerRadius(36), Background = U.Surface, BorderBrush = U.Line, BorderThickness = new Thickness(1), HorizontalAlignment = HorizontalAlignment.Center,
            Child = U.T((name + "?").Substring(0, 1).ToUpperInvariant(), 30, null, FontWeights.SemiBold) };
        ((TextBlock)av.Child).HorizontalAlignment = HorizontalAlignment.Center; ((TextBlock)av.Child).VerticalAlignment = VerticalAlignment.Center;
        top.Children.Add(av);
        var nt = U.T(name, 24, null, FontWeights.Bold); nt.HorizontalAlignment = HorizontalAlignment.Center; nt.Margin = new Thickness(0, 10, 0, 8);
        top.Children.Add(nt);
        var (stText, stColor) = i == null ? (loading ? "جار التحقق…" : "—", U.Muted) : Status(i);
        var pill = new Border { CornerRadius = new CornerRadius(12), Padding = new Thickness(12, 4, 12, 4), HorizontalAlignment = HorizontalAlignment.Center, Background = Tint(stColor) };
        var pr = new StackPanel { Orientation = Orientation.Horizontal };
        pr.Children.Add(new System.Windows.Shapes.Ellipse { Width = 7, Height = 7, Fill = stColor, VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(0, 0, 6, 0) });
        pr.Children.Add(U.T(stText + (current ? "  ·  الحساب الحالي" : ""), 12, stColor, FontWeights.SemiBold));
        pill.Child = pr;
        top.Children.Add(pill);
        var edit = U.Btn(U.IconText("", "تعديل", 13), "Soft", (_, _) => Nav.Main.ShowLogin(a));
        edit.HorizontalAlignment = HorizontalAlignment.Center; edit.Margin = new Thickness(0, 14, 0, 0); edit.MinHeight = 34;
        top.Children.Add(edit);
        body.Children.Add(top);

        // كم باقي
        var rem = new StackPanel { Margin = new Thickness(16, 14, 16, 16) };
        if (i != null)
        {
            rem.Children.Add(U.T(i.Expired ? "انتهى الاشتراك" : "الاشتراك ينتهي بعد", 13, U.Muted));
            var big = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(0, 4, 0, 0) };
            if (i.DaysLeft is int d)
            {
                big.Children.Add(U.T(d.ToString("N0"), 40, null, FontWeights.Bold));
                var yt = U.T("يوم", 16, U.Muted, FontWeights.SemiBold); yt.VerticalAlignment = VerticalAlignment.Bottom; yt.Margin = new Thickness(8, 0, 0, 9);
                big.Children.Add(yt);
            }
            else big.Children.Add(U.T("بدون انتهاء", 28, null, FontWeights.Bold));
            rem.Children.Add(big);
            if (i.Elapsed is double e)
            {
                var pb = U.ProgressBar(e, 6, false); pb.Margin = new Thickness(0, 10, 0, 8);
                ((Border)((Grid)pb.Child).Children[0]).Background = i.Expired ? U.Red : (i.DaysLeft ?? 99) <= 7 ? Theme.B("Orange") : U.Green;
                rem.Children.Add(pb);
            }
            if (i.Created > 0 && i.Exp > 0)
            {
                var dates = new DockPanel();
                var ex = U.T("ينتهي " + Day(i.Exp), 12, U.Muted); DockPanel.SetDock(ex, Dock.Right);
                dates.Children.Add(ex); dates.Children.Add(U.T("بدأ " + Day(i.Created), 12, U.Muted));
                rem.Children.Add(dates);
            }
        }
        else rem.Children.Add(U.T(loading ? "جار جلب بيانات الاشتراك…" : "ما قدر يجيب بيانات الاشتراك من السيرفر", 14, U.Muted));
        body.Children.Add(Rows.Group(null, new FrameworkElement[] { rem }));

        if (i != null)
        {
            var rows = new List<FrameworkElement>
            {
                Rows.Line(null, "الحالة", null, U.T(Status(i).text, 14, Status(i).color)),
                Rows.Value("النوع", i.Trial ? "تجريبي" : "مدفوع"),
            };
            if (i.Created > 0) rows.Add(Rows.Value("بدأ", Day(i.Created)));
            rows.Add(Rows.Value("ينتهي", i.Exp > 0 ? Day(i.Exp) : "بدون انتهاء"));
            if (i.MaxCons > 0)
            {
                var c = new StackPanel { Orientation = Orientation.Horizontal };
                for (int k = 0; k < Math.Min(i.MaxCons, 6); k++)
                    c.Children.Add(new System.Windows.Shapes.Ellipse { Width = 9, Height = 9, Margin = new Thickness(0, 0, 4, 0), Fill = k < i.ActiveCons ? U.Green : U.Faint, VerticalAlignment = VerticalAlignment.Center });
                var ct = U.T($"{i.ActiveCons} من {i.MaxCons} يعمل", 14, U.Muted); ct.Margin = new Thickness(6, 0, 0, 0);
                c.Children.Add(ct);
                rows.Add(Rows.Line(null, "الاتصالات", null, c));
            }
            body.Children.Add(Rows.Group("الاشتراك", failed ? "ما قدر يوصل للسيرفر — آخر تحديث " + DateTimeOffset.FromUnixTimeSeconds(i.Fetched).LocalDateTime.ToString("yyyy/MM/dd h:mm tt") : null, rows.ToArray()));
        }

        // بيانات الدخول (كلمة المرور مخفية، وزر العين يظهرها)
        var pw = new StackPanel { Orientation = Orientation.Horizontal, FlowDirection = FlowDirection.LeftToRight };
        var pwT = new TextBox { Text = showPass ? a.Password : new string('•', 8), IsReadOnly = true, BorderThickness = new Thickness(0), Background = Brushes.Transparent, MinHeight = 0, Padding = new Thickness(0), FontFamily = new FontFamily("Consolas"), Foreground = U.Muted };
        pw.Children.Add(pwT);
        var eye = U.Btn(U.I(showPass ? "" : "", 13), "Ghost", (_, _) => { showPass = !showPass; Render(); }, showPass ? "إخفاء كلمة المرور" : "إظهار كلمة المرور");
        eye.Width = 32; eye.MinHeight = 28; eye.Padding = new Thickness(0); eye.Margin = new Thickness(6, 0, 0, 0);
        pw.Children.Add(eye);
        body.Children.Add(Rows.Group("بيانات الدخول",
            Rows.Line(null, "اسم المستخدم", null, Sel(a.Username)),
            Rows.Line(null, "كلمة المرور", null, pw),
            Rows.Line(null, "الخادم", null, Sel(a.Server))));

        var actions = new List<FrameworkElement>();
        if (!current) actions.Add(Rows.Line(Rows.Icon("", "#FF34C759"), "استخدام هذا الحساب", null, null, () => Nav.Main.SwitchAccount(a)));
        actions.Add(Rows.Line(Rows.Icon("", "#FF0A84FF"), "تعديل الحساب", null, null, () => Nav.Main.ShowLogin(a)));
        actions.Add(Rows.Line(Rows.Icon("", "#FFFF3B30"), "حذف الحساب", "يحذف من التطبيق فقط (ما يتأثر اشتراكك)", null, () => Delete(a, Window.GetWindow(this)), false, U.Red));
        body.Children.Add(Rows.Group(null, actions.ToArray()));
    }

    static TextBox Sel(string s) => new()
    {
        Text = s, IsReadOnly = true, BorderThickness = new Thickness(0), Background = Brushes.Transparent, MinHeight = 0, Padding = new Thickness(0),
        FlowDirection = FlowDirection.LeftToRight, Foreground = U.Muted, MaxWidth = 340, TextAlignment = TextAlignment.Left,
    };

    static string Day(long unix) => DateTimeOffset.FromUnixTimeSeconds(unix).LocalDateTime.ToString("d MMMM yyyy", new System.Globalization.CultureInfo("ar-AE"));

    static (string text, Brush color) Status(AccountInfo i)
    {
        if (i.Expired) return ("منتهي", U.Red);
        var s = i.Status.ToLowerInvariant();
        if (s is "banned") return ("محظور", U.Red);
        if (s is "disabled") return ("موقوف", Theme.B("Orange"));
        return ("فعّال", U.Green);
    }

    static Brush Tint(Brush b)
    {
        var c = ((SolidColorBrush)b).Color;
        var t = new SolidColorBrush(Color.FromArgb(0x26, c.R, c.G, c.B)); t.Freeze();
        return t;
    }
}

/// <summary>النسخة الاحتياطية (مثل الآيفون): تصدير ملف، واسترجاعه يندمج مع سجلك</summary>
public class BackupPage : View
{
    readonly StackPanel body;
    static bool withAccount = true;

    public BackupPage()
    {
        body = Rows.Page(out var sv, 640);
        Content = sv;
    }

    public override void Shown()
    {
        body.Children.Clear();
        body.Children.Add(Rows.Title("النسخة الاحتياطية"));
        body.Children.Add(Rows.Group(null,
            "الملف نفسه يرجع على الويندوز والآيفون والآيباد والأندرويد. الاسترجاع يدمج مع سجلك (ما ينحذف شي، والأحدث يفوز).",
            Rows.Value("سجل المشاهدة", Store.Data.History.Count + " عنصر"),
            Rows.Value("المفضلة", Store.Data.FavOn.Count(kv => kv.Value) + " عنصر"),
            Rows.Toggle(null, null, "مع بيانات الحساب", "تشمل كلمة المرور: تقدر ترجع الحساب كامل من شاشة الدخول", withAccount, v => withAccount = v)));
        body.Children.Add(Rows.Group(null,
            Rows.Line(Rows.Icon("", "#FF0A84FF"), "تصدير ملف النسخة…", null, null, () => BackupUi.Save(Window.GetWindow(this), withAccount)),
            Rows.Line(Rows.Icon("", "#FF34C759"), "استيراد من ملف…", null, null, () =>
            {
                var w = Window.GetWindow(this);
                var b = BackupUi.Pick(w);
                if (b == null) return;
                BackupUi.Restore(w, b);
                Shown();
            })));
    }
}
