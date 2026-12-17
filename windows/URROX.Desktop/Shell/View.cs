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
    public virtual void OnShown() { }
    public virtual void OnHidden() { }
    /// <summary>Called when the view is removed for good (stop teasers, cancel work)</summary>
    public virtual void OnClosed() { }
    public virtual bool HandleKey(KeyEventArgs e) => false;
    /// <summary>Called when the view is pushed: stagger the entrance of its own parts (backdrop, title, actions…)</summary>
    public virtual void AnimateIn() { }
}
