using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;

namespace Urrox.Ui;

/// <summary>One lazily-built block of a long page (hero, a shelf, a grid row). Built only while on screen.</summary>
public class Block
{
    public Func<Block, FrameworkElement> Build;
    /// <summary>Remembered horizontal offset of a shelf inside this block</summary>
    public double HOffset;
    public bool Revealed;
    public string Key;
    public Block(Func<Block, FrameworkElement> build, string key = null) { Build = build; Key = key; }
}

/// <summary>Content host that builds its block when a container is realized</summary>
public class LazyHost : ContentControl
{
    public LazyHost()
    {
        Focusable = false;
        DataContextChanged += (_, _) =>
        {
            try
            {
                var blk = DataContext as Block;
                Content = blk?.Build(blk);
                // a block fades up the first time it scrolls into view (never again while recycled)
                if (blk != null && !blk.Revealed && Content is UIElement ue && blk.Key != "hero") { blk.Revealed = true; Motion.Reveal(ue, 18, 0, TimeSpan.FromMilliseconds(480)); }
            }
            catch (Exception e) { Services.Diag.Error("block", e); Content = null; }
        };
    }
}

/// <summary>
/// A long vertical page whose blocks are virtualized (VirtualizingStackPanel, pixel scrolling) — a Home page with
/// hundreds of category shelves only builds the ones on screen. Wheel scrolling is smoothed.
/// </summary>
public class VPage : ListBox
{
    public ScrollViewer Scroller { get; private set; }

    public VPage()
    {
        ItemContainerStyle = Ds.S("BareItem");
        Background = Brushes.Transparent;
        BorderThickness = new Thickness(0);
        FocusVisualStyle = null;
        HorizontalContentAlignment = HorizontalAlignment.Stretch;
        ScrollViewer.SetHorizontalScrollBarVisibility(this, ScrollBarVisibility.Disabled);
        ScrollViewer.SetCanContentScroll(this, true);
        VirtualizingPanel.SetIsVirtualizing(this, true);
        VirtualizingPanel.SetVirtualizationMode(this, VirtualizationMode.Standard);
        VirtualizingPanel.SetScrollUnit(this, ScrollUnit.Pixel);
        VirtualizingPanel.SetCacheLengthUnit(this, VirtualizationCacheLengthUnit.Pixel);
        VirtualizingPanel.SetCacheLength(this, new VirtualizationCacheLength(600, 900));
        KeyboardNavigation.SetDirectionalNavigation(this, KeyboardNavigationMode.Continue);
        var t = new DataTemplate { VisualTree = new FrameworkElementFactory(typeof(LazyHost)) };
        ItemTemplate = t;
        Loaded += (_, _) =>
        {
            if (Scroller != null) return;
            Scroller = Find<ScrollViewer>(this);
            if (Scroller != null) SmoothScroll.Attach(Scroller);
        };
    }

    public static T Find<T>(DependencyObject d) where T : DependencyObject
    {
        if (d is T t) return t;
        for (int i = 0; i < VisualTreeHelper.GetChildrenCount(d); i++)
        {
            var r = Find<T>(VisualTreeHelper.GetChild(d, i));
            if (r != null) return r;
        }
        return null;
    }

    // a page never shows selection
    protected override void OnSelectionChanged(SelectionChangedEventArgs e) { SelectedIndex = -1; }
    protected override bool IsItemItsOwnContainerOverride(object item) => false;
}

/// <summary>Eased wheel scrolling for ScrollViewers (interruptible: a new notch continues from the current position)</summary>
public static class SmoothScroll
{
    public static void Attach(ScrollViewer sv)
    {
        double target = -1;
        Motion.Tween tw = null;
        sv.PreviewMouseWheel += (_, e) =>
        {
            if (Keyboard.Modifiers == ModifierKeys.Shift || e.Handled) return;
            e.Handled = true;
            if (target < 0 || tw == null) target = sv.VerticalOffset;
            target = Math.Clamp(target - e.Delta * 1.1, 0, sv.ScrollableHeight);
            var from = sv.VerticalOffset;
            var to = target;
            tw?.Cancel();
            tw = new Motion.Tween(TimeSpan.FromMilliseconds(260), v => sv.ScrollToVerticalOffset(Motion.Lerp(from, to, v)), () => { tw = null; target = -1; }, Motion.Out);
        };
    }

    public static void ScrollH(ScrollViewer sv, double to)
    {
        var from = sv.HorizontalOffset;
        to = Math.Clamp(to, 0, sv.ScrollableWidth);
        _ = new Motion.Tween(TimeSpan.FromMilliseconds(380), v => sv.ScrollToHorizontalOffset(Motion.Lerp(from, to, v)), null, Motion.Out);
    }
}

/// <summary>
/// Horizontal shelf: smooth arrows on hover, Shift+wheel and keyboard focus scroll it, plain wheel scrolls the page,
/// touch pans horizontally. The scroll offset is remembered in the block so it survives virtualization.
/// </summary>
public class Shelf : Grid
{
    public readonly StackPanel Items = new() { Orientation = Orientation.Horizontal };
    readonly ScrollViewer sv;
    readonly Button prev, next;
    public double Gap { get; set; } = 16;

    public Shelf(Block block = null, double sidePad = 0)
    {
        sv = new ScrollViewer
        {
            HorizontalScrollBarVisibility = ScrollBarVisibility.Hidden, VerticalScrollBarVisibility = ScrollBarVisibility.Disabled,
            Content = Items, PanningMode = PanningMode.HorizontalOnly, Focusable = false, CanContentScroll = false,
            Padding = new Thickness(sidePad, 6, sidePad, 10),
        };
        Ds.PassWheel(sv);
        sv.PreviewMouseWheel += (_, e) =>
        {
            if (Keyboard.Modifiers != ModifierKeys.Shift) return;
            e.Handled = true;
            SmoothScroll.ScrollH(sv, sv.HorizontalOffset - e.Delta * 1.5);
        };
        Children.Add(sv);
        prev = Arrow(false); next = Arrow(true);
        Children.Add(prev); Children.Add(next);
        MouseEnter += (_, _) => UpdateArrows(true);
        MouseLeave += (_, _) => UpdateArrows(false);
        sv.ScrollChanged += (_, _) => { if (block != null) block.HOffset = sv.HorizontalOffset; if (IsMouseOver) UpdateArrows(true); };
        if (block != null && block.HOffset > 0) Loaded += (_, _) => sv.ScrollToHorizontalOffset(block.HOffset);
    }

    public void Add(FrameworkElement e)
    {
        if (Items.Children.Count > 0) e.Margin = new Thickness(Gap, e.Margin.Top, 0, e.Margin.Bottom);
        Items.Children.Add(e);
    }

    Button Arrow(bool forward)
    {
        // in RTL the visual direction flips, so the glyph follows FlowDirection automatically
        var b = Ds.Glass(forward ? G.ChevronR : G.ChevronL, Services.Loc.T(forward ? "Next" : "Previous"), () =>
        {
            var page = Math.Max(200, sv.ViewportWidth * 0.85);
            SmoothScroll.ScrollH(sv, sv.HorizontalOffset + (forward ? page : -page));
        }, 40, 14);
        b.HorizontalAlignment = forward ? HorizontalAlignment.Right : HorizontalAlignment.Left;
        b.VerticalAlignment = VerticalAlignment.Center;
        b.Margin = new Thickness(6, 0, 6, 8);
        b.Opacity = 0; b.IsHitTestVisible = false;
        b.Focusable = false;
        return b;
    }

    void UpdateArrows(bool hover)
    {
        void Set(Button b, bool on) { b.IsHitTestVisible = on; Motion.Fade(b, on ? 1 : 0, Motion.Fast); }
        Set(prev, hover && sv.HorizontalOffset > 2);
        Set(next, hover && sv.HorizontalOffset < sv.ScrollableWidth - 2);
    }
}
