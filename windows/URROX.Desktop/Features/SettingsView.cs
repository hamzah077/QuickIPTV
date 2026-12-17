using System.Windows;
using System.Windows.Controls;
using Urrox.Services;
using Urrox.Shell;
using Urrox.Ui;

namespace Urrox.Features;

/// <summary>
/// Settings, grouped like Windows 11 Settings: Account, Appearance, Language, Playback, Hardware acceleration,
/// Subtitles, Audio, Network, Teasers, Library updates, Downloads, Synchronization, Backup and Restore, About.
/// </summary>
public class SettingsView : View
{
    readonly StackPanel col = new();
    readonly ScrollViewer scroll = new() { VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
    double pad = 44;

    public SettingsView()
    {
        scroll.Content = col;
        SmoothScroll.Attach(scroll);
        Children.Add(scroll);
        SizeChanged += (_, _) => { var p = PageHead.Pad(ActualWidth); if (p != pad) { pad = p; Build(); } };
        Guide.Loaded += Build;
        Build();
    }

    void Build()
    {
        var keep = scroll.VerticalOffset;
        col.Children.Clear();
        col.Children.Add(PageHead.Make(Loc.T("Settings"), null, pad));
        var body = new StackPanel { Margin = new Thickness(pad, 0, pad, 48), MaxWidth = 880, HorizontalAlignment = HorizontalAlignment.Left };
        col.Children.Add(body);

        // Account
        var a = Store.Current;
        var accRows = new List<FrameworkElement>();
        foreach (var acc in Store.Data.Accounts)
        {
            var cur = acc.Id == a?.Id;
            var label = string.IsNullOrWhiteSpace(acc.Name) ? acc.Username : acc.Name;
            Store.Data.AccInfo.TryGetValue(acc.Id, out var inf);
            var sub = acc.Username + (inf?.Exp > 0 ? "  ·  " + Loc.T("Expires") + " " + DateTimeOffset.FromUnixTimeSeconds(inf.Exp).LocalDateTime.ToString("d MMM yyyy", Loc.Culture) : "");
            var actions = new StackPanel { Orientation = Orientation.Horizontal };
            if (cur) { var t = Ds.T(Loc.T("Current"), 12.5, "Accent", FontWeights.SemiBold); t.VerticalAlignment = VerticalAlignment.Center; t.Margin = new Thickness(0, 0, 12, 0); actions.Children.Add(t); }
            else actions.Children.Add(Ds.Btn(Ds.T(Loc.T("Switch account"), 13), "Soft", () => { Store.Data.CurrentId = acc.Id; Store.Save(); SearchIndex.Reset(); MainWindow.Current.AccountChanged(); }));
            var det = Ds.Btn(Ds.I(G.ChevronR, 12, "Text2"), "Ghost", () => MainWindow.Current.Push(new AccountView(acc)), Loc.T("Account"));
            det.Margin = new Thickness(6, 0, 0, 0);
            actions.Children.Add(det);
            accRows.Add(Row(G.Account, label, sub, actions));
        }
        accRows.Add(Row(G.Add, Loc.T("Add account"), null, Ds.Btn(Ds.T(Loc.T("Add account"), 13), "Soft", () => MainWindow.Current.Push(new LoginView(null)))));
        body.Children.Add(Group(Loc.T("Account"), accRows.ToArray()));

        // Appearance + language
        body.Children.Add(Group(Loc.T("Appearance"),
            Row(G.Settings, Loc.T("Appearance"), null, Segments(Store.Data.Appearance, v => { Store.Data.Appearance = v; Store.Save(); Theme.Apply(); },
                ("auto", Loc.T("System")), ("dark", Loc.T("Dark")), ("light", Loc.T("Light")))),
            Row(G.Globe, Loc.T("Language"), null, Segments(Store.Data.Language, v => Loc.Set(v), ("en", "English"), ("ar", "العربية")))));

        // Playback
        body.Children.Add(Group(Loc.T("Playback"),
            Row(G.Next, Loc.T("Play next episode automatically"), null, Switch(Store.Data.AutoNext, v => Store.Data.AutoNext = v)),
            Row(G.Aspect, Loc.T("Fit") + " / " + Loc.T("Fill"), null, Segments(Store.Data.Aspect, v => { Store.Data.Aspect = v; Store.Save(); }, ("fit", Loc.T("Fit")), ("fill", Loc.T("Fill"))))));
        body.Children.Add(Group(Loc.T("Hardware acceleration"),
            Row(G.Speed, Loc.T("Hardware acceleration"), "GPU decoding (Intel, AMD, NVIDIA) with automatic software fallback.",
                Segments(Store.Data.Hwdec, v => { Store.Data.Hwdec = v; Store.Save(); }, ("auto-safe", Loc.T("Automatic (recommended)")), ("no", Loc.T("Software decoding"))))));
        body.Children.Add(Group(Loc.T("Subtitles"),
            Row(G.CC, Loc.T("Preferred subtitles"), null, Segments(Store.Data.SubLang, v => { Store.Data.SubLang = v; Store.Save(); }, ("ar", Loc.T("Arabic")), ("en", Loc.T("English")), ("no", Loc.T("Off")))),
            Row(G.CC, Loc.T("Subtitle size"), null, Segments(Store.Data.SubScale.ToString("0.0", System.Globalization.CultureInfo.InvariantCulture),
                v => { Store.Data.SubScale = double.Parse(v, System.Globalization.CultureInfo.InvariantCulture); Store.Save(); },
                ("0.8", Loc.T("Small")), ("1.0", Loc.T("Medium")), ("1.3", Loc.T("Large"))))));
        body.Children.Add(Group(Loc.T("Audio"),
            Row(G.Volume, Loc.T("Preferred audio"), null, Segments(Store.Data.AudioLang, v => { Store.Data.AudioLang = v; Store.Save(); }, ("en", Loc.T("English")), ("ar", Loc.T("Arabic"))))));

        // Network: connection protection
        body.Children.Add(Group(Loc.T("Network"),
            Row(G.Lock, Loc.T("Pause downloads while watching"), Loc.T("Keeps single-connection subscriptions from being blocked."),
                Switch(Store.Data.PauseDownloadsWhilePlaying, v => Store.Data.PauseDownloadsWhilePlaying = v))));

        // Teasers
        body.Children.Add(Group(Loc.T("Teasers"),
            Row(G.Trailer, Loc.T("Play teasers in the hero"), Loc.T("Official trailers only, muted until you turn the sound on."),
                Switch(Store.Data.HeroTrailer, v => { Store.Data.HeroTrailer = v; if (!v) Teaser.Stop(); }))));

        // Library updates + guide
        var guideRows = new List<FrameworkElement>
        {
            Row(G.Refresh, Loc.T("Update lists automatically"), null, Segments(Store.Data.AutoUpdDays.ToString(), v => { Store.Data.AutoUpdDays = int.Parse(v); Store.Save(); },
                ("0", Loc.T("Manual")), ("1", Loc.T("Every day")), ("2", Loc.T("Every 2 days")), ("7", Loc.T("Every week")), ("30", Loc.T("Every month")))),
            Row(G.Refresh, Loc.T("Refresh lists"), null, Ds.Btn(Ds.T(Loc.T("Refresh lists"), 13), "Soft", () => { Catalog.Refresh(); SearchIndex.Reset(); MainWindow.Current.AccountChanged(); })),
            Row(G.Guide, Loc.T("Use the subscription's guide"), null, Switch(Store.Data.EpgFromServer, v => { Store.Data.EpgFromServer = v; _ = Guide.Load(true); })),
        };
        foreach (var u in Store.Data.EpgUrls.ToList())
        {
            var uu = u;
            guideRows.Add(Row(G.Link, uu, null, Ds.Btn(Ds.I(G.Delete, 13, "Text2"), "Ghost", () => { Store.Data.EpgUrls.Remove(uu); Store.Save(); _ = Guide.Load(true); Build(); }, Loc.T("Remove"))));
        }
        var urlBox = new TextBox { Style = Ds.S("Field"), Tag = "https://…/guide.xml.gz", Width = 380, Height = 38, FontSize = 13 };
        var addBtn = Ds.Btn(Ds.T(Loc.T("Add guide URL"), 13), "Soft", () =>
        {
            var t = urlBox.Text.Trim();
            if (!Uri.TryCreate(t, UriKind.Absolute, out _)) return;
            if (!Store.Data.EpgUrls.Contains(t)) Store.Data.EpgUrls.Add(t);
            Store.Save(); _ = Guide.Load(true); Build();
        });
        addBtn.Margin = new Thickness(8, 0, 0, 0);
        guideRows.Add(Row(G.Add, Loc.T("Program guide (XMLTV)"), Guide.Busy ? "…" : Guide.Status, Ds.Row(0, urlBox, addBtn)));
        guideRows.Add(Row(G.Refresh, Loc.T("Reload guide"), null, Ds.Btn(Ds.T(Loc.T("Reload guide"), 13), "Soft", () => { _ = Guide.Load(true); })));
        body.Children.Add(Group(Loc.T("Library updates"), guideRows.ToArray()));

        // Downloads
        body.Children.Add(Group(Loc.T("Downloads"),
            Row(G.Folder, Loc.T("Download folder"), Downloads.Dir, Ds.Btn(Ds.T(Loc.T("Change"), 13), "Soft", () =>
            {
                var dlg = new Microsoft.Win32.OpenFolderDialog { InitialDirectory = Downloads.Dir };
                if (dlg.ShowDialog() == true) { Store.Data.DownloadDir = dlg.FolderName; Store.Save(); Build(); }
            }))));

        // Sync
        body.Children.Add(Group(Loc.T("Synchronization"),
            Row(G.Sync, Loc.T("Sync history and favorites across devices"), null, Switch(Store.Data.SyncOn, v => { Store.Data.SyncOn = v; if (v) Sync.Kick(200); })),
            Row(G.Sync, Loc.T("Sync now"), null, Ds.Btn(Ds.T(Loc.T("Sync now"), 13), "Soft", async () => { var ok = await Sync.Run(); MainWindow.Current.Toast(ok ? Loc.T("Done") : Loc.T("Could not reach the server."), ok ? G.Check : G.Warning); }))));

        // Backup
        var withPw = new CheckBox { Style = Ds.S("Switch"), IsChecked = false };
        body.Children.Add(Group(Loc.T("Backup and Restore"),
            Row(G.Lock, Loc.T("Include password"), null, withPw),
            Row(G.Save, Loc.T("Export backup"), null, Ds.Btn(Ds.T(Loc.T("Export backup"), 13), "Soft", () =>
            {
                var dlg = new Microsoft.Win32.SaveFileDialog { FileName = Backup.FileName, Filter = "URROX backup (*.json)|*.json" };
                if (dlg.ShowDialog() == true) { File.WriteAllText(dlg.FileName, Backup.Export(withPw.IsChecked == true)); MainWindow.Current.Toast(Loc.T("Done"), G.Check); }
            })),
            Row(G.Cloud, Loc.T("Import backup"), null, Ds.Btn(Ds.T(Loc.T("Import backup"), 13), "Soft", () =>
            {
                var dlg = new Microsoft.Win32.OpenFileDialog { Filter = "URROX backup (*.json)|*.json|*.*|*.*" };
                if (dlg.ShowDialog() != true) return;
                var b = Backup.Read(File.ReadAllText(dlg.FileName));
                if (b == null) { MainWindow.Current.Toast(Loc.T("Failed"), G.Warning); return; }
                MainWindow.Current.Toast(Loc.F("{0} items merged.", Backup.Apply(b)), G.Check);
            }))));

        // About
        var ver = typeof(SettingsView).Assembly.GetName().Version?.ToString(3) ?? "";
        body.Children.Add(Group(Loc.T("About"), Row(G.Info, "URROX Player", Loc.F("Version {0}", ver), null)));
        Dispatcher.BeginInvoke(new Action(() => scroll.ScrollToVerticalOffset(keep)), System.Windows.Threading.DispatcherPriority.Loaded);
    }

    static FrameworkElement Group(string title, params FrameworkElement[] rows)
    {
        var p = new StackPanel { Margin = new Thickness(0, 0, 0, 26) };
        var t = Ds.T(title, 15, "Text", FontWeights.SemiBold); t.Margin = new Thickness(2, 0, 0, 10);
        p.Children.Add(t);
        var inner = new StackPanel();
        for (int i = 0; i < rows.Length; i++)
        {
            if (i > 0) inner.Children.Add(Ds.Divider(0));
            inner.Children.Add(rows[i]);
        }
        p.Children.Add(Ds.Card(inner, 12, new Thickness(18, 2, 18, 2)));
        return p;
    }

    static FrameworkElement Row(string glyph, string title, string sub, UIElement control)
    {
        var g = new Grid { MinHeight = 64 };
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(36) });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star), MinWidth = 160 });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var ic = Ds.I(glyph, 16, "Text2"); ic.HorizontalAlignment = HorizontalAlignment.Left;
        g.Children.Add(ic);
        var col = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(0, 10, 16, 10) };
        col.Children.Add(Ds.T(title, 14.5));
        if (!string.IsNullOrEmpty(sub)) col.Children.Add(Ds.Wrap(Ds.T(sub, 12.5, "Muted")));
        Grid.SetColumn(col, 1); g.Children.Add(col);
        if (control is FrameworkElement f) { f.VerticalAlignment = VerticalAlignment.Center; Grid.SetColumn(f, 2); g.Children.Add(f); }
        System.Windows.Automation.AutomationProperties.SetName(g, title);
        return g;
    }

    static FrameworkElement Segments(string current, Action<string> set, params (string key, string text)[] opts)
    {
        var p = new WrapPanel();
        var name = Guid.NewGuid().ToString("N");
        foreach (var (k, t) in opts)
        {
            var rb = new RadioButton { Content = t, Style = Ds.S("Segment"), GroupName = name, IsChecked = current == k };
            var key = k; rb.Checked += (_, _) => { if (key != current) { current = key; set(key); } };
            p.Children.Add(rb);
        }
        return Ds.Card(p, 10, new Thickness(3));
    }

    static CheckBox Switch(bool on, Action<bool> set)
    {
        var c = new CheckBox { Style = Ds.S("Switch"), IsChecked = on };
        c.Checked += (_, _) => { set(true); Store.Save(); };
        c.Unchecked += (_, _) => { set(false); Store.Save(); };
        return c;
    }

    public override void OnClosed() => Guide.Loaded -= Build;
}
