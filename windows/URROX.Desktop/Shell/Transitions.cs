using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using Urrox.Ui;

namespace Urrox.Shell;

/// <summary>
/// Page transitions in the Windows 11 (Fluent) style: the new page fades in with a short upward slide while the page
/// below fades back; going back is the reverse. No shared-element / zoom transition: a poster stays where it is.
/// The page below is only hidden (never destroyed), so its scroll position and selection survive.
/// Timings and curves come from <see cref="Motion"/>.
/// </summary>
public static class Transitions
{
    public static void Open(MainWindow w, Grid content, View under, View top)
    {
        top.UpdateLayout();
        Motion.PageIn(top, 28, Motion.Time.Page);
        Motion.Fade(under, 0, TimeSpan.FromMilliseconds(120), () => { under.Visibility = Visibility.Collapsed; under.Opacity = 1; });
        top.AnimateIn();
    }

    public static void Close(MainWindow w, Grid content, View top, View under, Action done)
    {
        under.Opacity = 0;
        under.Visibility = Visibility.Visible;
        Motion.Fade(under, 1, Motion.Time.Back);
        Motion.PageOut(top, () => { top.RenderTransform = Transform.Identity; done(); }, 20, Motion.Time.Back);
    }
}
