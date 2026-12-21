using System.Text.Json;
using System.Text.Json.Serialization;

namespace Urrox.Services;

/// <summary>عنصر بالسجل — نفس صيغة الأندرويد والآيفون (عشان المزامنة)</summary>
public class HistoryItem
{
    [JsonPropertyName("key")] public string Key { get; set; } = "";          // movie:123 | ep:456 | live:789
    [JsonPropertyName("type")] public string Type { get; set; } = "";        // movie | episode | live
    [JsonPropertyName("title")] public string Title { get; set; } = "";
    [JsonPropertyName("sub")] public string Sub { get; set; } = "";
    [JsonPropertyName("image")] public string Image { get; set; } = "";
    [JsonPropertyName("url")] public string Url { get; set; } = "";
    [JsonPropertyName("seriesId")] public string SeriesId { get; set; } = "";
    [JsonPropertyName("pos")] public long Pos { get; set; }
    [JsonPropertyName("dur")] public long Dur { get; set; }
    [JsonPropertyName("ts")] public long Ts { get; set; }
    [JsonPropertyName("season")] public int Season { get; set; }
    [JsonPropertyName("ep")] public int Ep { get; set; }

    [JsonIgnore] public bool Finished => Dur > 0 && Pos >= Dur - 60;
    [JsonIgnore] public double Progress => Dur > 0 ? Math.Clamp((double)Pos / Dur, 0, 1) : 0;
}

/// <summary>بيانات الاشتراك من السيرفر (user_info) — تنحفظ عشان تطلع حتى بدون نت</summary>
public class AccountInfo
{
    public string Status { get; set; } = "";
    public long Exp { get; set; }          // ثواني يونكس، 0 = بدون انتهاء
    public long Created { get; set; }
    public bool Trial { get; set; }
    public int ActiveCons { get; set; }
    public int MaxCons { get; set; }
    public long Fetched { get; set; }
    [JsonIgnore] public bool Expired => (Exp > 0 && DateTimeOffset.FromUnixTimeSeconds(Exp) < DateTimeOffset.Now) || Status.Equals("expired", StringComparison.OrdinalIgnoreCase);
    [JsonIgnore] public bool Active => !Expired && (Status.Length == 0 || Status.Equals("active", StringComparison.OrdinalIgnoreCase));
    [JsonIgnore] public int? DaysLeft => Exp > 0 ? Math.Max(0, (int)(DateTimeOffset.FromUnixTimeSeconds(Exp) - DateTimeOffset.Now).TotalDays) : null;
    [JsonIgnore] public double? Elapsed => Exp > Created && Created > 0 ? Math.Clamp((DateTimeOffset.Now.ToUnixTimeSeconds() - Created) / (double)(Exp - Created), 0, 1) : null;
}

public class AppData
{
    public List<Account> Accounts { get; set; } = new();
    public string CurrentId { get; set; } = "";
    public List<HistoryItem> History { get; set; } = new();
    /// <summary>"movie:123" → وقت آخر تغيير (للمزامنة)</summary>
    public Dictionary<string, long> FavTimes { get; set; } = new();
    public Dictionary<string, bool> FavOn { get; set; } = new();
    public Dictionary<string, long> Removed { get; set; } = new();
    public List<string> RecentSearches { get; set; } = new();
    public double Volume { get; set; } = 100;
    public bool SyncOn { get; set; } = true;
    /// <summary>one-time live-sync intro after the update (offers to sync the old watch history)</summary>
    public bool SyncIntroShown { get; set; }
    public string SyncUrl { get; set; } = Sync.DefaultUrl;
    public bool HeroTrailer { get; set; } = true;
    public bool AutoNext { get; set; } = true;
    public string SubLang { get; set; } = "ar";
    public string Appearance { get; set; } = "auto";      // auto | light | dark
    public int AutoUpdDays { get; set; } = 1;             // كل كم يوم تتحدث القوائم من السيرفر (0 = يدوي)
    public Dictionary<string, AccountInfo> AccInfo { get; set; } = new();
    public string DownloadDir { get; set; } = "";
    // ---- added by the 2026 rebuild (older files simply get the defaults) ----
    public string Language { get; set; } = "en";            // en | ar
    public bool SidebarCompact { get; set; }
    public List<string> EpgUrls { get; set; } = new();       // external XMLTV guides (.xml / .xml.gz)
    public bool EpgFromServer { get; set; }                  // also use the subscription's xmltv.php
    public string Hwdec { get; set; } = "auto-safe";         // auto-safe | no
    public double SubScale { get; set; } = 1.0;
    public bool PauseDownloadsWhilePlaying { get; set; } = true;
    public string AudioLang { get; set; } = "en";
    public string Aspect { get; set; } = "fit";              // fit | fill
}

/// <summary>كل بيانات التطبيق بملف واحد في %AppData%\URROX</summary>
public static class Store
{
    public static readonly string Dir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "URROX");
    static readonly string FilePath = Path.Combine(Dir, "data.json");
    static readonly JsonSerializerOptions opts = new() { WriteIndented = false };
    public static AppData Data { get; private set; } = new();
    public static event Action Changed;

    public static void Load()
    {
        Directory.CreateDirectory(Dir);
        try { if (File.Exists(FilePath)) Data = JsonSerializer.Deserialize<AppData>(File.ReadAllText(FilePath), opts) ?? new AppData(); }
        catch
        {
            // never lose user data: keep the unreadable file next to the new one
            try { File.Copy(FilePath, FilePath + ".broken-" + DateTime.Now.ToString("yyyyMMddHHmmss"), true); } catch { }
            Data = new AppData();
        }
        // plain-text passwords from older versions → DPAPI
        var migrated = false;
        foreach (var a in Data.Accounts) migrated |= a.Migrate();
        if (migrated) Save();
    }

    static readonly object saveLock = new();
    public static void Save()
    {
        lock (saveLock)
        {
            try
            {
                var tmp = FilePath + ".tmp";
                File.WriteAllText(tmp, JsonSerializer.Serialize(Data, opts));
                File.Move(tmp, FilePath, true);
            }
            catch { }
        }
    }

    public static Account Current => Data.Accounts.FirstOrDefault(a => a.Id == Data.CurrentId) ?? Data.Accounts.FirstOrDefault();

    public static void AddAccount(Account a)
    {
        Data.Accounts.RemoveAll(x => x.Server == a.Server && x.Username == a.Username);
        Data.Accounts.Add(a);
        Data.CurrentId = a.Id;
        Save();
    }

    public static void RemoveAccount(Account a)
    {
        Data.Accounts.RemoveAll(x => x.Id == a.Id);
        if (Data.CurrentId == a.Id) Data.CurrentId = Data.Accounts.FirstOrDefault()?.Id ?? "";
        Save();
    }

    static long Now => DateTimeOffset.UtcNow.ToUnixTimeMilliseconds();

    // ---------- المفضلة ----------
    public static bool IsFav(string kind, string id) => Data.FavOn.TryGetValue(kind + ":" + id, out var on) && on;
    public static void ToggleFav(string kind, string id)
    {
        var k = kind + ":" + id;
        Data.FavOn[k] = !IsFav(kind, id);
        Data.FavTimes[k] = Now;
        Save(); Changed?.Invoke(); Sync.Kick();
    }
    public static List<string> Favs(string kind) =>
        Data.FavOn.Where(kv => kv.Value && kv.Key.StartsWith(kind + ":")).OrderByDescending(kv => Data.FavTimes.GetValueOrDefault(kv.Key))
            .Select(kv => kv.Key[(kind.Length + 1)..]).ToList();

    // ---------- السجل ----------
    public static IEnumerable<HistoryItem> History => Data.History.OrderByDescending(h => h.Ts);

    public static HistoryItem Find(string key) => Data.History.FirstOrDefault(h => h.Key == key);

    public static void Record(HistoryItem h)
    {
        h.Ts = Now;
        Data.History.RemoveAll(x => x.Key == h.Key);
        Data.History.Add(h);
        Data.Removed.Remove(h.Key);
        if (Data.History.Count > 400) Data.History = Data.History.OrderByDescending(x => x.Ts).Take(400).ToList();
        Save(); Changed?.Invoke();
    }

    public static void ClearHistory()
    {
        foreach (var h in Data.History) Data.Removed[h.Key] = Now;
        Data.History.Clear();
        Save(); Changed?.Invoke(); Sync.Kick();
    }

    public static void Notify() => Changed?.Invoke();

    public static void RemoveHistory(string key)
    {
        Data.History.RemoveAll(x => x.Key == key);
        Data.Removed[key] = Now;
        Save(); Changed?.Invoke(); Sync.Kick();
    }

    /// <summary>متابعة المشاهدة: آخر حلقة لكل مسلسل + الأفلام اللي ما خلصت</summary>
    public static List<HistoryItem> ContinueWatching()
    {
        var res = new List<HistoryItem>();
        var seenSeries = new HashSet<string>();
        foreach (var h in History)
        {
            if (h.Type == "live") continue;
            if (h.Type == "episode")
            {
                if (!seenSeries.Add(h.SeriesId)) continue;
                if (h.Finished) continue;
            }
            else if (h.Finished || h.Pos < 60) continue;
            res.Add(h);
            if (res.Count >= 20) break;
        }
        return res;
    }

    public static double ResumePoint(string key)
    {
        var h = Find(key);
        if (h == null || h.Finished || h.Pos < 30) return 0;
        return h.Pos;
    }

    public static void AddRecentSearch(string q)
    {
        q = q.Trim();
        if (q.Length < 2) return;
        Data.RecentSearches.RemoveAll(x => x == q);
        Data.RecentSearches.Insert(0, q);
        if (Data.RecentSearches.Count > 10) Data.RecentSearches.RemoveRange(10, Data.RecentSearches.Count - 10);
        Save();
    }

    /// <summary>دمج سجل الخادم: الأحدث يفوز لكل عنصر، والمحذوف ما يرجع</summary>
    public static void MergeHistory(List<HistoryItem> server, Dictionary<string, long> removed)
    {
        var map = Data.History.ToDictionary(h => h.Key, h => h);
        foreach (var s in server)
        {
            if (string.IsNullOrEmpty(s.Key)) continue;
            if (!map.TryGetValue(s.Key, out var l) || l.Ts < s.Ts) map[s.Key] = s;
        }
        foreach (var kv in removed)
            if (map.TryGetValue(kv.Key, out var h) && h.Ts <= kv.Value) map.Remove(kv.Key);
        Data.History = map.Values.OrderByDescending(h => h.Ts).Take(400).ToList();
        Data.Removed = removed;
        Save();
    }
}
