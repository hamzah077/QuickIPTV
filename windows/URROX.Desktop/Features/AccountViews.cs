using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Urrox.Services;
using Urrox.Shell;
using Urrox.Ui;

namespace Urrox.Features;

/// <summary>
/// Sign in / edit account: centered translucent card over a dark cinematic backdrop. Server field accepts an address,
/// several addresses, or a server code (e.g. 111). Paste a full subscription link to fill everything; restore a backup
/// (with or without account) from a file. The password is stored with Windows DPAPI.
/// </summary>
public class LoginView : View
{
    readonly Account editing;
    readonly TextBox name = new(), server = new(), user = new();
    readonly PasswordBox pass = new();
    readonly TextBlock error = Ds.T("", 13, "Accent");
    readonly Button submit;
    BackupFile pendingBackup;

    public LoginView(Account edit)
    {
        editing = edit;
        // backdrop: deep gradient with a soft red glow (no fake artwork)
        Background = new RadialGradientBrush(new GradientStopCollection
        {
            new(Color.FromRgb(0x2A, 0x12, 0x14), 0), new(Color.FromRgb(0x10, 0x11, 0x15), 0.55), new(Color.FromRgb(0x08, 0x09, 0x0B), 1),
        }) { Center = new Point(0.2, 0.1), GradientOrigin = new Point(0.2, 0.1), RadiusX = 1.1, RadiusY = 1.1 };

        var card = new StackPanel { Width = 420 };
        var logo = new Image { Source = new BitmapImage(new Uri("pack://application:,,,/URROX;component/Assets/logo.png")), Width = 64, Height = 64, HorizontalAlignment = HorizontalAlignment.Left };
        RenderOptions.SetBitmapScalingMode(logo, BitmapScalingMode.HighQuality);
        card.Children.Add(logo);
        var h = Ds.TF(edit == null ? Loc.T("Welcome to URROX") : Loc.T("Edit account"), 28, Dk.White, FontWeights.Bold, true);
        h.Margin = new Thickness(0, 18, 0, 4);
        card.Children.Add(h);
        card.Children.Add(Ds.Wrap(Ds.TF(Loc.T("Sign in with your Xtream Codes subscription."), 14, Dk.Text2)));

        TextBox Field(TextBox t, string ph, string val)
        {
            t.Style = Ds.S("Field"); t.Tag = ph; t.Text = val ?? ""; t.Margin = new Thickness(0, 12, 0, 0);
            System.Windows.Automation.AutomationProperties.SetName(t, ph);
            return t;
        }
        var form = new StackPanel { Margin = new Thickness(0, 14, 0, 0) };
        form.Children.Add(Field(name, Loc.T("Name (optional)"), edit?.Name));
        form.Children.Add(Field(server, Loc.T("Server address or code"), edit?.Server));
        form.Children.Add(Field(user, Loc.T("Username"), edit?.Username));
        pass.Style = Ds.S("PwField"); pass.Margin = new Thickness(0, 12, 0, 0); pass.Password = edit?.Password ?? "";
        System.Windows.Automation.AutomationProperties.SetName(pass, Loc.T("Password"));
        var pwWrap = new Grid();
        pwWrap.Children.Add(pass);
        var ph = Ds.T(Loc.T("Password"), 14.5, "Muted"); ph.IsHitTestVisible = false; ph.Margin = new Thickness(16, 12, 0, 0); ph.VerticalAlignment = VerticalAlignment.Center;
        ph.Visibility = pass.Password.Length == 0 ? Visibility.Visible : Visibility.Collapsed;
        pass.PasswordChanged += (_, _) => ph.Visibility = pass.Password.Length == 0 ? Visibility.Visible : Visibility.Collapsed;
        pwWrap.Children.Add(ph);
        form.Children.Add(pwWrap);
        card.Children.Add(form);
        error.Margin = new Thickness(0, 10, 0, 0); error.TextWrapping = TextWrapping.Wrap;
        card.Children.Add(error);
        submit = Ds.Btn(Ds.T(edit == null ? Loc.T("Sign in") : Loc.T("Save"), 15, null, FontWeights.SemiBold), "AccentBtn", Submit);
        submit.Margin = new Thickness(0, 16, 0, 0); submit.Height = 46;
        card.Children.Add(submit);
        var links = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(-12, 12, 0, 0) };
        links.Children.Add(Ds.Btn(Ds.IconText(G.Link, Loc.T("Paste a subscription link"), 13), "Ghost", PasteLink));
        if (edit == null) links.Children.Add(Ds.Btn(Ds.IconText(G.Cloud, Loc.T("Restore a backup"), 13), "Ghost", RestoreBackup));
        card.Children.Add(links);

        var box = new Border
        {
            Child = card, Padding = new Thickness(36, 32, 36, 28), CornerRadius = new CornerRadius(22), BorderThickness = new Thickness(1),
            Background = new SolidColorBrush(Color.FromArgb(0xC8, 0x14, 0x16, 0x1B)), BorderBrush = Dk.GlassStroke,
            HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center, Effect = Ds.Shadow(50, 12, 0.5),
        };
        // the card is always dark (it sits on the dark backdrop) — force dark text resources inside it
        box.Resources["Text"] = Brushes.White; box.Resources["Text2"] = Dk.Text2; box.Resources["Muted"] = Dk.Muted;
        box.Resources["FieldBg"] = new SolidColorBrush(Color.FromArgb(0xFF, 0x0E, 0x10, 0x14)); box.Resources["Stroke"] = Dk.GlassStroke;
        box.Resources["StrokeStrong"] = new SolidColorBrush(Color.FromArgb(0x50, 0xFF, 0xFF, 0xFF)); box.Resources["FieldFocus"] = new SolidColorBrush(Color.FromArgb(0x99, 0xFF, 0xFF, 0xFF));
        box.Resources["Hover"] = Dk.Hover; box.Resources["Pressed"] = Dk.Hover;
        Children.Add(new ScrollViewer { Content = box, VerticalScrollBarVisibility = ScrollBarVisibility.Auto });
        if (MainWindow.Current?.TopView != null && Store.Current != null)
        {
            var back = Ds.Glass(Loc.Arabic ? G.Forward : G.Back, Loc.T("Back"), () => MainWindow.Current.GoBack(), 44, 15);
            back.HorizontalAlignment = HorizontalAlignment.Left; back.VerticalAlignment = VerticalAlignment.Top; back.Margin = new Thickness(24);
            Children.Add(back);
        }
        Loaded += (_, _) => (edit == null ? server : name).Focus();
        PreviewKeyDown += (_, e) => { if (e.Key == System.Windows.Input.Key.Enter) { e.Handled = true; Submit(); } };
    }

    void PasteLink()
    {
        var t = Clipboard.ContainsText() ? Clipboard.GetText() : "";
        var p = Xtream.ParseLink(t);
        if (p == null) { error.Text = Loc.T("Paste a subscription link") + " — ?"; return; }
        server.Text = p.Value.server; user.Text = p.Value.user; pass.Password = p.Value.pass;
        error.Text = "";
    }

    void RestoreBackup()
    {
        var dlg = new Microsoft.Win32.OpenFileDialog { Filter = "URROX backup (*.json)|*.json|*.*|*.*" };
        if (dlg.ShowDialog() != true) return;
        try
        {
            var b = Backup.Read(File.ReadAllText(dlg.FileName));
            if (b == null) { error.Text = Loc.T("Import backup") + " — ?"; return; }
            pendingBackup = b;
            if (!string.IsNullOrEmpty(b.Server)) server.Text = b.Server;
            if (!string.IsNullOrEmpty(b.Username)) user.Text = b.Username;
            if (!string.IsNullOrEmpty(b.Password)) pass.Password = b.Password;
            error.Text = "";
            if (b.HasAccount) Submit();
        }
        catch (Exception e) { error.Text = e.Message; }
    }

    async void Submit()
    {
        error.Text = "";
        if (string.IsNullOrWhiteSpace(server.Text) || string.IsNullOrWhiteSpace(user.Text) || pass.Password.Length == 0)
        { error.Text = Loc.T("Fill in the server, username and password."); return; }
        if (ServerCodes.Resolve(server.Text).Count == 0) { error.Text = Loc.T("Unknown server code."); return; }
        var acc = editing ?? new Account();
        var trial = new Account { Id = acc.Id, Name = name.Text.Trim(), Server = server.Text.Trim(), Username = user.Text.Trim() };
        trial.Password = pass.Password;
        submit.IsEnabled = false;
        ((TextBlock)submit.Content).Text = Loc.T("Signing in…");
        try
        {
            var api = new Xtream(trial);
            await api.Info();
            acc.Name = trial.Name; acc.Server = trial.Server; acc.Username = trial.Username; acc.Password = trial.Password;
            if (editing == null) Store.AddAccount(acc);
            else { Store.Data.CurrentId = acc.Id; Store.Save(); }
            if (Store.Data.AccInfo.TryGetValue(trial.Id, out var inf)) Store.Data.AccInfo[acc.Id] = inf;
            if (pendingBackup != null) Backup.Apply(pendingBackup);
            SearchIndex.Reset();
            MainWindow.Current.AccountChanged();
        }
        catch (AuthException e) { error.Text = e.Message; }
        catch (Exception) { error.Text = Loc.T("Could not reach the server."); }
        finally
        {
            submit.IsEnabled = true;
            ((TextBlock)submit.Content).Text = editing == null ? Loc.T("Sign in") : Loc.T("Save");
        }
    }
}

/// <summary>Account details: status, expiry, days left, connections in use / allowed, trial; edit, refresh lists, delete</summary>
public class AccountView : View
{
    readonly Account acc;
    readonly StackPanel col = new();

    public AccountView(Account a)
    {
        acc = a;
        SetResourceReference(BackgroundProperty, "Bg");
        Children.Add(new ScrollViewer { Content = col, VerticalScrollBarVisibility = ScrollBarVisibility.Auto });
        Build();
        Refresh();
    }

    async void Refresh()
    {
        if (acc == null) return;
        try { await new Xtream(acc).Info(); Build(); } catch { }
    }

    bool wide;

    public override void OnShown()
    {
        base.OnShown();
        SizeChanged -= OnResize; SizeChanged += OnResize;
    }
    void OnResize(object s, SizeChangedEventArgs e)
    {
        var w = e.NewSize.Width >= 900;
        if (w != wide) Build();
    }

    static Border Badge(string text, Color c)
    {
        var b = new Border { CornerRadius = new CornerRadius(20), Padding = new Thickness(10, 3, 10, 4), HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Center,
            Background = new SolidColorBrush(Color.FromArgb(0x2A, c.R, c.G, c.B)) };
        var t = new TextBlock { Text = text, FontSize = 12.5, FontWeight = FontWeights.SemiBold, Foreground = new SolidColorBrush(c), FontFamily = Ds.UiFont };
        b.Child = t;
        return b;
    }

    /// <summary>A titled card of label / value rows (two real columns: nothing can overlap, long values wrap)</summary>
    static Border Section(string title, params (string k, UIElement v)[] rows)
    {
        var st = new StackPanel();
        var h = Ds.T(title, 13, "Muted", FontWeights.SemiBold); h.Margin = new Thickness(0, 12, 0, 6);
        st.Children.Add(h);
        for (var n = 0; n < rows.Length; n++)
        {
            var g = new Grid { MinHeight = 48 };
            g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(150) });
            g.ColumnDefinitions.Add(new ColumnDefinition());
            var l = Ds.T(rows[n].k, 14, "Text2"); l.VerticalAlignment = VerticalAlignment.Center; l.TextTrimming = TextTrimming.None; l.TextWrapping = TextWrapping.Wrap;
            g.Children.Add(l);
            if (rows[n].v is FrameworkElement fe) { fe.VerticalAlignment = VerticalAlignment.Center; fe.Margin = new Thickness(16, 6, 0, 6); }
            Grid.SetColumn(rows[n].v, 1); g.Children.Add(rows[n].v);
            if (n > 0) st.Children.Add(Ds.Divider(0));
            st.Children.Add(g);
        }
        return Ds.Card(st, 14, new Thickness(20, 0, 20, 8));
    }

    static TextBlock Val(string v, string brush = "Text")
    {
        var t = Ds.T(v, 14.5, brush, FontWeights.SemiBold);
        t.TextWrapping = TextWrapping.Wrap; t.TextTrimming = TextTrimming.None; t.HorizontalAlignment = HorizontalAlignment.Right; t.TextAlignment = TextAlignment.Right;
        return t;
    }

    void Build()
    {
        col.Children.Clear();
        if (acc == null) return;
        wide = ActualWidth >= 900;
        var pad = PageHead.Pad(ActualWidth);
        var back = Ds.Btn(Ds.IconText(Loc.Arabic ? G.Forward : G.Back, Loc.T("Back"), 13.5), "Ghost", () => MainWindow.Current.GoBack());
        back.HorizontalAlignment = HorizontalAlignment.Left; back.Margin = new Thickness(pad - 12, 20, 0, 0);
        col.Children.Add(back);
        var refresh = Ds.Btn(Ds.IconText(G.Refresh, Loc.T("Refresh"), 13.5), "Soft", async () =>
        {
            try { await new Xtream(acc).Info(); Build(); } catch (AuthException e) { MainWindow.Current.Toast(e.Message, G.Warning); } catch { MainWindow.Current.Toast(Loc.T("Could not reach the server."), G.Warning); }
        });
        col.Children.Add(PageHead.Make(string.IsNullOrWhiteSpace(acc.Name) ? acc.Username : acc.Name, acc.Server, pad, refresh));

        Store.Data.AccInfo.TryGetValue(acc.Id, out var i);
        var c = Loc.Culture;
        var green = Color.FromRgb(0x30, 0xD1, 0x58); var red = Color.FromRgb(0xE5, 0x48, 0x4D); var amber = Color.FromRgb(0xFF, 0x9F, 0x0A); var gray = Color.FromRgb(0x8E, 0x8E, 0x93);

        var sub = new List<(string, UIElement)>();
        if (i != null)
        {
            // status badge: only what the server returned
            var disabled = i.Status.Equals("disabled", StringComparison.OrdinalIgnoreCase) || i.Status.Equals("banned", StringComparison.OrdinalIgnoreCase);
            var badge = i.Expired ? Badge(Loc.T("Expired"), red) : disabled ? Badge(Loc.T("Disabled"), red) : i.Active ? Badge(Loc.T("Active"), green) : Badge(Loc.T("Unknown"), gray);
            sub.Add((Loc.T("Status"), badge));
            sub.Add((Loc.T("Expires"), Val(i.Exp > 0 ? DateTimeOffset.FromUnixTimeSeconds(i.Exp).LocalDateTime.ToString("d MMMM yyyy", c) : Loc.T("Never"),
                i.Expired ? "Accent" : (i.DaysLeft is int dl && dl <= 7 ? "Warning" : "Text"))));
            if (i.DaysLeft is int d) sub.Add((Loc.T("Days left"), Val(d.ToString("N0", c), i.Expired ? "Accent" : d <= 7 ? "Warning" : "Text")));
            sub.Add((Loc.T("Subscription type"), Val(Loc.T(i.Trial ? "Trial" : "Standard"))));
            if (i.MaxCons > 0)
            {
                var cons = new StackPanel { HorizontalAlignment = HorizontalAlignment.Right };
                var cv = Val(Loc.F("{0} of {1} in use", i.ActiveCons.ToString("N0", c), i.MaxCons.ToString("N0", c)));
                cons.Children.Add(cv);
                var bar = Ds.Progress(Math.Clamp(i.ActiveCons / (double)i.MaxCons, 0, 1), 4, false); bar.Width = 140; bar.Margin = new Thickness(0, 6, 0, 0); bar.HorizontalAlignment = HorizontalAlignment.Right;
                cons.Children.Add(bar);
                sub.Add((Loc.T("Connections"), cons));
            }
        }
        var srv = new List<(string, UIElement)>
        {
            (Loc.T("Username"), Val(acc.Username)),
            (Loc.T("Server address or code"), Val(acc.Server)),
        };
        if (acc.Hosts.Count > 1) srv.Add((Loc.T("Server addresses"), Val(acc.Hosts.Count.ToString("N0", c))));

        var grid = new Grid { Margin = new Thickness(pad, 0, pad, 18), MaxWidth = 1100, HorizontalAlignment = HorizontalAlignment.Left };
        UIElement left = sub.Count > 0 ? Section(Loc.T("Subscription"), sub.ToArray()) : null;
        UIElement right = Section(Loc.T("Server"), srv.ToArray());
        if (wide)
        {
            grid.ColumnDefinitions.Add(new ColumnDefinition()); grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(18) }); grid.ColumnDefinitions.Add(new ColumnDefinition());
            if (left != null) Grid.SetColumn(left, 0);
            Grid.SetColumn(right, left != null ? 2 : 0);
            if (left != null) grid.Children.Add(left);
            grid.Children.Add(right);
            grid.HorizontalAlignment = HorizontalAlignment.Stretch;
        }
        else
        {
            var stack = new StackPanel();
            if (left != null) { ((FrameworkElement)left).Margin = new Thickness(0, 0, 0, 14); stack.Children.Add(left); }
            stack.Children.Add(right);
            grid.Children.Add(stack);
            grid.HorizontalAlignment = HorizontalAlignment.Stretch;
        }
        col.Children.Add(grid);

        var acts = new WrapPanel { Margin = new Thickness(pad, 0, pad, 40) };
        void A(string glyph, string t, Action a, string style = "Soft") { var b = Ds.Btn(Ds.IconText(glyph, Loc.T(t), 13.5), style, a); b.Margin = new Thickness(0, 0, 10, 10); acts.Children.Add(b); }
        A(G.Edit, "Edit account", () => MainWindow.Current.Push(new LoginView(acc)));
        A(G.Refresh, "Refresh lists", () => { Catalog.Use(acc); Catalog.Refresh(); SearchIndex.Reset(); MainWindow.Current.AccountChanged(); });
        A(G.Delete, "Delete account", () =>
        {
            if (MessageBox.Show(Loc.T("Delete account") + "?", "URROX", MessageBoxButton.OKCancel) != MessageBoxResult.OK) return;
            Store.RemoveAccount(acc);
            SearchIndex.Reset();
            MainWindow.Current.AccountChanged();
        });
        col.Children.Add(acts);
    }
}
