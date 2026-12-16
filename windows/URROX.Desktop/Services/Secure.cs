using System.Security.Cryptography;
using System.Text;

namespace Urrox.Services;

/// <summary>Windows DPAPI (current user): credentials are unreadable to other Windows users and other machines.</summary>
public static class Secure
{
    static readonly byte[] entropy = Encoding.UTF8.GetBytes("URROX·desktop·2026");

    public static string Protect(string plain)
    {
        if (string.IsNullOrEmpty(plain)) return "";
        try { return Convert.ToBase64String(ProtectedData.Protect(Encoding.UTF8.GetBytes(plain), entropy, DataProtectionScope.CurrentUser)); }
        catch { return ""; }
    }

    public static string Unprotect(string b64)
    {
        if (string.IsNullOrEmpty(b64)) return "";
        try { return Encoding.UTF8.GetString(ProtectedData.Unprotect(Convert.FromBase64String(b64), entropy, DataProtectionScope.CurrentUser)); }
        catch { return ""; }
    }
}
