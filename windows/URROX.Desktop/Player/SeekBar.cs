using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using Urrox.Ui;

namespace Urrox.Player;

/// <summary>شريط التقديم: يكبر بالمرور، يعرض الوقت فوق المؤشر، والسحب ما يقدم إلا لما تفلت</summary>
public class SeekBar : Grid
{
    readonly Border track = new() { Height = 4, CornerRadius = new CornerRadius(2), Background = U.B("#40FFFFFF"), VerticalAlignment = VerticalAlignment.Center };
    readonly Border buffered = new() { Height = 4, CornerRadius = new CornerRadius(2), Background = U.B("#59FFFFFF"), HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Center };
    readonly Border fill = new() { Height = 4, CornerRadius = new CornerRadius(2), Background = Brushes.White, HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Center };
    readonly Border thumb = new() { Width = 14, Height = 14, CornerRadius = new CornerRadius(7), Background = Brushes.White, HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Center, Opacity = 0 };
    readonly Border bubble = new() { Background = U.B("#E6202024"), CornerRadius = new CornerRadius(5), Padding = new Thickness(8, 4, 8, 4), HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Top, Visibility = Visibility.Collapsed, IsHitTestVisible = false };
    readonly TextBlock bubbleText = new() { Foreground = Brushes.White, FontSize = 12 };
    double value, dragValue = -1;
    public double Duration { get; set; }
    public event Action<double> SeekTo;    // نسبة 0..1
    public bool Dragging => dragValue >= 0;

    public SeekBar()
    {
        Height = 30; Background = Brushes.Transparent; Cursor = Cursors.Hand;
        FlowDirection = FlowDirection.LeftToRight;
        ClipToBounds = false;
        bubble.Child = bubbleText;
        bubble.Margin = new Thickness(0, -30, 0, 0);
        Children.Add(track); Children.Add(buffered); Children.Add(fill); Children.Add(thumb); Children.Add(bubble);
        MouseEnter += (_, _) => { Grow(true); };
        MouseLeave += (_, _) => { if (!Dragging) { Grow(false); bubble.Visibility = Visibility.Collapsed; } };
        MouseMove += (_, e) =>
        {
            var f = Frac(e);
            if (Dragging) { dragValue = f; Draw(f); }
            ShowBubble(f);
        };
        MouseLeftButtonDown += (_, e) => { CaptureMouse(); dragValue = Frac(e); Draw(dragValue); e.Handled = true; };
        MouseLeftButtonUp += (_, e) =>
        {
            if (!Dragging) return;
            var f = dragValue; dragValue = -1; ReleaseMouseCapture();
            if (!IsMouseOver) { Grow(false); bubble.Visibility = Visibility.Collapsed; }
            value = f; SeekTo?.Invoke(f); e.Handled = true;
        };
        SizeChanged += (_, _) => Draw(Dragging ? dragValue : value);
    }

    void Grow(bool on)
    {
        foreach (var b in new[] { track, buffered, fill }) { b.Height = on ? 6 : 4; b.CornerRadius = new CornerRadius(on ? 3 : 2); }
        thumb.Opacity = on ? 1 : 0;
    }

    double Frac(MouseEventArgs e) => ActualWidth <= 0 ? 0 : Math.Clamp(e.GetPosition(this).X / ActualWidth, 0, 1);

    void ShowBubble(double f)
    {
        if (Duration <= 0) return;
        bubbleText.Text = U.Time(f * Duration);
        bubble.Visibility = Visibility.Visible;
        bubble.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
        var w = bubble.DesiredSize.Width;
        bubble.Margin = new Thickness(Math.Clamp(f * ActualWidth - w / 2, 0, Math.Max(0, ActualWidth - w)), -30, 0, 0);
    }

    public void Set(double frac, double bufferedFrac)
    {
        value = Math.Clamp(double.IsNaN(frac) ? 0 : frac, 0, 1);
        buffered.Width = Math.Clamp(double.IsNaN(bufferedFrac) ? 0 : bufferedFrac, 0, 1) * ActualWidth;
        if (!Dragging) Draw(value);
    }

    void Draw(double f)
    {
        fill.Width = f * ActualWidth;
        thumb.Margin = new Thickness(Math.Clamp(f * ActualWidth - 7, -7, Math.Max(0, ActualWidth - 7)), 0, 0, 0);
    }
}
