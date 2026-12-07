using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Media.Effects;

namespace Urrox.Ui;

/// <summary>أدوات صغيرة لبناء الواجهة بالكود</summary>
public static class U
{
    public static Brush B(string hex) { var b = (Brush)new BrushConverter().ConvertFromString(hex); b.Freeze(); return b; }
    public static readonly Brush White = Brushes.White;
    public static readonly Brush Text2 = B("#C7FFFFFF");
    public static readonly Brush Muted = B("#99FFFFFF");
    public static readonly Brush Faint = B("#66FFFFFF");
    public static readonly Brush Card = B("#FF1E1F24");
    public static readonly Brush Line = B("#1FFFFFFF");
    public static readonly Brush Glass = B("#1FFFFFFF");
    public static readonly Brush Red = B("#FFE5484D");
    public static readonly FontFamily Font = new("Segoe UI Variable Text, Segoe UI, Tahoma");
    public static readonly FontFamily Display = new("Segoe UI Variable Display, Segoe UI, Tahoma");
    public static readonly FontFamily Icons = new("Segoe Fluent Icons, Segoe MDL2 Assets");

    public static TextBlock T(string s, double size = 14, Brush fg = null, FontWeight? w = null, int lines = 1)
    {
        var t = new TextBlock
        {
            Text = s ?? "", FontSize = size, Foreground = fg ?? White, FontFamily = size >= 20 ? Display : Font,
            FontWeight = w ?? FontWeights.Normal, TextTrimming = TextTrimming.CharacterEllipsis,
        };
        if (lines > 1) { t.TextWrapping = TextWrapping.Wrap; t.MaxHeight = size * 1.45 * lines; }
        return t;
    }

    /// <summary>أيقونة من خط ويندوز (Segoe Fluent Icons)</summary>
    public static TextBlock I(string glyph, double size = 16, Brush fg = null) =>
        new() { Text = glyph, FontFamily = Icons, FontSize = size, Foreground = fg ?? White, VerticalAlignment = VerticalAlignment.Center, FlowDirection = FlowDirection.LeftToRight };

    public static Button Btn(object content, string style = "Ghost", RoutedEventHandler click = null, string tip = null)
    {
        var b = new Button { Content = content, Style = (Style)Application.Current.Resources[style] };
        if (click != null) b.Click += click;
        if (tip != null) b.ToolTip = tip;
        return b;
    }

    public static StackPanel Row(double gap, params UIElement[] kids)
    {
        var p = new StackPanel { Orientation = Orientation.Horizontal };
        bool first = true;
        foreach (var k in kids)
        {
            if (k == null) continue;
            if (!first && k is FrameworkElement fe) fe.Margin = new Thickness(gap, fe.Margin.Top, fe.Margin.Right, fe.Margin.Bottom);
            p.Children.Add(k); first = false;
        }
        return p;
    }

    public static StackPanel IconText(string glyph, string text, double size = 14)
    {
        var p = new StackPanel { Orientation = Orientation.Horizontal };
        p.Children.Add(I(glyph, size));
        var t = T(text, size); t.Margin = new Thickness(8, 0, 0, 0); t.VerticalAlignment = VerticalAlignment.Center;
        p.Children.Add(t);
        return p;
    }

    public static Border Chip(string s)
    {
        return new Border
        {
            Background = Glass, CornerRadius = new CornerRadius(4), Padding = new Thickness(7, 2, 7, 2), Margin = new Thickness(0, 0, 6, 0),
            Child = T(s, 12, Text2),
        };
    }

    public static DropShadowEffect Shadow(double blur = 24, double op = 0.45) => new() { BlurRadius = blur, ShadowDepth = 6, Direction = 270, Opacity = op, Color = Colors.Black };

    /// <summary>تكبير ناعم بالمرور (البطاقات)</summary>
    public static void HoverZoom(FrameworkElement e, double to = 1.04)
    {
        var st = new ScaleTransform(1, 1);
        e.RenderTransform = st; e.RenderTransformOrigin = new Point(0.5, 0.5);
        void Go(double v)
        {
            var a = new DoubleAnimation(v, TimeSpan.FromMilliseconds(160)) { EasingFunction = new CubicEase { EasingMode = EasingMode.EaseOut } };
            st.BeginAnimation(ScaleTransform.ScaleXProperty, a); st.BeginAnimation(ScaleTransform.ScaleYProperty, a);
        }
        e.MouseEnter += (_, _) => Go(to);
        e.MouseLeave += (_, _) => Go(1);
    }

    public static void FadeIn(UIElement e, int ms = 200)
    {
        e.Opacity = 0;
        e.BeginAnimation(UIElement.OpacityProperty, new DoubleAnimation(1, TimeSpan.FromMilliseconds(ms)));
    }

    /// <summary>قالب لقائمة افتراضية: كل عنصر يتحول لعنصر T (يتعاد استخدامه وقت التمرير)</summary>
    public static DataTemplate Template<T>() where T : FrameworkElement => new() { VisualTree = new FrameworkElementFactory(typeof(T)) };

    public static string Time(double secs)
    {
        if (double.IsNaN(secs) || secs < 0) secs = 0;
        var t = TimeSpan.FromSeconds(secs);
        return t.TotalHours >= 1 ? t.ToString(@"h\:mm\:ss") : t.ToString(@"m\:ss");
    }

    public static Border ProgressBar(double frac, double height = 3)
    {
        var g = new Grid();
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(Math.Max(0.001, frac), GridUnitType.Star) });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(Math.Max(0.001, 1 - frac), GridUnitType.Star) });
        var fill = new Border { Background = White, CornerRadius = new CornerRadius(height / 2) };
        g.Children.Add(fill);
        return new Border { Height = height, CornerRadius = new CornerRadius(height / 2), Background = B("#40FFFFFF"), Child = g, FlowDirection = FlowDirection.LeftToRight };
    }

    /// <summary>صف أفقي فيه عنوان وتمرير بالعجلة (للرئيسية)</summary>
    public static FrameworkElement Shelf(string title, IEnumerable<UIElement> items, Action more = null)
    {
        var root = new StackPanel { Margin = new Thickness(0, 0, 0, 26) };
        var head = new DockPanel { Margin = new Thickness(40, 0, 40, 10) };
        var t = T(title, 18, null, FontWeights.SemiBold);
        if (more != null)
        {
            var m = Btn(T("عرض الكل", 13, Muted), "Ghost", (_, _) => more());
            m.MinHeight = 26; m.Padding = new Thickness(8, 0, 8, 0);
            DockPanel.SetDock(m, Dock.Right); head.Children.Add(m);
        }
        head.Children.Add(t);
        root.Children.Add(head);
        var sp = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(40, 6, 40, 10) };
        foreach (var i in items) sp.Children.Add(i);
        var sv = new ScrollViewer
        {
            HorizontalScrollBarVisibility = ScrollBarVisibility.Hidden, VerticalScrollBarVisibility = ScrollBarVisibility.Disabled,
            Content = sp, PanningMode = PanningMode.HorizontalOnly,
        };
        // العجلة تمرر الصف بالعرض لما يكون فيه زيادة، غير كذا تنزل الصفحة
        sv.PreviewMouseWheel += (_, e) =>
        {
            if (sv.ScrollableWidth <= 0 || !System.Windows.Input.Keyboard.Modifiers.HasFlag(System.Windows.Input.ModifierKeys.Shift)) return;
            sv.ScrollToHorizontalOffset(sv.HorizontalOffset - e.Delta);
            e.Handled = true;
        };
        var g = new Grid();
        g.Children.Add(sv);
        // أسهم بالحواف للماوس
        var prev = ArrowBtn("", () => sv.ScrollToHorizontalOffset(sv.HorizontalOffset - sv.ViewportWidth * 0.8));
        var next = ArrowBtn("", () => sv.ScrollToHorizontalOffset(sv.HorizontalOffset + sv.ViewportWidth * 0.8));
        prev.HorizontalAlignment = HorizontalAlignment.Left; next.HorizontalAlignment = HorizontalAlignment.Right;
        g.Children.Add(prev); g.Children.Add(next);
        void Upd()
        {
            prev.Visibility = g.IsMouseOver && sv.HorizontalOffset > 1 ? Visibility.Visible : Visibility.Collapsed;
            next.Visibility = g.IsMouseOver && sv.HorizontalOffset < sv.ScrollableWidth - 1 ? Visibility.Visible : Visibility.Collapsed;
        }
        g.MouseEnter += (_, _) => Upd(); g.MouseLeave += (_, _) => Upd(); sv.ScrollChanged += (_, _) => Upd();
        Upd();
        root.Children.Add(g);
        return root;
    }

    static Button ArrowBtn(string glyph, Action a)
    {
        var b = Btn(I(glyph, 18), "Bare", (_, _) => a());
        b.Width = 40; b.Margin = new Thickness(0, 6, 0, 10);
        b.Background = B("#99000000");
        b.FlowDirection = FlowDirection.LeftToRight;
        return b;
    }

    /// <summary>رسالة بسيطة بنص الصفحة (تحميل/فاضي/خطأ)</summary>
    public static FrameworkElement Empty(string glyph, string msg, string sub = null)
    {
        var p = new StackPanel { HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
        p.Children.Add(new TextBlock { Text = glyph, FontFamily = Icons, FontSize = 40, Foreground = Faint, HorizontalAlignment = HorizontalAlignment.Center });
        var t = T(msg, 16, Text2); t.HorizontalAlignment = HorizontalAlignment.Center; t.Margin = new Thickness(0, 14, 0, 0);
        p.Children.Add(t);
        if (sub != null) { var s = T(sub, 13, Muted); s.HorizontalAlignment = HorizontalAlignment.Center; s.Margin = new Thickness(0, 6, 0, 0); p.Children.Add(s); }
        return p;
    }

    /// <summary>زر يفتح قائمة اختيارات (بدل ComboBox الافتراضي الفاتح)</summary>
    public static Button Picker(string label, string[] options, int selected, Action<int> changed)
    {
        var txt = T(label + ": " + options[selected], 13, Text2);
        var p = new StackPanel { Orientation = Orientation.Horizontal };
        p.Children.Add(txt);
        var chev = I("\uE70D", 10, Muted); chev.Margin = new Thickness(8, 2, 0, 0);
        p.Children.Add(chev);
        var b = Btn(p, "Soft");
        b.MinHeight = 34; b.Padding = new Thickness(12, 0, 12, 0);
        int cur = selected;
        b.Click += (_, _) =>
        {
            var m = new ContextMenu { PlacementTarget = b, Placement = System.Windows.Controls.Primitives.PlacementMode.Bottom };
            for (int i = 0; i < options.Length; i++)
            {
                var k = i;
                var it = new MenuItem { Header = options[i], IsCheckable = true, IsChecked = i == cur };
                it.Click += (_, _) => { cur = k; txt.Text = label + ": " + options[k]; changed(k); };
                m.Items.Add(it);
            }
            m.IsOpen = true;
        };
        return b;
    }

    public static FrameworkElement Loading(string msg = "جاري التحميل…") => Empty("", msg);
}
