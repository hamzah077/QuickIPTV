using System.Diagnostics;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using Urrox.Services;
using Urrox.Ui;

namespace Urrox.Pages;

/// <summary>التحميلات (مثل الآيباد): تشغيل بدون نت، إيقاف/إكمال، حذف، وفتح المجلد</summary>
public class DownloadsPage : View
{
    readonly StackPanel list = new();
    readonly Dictionary<DownloadItem, (Border bar, TextBlock status, Button act)> live = new();
    public override string Section => "downloads";

    public DownloadsPage()
    {
        var root = new DockPanel { Margin = new Thickness(40, 26, 40, 0) };
        var head = new DockPanel { Margin = new Thickness(0, 0, 0, 18) };
        var open = U.Btn(U.IconText("", "فتح المجلد", 13), "Soft", (_, _) => { try { Process.Start(new ProcessStartInfo(Downloads.Dir) { UseShellExecute = true }); } catch { } });
        open.MinHeight = 34;
        DockPanel.SetDock(open, Dock.Right);
        head.Children.Add(open);
        head.Children.Add(U.T("التحميلات", 28, null, FontWeights.Bold));
        DockPanel.SetDock(head, Dock.Top);
        root.Children.Add(head);
        root.Children.Add(new ScrollViewer { VerticalScrollBarVisibility = ScrollBarVisibility.Auto, Content = list, Padding = new Thickness(0, 0, 0, 30) });
        Content = root;
    }

    public override void Shown()
    {
        Downloads.Changed -= Tick; Downloads.Changed += Tick;
        Render();
    }

    public override void Hidden() => Downloads.Changed -= Tick;

    void Tick()
    {
        // تغير عدد العناصر أو حالتها = نعيد البناء، غير كذا نحدث الشريط والنص بس
        if (live.Count != Downloads.Items.Count || Downloads.Items.Any(i => !live.ContainsKey(i))) { Render(); return; }
        foreach (var (it, ui) in live) Update(it, ui);
    }

    void Render()
    {
        list.Children.Clear(); live.Clear();
        if (Downloads.Items.Count == 0)
        {
            list.Children.Add(U.Empty("", "ما فيه تحميلات", "حمّل فيلم أو حلقة من صفحتها عشان تشوفها بدون نت"));
            return;
        }
        foreach (var it in Downloads.Items) list.Children.Add(Row(it));
    }

    FrameworkElement Row(DownloadItem it)
    {
        var g = new DockPanel { Margin = new Thickness(0, 0, 0, 8) };
        var art = new Grid { Width = 150, Height = 84, Clip = new RectangleGeometry(new Rect(0, 0, 150, 84), 6, 6) };
        art.Children.Add(new Border { Background = U.Card });
        var img = Img.New(); art.Children.Add(img); Img.Set(img, it.Image, 300);
        g.Children.Add(art);
        var btns = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
        var act = U.Btn(U.I("", 14), "Ghost", null);
        act.Width = 38; act.Padding = new Thickness(0);
        act.Click += (_, _) =>
        {
            if (it.State == "done") Player.PlayerWindow.PlayDownload(it);
            else if (it.State is "running" or "queued") Downloads.Pause(it);
            else Downloads.Resume(it);
        };
        var del = U.Btn(U.I("", 14), "Ghost", (_, _) =>
        {
            if (MessageBox.Show(Window.GetWindow(this), "تحذف \"" + it.Title + "\" من الجهاز؟", "URROX", MessageBoxButton.YesNo) == MessageBoxResult.Yes) Downloads.Remove(it);
        }, "حذف");
        del.Width = 38; del.Padding = new Thickness(0);
        btns.Children.Add(act); btns.Children.Add(del);
        DockPanel.SetDock(btns, Dock.Right);
        g.Children.Add(btns);
        var tx = new StackPanel { Margin = new Thickness(16, 0, 12, 0), VerticalAlignment = VerticalAlignment.Center };
        tx.Children.Add(U.T(it.Title, 15, null, FontWeights.SemiBold));
        if (!string.IsNullOrEmpty(it.Sub)) tx.Children.Add(U.T(it.Sub, 12, U.Muted));
        var pb = U.ProgressBar(0, 4, false); pb.Margin = new Thickness(0, 8, 0, 6); pb.MaxWidth = 420; pb.HorizontalAlignment = HorizontalAlignment.Left; pb.Width = 420;
        tx.Children.Add(pb);
        var status = U.T("", 12, U.Muted);
        tx.Children.Add(status);
        g.Children.Add(tx);
        var b = new Border { Padding = new Thickness(10), CornerRadius = new CornerRadius(10), Background = U.Surface, BorderBrush = U.Line, BorderThickness = new Thickness(1), Child = g, Margin = new Thickness(0, 0, 0, 8) };
        var fill = (Border)((Grid)pb.Child).Children[0];
        live[it] = (pb, status, act);
        Update(it, live[it]);
        return b;
    }

    static string Mb(long b) => b >= 1L << 30 ? $"{b / (double)(1L << 30):0.0} GB" : $"{b / (double)(1 << 20):0} MB";

    static void Update(DownloadItem it, (Border bar, TextBlock status, Button act) ui)
    {
        var g = (Grid)ui.bar.Child;
        var f = Math.Max(0.001, it.State == "done" ? 1 : it.Progress);
        g.ColumnDefinitions[0].Width = new GridLength(f, GridUnitType.Star);
        g.ColumnDefinitions[1].Width = new GridLength(Math.Max(0.001, 1 - f), GridUnitType.Star);
        ui.bar.Visibility = it.State == "done" ? Visibility.Collapsed : Visibility.Visible;
        ui.status.Text = it.State switch
        {
            "done" => "تم التحميل · " + Mb(it.Size),
            "running" => it.Size > 0 ? $"{it.Progress:P0} · {Mb(it.Got)} من {Mb(it.Size)}" + (it.Speed > 0 ? $" · {Mb((long)it.Speed)}/ث" : "") : Mb(it.Got),
            "queued" => "بالانتظار",
            "paused" => "متوقف" + (it.Size > 0 ? $" · {it.Progress:P0}" : ""),
            _ => "فشل: " + it.Error,
        };
        ui.status.Foreground = it.State == "failed" ? U.Red : U.Muted;
        ((TextBlock)ui.act.Content).Text = it.State switch { "done" => "", "running" or "queued" => "", _ => "" };
        ui.act.ToolTip = it.State switch { "done" => "تشغيل", "running" or "queued" => "إيقاف", _ => "إكمال" };
    }
}
