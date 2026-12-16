using System.Net.Http;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace Urrox.Services;

public class Category { public string Id; public string Name; public int Count = -1; }

public class Channel
{
    public string Id; public string Name; public string Logo; public string CategoryId; public int Num; public string EpgId;
    public string Key => "live:" + Id;
}

public class Vod
{
    public string Id; public string Name; public string Icon; public string CategoryId; public string Ext = "mp4";
    public string Rating; public long Added; public bool Series; public string Year; public string Plot; public string TmdbId;
    public string Kind => Series ? "series" : "movie";
    public string Key => (Series ? "series:" : "movie:") + Id;
}

public class Episode
{
    public string Id; public int Season; public int Num; public string Title; public string Ext = "mp4";
    public string Image; public string Plot; public int DurationSecs;
}

public class Account
{
    public string Id { get; set; } = Guid.NewGuid().ToString("N");
    public string Name { get; set; } = "";
    /// <summary>What the user typed: a URL, several URLs, or a server code (e.g. 111)</summary>
    public string Server { get; set; } = "";
    public string Username { get; set; } = "";
    /// <summary>Alternate addresses (server-code expansion or extra URLs). Tried in order when the current one fails.</summary>
    public List<string> Alts { get; set; } = new();

    // Password: stored encrypted with Windows DPAPI (current user). Old files kept it in "Password" as plain text;
    // it is read once, then re-saved encrypted (Store.Load migrates).
    [System.Text.Json.Serialization.JsonPropertyName("Password")]
    [System.Text.Json.Serialization.JsonIgnore(Condition = System.Text.Json.Serialization.JsonIgnoreCondition.WhenWritingNull)]
    public string LegacyPassword { get; set; }
    public string PasswordProtected { get; set; } = "";
    string plain;
    [System.Text.Json.Serialization.JsonIgnore]
    public string Password
    {
        get => plain ??= (string.IsNullOrEmpty(PasswordProtected) ? LegacyPassword : Secure.Unprotect(PasswordProtected)) ?? "";
        set { plain = value ?? ""; PasswordProtected = Secure.Protect(plain); LegacyPassword = null; }
    }
    /// <summary>true = file still had a plain password (migrated on next save)</summary>
    public bool Migrate()
    {
        if (LegacyPassword == null) return false;
        Password = LegacyPassword;
        return true;
    }

    /// <summary>All addresses in order (primary first), normalized, unique</summary>
    [System.Text.Json.Serialization.JsonIgnore]
    public List<string> Hosts
    {
        get
        {
            var outp = new List<string>();
            foreach (var h in ServerCodes.Resolve(Server).Concat(Alts ?? new()))
            {
                var n = Xtream.NormalizeServer(h);
                if (n.Length > 0 && !outp.Contains(n)) outp.Add(n);
            }
            return outp;
        }
    }
}

/// <summary>Server codes: typing a code instead of an address expands to that server's addresses (same table as iOS/Android).</summary>
public static class ServerCodes
{
    public static readonly Dictionary<string, string[]> Codes = new()
    {
        ["111"] = new[]
        {
            "http://u643-a.store:2095",
            "http://u729-v.space:2095",
            "http://u7436-u.world:2095",
            "http://ui-mi.com:2095",
            "http://live-sa.com:2095",
        },
    };

    /// <summary>Address field → list of addresses. Unknown numeric code = empty.</summary>
    public static List<string> Resolve(string text)
    {
        var toks = (text ?? "").Split(new[] { ' ', '\n', '\r', '\t', ',', ';', '،' }, StringSplitOptions.RemoveEmptyEntries);
        if (toks.Length == 0) return new();
        if (toks.Length == 1 && Codes.TryGetValue(toks[0], out var c)) return c.ToList();
        if (toks.Length == 1 && toks[0].All(char.IsDigit)) return new();
        return toks.ToList();
    }
}

/// <summary>
/// اشتراك Xtream Codes: نفس طلبات نسخة الأندرويد (player_api.php).
/// القوائم الكبيرة تنحفظ بالجهاز (فتح فوري بالمرة الجاية) وتتحدث بالخلفية.
/// </summary>
public class Xtream
{
    static readonly HttpClient http = new(new HttpClientHandler { AutomaticDecompression = System.Net.DecompressionMethods.All, AllowAutoRedirect = true })
    { Timeout = TimeSpan.FromSeconds(60) };
    static Xtream() { http.DefaultRequestHeaders.UserAgent.ParseAdd("URROX/1.0 (Windows)"); }

    public Account Acc { get; }
    readonly List<string> hosts;
    volatile string baseUrl;
    readonly string up;
    readonly Dictionary<string, object> mem = new();
    /// <summary>The primary address (cache keys stay stable when failing over)</summary>
    readonly string primary;

    public Xtream(Account a)
    {
        Acc = a;
        hosts = a.Hosts;
        if (hosts.Count == 0) hosts.Add(NormalizeServer(a.Server));
        primary = baseUrl = hosts[0];
        up = Uri.EscapeDataString(a.Username) + "/" + Uri.EscapeDataString(a.Password);
    }

    /// <summary>Playback failed on the current address: move to the next one. Returns the same path on the new host, or null.</summary>
    public string SwitchHost(string url)
    {
        if (hosts.Count < 2 || url == null) return null;
        var cur = hosts.FirstOrDefault(h => url.StartsWith(h, StringComparison.OrdinalIgnoreCase)) ?? baseUrl;
        var i = hosts.IndexOf(cur);
        if (i < 0) return null;
        var next = hosts[(i + 1) % hosts.Count];
        if (next == cur) return null;
        baseUrl = next;
        return next + url[cur.Length..];
    }

    public static string NormalizeServer(string s)
    {
        s = (s ?? "").Trim().TrimEnd('/');
        if (!s.StartsWith("http://", StringComparison.OrdinalIgnoreCase) && !s.StartsWith("https://", StringComparison.OrdinalIgnoreCase)) s = "http://" + s;
        // رابط كامل (get.php?...): ناخذ السيرفر بس
        try { var u = new Uri(s); return u.GetLeftPart(UriPartial.Authority); } catch { return s; }
    }

    /// <summary>من رابط m3u كامل (get.php?username=..&password=..): السيرفر والاسم والرمز</summary>
    public static (string server, string user, string pass)? ParseLink(string text)
    {
        try
        {
            var u = new Uri(text.Trim());
            var q = System.Web.HttpUtility.ParseQueryString(u.Query);
            var user = q["username"]; var pass = q["password"];
            if (string.IsNullOrEmpty(user) || string.IsNullOrEmpty(pass)) return null;
            return (u.GetLeftPart(UriPartial.Authority), user, pass);
        }
        catch { return null; }
    }

    string ApiUrl(string action, string extra = "") => ApiUrlOn(baseUrl, action, extra);
    string ApiUrlOn(string host, string action, string extra = "") =>
        $"{host}/player_api.php?username={Uri.EscapeDataString(Acc.Username)}&password={Uri.EscapeDataString(Acc.Password)}" +
        (action == null ? "" : "&action=" + action) + extra;

    static string CacheDir
    {
        get
        {
            var d = Path.Combine(Store.Dir, "cache");
            Directory.CreateDirectory(d);
            return d;
        }
    }

    string CacheFile(string action) => Path.Combine(CacheDir, Hash(primary + Acc.Username + action) + ".json");
    static string Hash(string s) => Convert.ToHexString(System.Security.Cryptography.MD5.HashData(System.Text.Encoding.UTF8.GetBytes(s)));

    async Task<string> Get(string url, CancellationToken ct = default)
    {
        await RequestGate.Enter(ct);
        try
        {
            using var r = await http.GetAsync(url, ct);
            if ((int)r.StatusCode == 429 && r.Headers.RetryAfter?.Delta is { } ra) RequestGate.Backoff(ra);
            if ((int)r.StatusCode is 401 or 403) throw new AuthException();
            r.EnsureSuccessStatusCode();
            return await r.Content.ReadAsStringAsync(ct);
        }
        finally { RequestGate.Leave(); }
    }

    /// <summary>
    /// Try the current address; on connection errors / 5xx try the others (bounded: each address once), and the
    /// working one becomes current. Auth errors never move to another address.
    /// </summary>
    async Task<string> GetApi(string action, string extra, CancellationToken ct = default)
    {
        Exception last = null;
        var cur = baseUrl;
        foreach (var h in new[] { cur }.Concat(hosts.Where(x => x != cur)))
        {
            try
            {
                var s = await Get(ApiUrlOn(h, action, extra), ct);
                baseUrl = h;
                return s;
            }
            catch (OperationCanceledException) when (ct.IsCancellationRequested) { throw; }
            catch (AuthException) { throw; }
            catch (HttpRequestException e) when (e.StatusCode is null || (int)e.StatusCode >= 500) { last = e; }
            catch (TaskCanceledException e) { last = e; }       // timeout
        }
        throw last ?? new HttpRequestException("server");
    }

    /// <summary>القوائم تتحدث حسب الإعداد (كل يوم افتراضياً، 0 = يدوي بس)، وتفاصيل الأعمال كل ١٢ ساعة</summary>
    static bool Fresh(string f, string extra)
    {
        var age = DateTime.Now - File.GetLastWriteTime(f);
        if (extra.Length > 0) return age < TimeSpan.FromHours(12);
        var d = Store.Data.AutoUpdDays;
        return d <= 0 || age < TimeSpan.FromDays(d);
    }

    /// <summary>طلب مع حفظ: [fresh]=false يرجع المحفوظ لو موجود (أسرع)</summary>
    async Task<string> Api(string action, bool fresh = false, string extra = "")
    {
        var f = CacheFile(action + extra);
        if (!fresh && File.Exists(f) && Fresh(f, extra))
            return await File.ReadAllTextAsync(f);
        try
        {
            var s = await GetApi(action, extra);
            try { await File.WriteAllTextAsync(f, s); } catch { }
            return s;
        }
        catch (Exception) when (File.Exists(f)) { return await File.ReadAllTextAsync(f); }      // ما فيه نت: المحفوظ
    }

    public async Task<JsonNode> Login()
    {
        var s = await GetApi(null, "");
        var n = JsonNode.Parse(s);
        var auth = n?["user_info"]?["auth"]?.ToString();
        if (auth != "1" && auth != "true") throw new AuthException();
        return n;
    }

    /// <summary>بيانات الاشتراك (الحالة، الانتهاء، الاتصالات) وتنحفظ</summary>
    public async Task<AccountInfo> Info()
    {
        var n = await Login();
        var u = n?["user_info"];
        var i = new AccountInfo
        {
            Status = Str(u, "status"), Exp = Long(u, "exp_date"), Created = Long(u, "created_at"),
            Trial = Str(u, "is_trial") is "1" or "true", ActiveCons = Int(u, "active_cons"), MaxCons = Int(u, "max_connections"),
            Fetched = DateTimeOffset.Now.ToUnixTimeSeconds(),
        };
        Store.Data.AccInfo[Acc.Id] = i; Store.Save();
        return i;
    }

    static string Str(JsonNode n, string k)
    {
        var v = n?[k];
        if (v == null) return "";
        try { return v.GetValueKind() == JsonValueKind.String ? v.GetValue<string>() : v.ToJsonString().Trim('"'); } catch { return ""; }
    }
    static int Int(JsonNode n, string k) { int.TryParse(Str(n, k), out var i); return i; }
    static long Long(JsonNode n, string k) { long.TryParse(Str(n, k), out var i); return i; }

    static JsonNode TryParse(string s) { try { return JsonNode.Parse(s); } catch { return null; } }

    static List<JsonNode> Arr(string s)
    {
        var res = new List<JsonNode>();
        var n = TryParse(s);
        if (n is JsonArray a) { foreach (var x in a) if (x != null) res.Add(x); }
        else if (n is JsonObject o) { foreach (var kv in o) if (kv.Value != null) res.Add(kv.Value); }
        return res;
    }

    async Task<List<Category>> Cats(string action, bool fresh)
    {
        var key = action;
        if (!fresh && mem.TryGetValue(key, out var m)) return (List<Category>)m;
        var s = await Api(action, fresh);
        var list = Arr(s).Select(x => new Category { Id = Str(x, "category_id"), Name = Str(x, "category_name") }).ToList();
        mem[key] = list;
        return list;
    }
    public Task<List<Category>> LiveCategories(bool fresh = false) => Cats("get_live_categories", fresh);
    public Task<List<Category>> VodCategories(bool fresh = false) => Cats("get_vod_categories", fresh);
    public Task<List<Category>> SeriesCategories(bool fresh = false) => Cats("get_series_categories", fresh);

    public async Task<List<Channel>> LiveStreams(bool fresh = false)
    {
        if (!fresh && mem.TryGetValue("live", out var m)) return (List<Channel>)m;
        var s = await Api("get_live_streams", fresh);
        var list = await Task.Run(() => Arr(s).Select(x => new Channel
        {
            Id = Str(x, "stream_id"), Name = Str(x, "name"), Logo = Str(x, "stream_icon"),
            CategoryId = Str(x, "category_id"), Num = Int(x, "num"), EpgId = Str(x, "epg_channel_id")
        }).Where(c => c.Id != "").ToList());
        mem["live"] = list;
        return list;
    }

    public async Task<List<Vod>> Vods(bool series, bool fresh = false)
    {
        var key = series ? "series" : "vod";
        if (!fresh && mem.TryGetValue(key, out var m)) return (List<Vod>)m;
        var s = await Api(series ? "get_series" : "get_vod_streams", fresh);
        var list = await Task.Run(() => Arr(s).Select(x => new Vod
        {
            Id = series ? Str(x, "series_id") : Str(x, "stream_id"),
            Name = Str(x, "name"),
            Icon = series ? Str(x, "cover") : Str(x, "stream_icon"),
            CategoryId = Str(x, "category_id"),
            Ext = series ? "" : (Str(x, "container_extension") is { Length: > 0 } e ? e : "mp4"),
            Rating = Str(x, "rating"),
            Added = series ? Long(x, "last_modified") : Long(x, "added"),
            Series = series,
            Year = series ? Str(x, "releaseDate") is { Length: >= 4 } rd ? rd[..4] : Str(x, "year") : Str(x, "year"),
            Plot = Str(x, "plot"),
            TmdbId = Str(x, "tmdb") is { Length: > 0 } t ? t : Str(x, "tmdb_id"),
        }).Where(v => v.Id != "").ToList());
        mem[key] = list;
        return list;
    }

    public async Task<JsonNode> VodInfo(string id)
    {
        var s = await Api("get_vod_info", false, "&vod_id=" + id);
        return JsonNode.Parse(s);
    }

    public async Task<(JsonNode info, SortedDictionary<int, List<Episode>> seasons)> SeriesInfo(string id)
    {
        var s = await Api("get_series_info", false, "&series_id=" + id);
        var n = JsonNode.Parse(s);
        var seasons = new SortedDictionary<int, List<Episode>>();
        if (n?["episodes"] is JsonObject eps)
        {
            foreach (var kv in eps)
            {
                int.TryParse(kv.Key, out var sn);
                var list = new List<Episode>();
                if (kv.Value is JsonArray arr)
                    foreach (var e in arr)
                    {
                        if (e == null) continue;
                        var inf = e["info"];
                        int.TryParse(Str(inf, "duration_secs"), out var ds);
                        list.Add(new Episode
                        {
                            Id = Str(e, "id"), Season = sn, Num = Int(e, "episode_num"), Title = Str(e, "title"),
                            Ext = Str(e, "container_extension") is { Length: > 0 } x ? x : "mp4",
                            Image = Str(inf, "movie_image"), Plot = Str(inf, "plot"), DurationSecs = ds,
                        });
                    }
                seasons[sn] = list.OrderBy(e => e.Num).ToList();
            }
        }
        return (n?["info"], seasons);
    }

    /// <summary>دليل مختصر للقناة (الحين واللي بعده)</summary>
    public async Task<List<(DateTime start, DateTime end, string title)>> ShortEpg(string streamId, int limit = 6)
    {
        var list = new List<(DateTime, DateTime, string)>();
        try
        {
            var s = await GetApi("get_short_epg", $"&stream_id={streamId}&limit={limit}");
            var n = JsonNode.Parse(s)?["epg_listings"] as JsonArray;
            if (n == null) return list;
            foreach (var e in n)
            {
                var title = Str(e, "title");
                try { title = System.Text.Encoding.UTF8.GetString(Convert.FromBase64String(title)); } catch { }
                var st = DateTimeOffset.FromUnixTimeSeconds(Long(e, "start_timestamp")).LocalDateTime;
                var en = DateTimeOffset.FromUnixTimeSeconds(Long(e, "stop_timestamp")).LocalDateTime;
                list.Add((st, en, title));
            }
        }
        catch { }
        return list;
    }

    /// <summary>XMLTV guide of the subscription itself (one request, used only when the user enables it)</summary>
    public string XmltvUrl => $"{baseUrl}/xmltv.php?username={Uri.EscapeDataString(Acc.Username)}&password={Uri.EscapeDataString(Acc.Password)}";

    public string LiveUrl(string id) => $"{baseUrl}/live/{up}/{id}.ts";
    public string VodUrl(string id, string ext) => $"{baseUrl}/movie/{up}/{id}.{(string.IsNullOrEmpty(ext) ? "mp4" : ext)}";
    public string EpisodeUrl(string id, string ext) => $"{baseUrl}/series/{up}/{id}.{(string.IsNullOrEmpty(ext) ? "mp4" : ext)}";
}

/// <summary>The server rejected the username/password or the subscription. Never retried, never failed over.</summary>
public class AuthException : Exception
{
    public AuthException() : base(Loc.T("The server rejected the username or password, or the subscription is not active.")) { }
}

/// <summary>
/// Every API request goes through here: at most 2 at a time with a small gap, and a global pause when the server
/// answers 429 (Retry-After). Some providers ban accounts that send bursts.
/// </summary>
public static class RequestGate
{
    static readonly SemaphoreSlim sem = new(2, 2);
    static DateTime notBefore = DateTime.MinValue;
    public static async Task Enter(CancellationToken ct)
    {
        await sem.WaitAsync(ct);
        var wait = notBefore - DateTime.UtcNow;
        if (wait > TimeSpan.Zero) { try { await Task.Delay(wait, ct); } catch { sem.Release(); throw; } }
    }
    public static void Leave() { notBefore = DateTime.UtcNow.AddMilliseconds(120); sem.Release(); }
    public static void Backoff(TimeSpan t) { var until = DateTime.UtcNow + (t > TimeSpan.FromMinutes(2) ? TimeSpan.FromMinutes(2) : t); if (until > notBefore) notBefore = until; }
}
