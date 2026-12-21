using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Shapes;

namespace Urrox.Ui;

/// <summary>
/// The player's button icons in the iOS look (SF Symbols style: filled play/pause, rounded strokes, "10" skip arrows, diagonal
/// expand/collapse arrows…). Windows has no SF Symbols, so each one is drawn as vector paths on a 24×24 grid and scales cleanly at any DPI.
/// Only the player buttons use them; the rest of the app keeps its Fluent icon font. <see cref="Ic"/> returns null for a glyph that has no
/// iOS counterpart, and the caller falls back to the font icon.
/// </summary>
public static class Sf
{
    record Part(string Data, bool Fill, double Stroke = 0);

    static readonly Dictionary<string, Part[]> Sym = new()
    {
        ["play.fill"] = new[] { new Part("M7.5 4.8 L19.2 12 L7.5 19.2 Z", true, 1.6) },
        ["pause.fill"] = new[] { new Part("M7.2 5 H10.2 V19 H7.2 Z M13.8 5 H16.8 V19 H13.8 Z", true, 1.6) },
        ["forward.end.fill"] = new[] { new Part("M4.5 5.2 L15.2 12 L4.5 18.8 Z", true, 1.4), new Part("M17.6 5.4 H20 V18.6 H17.6 Z", true, 1.2) },
        ["backward.end.fill"] = new[] { new Part("M19.5 5.2 L8.8 12 L19.5 18.8 Z", true, 1.4), new Part("M4 5.4 H6.4 V18.6 H4 Z", true, 1.2) },
        ["xmark"] = new[] { new Part("M6 6 L18 18 M18 6 L6 18", false, 2.4) },
        ["ellipsis"] = new[] { new Part("M5.2 12 m-1.8 0 a1.8 1.8 0 1 0 3.6 0 a1.8 1.8 0 1 0 -3.6 0 M12 12 m-1.8 0 a1.8 1.8 0 1 0 3.6 0 a1.8 1.8 0 1 0 -3.6 0 M18.8 12 m-1.8 0 a1.8 1.8 0 1 0 3.6 0 a1.8 1.8 0 1 0 -3.6 0", true) },
        ["chevron.down"] = new[] { new Part("M6 9 L12 15.5 L18 9", false, 2.5) },
        ["speaker.wave.2.fill"] = new[]
        {
            new Part("M3 9.6 H6.8 L12.2 5 V19 L6.8 14.4 H3 Z", true, 1.2),
            new Part("M15.6 9.2 A4.2 4.2 0 0 1 15.6 14.8", false, 2),
            new Part("M18.3 6.6 A8 8 0 0 1 18.3 17.4", false, 2),
        },
        ["speaker.slash.fill"] = new[]
        {
            new Part("M3 9.6 H6.8 L12.2 5 V19 L6.8 14.4 H3 Z", true, 1.2),
            new Part("M15.5 9.5 L21 15 M21 9.5 L15.5 15", false, 2),
        },
        ["arrow.up.left.and.arrow.down.right"] = new[]    // enter fullscreen: arrows point outwards
        {
            new Part("M10.8 13.2 L4.6 7 M4.6 12 V4.6 H12", false, 2.2),
            new Part("M13.2 10.8 L19.4 17 M19.4 12 V19.4 H12", false, 2.2),
        },
        ["arrow.down.right.and.arrow.up.left"] = new[]    // leave fullscreen: arrows point inwards
        {
            new Part("M4.4 10.6 H10.6 V4.4 M10.6 10.6 L4.2 4.2", false, 2.2),
            new Part("M19.6 13.4 H13.4 V19.6 M13.4 13.4 L19.8 19.8", false, 2.2),
        },
        ["captions.bubble"] = new[]
        {
            new Part("M6.4 4.8 H17.6 A3.4 3.4 0 0 1 21 8.2 V13.6 A3.4 3.4 0 0 1 17.6 17 H12.6 L8.2 20.4 V17 H6.4 A3.4 3.4 0 0 1 3 13.6 V8.2 A3.4 3.4 0 0 1 6.4 4.8 Z", false, 1.9),
            new Part("M7 10.2 H10 M12.4 10.2 H17 M7 13.2 H9.6 M12 13.2 H17", false, 1.7),
        },
        ["gauge"] = new[]
        {
            new Part("M4.6 17.6 A8.6 8.6 0 1 1 19.4 17.6", false, 2),
            new Part("M12 14 L16.4 8.6", false, 2.2),
            new Part("M12 14 m-1.5 0 a1.5 1.5 0 1 0 3 0 a1.5 1.5 0 1 0 -3 0", true),
        },
        ["list.bullet"] = new[]
        {
            new Part("M5 7 m-1.5 0 a1.5 1.5 0 1 0 3 0 a1.5 1.5 0 1 0 -3 0 M5 12 m-1.5 0 a1.5 1.5 0 1 0 3 0 a1.5 1.5 0 1 0 -3 0 M5 17 m-1.5 0 a1.5 1.5 0 1 0 3 0 a1.5 1.5 0 1 0 -3 0", true),
            new Part("M9.6 7 H20 M9.6 12 H20 M9.6 17 H20", false, 2.1),
        },
        ["arrow.clockwise"] = new[] { new Part("M19 12 A7 7 0 1 1 15.5 6 M15.5 3.4 V6.4 H18.5", false, 2.1) },
        // 10-second skips: open circle with an arrowhead pointing into the gap (the "10" is added by Skip)
        ["gobackward"] = new[] { new Part("M6.343 7.343 A8 8 0 1 0 17.657 7.343", false, 1.9), new Part("M17.657 11.4 V7.343 H21.7", false, 1.9) },
        ["goforward"] = new[] { new Part("M17.657 7.343 A8 8 0 1 1 6.343 7.343", false, 1.9), new Part("M6.343 11.4 V7.343 H2.3", false, 1.9) },
    };

    static readonly Dictionary<string, string> FromGlyph = new()
    {
        [G.Play] = "play.fill", [G.PlaySmall] = "play.fill", [G.Pause] = "pause.fill",
        [G.Volume] = "speaker.wave.2.fill", [G.Vol1] = "speaker.wave.2.fill", [G.Vol2] = "speaker.wave.2.fill", [G.Mute] = "speaker.slash.fill",
        [G.Full] = "arrow.up.left.and.arrow.down.right", [G.ExitFull] = "arrow.down.right.and.arrow.up.left",
        [G.Close] = "xmark", [G.More] = "ellipsis", [G.ChevronD] = "chevron.down", [G.CC] = "captions.bubble",
        [G.Speed] = "gauge", [G.List] = "list.bullet", [G.Next] = "forward.end.fill", [G.Refresh] = "arrow.clockwise",
    };

    /// <summary>The iOS-style icon for a symbol name, <paramref name="size"/> device-independent pixels square</summary>
    public static FrameworkElement Icon(string name, double size, Brush fg)
    {
        var c = new Canvas { Width = 24, Height = 24 };
        if (Sym.TryGetValue(name, out var parts))
            foreach (var p in parts)
            {
                var path = new System.Windows.Shapes.Path { Data = Geometry.Parse(p.Data), SnapsToDevicePixels = false };
                if (p.Fill) { path.Fill = fg; if (p.Stroke > 0) { path.Stroke = fg; path.StrokeThickness = p.Stroke; path.StrokeLineJoin = PenLineJoin.Round; } }
                else { path.Stroke = fg; path.StrokeThickness = p.Stroke; path.StrokeStartLineCap = path.StrokeEndLineCap = PenLineCap.Round; path.StrokeLineJoin = PenLineJoin.Round; }
                c.Children.Add(path);
            }
        return new Viewbox { Width = size, Height = size, Child = c, IsHitTestVisible = false, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
    }

    /// <summary>Same icon for one of the app's font glyphs; null when iOS has no matching symbol (caller keeps the font icon)</summary>
    public static FrameworkElement Ic(string glyph, double size, Brush fg) => FromGlyph.TryGetValue(glyph, out var n) ? Icon(n, size, fg) : null;

    /// <summary>Back / forward 10 seconds, the arrow circle with "10" inside it</summary>
    public static FrameworkElement Skip(bool forward, double size, Brush fg)
    {
        var g = new Grid { Width = size, Height = size, IsHitTestVisible = false };
        g.Children.Add(Icon(forward ? "goforward" : "gobackward", size, fg));
        g.Children.Add(new TextBlock
        {
            Text = "10", Foreground = fg, FontSize = size * 0.34, FontWeight = FontWeights.Bold, FontFamily = Ds.UiFont,
            HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(0, size * 0.1, 0, 0),
        });
        return g;
    }
}
