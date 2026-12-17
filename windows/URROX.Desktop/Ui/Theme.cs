using System.Windows;
using System.Windows.Media;
using Microsoft.Win32;
using Urrox.Services;

namespace Urrox.Ui;

/// <summary>
/// Design tokens. Dark-first palette taken from the desktop reference (#08090B canvas, graphite sidebar, white text,
/// zinc secondary text, URROX red #E5484D used only for selection, progress and live markers).
/// Brushes go into Application.Resources so every DynamicResource updates when the appearance changes.
/// Chrome that sits on artwork or video (hero buttons, player controls) always uses the dark set (Dk).
/// </summary>
public static class Theme
{
    public const string RedHex = "#FFE5484D";
    public static readonly Color Red = (Color)ColorConverter.ConvertFromString(RedHex);

    static readonly Dictionary<string, string> dark = new()
    {
        ["Bg"] = "#FF08090B", ["Bg2"] = "#FF111318", ["Sidebar"] = "#E60D0F13", ["SidebarSolid"] = "#FF0D0F13",
        ["Card"] = "#FF16181D", ["CardHover"] = "#FF1F2228", ["Stroke"] = "#17FFFFFF", ["StrokeStrong"] = "#2EFFFFFF",
        ["Text"] = "#FFFFFFFF", ["Text2"] = "#FFB4B4BC", ["Muted"] = "#FF8B8B94", ["Faint"] = "#FF3F3F46",
        ["Accent"] = RedHex, ["Warning"] = "#FF9F0A", ["AccentSoft"] = "#5C7A1E22", ["Hover"] = "#0FFFFFFF", ["Pressed"] = "#1AFFFFFF",
        ["FieldBg"] = "#FF15171C", ["FieldFocus"] = "#80FFFFFF", ["Menu"] = "#F51A1C21", ["MenuHover"] = "#14FFFFFF",
        ["Thumb"] = "#40FFFFFF", ["Track"] = "#26FFFFFF", ["Skeleton"] = "#FF15171B", ["Shade"] = "#FF08090B",
    };
    static readonly Dictionary<string, string> light = new()
    {
        ["Bg"] = "#FFF6F6F7", ["Bg2"] = "#FFFFFFFF", ["Sidebar"] = "#EBF0F0F2", ["SidebarSolid"] = "#FFF0F0F2",
        ["Card"] = "#FFFFFFFF", ["CardHover"] = "#FFF0F0F2", ["Stroke"] = "#1A000000", ["StrokeStrong"] = "#33000000",
        ["Text"] = "#FF0B0B0C", ["Text2"] = "#FF48484F", ["Muted"] = "#FF6E6E77", ["Faint"] = "#FFD4D4D8",
        ["Accent"] = RedHex, ["Warning"] = "#B25E00", ["AccentSoft"] = "#2EE5484D", ["Hover"] = "#0D000000", ["Pressed"] = "#1A000000",
        ["FieldBg"] = "#FFFFFFFF", ["FieldFocus"] = "#80000000", ["Menu"] = "#FAFFFFFF", ["MenuHover"] = "#0F000000",
        ["Thumb"] = "#40000000", ["Track"] = "#1F000000", ["Skeleton"] = "#FFE7E7EA", ["Shade"] = "#FFF6F6F7",
    };

    public static bool Dark { get; private set; } = true;
    public static event Action Changed;
    static bool hooked;

    public static void Apply()
    {
        var mode = Store.Data.Appearance;
        Dark = mode switch { "light" => false, "dark" => true, _ => SystemDark() };
        var res = Application.Current.Resources;
        foreach (var kv in Dark ? dark : light)
        {
            var b = new SolidColorBrush((Color)ColorConverter.ConvertFromString(kv.Value));
            b.Freeze();
            res[kv.Key] = b;
        }
        if (!hooked)
        {
            hooked = true;
            SystemEvents.UserPreferenceChanged += (_, e) =>
            {
                if (e.Category == UserPreferenceCategory.General && Store.Data.Appearance == "auto")
                    Application.Current.Dispatcher.BeginInvoke(new Action(Apply));
            };
        }
        Changed?.Invoke();
    }

    static bool SystemDark()
    {
        try
        {
            using var k = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize");
            return k?.GetValue("AppsUseLightTheme") is int v ? v == 0 : true;
        }
        catch { return true; }
    }

    public static Brush B(string key) => Application.Current.Resources[key] as Brush ?? Brushes.Magenta;
    public static Color C(string key) => (B(key) as SolidColorBrush)?.Color ?? Colors.Magenta;
}

/// <summary>Fixed brushes for chrome over artwork/video (player, hero): never follow the light theme.</summary>
public static class Dk
{
    static SolidColorBrush F(string hex) { var b = new SolidColorBrush((Color)ColorConverter.ConvertFromString(hex)); b.Freeze(); return b; }
    public static readonly SolidColorBrush White = F("#FFFFFFFF");
    public static readonly SolidColorBrush Text2 = F("#D9FFFFFF");
    public static readonly SolidColorBrush Muted = F("#99FFFFFF");
    public static readonly SolidColorBrush Red = F(Theme.RedHex);
    public static readonly SolidColorBrush Track = F("#40FFFFFF");
    public static readonly SolidColorBrush Glass = F("#73141619");
    public static readonly SolidColorBrush GlassStrong = F("#CC15171B");
    public static readonly SolidColorBrush GlassStroke = F("#2EFFFFFF");
    public static readonly SolidColorBrush Hover = F("#1FFFFFFF");
    public static readonly SolidColorBrush Black = F("#FF000000");
}
