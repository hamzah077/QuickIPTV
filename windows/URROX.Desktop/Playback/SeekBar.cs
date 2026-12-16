using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Shapes;
using Urrox.Ui;

namespace Urrox.Playback;

/// <summary>Scrubber: thin track that thickens on hover, red progress, knob while hovering/dragging, time preview while dragging.</summary>
public class SeekBar : Grid
{
    readonly Border track = new() { Height = 4, CornerRadius = new CornerRadius(2), Background = Dk.Track, VerticalAlignment = VerticalAlignment.Center };
    readonly Border fill = new() { Height = 4, CornerRadius = new CornerRadius(2), Background = Dk.Red, HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Center };
    readonly Ellipse knob = new() { Width = 14, Height = 14, Fill = Brushes.White, HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Center, Opacity = 0, IsHitTestVisible = false };
    readonly Border tip = new() { Background = Dk.GlassStrong, CornerRadius = new CornerRadius(6), Padding = new Thickness(8, 3, 8, 3), HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Bottom, Margin = new Thickness(0, 0, 0, 22), Opacity = 0, IsHitTestVisible = false };
    double value, max = 1;
    public bool Dragging { get; private set; }
    public event Action<double> Seek, Scrubbing;

    public double Value { get => value; set { this.value = value; Draw(); } }
    public double Maximum { get => max; set { max = Math.Max(0.001, value); Draw(); } }

    public SeekBar()
    {
        Height = 26; Background = Brushes.Transparent; Cursor = Cursors.Hand; ClipToBounds = false;
        Children.Add(track); Children.Add(fill); Children.Add(knob);
        tip.Child = Ds.TF("", 12, Dk.White);
        Children.Add(tip);
        System.Windows.Automation.AutomationProperties.SetName(this, "Seek");
        MouseEnter += (_, _) => { track.Height = fill.Height = 6; knob.Opacity = 1; };
        MouseLeave += (_, _) => { if (!Dragging) { track.Height = fill.Height = 4; knob.Opacity = 0; tip.Opacity = 0; } };
        MouseLeftButtonDown += (_, e) => { Dragging = true; CaptureMouse(); Scrub(e.GetPosition(this).X); e.Handled = true; };
        MouseMove += (_, e) => { if (Dragging) Scrub(e.GetPosition(this).X); };
        MouseLeftButtonUp += (_, e) =>
        {
            if (!Dragging) return;
            Dragging = false; ReleaseMouseCapture(); tip.Opacity = 0;
            Seek?.Invoke(value);
            if (!IsMouseOver) { track.Height = fill.Height = 4; knob.Opacity = 0; }
        };
        SizeChanged += (_, _) => Draw();
    }

    void Scrub(double x)
    {
        value = Math.Clamp(x / Math.Max(1, ActualWidth), 0, 1) * max;
        Draw();
        ((TextBlock)tip.Child).Text = Ds.Clock(value);
        tip.Opacity = 1;
        tip.Margin = new Thickness(Math.Clamp(x - 24, 0, Math.Max(0, ActualWidth - 50)), 0, 0, 22);
        Scrubbing?.Invoke(value);
    }

    void Draw()
    {
        var w = ActualWidth * Math.Clamp(value / max, 0, 1);
        fill.Width = w;
        knob.Margin = new Thickness(Math.Max(0, w - 7), 0, 0, 0);
    }
}
