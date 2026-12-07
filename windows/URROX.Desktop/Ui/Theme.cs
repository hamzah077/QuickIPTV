using System.Windows;
using System.Windows.Media;
using Microsoft.Win32;
using Urrox.Services;

namespace Urrox.Ui;

/// <summary>
/// الفاتح والليلي: كل الألوان بمفاتيح بموارد التطبيق (الأزرار والقوائم تتحدث لحالها)،
/// والصفحات المبنية بالكود تنبني من جديد وقت التبديل. "تلقائي" = نفس إعداد ويندوز.
/// </summary>
public static class Theme
{
    public static bool Dark { get; private set; } = true;
    public static event Action Changed;

    static readonly Dictionary<string, string> dark = new()
    {
        ["Bg"] = "#FF0F0F11", ["Chrome"] = "#FF1C1D21", ["Surface"] = "#FF1A1B1F", ["Card"] = "#FF24252B", ["Stroke"] = "#1FFFFFFF",
        ["Text"] = "#FFFFFFFF", ["Text2"] = "#C7FFFFFF", ["Muted"] = "#99FFFFFF", ["Faint"] = "#66FFFFFF",
        ["Hover"] = "#14FFFFFF", ["Pressed"] = "#0AFFFFFF", ["Selected"] = "#1AFFFFFF", ["SoftBg"] = "#1FFFFFFF", ["SoftHover"] = "#2EFFFFFF",
        ["PrimaryBg"] = "#FFFFFFFF", ["PrimaryFg"] = "#FF111111", ["PrimaryHover"] = "#FFE6E6E6", ["PrimaryPressed"] = "#FFCFCFCF",
        ["InputBg"] = "#0FFFFFFF", ["InputStroke"] = "#24FFFFFF", ["InputFocus"] = "#99FFFFFF", ["Thumb"] = "#55FFFFFF",
        ["MenuBg"] = "#FF26272C", ["MenuHover"] = "#1FFFFFFF", ["Track"] = "#33FFFFFF", ["Fill"] = "#FFFFFFFF",
        ["Accent"] = "#FF0A84FF", ["Red"] = "#FFFF5A5F", ["Green"] = "#FF30D158", ["Orange"] = "#FFFF9F0A", ["Kbd"] = "#14FFFFFF",
    };

    static readonly Dictionary<string, string> light = new()
    {
        ["Bg"] = "#FFF5F5F7", ["Chrome"] = "#FFFCFCFD", ["Surface"] = "#FFFFFFFF", ["Card"] = "#FFE5E5EA", ["Stroke"] = "#1A000000",
        ["Text"] = "#FF111113", ["Text2"] = "#D9111113", ["Muted"] = "#8C111113", ["Faint"] = "#59111113",
        ["Hover"] = "#0D000000", ["Pressed"] = "#17000000", ["Selected"] = "#12000000", ["SoftBg"] = "#0F000000", ["SoftHover"] = "#1A000000",
        ["PrimaryBg"] = "#FF111113", ["PrimaryFg"] = "#FFFFFFFF", ["PrimaryHover"] = "#FF2C2C30", ["PrimaryPressed"] = "#FF404045",
        ["InputBg"] = "#FFFFFFFF", ["InputStroke"] = "#26000000", ["InputFocus"] = "#8C000000", ["Thumb"] = "#40000000",
        ["MenuBg"] = "#FFFFFFFF", ["MenuHover"] = "#12000000", ["Track"] = "#1F000000", ["Fill"] = "#FF111113",
        ["Accent"] = "#FF0A6CFF", ["Red"] = "#FFE5383B", ["Green"] = "#FF1F9D45", ["Orange"] = "#FFE07B00", ["Kbd"] = "#0F000000",
    };

    static Dictionary<string, Brush> cur = new();

    public static Brush B(string key) => cur.TryGetValue(key, out var b) ? b : Brushes.Magenta;
    public static Color C(string key) => ((SolidColorBrush)B(key)).Color;

    /// <summary>قاموس ألوان الليلي (للمشغل: دايم غامق فوق الفيديو)</summary>
    public static ResourceDictionary DarkDictionary()
    {
        var d = new ResourceDictionary();
        foreach (var kv in dark) d[kv.Key] = Make(kv.Value);
        return d;
    }

    static Brush Make(string hex) { var b = (SolidColorBrush)new BrushConverter().ConvertFromString(hex); b.Freeze(); return b; }

    public static bool SystemDark()
    {
        try
        {
            using var k = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize");
            return k?.GetValue("AppsUseLightTheme") is int v ? v == 0 : true;
        }
        catch { return true; }
    }

    static bool hooked;

    /// <summary>يطبق الإعداد المحفوظ (auto / light / dark)</summary>
    public static void Apply()
    {
        var pref = Store.Data.Appearance ?? "auto";
        var d = pref == "dark" || (pref != "light" && SystemDark());
        var changed = d != Dark || cur.Count == 0;
        Dark = d;
        var src = d ? dark : light;
        var res = Application.Current.Resources;
        var nd = new Dictionary<string, Brush>();
        foreach (var kv in src) { var b = Make(kv.Value); nd[kv.Key] = b; if (res[kv.Key] is null or Brush) res[kv.Key] = b; }   // ما نكتب فوق ستايل بنفس الاسم
        cur = nd;
        if (!hooked)
        {
            hooked = true;
            SystemEvents.UserPreferenceChanged += (_, e) =>
            {
                if (e.Category == UserPreferenceCategory.General && (Store.Data.Appearance ?? "auto") == "auto")
                    Application.Current.Dispatcher.BeginInvoke(new Action(Apply));
            };
        }
        if (changed) Changed?.Invoke();
    }
}

/// <summary>ألوان ثابتة غامقة (المشغل فوق الفيديو، ما يتأثر بالفاتح)</summary>
public static class Dk
{
    public static readonly Brush Text2 = U.B("#C7FFFFFF");
    public static readonly Brush Muted = U.B("#99FFFFFF");
    public static readonly Brush Faint = U.B("#66FFFFFF");
    public static readonly Brush Card = U.B("#FF24252B");
    public static readonly Brush Line = U.B("#1FFFFFFF");
    public static readonly Brush Red = U.B("#FFFF5A5F");
}
