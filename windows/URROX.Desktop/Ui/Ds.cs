using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Effects;
using Urrox.Services;

namespace Urrox.Ui;

/// <summary>Segoe Fluent Icons glyphs (falls back to Segoe MDL2 Assets on Windows 10, same code points).</summary>
public static class G
{
    public const string Home = "", Live = "", Movies = "", Series = "", Search = "",
        Heart = "", HeartFill = "", History = "", Download = "", Settings = "",
        Play = "", Pause = "", PlaySmall = "", Volume = "", Mute = "", Vol1 = "", Vol2 = "",
        Full = "", ExitFull = "", Back = "", Forward = "", Close = "", More = "",
        ChevronR = "", ChevronL = "", ChevronD = "", ChevronU = "", Check = "", Menu = "",
        CC = "", Speed = "", List = "", Account = "", Info = "", Delete = "",
        Refresh = "", Folder = "", Next = "", Pip = "", Aspect = "", Rewind = "",
        Redo = "", Add = "", Trailer = "", Grid = "", Guide = "", Star = "",
        Calendar = "", Globe = "", Sync = "", Save = "", Warning = "", Link = "",
        Edit = "", Lock = "", Clock = "", Tv = "", Continue = "", Cloud = "",
        Max = "", RestoreW = "", Min = "", CloseW = "";
}

/// <summary>Small builders shared by every screen (the design system in code).</summary>
public static class Ds
{
    public static FontFamily UiFont => (FontFamily)Application.Current.Resources["UiFont"];
    public static FontFamily DisplayFont => (FontFamily)Application.Current.Resources["DisplayFont"];
    public static FontFamily IconFont => (FontFamily)Application.Current.Resources["IconFont"];
    public static Style S(string key) => (Style)Application.Current.Resources[key];

    // ---------- typography (one scale for the whole app) ----------
    public const double PageTitle = 34, HeroTitle = 54, Section = 22, CardTitle = 15, Body = 14.5, Meta = 13, Small = 12;

    public static TextBlock T(string text, double size = Body, string brush = "Text", FontWeight? w = null, bool display = false)
    {
        var t = new TextBlock { Text = text ?? "", FontSize = size, FontFamily = display ? DisplayFont : UiFont, TextTrimming = TextTrimming.CharacterEllipsis };
        if (brush != null) t.SetResourceReference(TextBlock.ForegroundProperty, brush);
        if (w != null) t.FontWeight = w.Value;
        return t;
    }

    /// <summary>Text with a fixed (non-theme) brush — for artwork and video overlays</summary>
    public static TextBlock TF(string text, double size, Brush fg, FontWeight? w = null, bool display = false)
    {
        var t = new TextBlock { Text = text ?? "", FontSize = size, Foreground = fg, FontFamily = display ? DisplayFont : UiFont, TextTrimming = TextTrimming.CharacterEllipsis };
        if (w != null) t.FontWeight = w.Value;
        return t;
    }

    public static TextBlock Wrap(TextBlock t, int maxLines = 0)
    {
        t.TextWrapping = TextWrapping.Wrap;
        t.TextTrimming = TextTrimming.WordEllipsis;
        if (maxLines > 0) t.MaxHeight = t.FontSize * 1.45 * maxLines;
        t.LineHeight = t.FontSize * 1.45;
        return t;
    }

    public static TextBlock I(string glyph, double size = 16, string brush = "Text")
    {
        var t = new TextBlock { Text = glyph, FontFamily = IconFont, FontSize = size, VerticalAlignment = VerticalAlignment.Center, HorizontalAlignment = HorizontalAlignment.Center };
        if (brush != null) t.SetResourceReference(TextBlock.ForegroundProperty, brush);
        return t;
    }
    public static TextBlock IF(string glyph, double size, Brush fg) =>
        new() { Text = glyph, FontFamily = IconFont, FontSize = size, Foreground = fg, VerticalAlignment = VerticalAlignment.Center, HorizontalAlignment = HorizontalAlignment.Center };

    public static StackPanel Row(double gap, params UIElement[] kids)
    {
        var p = new StackPanel { Orientation = Orientation.Horizontal };
        for (int i = 0; i < kids.Length; i++)
        {
            if (kids[i] == null) continue;
            if (i > 0 && kids[i] is FrameworkElement f && p.Children.Count > 0) f.Margin = new Thickness(gap, f.Margin.Top, f.Margin.Right, f.Margin.Bottom);
            p.Children.Add(kids[i]);
        }
        return p;
    }

    public static StackPanel Col(double gap, params UIElement[] kids)
    {
        var p = new StackPanel();
        foreach (var k in kids)
        {
            if (k == null) continue;
            if (p.Children.Count > 0 && k is FrameworkElement f) f.Margin = new Thickness(f.Margin.Left, gap, f.Margin.Right, f.Margin.Bottom);
            p.Children.Add(k);
        }
        return p;
    }

    public static StackPanel IconText(string glyph, string text, double size = Body, string brush = "Text", FontWeight? w = null)
    {
        var p = new StackPanel { Orientation = Orientation.Horizontal };
        var ic = I(glyph, size + 1, brush); ic.Margin = new Thickness(0, 0, 9, 0);
        p.Children.Add(ic);
        var t = T(text, size, brush, w); t.VerticalAlignment = VerticalAlignment.Center;
        p.Children.Add(t);
        return p;
    }

    public static Button Btn(object content, string style, Action click, string tip = null)
    {
        var b = new Button { Content = content, Style = S(style) };
        switch (style)
        {
            case "Glass": Motion.HoverLift(b, 1.08, 0.92); break;
            case "Capsule": Motion.HoverLift(b, 1.035, 0.97); break;
            case "Soft": case "AccentBtn": case "Ghost": Motion.HoverLift(b, 1.0, 0.97); break;
        }
        if (click != null) b.Click += (_, e) => { e.Handled = true; click(); };
        if (tip != null) { b.ToolTip = tip; AutomationName(b, tip); }
        return b;
    }

    /// <summary>Round glass icon button for artwork/video (accessible name = tooltip)</summary>
    public static Button Glass(string glyph, string tip, Action click, double size = 48, double icon = 17)
    {
        var b = Btn(IF(glyph, icon, Dk.White), "Glass", click, tip);
        b.Width = size; b.Height = size;
        return b;
    }

    /// <summary>The white Play / Resume capsule</summary>
    public static Button Capsule(string glyph, string text, Action click)
    {
        var p = new StackPanel { Orientation = Orientation.Horizontal };
        var ic = IF(glyph, 16, new SolidColorBrush(Color.FromRgb(11, 11, 12))); ic.Margin = new Thickness(0, 0, 11, 0);
        p.Children.Add(ic);
        p.Children.Add(new TextBlock { Text = text, VerticalAlignment = VerticalAlignment.Center });
        var b = Btn(p, "Capsule", click, text);
        return b;
    }

    public static void AutomationName(DependencyObject d, string name) => System.Windows.Automation.AutomationProperties.SetName(d, name ?? "");

    // ---------- surfaces ----------
    public static Border Card(UIElement child, double radius = 14, Thickness? pad = null)
    {
        var b = new Border { CornerRadius = new CornerRadius(radius), Child = child, Padding = pad ?? new Thickness(18), BorderThickness = new Thickness(1) };
        b.SetResourceReference(Border.BackgroundProperty, "Card");
        b.SetResourceReference(Border.BorderBrushProperty, "Stroke");
        return b;
    }

    public static Border Divider(double vmargin = 12)
    {
        var b = new Border { Height = 1, Margin = new Thickness(0, vmargin, 0, vmargin) };
        b.SetResourceReference(Border.BackgroundProperty, "Stroke");
        return b;
    }

    public static DropShadowEffect Shadow(double blur = 24, double depth = 6, double opacity = 0.35) =>
        new() { BlurRadius = blur, ShadowDepth = depth, Direction = 270, Opacity = opacity, Color = Colors.Black, RenderingBias = RenderingBias.Performance };

    /// <summary>Rounded clip that follows the element's size (images get real rounded corners)</summary>
    public static void RoundClip(FrameworkElement e, double r)
    {
        void Upd() => e.Clip = new RectangleGeometry(new Rect(0, 0, e.ActualWidth, e.ActualHeight), r, r);
        e.SizeChanged += (_, _) => Upd();
    }

    /// <summary>Thin progress line (red fill on a translucent track)</summary>
    public static Grid Progress(double value, double height = 4, bool onImage = true)
    {
        var g = new Grid { Height = height, VerticalAlignment = VerticalAlignment.Bottom };
        var track = new Border { CornerRadius = new CornerRadius(height / 2) };
        if (onImage) track.Background = Dk.Track; else track.SetResourceReference(Border.BackgroundProperty, "Track");
        var fill = new Border { CornerRadius = new CornerRadius(height / 2), HorizontalAlignment = HorizontalAlignment.Left, Background = Dk.Red };
        g.Children.Add(track); g.Children.Add(fill);
        g.SizeChanged += (_, _) => fill.Width = Math.Max(0, g.ActualWidth * Math.Clamp(value, 0, 1));
        return g;
    }

    public static Border Skeleton(double w, double h, double r = 12)
    {
        var b = new Border { Width = w, Height = h, CornerRadius = new CornerRadius(r) };
        b.SetResourceReference(Border.BackgroundProperty, "Skeleton");
        return b;
    }

    /// <summary>Section header: title + optional "See All ›"</summary>
    public static FrameworkElement SectionHeader(string title, Action seeAll = null)
    {
        var p = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(0, 0, 0, 14) };
        var t = T(title, Section, "Text", FontWeights.SemiBold, true);
        if (seeAll == null) { p.Children.Add(t); return p; }
        var inner = new StackPanel { Orientation = Orientation.Horizontal };
        inner.Children.Add(t);
        var ch = I(Loc.Arabic ? G.ChevronL : G.ChevronR, 14, "Text2"); ch.Margin = new Thickness(10, 3, 0, 0);
        inner.Children.Add(ch);
        var b = Btn(inner, "Plain", seeAll, Loc.T("See All") + " · " + title);
        b.Padding = new Thickness(2, 0, 6, 0);
        p.Children.Add(b);
        return p;
    }

    public static FrameworkElement Empty(string glyph, string title, string sub = null, UIElement action = null)
    {
        var p = new StackPanel { HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(0, 60, 0, 60) };
        var ic = I(glyph, 40, "Muted"); ic.Margin = new Thickness(0, 0, 0, 16);
        p.Children.Add(ic);
        var t = T(title, 18, "Text", FontWeights.SemiBold); t.HorizontalAlignment = HorizontalAlignment.Center; p.Children.Add(t);
        if (sub != null) { var s = Wrap(T(sub, Body, "Text2")); s.TextAlignment = TextAlignment.Center; s.MaxWidth = 420; s.Margin = new Thickness(0, 8, 0, 0); s.HorizontalAlignment = HorizontalAlignment.Center; p.Children.Add(s); }
        if (action is FrameworkElement a) { a.Margin = new Thickness(0, 20, 0, 0); a.HorizontalAlignment = HorizontalAlignment.Center; p.Children.Add(a); }
        return p;
    }

    /// <summary>Indeterminate spinner (rotating arc)</summary>
    public static FrameworkElement Spinner(double size = 28, Brush brush = null)
    {
        var arc = new System.Windows.Shapes.Path
        {
            Width = size, Height = size, StrokeThickness = 2.5, StrokeStartLineCap = PenLineCap.Round, StrokeEndLineCap = PenLineCap.Round,
            Data = Geometry.Parse($"M {size / 2},1.5 A {size / 2 - 1.5},{size / 2 - 1.5} 0 1 1 1.5,{size / 2}"),
            RenderTransformOrigin = new Point(0.5, 0.5), RenderTransform = new RotateTransform(),
        };
        if (brush != null) arc.Stroke = brush; else arc.SetResourceReference(System.Windows.Shapes.Shape.StrokeProperty, "Text2");
        var a = new System.Windows.Media.Animation.DoubleAnimation(0, 360, TimeSpan.FromSeconds(0.9)) { RepeatBehavior = System.Windows.Media.Animation.RepeatBehavior.Forever };
        arc.Loaded += (_, _) => arc.RenderTransform.BeginAnimation(RotateTransform.AngleProperty, a);
        arc.Unloaded += (_, _) => arc.RenderTransform.BeginAnimation(RotateTransform.AngleProperty, null);
        return arc;
    }

    // ---------- menus ----------
    public record MenuEntry(string Text, string Glyph, Action Click, bool Checked = false, bool Separator = false);
    public static MenuEntry Sep => new(null, null, null, false, true);

    public static ContextMenu Menu(IEnumerable<MenuEntry> items)
    {
        var m = new ContextMenu { FlowDirection = Loc.Flow };
        foreach (var it in items)
        {
            if (it.Separator) { m.Items.Add(new Separator()); continue; }
            var mi = new MenuItem { Header = it.Text, IsChecked = it.Checked };
            if (it.Glyph != null && !it.Checked) mi.Icon = I(it.Glyph, 14, "Text2");
            mi.Click += (_, _) => it.Click?.Invoke();
            m.Items.Add(mi);
        }
        return m;
    }

    public static void ShowMenu(FrameworkElement anchor, List<MenuEntry> items)
    {
        var m = Menu(items);
        m.PlacementTarget = anchor;
        m.Placement = PlacementMode.Bottom;
        m.MinWidth = 210;
        try
        {
            var win = Window.GetWindow(anchor);
            if (win != null && anchor.TranslatePoint(new Point(0, 0), win).X > win.ActualWidth * 0.6) m.HorizontalOffset = anchor.ActualWidth - 210;
        }
        catch { }
        m.Opened += (_, _) =>
        {
            if (Motion.Reduced) return;
            var tt = new TranslateTransform(0, -8);
            m.RenderTransform = tt;
            m.Opacity = 0;
            Motion.Fade(m, 1, Motion.Time.Menu);
            Motion.Animate(tt, TranslateTransform.YProperty, 0, Motion.Time.Menu, Motion.StrongOut);
        };
        m.IsOpen = true;
    }

    /// <summary>"1h 12m left" / "28m left"</summary>
    public static string Left(long posSec, long durSec)
    {
        var left = Math.Max(0, durSec - posSec);
        var h = left / 3600; var m = (left % 3600) / 60;
        if (m == 0 && h == 0) m = 1;
        return h > 0 ? Loc.F("{0}h {1}m left", h, m) : Loc.F("{0}m left", m);
    }

    public static string Clock(double s)
    {
        if (double.IsNaN(s) || s < 0) s = 0;
        var t = TimeSpan.FromSeconds(s);
        return t.TotalHours >= 1 ? $"{(int)t.TotalHours}:{t.Minutes:00}:{t.Seconds:00}" : $"{t.Minutes}:{t.Seconds:00}";
    }

    public static string Size(long bytes) => bytes switch
    {
        >= 1L << 30 => $"{bytes / (double)(1L << 30):0.0} GB",
        >= 1L << 20 => $"{bytes / (double)(1L << 20):0} MB",
        _ => $"{Math.Max(0, bytes) / 1024} KB",
    };

    /// <summary>Wheel over a child that shouldn't scroll (horizontal shelf) goes to the page instead</summary>
    public static void PassWheel(UIElement e)
    {
        e.PreviewMouseWheel += (s, a) =>
        {
            if (Keyboard.Modifiers == ModifierKeys.Shift) return;
            a.Handled = true;
            var parent = VisualTreeHelper.GetParent((DependencyObject)s) as UIElement;
            parent?.RaiseEvent(new MouseWheelEventArgs(a.MouseDevice, a.Timestamp, a.Delta) { RoutedEvent = UIElement.MouseWheelEvent, Source = s });
        };
    }
}
