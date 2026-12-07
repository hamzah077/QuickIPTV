using System.Globalization;
using System.Text;

namespace Urrox.Services;

/// <summary>توحيد النص للبحث (نفس الجوال): أإآٱ→ا، ة→ه، ى/ئ→ي، ؤ→و، أرقام عربية→إنجليزية، بدون تشكيل ورموز</summary>
public static class SearchNorm
{
    public static string Norm(string s)
    {
        if (string.IsNullOrEmpty(s)) return "";
        var sb = new StringBuilder(s.Length);
        bool space = false;
        foreach (var raw in s.ToLowerInvariant())
        {
            var ch = raw;
            switch (ch)
            {
                case 'أ': case 'إ': case 'آ': case 'ٱ': ch = 'ا'; break;
                case 'ة': ch = 'ه'; break;
                case 'ى': case 'ئ': ch = 'ي'; break;
                case 'ؤ': ch = 'و'; break;
                case 'ـ': continue;
            }
            if (ch >= '٠' && ch <= '٩') ch = (char)('0' + (ch - '٠'));
            else if (ch >= '۰' && ch <= '۹') ch = (char)('0' + (ch - '۰'));
            var cat = CharUnicodeInfo.GetUnicodeCategory(ch);
            if (cat == UnicodeCategory.NonSpacingMark || cat == UnicodeCategory.SpacingCombiningMark) continue;
            if (char.IsLetterOrDigit(ch)) { if (space && sb.Length > 0) sb.Append(' '); sb.Append(ch); space = false; }
            else space = true;
        }
        return sb.ToString();
    }

    /// <summary>كل كلمات البحث موجودة بالاسم</summary>
    public static bool Match(string normName, string[] words)
    {
        foreach (var w in words) if (!normName.Contains(w, StringComparison.Ordinal)) return false;
        return true;
    }

    public static string[] Words(string q) => Norm(q).Split(' ', StringSplitOptions.RemoveEmptyEntries);
}
