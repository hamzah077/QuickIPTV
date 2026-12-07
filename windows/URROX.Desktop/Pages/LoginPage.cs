using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using Urrox.Services;
using Urrox.Ui;

namespace Urrox.Pages;

/// <summary>تسجيل الدخول: Xtream (السيرفر + المستخدم + كلمة المرور) أو لصق الرابط كامل</summary>
public class LoginPage : View
{
    readonly TextBox server = new(), user = new(), name = new();
    readonly PasswordBox pass = new();
    readonly TextBlock err = U.T("", 13, U.Red, null, 3);
    readonly Button go;

    public LoginPage(bool adding)
    {
        Background = new LinearGradientBrush(Color.FromRgb(0x17, 0x18, 0x1C), Color.FromRgb(0x0B, 0x0B, 0x0D), 90);
        var card = new Border
        {
            Width = 440, Padding = new Thickness(32, 30, 32, 28), CornerRadius = new CornerRadius(12),
            Background = U.B("#FF1C1D21"), BorderBrush = U.Line, BorderThickness = new Thickness(1), Effect = U.Shadow(40, 0.5),
            HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center,
        };
        var sp = new StackPanel();
        var logo = new Border { Width = 48, Height = 48, CornerRadius = new CornerRadius(11), Background = Brushes.White, HorizontalAlignment = HorizontalAlignment.Center,
            Child = new TextBlock { Text = "U", FontWeight = FontWeights.Black, FontSize = 26, Foreground = Brushes.Black, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center } };
        sp.Children.Add(logo);
        var h = U.T(adding ? "إضافة حساب" : "أهلاً في URROX", 24, null, FontWeights.SemiBold); h.HorizontalAlignment = HorizontalAlignment.Center; h.Margin = new Thickness(0, 16, 0, 4);
        sp.Children.Add(h);
        var s2 = U.T("سجّل باشتراك Xtream، أو الصق رابط الاشتراك كامل بخانة السيرفر", 13, U.Muted, null, 2); s2.TextAlignment = TextAlignment.Center; s2.Margin = new Thickness(0, 0, 0, 20);
        sp.Children.Add(s2);
        sp.Children.Add(Field("السيرفر أو الرابط", server, "http://example.com:8080"));
        sp.Children.Add(Field("اسم المستخدم", user));
        sp.Children.Add(Field("كلمة المرور", pass));
        sp.Children.Add(Field("اسم الحساب (اختياري)", name, "مثلاً: البيت"));
        foreach (var tb in new Control[] { server, user }) tb.FlowDirection = FlowDirection.LeftToRight;
        pass.FlowDirection = FlowDirection.LeftToRight;
        err.Margin = new Thickness(0, 4, 0, 8);
        sp.Children.Add(err);
        go = U.Btn("دخول", "Primary", async (_, _) => await Submit());
        go.HorizontalAlignment = HorizontalAlignment.Stretch; go.MinHeight = 42;
        sp.Children.Add(go);
        if (adding)
        {
            var cancel = U.Btn("إلغاء", "Ghost", (_, _) => Nav.Back());
            cancel.Margin = new Thickness(0, 8, 0, 0);
            sp.Children.Add(cancel);
        }
        card.Child = sp;
        Content = new ScrollViewer { VerticalScrollBarVisibility = ScrollBarVisibility.Auto, Content = card };
        server.TextChanged += (_, _) => TryLink();
        KeyDown += async (_, e) => { if (e.Key == Key.Enter) { e.Handled = true; await Submit(); } };
        Loaded += (_, _) => server.Focus();
    }

    static FrameworkElement Field(string label, Control box, string hint = null)
    {
        var sp = new StackPanel { Margin = new Thickness(0, 0, 0, 12) };
        var l = U.T(label, 12, U.Text2); l.Margin = new Thickness(2, 0, 0, 6);
        sp.Children.Add(l);
        if (hint != null) box.ToolTip = hint;
        sp.Children.Add(box);
        return sp;
    }

    /// <summary>لو لصق رابط get.php كامل نعبي الخانات لحالها</summary>
    void TryLink()
    {
        var p = Xtream.ParseLink(server.Text);
        if (p == null) return;
        var (s, u, pw) = p.Value;
        server.Text = s; user.Text = u; pass.Password = pw;
        server.CaretIndex = server.Text.Length;
    }

    async Task Submit()
    {
        err.Text = "";
        var srv = server.Text.Trim();
        if (srv.Length == 0 || user.Text.Trim().Length == 0 || pass.Password.Length == 0) { err.Text = "عبّ السيرفر واسم المستخدم وكلمة المرور"; return; }
        var a = new Account { Server = Xtream.NormalizeServer(srv), Username = user.Text.Trim(), Password = pass.Password, Name = name.Text.Trim() };
        go.IsEnabled = false; go.Content = "جاري التحقق…";
        try
        {
            await new Xtream(a).Login();
            var existing = Store.Data.Accounts.FirstOrDefault(x => x.Server == a.Server && x.Username == a.Username);
            if (existing != null) { existing.Password = a.Password; if (a.Name.Length > 0) existing.Name = a.Name; Store.Save(); Nav.Main.SwitchAccount(existing); return; }
            Nav.Main.LoginDone(a);
        }
        catch (Exception ex)
        {
            err.Text = ex is System.Net.Http.HttpRequestException || ex is TaskCanceledException ? "ما قدر يوصل للسيرفر. تأكد من الرابط والنت." : ex.Message;
        }
        finally { go.IsEnabled = true; go.Content = "دخول"; }
    }
}
