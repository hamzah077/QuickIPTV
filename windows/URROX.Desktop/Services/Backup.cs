using System.Globalization;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace Urrox.Services;

/// <summary>
/// النسخة الاحتياطية: نفس ملف الآيفون والآيباد (الإصدار 2) — السجل والمفضلة والإعدادات وبيانات الحساب.
/// الاستيراد يقبل ملفات الآيفون والأندرويد والويندوز، ويدمج (ما ينحذف شي، والأحدث يفوز).
/// </summary>
public class BackupFile
{
    public DateTime Created = DateTime.Now;
    public string Account = "";
    public List<HistoryItem> History = new();
    public List<string> Favs = new();
    public string Server, Username, Password;
    public int? AutoUpdDays;
    public bool HasAccount => !string.IsNullOrEmpty(Server) && !string.IsNullOrEmpty(Username) && !string.IsNullOrEmpty(Password);
}

public static class Backup
{
    public static string FileName => $"URROX-backup-{DateTime.Now:yyyy-MM-dd}.json";

    public static string Export(bool withAccount)
    {
        var a = Store.Current;
        var hist = new JsonArray();
        foreach (var h in Store.History)
            hist.Add(new JsonObject
            {
                ["key"] = h.Key, ["type"] = h.Type, ["title"] = h.Title, ["sub"] = h.Sub, ["image"] = h.Image, ["url"] = h.Url,
                ["seriesId"] = h.SeriesId, ["pos"] = (double)h.Pos, ["dur"] = (double)h.Dur,
                ["ts"] = Iso(DateTimeOffset.FromUnixTimeMilliseconds(h.Ts)), ["season"] = h.Season, ["epNum"] = h.Ep,
            });
        var favs = new JsonArray();
        foreach (var k in Store.Data.FavOn.Where(kv => kv.Value).Select(kv => kv.Key)) favs.Add(k);
        var o = new JsonObject
        {
            ["app"] = "URROX", ["version"] = 2, ["created"] = Iso(DateTimeOffset.Now), ["account"] = a?.Name is { Length: > 0 } n ? n : a?.Username ?? "",
            ["history"] = hist, ["favs"] = favs,
            ["settings"] = new JsonObject { ["autoUpdDays"] = Store.Data.AutoUpdDays.ToString() },
        };
        if (a != null) { o["server"] = a.Server; o["username"] = a.Username; if (withAccount) o["password"] = a.Password; }
        return o.ToJsonString(new JsonSerializerOptions { WriteIndented = true, Encoder = System.Text.Encodings.Web.JavaScriptEncoder.UnsafeRelaxedJsonEscaping });
    }

    static string Iso(DateTimeOffset d) => d.UtcDateTime.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'", CultureInfo.InvariantCulture);

    /// <summary>يقرا ملف نسخة من أي جهاز (null = مو نسخة URROX)</summary>
    public static BackupFile Read(string text)
    {
        JsonNode n;
        try { n = JsonNode.Parse(text); } catch { return null; }
        if (n is JsonArray arr) return new BackupFile { History = Items(arr) };
        if (n is not JsonObject o) return null;
        if (Str(o["app"]) is { Length: > 0 } app && app != "URROX") return null;
        if (o["prefs"] is JsonObject prefs) return FromAndroid(o, prefs);
        if (o["history"] is not JsonArray h) return null;
        var b = new BackupFile
        {
            Created = Date(o["created"]) ?? DateTime.Now, Account = Str(o["account"]), History = Items(h),
            Server = NullIfEmpty(Str(o["server"])), Username = NullIfEmpty(Str(o["username"])), Password = NullIfEmpty(Str(o["password"])),
        };
        if (o["favs"] is JsonArray f) b.Favs = f.Select(Str).Where(x => x.Contains(':')).ToList();
        if (int.TryParse(Str(o["settings"]?["autoUpdDays"]), out var d)) b.AutoUpdDays = d;
        return b;
    }

    /// <summary>ملف الأندرويد: كل الإعدادات بـ prefs</summary>
    static BackupFile FromAndroid(JsonObject o, JsonObject prefs)
    {
        string P(string k) => Str(prefs[k]?["v"] ?? prefs[k]);
        var b = new BackupFile { Created = Date(o["created"]) ?? DateTime.Now };
        try { if (JsonNode.Parse(P("history:{acc}")) is JsonArray h) b.History = Items(h); } catch { }
        foreach (var k in new[] { "live", "movie", "series" })
        {
            var s = P($"fav_{k}:{{acc}}");
            if (string.IsNullOrEmpty(s)) continue;
            List<string> ids;
            try { ids = JsonNode.Parse(s) is JsonArray a ? a.Select(Str).ToList() : s.Split(',').ToList(); }
            catch { ids = s.Split(',').ToList(); }
            b.Favs.AddRange(ids.Where(x => x.Length > 0).Select(x => k + ":" + x));
        }
        var acc = o["account"];
        b.Account = Str(acc?["name"]);
        b.Server = NullIfEmpty(Str(acc?["server"])); b.Username = NullIfEmpty(Str(acc?["username"])); b.Password = NullIfEmpty(Str(acc?["password"]));
        return b;
    }

    static List<HistoryItem> Items(JsonArray arr)
    {
        var list = new List<HistoryItem>();
        foreach (var x in arr)
        {
            try
            {
                var key = Str(x?["key"]);
                if (key.Length == 0) continue;
                var ts = Date(x["ts"]) ?? DateTime.Now;
                list.Add(new HistoryItem
                {
                    Key = key, Type = Str(x["type"]), Title = Str(x["title"]), Sub = Str(x["sub"]), Image = Str(x["image"]), Url = Str(x["url"]),
                    SeriesId = Str(x["seriesId"]), Pos = (long)Num(x["pos"]), Dur = (long)Num(x["dur"]),
                    Ts = new DateTimeOffset(ts.ToUniversalTime(), TimeSpan.Zero).ToUnixTimeMilliseconds(),
                    Season = (int)Num(x["season"]), Ep = (int)(Num(x["epNum"]) is var e && e > 0 ? e : Num(x["ep"])),
                });
            }
            catch { }       // عنصر خربان ما يرفض النسخة كلها
        }
        return list;
    }

    static string NullIfEmpty(string s) => string.IsNullOrEmpty(s) ? null : s;

    static string Str(JsonNode n)
    {
        if (n == null) return "";
        try { return n.GetValueKind() == JsonValueKind.String ? n.GetValue<string>() : n.ToJsonString().Trim('"'); } catch { return ""; }
    }

    static double Num(JsonNode n)
    {
        double.TryParse(Str(n), NumberStyles.Float, CultureInfo.InvariantCulture, out var d);
        return d;
    }

    /// <summary>التاريخ: نص ISO (الآيفون) أو رقم بالمللي/الثواني (الأندرويد)، أو ثواني من 2001 (ترميز آبل الافتراضي)</summary>
    static DateTime? Date(JsonNode n)
    {
        if (n == null) return null;
        var s = Str(n);
        if (n.GetValueKind() == JsonValueKind.String && DateTimeOffset.TryParse(s, CultureInfo.InvariantCulture, DateTimeStyles.AssumeUniversal, out var d)) return d.LocalDateTime;
        if (double.TryParse(s, NumberStyles.Float, CultureInfo.InvariantCulture, out var v) && v > 0)
        {
            if (v > 1e11) return DateTimeOffset.FromUnixTimeMilliseconds((long)v).LocalDateTime;
            if (v > 1e9) return DateTimeOffset.FromUnixTimeSeconds((long)v).LocalDateTime;
            return new DateTime(2001, 1, 1, 0, 0, 0, DateTimeKind.Utc).AddSeconds(v).ToLocalTime();
        }
        return null;
    }

    /// <summary>يدمج النسخة: السجل (الأحدث يفوز) + المفضلة + الإعدادات. يرجع كم عنصر انضاف</summary>
    public static int Apply(BackupFile b)
    {
        var before = Store.Data.History.Select(h => h.Key).ToHashSet();
        var added = b.History.Count(h => !before.Contains(h.Key));
        Store.MergeHistory(b.History, Store.Data.Removed);
        var now = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds();
        foreach (var f in b.Favs)
        {
            if (Store.Data.FavOn.TryGetValue(f, out var on) && on) continue;
            Store.Data.FavOn[f] = true; Store.Data.FavTimes[f] = now;
        }
        if (b.AutoUpdDays is int d) Store.Data.AutoUpdDays = d;
        Store.Save();
        Sync.Kick(500);
        return added;
    }
}
