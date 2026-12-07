using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using Urrox.Services;
using Urrox.Ui;

namespace Urrox.Pages;

/// <summary>تسجيل الدخول أو تعديل حساب: الاسم ← المستخدم ← المرور ← السيرفر (نفس الآيفون)، واسترجاع نسخة احتياطية</summary>
public class LoginPage : View
{
    readonly TextBox server = new(), user = new(), name = new();
    readonly PasswordBox pass = new();
    readonly TextBox passPlain = new() { Visibility = Visibility.Collapsed };
    readonly TextBlock err;
    readonly Button go;
    readonly Account edit;

    public LoginPage(Account edit, bool canCancel)
    {
        this.edit = edit;
        SetResourceReference(BackgroundProperty, "Bg");
        var card = new Border
        {
            Width = 460, Padding = new Thickness(32, 30, 32, 28), CornerRadius = new CornerRadius(14), BorderThickness = new Thickness(1), Effect = U.Shadow(40, Theme.Dark ? 0.5 : 0.12),
            HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(20),
        };
        card.SetResourceReference(Border.BackgroundProperty, "Surface");
        card.SetResourceReference(Border.BorderBrushProperty, "Stroke");
        var sp = new StackPanel();
        var logoT = new TextBlock { Text = "U", FontWeight = FontWeights.Black, FontSize = 26, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
        logoT.SetResourceReference(TextBlock.ForegroundProperty, "PrimaryFg");
        var logo = new Border { Width = 48, Height = 48, CornerRadius = new CornerRadius(11), HorizontalAlignment = HorizontalAlignment.Center, Child = logoT };
        logo.SetResourceReference(Border.BackgroundProperty, "PrimaryBg");
        sp.Children.Add(logo);
        var h = U.T(edit != null ? "تعديل الحساب" : canCancel ? "إضافة حساب" : "URROX PLAYER", 24, null, FontWeights.SemiBold); h.HorizontalAlignment = HorizontalAlignment.Center; h.Margin = new Thickness(0, 16, 0, 4);
        sp.Children.Add(h);
        var s2 = U.T(edit != null ? "عدّل البيانات ثم اضغط حفظ" : "أضف حساب Xtream Codes للبدء، أو الصق رابط الاشتراك كامل بخانة الخادم", 13, U.Muted, null, 2);
        s2.TextAlignment = TextAlignment.Center; s2.Margin = new Thickness(0, 0, 0, 20);
        sp.Children.Add(s2);
        sp.Children.Add(Field("الاسم", name, "أي اسم تبيه (يطلع بقائمة الحسابات)"));
        sp.Children.Add(Field("اسم المستخدم", user));
        // كلمة المرور + زر إظهار
        var pg = new Grid();
        pg.Children.Add(pass); pg.Children.Add(passPlain);
        var eye = U.Btn(U.I("", 13), "Ghost", null, "إظهار كلمة المرور");
        eye.HorizontalAlignment = HorizontalAlignment.Right; eye.Width = 34; eye.MinHeight = 30; eye.Padding = new Thickness(0); eye.Margin = new Thickness(0, 0, 3, 0);
        eye.Click += (_, _) =>
        {
            var show = passPlain.Visibility != Visibility.Visible;
            if (show) { passPlain.Text = pass.Password; passPlain.Visibility = Visibility.Visible; pass.Visibility = Visibility.Collapsed; }
            else { pass.Password = passPlain.Text; pass.Visibility = Visibility.Visible; passPlain.Visibility = Visibility.Collapsed; }
            ((TextBlock)eye.Content).Text = show ? "" : "";
        };
        pg.Children.Add(eye);
        pass.Padding = passPlain.Padding = new Thickness(10, 0, 40, 0);
        sp.Children.Add(Field("كلمة المرور", pg));
        sp.Children.Add(Field("عنوان الخادم", server, "http://example.com:8080 أو الصق رابط الاشتراك"));
        server.FlowDirection = user.FlowDirection = pass.FlowDirection = passPlain.FlowDirection = FlowDirection.LeftToRight;
        err = U.T("", 13, U.Red, null, 3);
        err.Margin = new Thickness(0, 2, 0, 8);
        sp.Children.Add(err);
        go = U.Btn(edit != null ? "حفظ" : "دخول", "Primary", async (_, _) => await Submit());
        go.HorizontalAlignment = HorizontalAlignment.Stretch; go.MinHeight = 44;
        sp.Children.Add(go);
        if (edit == null)
        {
            // استرجاع نسخة احتياطية: يرجع الحساب (لو فيها كلمة المرور) والسجل والمفضلة
            var rb = U.Btn(U.IconText("", "استرجاع نسخة احتياطية"), "Soft", async (_, _) => await RestoreBackup());
            rb.HorizontalAlignment = HorizontalAlignment.Stretch; rb.Margin = new Thickness(0, 10, 0, 0); rb.MinHeight = 42;
            sp.Children.Add(rb);
        }
        if (canCancel)
        {
            var cancel = U.Btn("إلغاء", "Ghost", (_, _) => Nav.Back());
            cancel.Margin = new Thickness(0, 8, 0, 0); cancel.HorizontalAlignment = HorizontalAlignment.Stretch;
            sp.Children.Add(cancel);
        }
        card.Child = sp;
        Content = new ScrollViewer { VerticalScrollBarVisibility = ScrollBarVisibility.Auto, Content = card };
        if (edit != null) { name.Text = edit.Name; user.Text = edit.Username; pass.Password = edit.Password; server.Text = edit.Server; }
        server.TextChanged += (_, _) => TryLink();
        KeyDown += async (_, e) => { if (e.Key == Key.Enter) { e.Handled = true; await Submit(); } };
        Loaded += (_, _) => name.Focus();
    }

    static FrameworkElement Field(string label, FrameworkElement box, string hint = null)
    {
        var sp = new StackPanel { Margin = new Thickness(0, 0, 0, 12) };
        var l = U.T(label, 12, U.Text2); l.Margin = new Thickness(2, 0, 0, 6);
        sp.Children.Add(l);
        if (hint != null) box.ToolTip = hint;
        sp.Children.Add(box);
        return sp;
    }

    string Password => passPlain.Visibility == Visibility.Visible ? passPlain.Text : pass.Password;

    /// <summary>لو لصق رابط get.php كامل نعبي الخانات لحالها</summary>
    void TryLink()
    {
        var p = Xtream.ParseLink(server.Text);
        if (p == null) return;
        var (s, u, pw) = p.Value;
        server.Text = s; user.Text = u; pass.Password = pw; passPlain.Text = pw;
        server.CaretIndex = server.Text.Length;
    }

    async Task Submit()
    {
        err.Text = "";
        var srv = server.Text.Trim();
        if (srv.Length == 0 || user.Text.Trim().Length == 0 || Password.Length == 0) { err.Text = "عبّ اسم المستخدم وكلمة المرور والخادم"; return; }
        var a = new Account { Server = Xtream.NormalizeServer(srv), Username = user.Text.Trim(), Password = Password, Name = name.Text.Trim() };
        if (a.Name.Length == 0) a.Name = a.Username;
        go.IsEnabled = false; var label = go.Content; go.Content = "جاري التحقق…";
        try
        {
            await new Xtream(a).Info();
            if (edit != null)
            {
                // تعديل: نفس الحساب (نفس المعرف) ببيانات جديدة
                edit.Name = a.Name; edit.Username = a.Username; edit.Password = a.Password;
                var changedServer = edit.Server != a.Server;
                edit.Server = a.Server;
                if (Store.Data.AccInfo.Remove(a.Id, out var inf)) Store.Data.AccInfo[edit.Id] = inf;
                Store.Save();
                if (edit.Id == Store.Current?.Id && changedServer) { Nav.Main.SwitchAccount(edit); return; }
                Nav.Back();
                return;
            }
            var existing = Store.Data.Accounts.FirstOrDefault(x => x.Server == a.Server && x.Username == a.Username);
            if (existing != null) { existing.Password = a.Password; existing.Name = a.Name; Store.Save(); Nav.Main.SwitchAccount(existing); return; }
            Nav.Main.LoginDone(a);
        }
        catch (Exception ex)
        {
            err.Text = ex is System.Net.Http.HttpRequestException || ex is TaskCanceledException ? "ما قدر يوصل للخادم. تأكد من الرابط والنت." : ex.Message;
        }
        finally { go.IsEnabled = true; go.Content = label; }
    }

    async Task RestoreBackup()
    {
        var b = BackupUi.Pick(Window.GetWindow(this));
        if (b == null) return;
        if (!b.HasAccount)
        {
            // النسخة بدون كلمة مرور: نعبي اللي فيها، والسجل يرجع بعد الدخول
            if (!string.IsNullOrEmpty(b.Server)) server.Text = b.Server;
            if (!string.IsNullOrEmpty(b.Username)) user.Text = b.Username;
            if (!string.IsNullOrEmpty(b.Account)) name.Text = b.Account;
            BackupUi.Pending = b;
            err.Text = "النسخة ما فيها كلمة المرور — اكتبها واضغط دخول، والسجل والمفضلة يرجعون بعدها";
            pass.Focus();
            return;
        }
        server.Text = b.Server; user.Text = b.Username; pass.Password = b.Password; passPlain.Text = b.Password;
        if (!string.IsNullOrEmpty(b.Account)) name.Text = b.Account;
        BackupUi.Pending = b;
        await Submit();
    }
}
