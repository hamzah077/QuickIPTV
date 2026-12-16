using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;

namespace Urrox.Shell;

/// <summary>
/// A screen. Views are created once per navigation entry and only hidden (not destroyed) while another view is on top,
/// so scroll positions, selected hero item and shelf offsets survive navigation.
/// </summary>
public abstract class View : Grid
{
    /// <summary>Screen rectangle of the element that opened this view (poster → details transition), in shell coordinates</summary>
    public Rect? Origin { get; set; }
    /// <summary>The element that opened this view (to return the closing animation to it)</summary>
    public FrameworkElement OriginElement { get; set; }

    public virtual void OnShown() { }
    public virtual void OnHidden() { }
    /// <summary>Called when the view is removed for good (stop teasers, cancel work)</summary>
    public virtual void OnClosed() { }
    public virtual bool HandleKey(KeyEventArgs e) => false;
    /// <summary>The full-bleed visual the poster transition should land on (null = whole view)</summary>
    public virtual FrameworkElement TransitionTarget => null;
}
