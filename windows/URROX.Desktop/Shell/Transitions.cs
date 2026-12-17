using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using Urrox.Ui;

namespace Urrox.Shell;

/// <summary>
/// Poster → details (and back) shared-element transition inside the main window:
/// the clicked poster's own bitmap is lifted into an overlay, its rectangle and corner radius morph into the
/// destination's hero area while the details view fades in underneath. The source poster is hidden during the
/// flight so it is never drawn twice. Closing runs the same path in reverse back to the poster (if it is still on screen).
/// Views without an origin get a short fade + rise.
/// </summary>
public static class Transitions
{
    static readonly TimeSpan OpenTime = TimeSpan.FromMilliseconds(520), CloseTime = TimeSpan.FromMilliseconds(440);

    public static void Open(MainWindow w, Grid content, View under, View top)
    {
        var ghostSrc = FindImage(top.OriginElement);
        if (ghostSrc == null || top.OriginElement == null || Motion.Reduced)
        {
            Simple(top, under, true);
            return;
        }
        var layer = w.TransitionLayer;
        Rect from;
        try { from = new Rect(top.OriginElement.TranslatePoint(new Point(0, 0), layer), top.OriginElement.RenderSize); }
        catch { Simple(top, under, true); return; }

        top.Opacity = 0;
        top.UpdateLayout();
        var to = TargetRect(top, layer, content);
        var ghost = Ghost(ghostSrc, from, 12);
        layer.Children.Add(ghost);
        var src = top.OriginElement;
        src.Opacity = 0;
        _ = new Motion.Tween(OpenTime, t =>
        {
            Place(ghost, Motion.Lerp(from, to, t), Motion.Lerp(12, 0, t));
            top.Opacity = Math.Clamp((t - 0.35) / 0.5, 0, 1);
            ghost.Opacity = 1 - Math.Clamp((t - 0.7) / 0.3, 0, 1);
            under.Opacity = 1 - Math.Clamp(t / 0.6, 0, 1) * 0.6;
        }, () =>
        {
            layer.Children.Remove(ghost);
            top.Opacity = 1;
            under.Visibility = Visibility.Collapsed; under.Opacity = 1;
            src.Opacity = 1;
        });
    }

    public static void Close(MainWindow w, Grid content, View top, View under, Action done)
    {
        var src = top.OriginElement;
        var img = FindImage(src);
        var layer = w.TransitionLayer;
        under.Opacity = 0.4;
        under.UpdateLayout();
        if (img == null || src == null || !src.IsVisible || Motion.Reduced)
        {
            Motion.Fade(under, 1, Motion.Fast);
            Motion.Fade(top, 0, Motion.Fast, done);
            return;
        }
        Rect to;
        try { to = new Rect(src.TranslatePoint(new Point(0, 0), layer), src.RenderSize); }
        catch { Motion.Fade(under, 1, Motion.Fast); Motion.Fade(top, 0, Motion.Fast, done); return; }
        var from = TargetRect(top, layer, content);
        var ghost = Ghost(img, from, 0);
        ghost.Opacity = 0;
        layer.Children.Add(ghost);
        src.Opacity = 0;
        _ = new Motion.Tween(CloseTime, t =>
        {
            Place(ghost, Motion.Lerp(from, to, t), Motion.Lerp(0, 12, t));
            ghost.Opacity = Math.Clamp(t / 0.15, 0, 1);
            top.Opacity = 1 - Math.Clamp(t / 0.4, 0, 1);
            under.Opacity = 0.4 + 0.6 * t;
        }, () =>
        {
            layer.Children.Remove(ghost);
            src.Opacity = 1; under.Opacity = 1;
            done();
        });
    }

    static void Simple(View top, View under, bool open)
    {
        // Windows "drill in": the new page scales up from 94% while fading in, the old one fades out
        var st = new ScaleTransform(0.94, 0.94);
        top.RenderTransformOrigin = new Point(0.5, 0.4);
        top.RenderTransform = st;
        top.Opacity = 0;
        Motion.Fade(top, 1, Motion.Slow, () => { under.Visibility = Visibility.Collapsed; top.RenderTransform = Transform.Identity; });
        Motion.Animate(st, ScaleTransform.ScaleXProperty, 1, Motion.Slow, Motion.StrongOut);
        Motion.Animate(st, ScaleTransform.ScaleYProperty, 1, Motion.Slow, Motion.StrongOut);
        Motion.Fade(under, 0, Motion.Fast);
    }

    static Rect TargetRect(View top, Visual layer, Grid content)
    {
        var t = top.TransitionTarget;
        try
        {
            if (t != null && t.ActualWidth > 0) return new Rect(t.TranslatePoint(new Point(0, 0), (UIElement)layer), t.RenderSize);
            return new Rect(content.TranslatePoint(new Point(0, 0), (UIElement)layer), content.RenderSize);
        }
        catch { return new Rect(0, 0, 800, 450); }
    }

    static Border Ghost(ImageSource src, Rect r, double radius)
    {
        var img = new Image { Source = src, Stretch = Stretch.UniformToFill };
        RenderOptions.SetBitmapScalingMode(img, BitmapScalingMode.LowQuality);
        var b = new Border { Child = img, ClipToBounds = true };
        Place(b, r, radius);
        return b;
    }

    static void Place(Border b, Rect r, double radius)
    {
        Canvas.SetLeft(b, r.X); Canvas.SetTop(b, r.Y);
        b.Width = r.Width; b.Height = r.Height;
        b.Clip = new RectangleGeometry(new Rect(0, 0, r.Width, r.Height), radius, radius);
    }

    /// <summary>The poster bitmap inside the clicked element</summary>
    static ImageSource FindImage(DependencyObject d)
    {
        if (d == null) return null;
        if (d is Image i && i.Source != null) return i.Source;
        for (int k = 0; k < VisualTreeHelper.GetChildrenCount(d); k++)
        {
            var r = FindImage(VisualTreeHelper.GetChild(d, k));
            if (r != null) return r;
        }
        return null;
    }
}
