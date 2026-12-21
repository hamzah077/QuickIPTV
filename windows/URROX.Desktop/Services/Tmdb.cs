using System.Collections.Concurrent;
using System.Net.Http;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;

namespace Urrox.Services;

/// <summary>
/// الصور والشعارات والطاقم والإعلانات من TMDB (نفس مفتاح ومنطق الأندرويد): البوستر بدون كتابة، الخلفية العريضة، شعار الاسم.
/// كل نتيجة تنحفظ بالجهاز (طلب واحد لكل عمل). "" = ما فيه.
/// </summary>
public static class Tmdb
{
    const string Key = "599a510a95f29db82d61797ac9b73b16";
    const string Base = "https://api.themoviedb.org/3";
    static readonly HttpClient http = new() { Timeout = TimeSpan.FromSeconds(10) };
    static readonly ConcurrentDictionary<string, string> cache = new();
    static readonly string CacheFile = Path.Combine(Store.Dir, "tmdb.json");
    static int dirty;

    public record Person(string Name, string Role, string Photo);
    public record Ep(string Still, string Overview, string Name, int Runtime);

    public static void Load()
    {
        try
        {
            if (File.Exists(CacheFile))
                foreach (var kv in JsonSerializer.Deserialize<Dictionary<string, string>>(File.ReadAllText(CacheFile)) ?? new())
                    if (!kv.Key.StartsWith("yt2:") && !kv.Key.StartsWith("yt:")) cache[kv.Key] = kv.Value;   // earlier (iOS-logic) trailer picks are dropped
            if (!cache.ContainsKey("idfix:v1"))
            {
                // titles that were "not found" with the old, weaker name cleaning get another chance (once)
                foreach (var key in cache.Where(kv => kv.Key.StartsWith("id:") && kv.Value == "0").Select(kv => kv.Key).ToList())
                {
                    var suffix = key[3..];
                    foreach (var dep in cache.Keys.Where(d => d.EndsWith(":" + suffix) || d == key).ToList()) cache.TryRemove(dep, out _);
                }
                Put("idfix:v1", "1");
            }
        }
        catch { }
    }

    public static void Flush()
    {
        if (Interlocked.Exchange(ref dirty, 0) == 0) return;
        try { File.WriteAllText(CacheFile, JsonSerializer.Serialize(cache.ToDictionary(k => k.Key, v => v.Value))); } catch { }
    }

    static void Put(string k, string v) { cache[k] = v; Interlocked.Exchange(ref dirty, 1); }
    static string VK(string id, bool series) => (series ? "series:" : "movie:") + id;

    static async Task<JsonNode> Get(string path, Dictionary<string, string> q = null, string lang = "en-US")
    {
        try
        {
            var qs = new Dictionary<string, string> { ["api_key"] = Key, ["language"] = lang };
            if (q != null) foreach (var kv in q) qs[kv.Key] = kv.Value;
            var url = Base + path + "?" + string.Join("&", qs.Select(kv => kv.Key + "=" + Uri.EscapeDataString(kv.Value)));
            using var r = await http.GetAsync(url);
            if (!r.IsSuccessStatusCode) return null;
            return JsonNode.Parse(await r.Content.ReadAsStringAsync());
        }
        catch { return null; }
    }

    public static string Cached(string kind, string id, bool series) => cache.TryGetValue(kind + ":" + VK(id, series), out var v) ? v : null;

    /// <summary>رقم العمل بـ TMDB: من السيرفر، غير كذا بحث بالاسم والسنة. 0 = ما لقى، null = النت فشل</summary>
    static async Task<int?> TmdbId(string id, bool series, string name, string serverTmdb = null)
    {
        var k = "id:" + VK(id, series);
        if (cache.TryGetValue(k, out var c) && int.TryParse(c, out var ci) && ci > 0) return ci;
        if (int.TryParse(serverTmdb, out var st) && st > 0) { Put(k, st.ToString()); return st; }
        if (c != null) return int.TryParse(c, out var z) ? z : 0;
        var (n, year) = Clean(name);
        if (n.Length == 0) return 0;
        var kind = series ? "tv" : "movie";
        var res = await Get("/search/" + kind, new() { ["query"] = n });
        if (res == null) return null;
        var list = (res["results"] as JsonArray)?.Where(x => x != null).ToList() ?? new();
        if (list.Count == 0)
        {
            var cut = Regex.Split(n, @"\s[-–—:]\s|:\s")[0].Trim();
            if (cut.Length >= 3 && cut != n)
            {
                var res2 = await Get("/search/" + kind, new() { ["query"] = cut });
                if (res2 == null) return null;
                list = (res2["results"] as JsonArray)?.Where(x => x != null).ToList() ?? new();
                n = cut;
            }
        }
        string dateKey = series ? "first_air_date" : "release_date";
        string titleKey = series ? "name" : "title";
        string origKey = series ? "original_name" : "original_title";
        static string Norm(string s) => new string((s ?? "").ToLowerInvariant().Where(char.IsLetterOrDigit).ToArray());
        var nn = Norm(n);
        JsonNode best = null;
        if (year != null) best = list.FirstOrDefault(x => (x[dateKey]?.ToString() ?? "").StartsWith(year) &&
            (Norm(x[titleKey]?.ToString()) == nn || Norm(x[origKey]?.ToString()) == nn))
            ?? list.FirstOrDefault(x => (x[dateKey]?.ToString() ?? "").StartsWith(year));
        best ??= list.FirstOrDefault(x => Norm(x[titleKey]?.ToString()) == nn || Norm(x[origKey]?.ToString()) == nn) ?? list.FirstOrDefault();
        int r = 0;
        try { r = best?["id"]?.GetValue<int>() ?? 0; } catch { }
        Put(k, r.ToString());
        return r;
    }

    static string FilePath(JsonNode x) => x?["file_path"]?.ToString() ?? "";
    static double Vote(JsonNode x) { try { return x?["vote_average"]?.GetValue<double>() ?? 0; } catch { return 0; } }
    static bool NoLang(JsonNode x) => x?["iso_639_1"] == null;

    /// <summary>بوستر بدون كتابة (أو الرئيسي)</summary>
    public static async Task<string> Poster(string id, bool series, string name, string serverTmdb = null)
    {
        var k = "poster:" + VK(id, series);
        if (cache.TryGetValue(k, out var c)) return c;
        var tm = await TmdbId(id, series, name, serverTmdb);
        if (tm == null) return null;
        if (tm <= 0) { Put(k, ""); return ""; }
        var kind = series ? "tv" : "movie";
        var o = await Get($"/{kind}/{tm}/images", new() { ["include_image_language"] = "null,en" });
        var path = (o?["posters"] as JsonArray)?.Where(x => NoLang(x) && FilePath(x).StartsWith("/")).OrderByDescending(Vote).Select(FilePath).FirstOrDefault();
        if (path == null) path = (await Get($"/{kind}/{tm}"))?["poster_path"]?.ToString();
        var url = path != null && path.StartsWith("/") ? "https://image.tmdb.org/t/p/w780" + path : "";
        Put(k, url);
        return url;
    }

    /// <summary>خلفية عريضة بدون كتابة</summary>
    public static async Task<string> Backdrop(string id, bool series, string name, string serverTmdb = null)
    {
        var k = "bd:" + VK(id, series);
        if (cache.TryGetValue(k, out var c)) return c;
        var tm = await TmdbId(id, series, name, serverTmdb);
        if (tm == null) return null;
        if (tm <= 0) { Put(k, ""); return ""; }
        var kind = series ? "tv" : "movie";
        var o = await Get($"/{kind}/{tm}/images", new() { ["include_image_language"] = "null" });
        if (o == null) return null;
        // cinematic landscape only (16:9 or wider), then the sharpest of the best-voted
        static double Ar(JsonNode x) { try { return x["aspect_ratio"]?.GetValue<double>() ?? 0; } catch { return 0; } }
        static int Wd(JsonNode x) { try { return x["width"]?.GetValue<int>() ?? 0; } catch { return 0; } }
        var path = (o["backdrops"] as JsonArray)?.Where(x => NoLang(x) && FilePath(x).StartsWith("/") && Ar(x) >= 1.7 && Wd(x) >= 1280)
            .OrderByDescending(x => Wd(x) >= 1920 ? 1 : 0).ThenByDescending(Vote).Select(FilePath).FirstOrDefault();
        var url = path != null ? "https://image.tmdb.org/t/p/w1280" + path : "";
        Put(k, url);
        return url;
    }

    /// <summary>شعار اسم العمل (صورة شفافة): إنجليزي ← بدون لغة ← عربي</summary>
    public static async Task<string> Logo(string id, bool series, string name, string serverTmdb = null)
    {
        var k = "logo:" + VK(id, series);
        if (cache.TryGetValue(k, out var c)) return c;
        var tm = await TmdbId(id, series, name, serverTmdb);
        if (tm == null) return null;
        if (tm <= 0) { Put(k, ""); return ""; }
        var kind = series ? "tv" : "movie";
        var o = await Get($"/{kind}/{tm}/images", new() { ["include_image_language"] = "en,ar,null" });
        if (o == null) return null;
        static int Rank(JsonNode l) => (l?["iso_639_1"]?.ToString()) switch { "en" => 0, null => 1, "ar" => 2, _ => 3 };
        var pick = (o["logos"] as JsonArray)?.Where(x => FilePath(x).StartsWith("/")).OrderBy(Rank).ThenByDescending(Vote).FirstOrDefault();
        var url = pick != null ? "https://image.tmdb.org/t/p/w500" + FilePath(pick).Replace(".svg", ".png") : "";
        Put(k, url);
        return url;
    }

    /// <summary>القصة بالعربي لو موجودة</summary>
    public static async Task<string> Overview(string id, bool series, string name)
    {
        var k = "ov:" + VK(id, series);
        if (cache.TryGetValue(k, out var c)) return c;
        var tm = await TmdbId(id, series, name);
        if (tm == null || tm <= 0) return null;
        var o = await Get($"/{(series ? "tv" : "movie")}/{tm}", null, "ar");
        var s = o?["overview"]?.ToString() ?? "";
        if (s.Length == 0) s = (await Get($"/{(series ? "tv" : "movie")}/{tm}"))?["overview"]?.ToString() ?? "";
        Put(k, s);
        return s;
    }

    // ───────── landscape-only teasers/trailers (Windows)
    //
    // The inherited iOS rule picked the first official teaser/trailer on TMDB, which can be a vertical clip (YouTube Short, 9:16, or a square cut).
    // Windows now accepts a video only after it passed every check below, and keeps its own cache namespace ("wl1:") so earlier
    // selections ("yt2:", shared with iOS logic) can never come back. A video whose shape can't be confirmed is NOT used.
    //   1. metadata: official Teaser/Trailer on YouTube, and the title doesn't announce a Short / vertical / reel
    //   2. YouTube's own classification: /shorts/<id> answers 200 only for a Short (a normal video redirects to /watch)
    //   3. the thumbnail itself: a portrait or square picture shows up as black pillars left and right of a centred image
    // Nothing here touches the IPTV server.

    static readonly HttpClient probe = new(new HttpClientHandler { AllowAutoRedirect = false }) { Timeout = TimeSpan.FromSeconds(8) };
    static readonly Regex VerticalName = new(@"#shorts?\b|youtube\s+shorts?|\(vertical\)|vertical\s+(video|trailer|teaser)|\bportrait\s+(video|version)|\btiktok\b|\b9\s*[:x]\s*16\b", RegexOptions.IgnoreCase);

    /// <summary>true = confirmed landscape, false = confirmed vertical/square, null = couldn't tell (not used, not cached)</summary>
    static async Task<bool?> IsLandscape(string yt)
    {
        try
        {
            using (var req = new HttpRequestMessage(HttpMethod.Head, "https://www.youtube.com/shorts/" + Uri.EscapeDataString(yt)))
            using (var r = await probe.SendAsync(req))
            {
                var code = (int)r.StatusCode;
                if (code == 200) return false;                      // YouTube serves the Shorts page → vertical
                if (code < 300 || code >= 400) return null;          // blocked / error: can't confirm
            }
            using var img = await probe.GetAsync($"https://i.ytimg.com/vi/{Uri.EscapeDataString(yt)}/hqdefault.jpg");
            if (!img.IsSuccessStatusCode) return null;
            var bytes = await img.Content.ReadAsByteArrayAsync();
            return !HasPillars(bytes);
        }
        catch { return null; }
    }

    /// <summary>Portrait/square video in a 16:9 thumbnail = near-black bars left and right of a lit centre</summary>
    static bool HasPillars(byte[] jpeg)
    {
        try
        {
            using var ms = new MemoryStream(jpeg);
            var dec = System.Windows.Media.Imaging.BitmapDecoder.Create(ms, System.Windows.Media.Imaging.BitmapCreateOptions.None, System.Windows.Media.Imaging.BitmapCacheOption.OnLoad);
            var fr = new System.Windows.Media.Imaging.FormatConvertedBitmap(dec.Frames[0], System.Windows.Media.PixelFormats.Gray8, null, 0);
            int w = fr.PixelWidth, h = fr.PixelHeight;
            // hqdefault is 4:3 with its own bars; use the middle band so those are ignored
            int y0 = h / 4, y1 = h * 3 / 4, hh = y1 - y0;
            var px = new byte[w * hh];
            fr.CopyPixels(new System.Windows.Int32Rect(0, y0, w, hh), px, w, 0);
            double Avg(int x0, int x1) { long sum = 0; int mx = 0; for (int y = 0; y < hh; y++) for (int x = x0; x < x1; x++) { var v = px[y * w + x]; sum += v; if (v > mx) mx = v; } return mx > 40 ? 255 : (double)sum / ((x1 - x0) * hh); }
            // a 16:9 picture inside a 4:3 frame leaves bars top/bottom only; vertical or square content leaves the outer ~12% each side black
            var left = Avg(0, (int)(w * 0.12)); var right = Avg((int)(w * 0.88), w); var mid = Avg((int)(w * 0.35), (int)(w * 0.65));
            return left < 5 && right < 5 && mid > 14;
        }
        catch { return false; }
    }

    /// <summary>YouTube ids of official landscape teasers (first) then trailers, verified. Empty = keep the backdrop artwork.</summary>
    public static async Task<List<string>> Trailers(string id, bool series, string name, string serverTmdb = null)
    {
        var k = "wl1:" + VK(id, series);
        if (cache.TryGetValue(k, out var c)) return c.Length == 0 ? new() : c.Split(',').ToList();
        var tm = await TmdbId(id, series, name, serverTmdb);
        if (tm == null) return new();
        if (tm <= 0) { Put(k, ""); return new(); }
        var o = await Get($"/{(series ? "tv" : "movie")}/{tm}/videos", new() { ["include_video_language"] = "en,ar,null" });
        if (o == null) return new();
        static int Rank(JsonNode v)
        {
            bool off = false; try { off = v["official"]?.GetValue<bool>() ?? false; } catch { }
            if (!off) return 9;
            return (v["type"]?.ToString()) switch { "Teaser" => 0, "Trailer" => 1, _ => 9 };   // Shorts / clips / featurettes are never candidates
        }
        var cand = (o["results"] as JsonArray)?.Where(v => v?["site"]?.ToString() == "YouTube" && Rank(v) < 9 && !VerticalName.IsMatch(v["name"]?.ToString() ?? ""))
            .OrderBy(Rank).ThenByDescending(v => { try { return v["size"]?.GetValue<int>() ?? 0; } catch { return 0; } })
            .Select(v => v["key"]?.ToString()).Where(x => !string.IsNullOrEmpty(x)).Distinct().Take(4).ToList() ?? new();
        var ok = new List<string>(); bool unsure = false;
        foreach (var yt in cand)
        {
            var l = await IsLandscape(yt);
            if (l == true) { ok.Add(yt); if (ok.Count >= 2) break; }
            else if (l == null) unsure = true;
        }
        if (ok.Count > 0 || !unsure) Put(k, string.Join(",", ok));   // "" is a real answer only when every candidate was judged
        return ok;
    }

    /// <summary>الطاقم: المخرج أول وبعده الممثلين بصورهم</summary>
    public static async Task<List<Person>> Credits(string id, bool series, string name)
    {
        var tm = await TmdbId(id, series, name);
        if (tm == null || tm <= 0) return new();
        var o = await Get(series ? $"/tv/{tm}/aggregate_credits" : $"/movie/{tm}/credits");
        if (o == null) return new();
        static string Photo(JsonNode p) { var s = p?["profile_path"]?.ToString() ?? ""; return s.StartsWith("/") ? "https://image.tmdb.org/t/p/w185" + s : ""; }
        var outp = new List<Person>();
        if (o["crew"] is JsonArray crew)
            foreach (var c in crew)
            {
                if (c?["job"]?.ToString() == "Director" && outp.All(p => p.Name != c["name"]?.ToString()))
                    outp.Add(new Person(c["name"]?.ToString() ?? "", Loc.T("Director"), Photo(c)));
                if (outp.Count >= 2) break;
            }
        if (o["cast"] is JsonArray cast)
            foreach (var c in cast.Take(20))
            {
                var role = c?["character"]?.ToString();
                if (string.IsNullOrEmpty(role)) role = (c?["roles"] as JsonArray)?.FirstOrDefault()?["character"]?.ToString();
                outp.Add(new Person(c?["name"]?.ToString() ?? "", string.IsNullOrEmpty(role) ? Loc.T("Cast") : role, Photo(c)));
            }
        return outp;
    }

    /// <summary>حلقات موسم من TMDB: صورة اللقطة والوصف (عربي لو موجود) والاسم والمدة</summary>
    public static async Task<Dictionary<int, Ep>> Season(string id, string name, int n)
    {
        var res = new Dictionary<int, Ep>();
        var tm = await TmdbId(id, true, name);
        if (tm == null || tm <= 0) return res;
        var ar = await Get($"/tv/{tm}/season/{n}", null, "ar");
        var en = await Get($"/tv/{tm}/season/{n}");
        var arMap = new Dictionary<int, JsonNode>();
        if (ar?["episodes"] is JsonArray aa) foreach (var x in aa) { try { arMap[x["episode_number"].GetValue<int>()] = x; } catch { } }
        if ((en ?? ar)?["episodes"] is not JsonArray src) return res;
        foreach (var x in src)
        {
            int num; try { num = x["episode_number"].GetValue<int>(); } catch { continue; }
            var ov = arMap.TryGetValue(num, out var a) ? a?["overview"]?.ToString() : null;
            if (string.IsNullOrWhiteSpace(ov)) ov = x["overview"]?.ToString() ?? "";
            var still = x["still_path"]?.ToString() ?? "";
            int rt = 0; try { rt = x["runtime"]?.GetValue<int>() ?? 0; } catch { }
            res[num] = new Ep(still.StartsWith("/") ? "https://image.tmdb.org/t/p/w500" + still : "", ov, x["name"]?.ToString() ?? "", rt);
        }
        return res;
    }

    public record Meta(string Overview, List<string> Genres, int Runtime, double Vote, string Year, int CollectionId, string CollectionName, string Tagline, string Title = "");

    /// <summary>Overview, genres, runtime, rating, year and collection in the app language (English falls back to Arabic and back). One request, cached.</summary>
    public static async Task<Meta> Details(string id, bool series, string name, string serverTmdb = null)
    {
        var lang = Loc.Arabic ? "ar" : "en-US";
        var k = "meta2:" + lang + ":" + VK(id, series);
        if (cache.TryGetValue(k, out var c)) return c.Length == 0 ? null : JsonSerializer.Deserialize<Meta>(c);
        var tm = await TmdbId(id, series, name, serverTmdb);
        if (tm == null) return null;
        if (tm <= 0) { Put(k, ""); return null; }
        var kind = series ? "tv" : "movie";
        var o = await Get($"/{kind}/{tm}", null, lang);
        if (o == null) return null;
        var ov = o["overview"]?.ToString() ?? "";
        if (ov.Length == 0) ov = (await Get($"/{kind}/{tm}", null, Loc.Arabic ? "en-US" : "ar"))?["overview"]?.ToString() ?? "";
        var genres = (o["genres"] as JsonArray)?.Select(g => g?["name"]?.ToString()).Where(g => !string.IsNullOrEmpty(g)).Take(3).ToList() ?? new();
        int rt = 0;
        try { rt = series ? ((o["episode_run_time"] as JsonArray)?.FirstOrDefault()?.GetValue<int>() ?? 0) : (o["runtime"]?.GetValue<int>() ?? 0); } catch { }
        double vote = 0; try { vote = o["vote_average"]?.GetValue<double>() ?? 0; } catch { }
        var date = o[series ? "first_air_date" : "release_date"]?.ToString() ?? "";
        int col = 0; string colName = "";
        try { col = o["belongs_to_collection"]?["id"]?.GetValue<int>() ?? 0; colName = o["belongs_to_collection"]?["name"]?.ToString() ?? ""; } catch { }
        var m = new Meta(ov, genres, rt, vote, date.Length >= 4 ? date[..4] : "", col, colName, o["tagline"]?.ToString() ?? "", o[series ? "name" : "title"]?.ToString() ?? "");
        Put(k, JsonSerializer.Serialize(m));
        return m;
    }

    /// <summary>Titles and years of a TMDB collection's parts (to match against the library — nothing is invented)</summary>
    public static async Task<List<(string title, string year)>> CollectionParts(int collectionId)
    {
        var k = "col:" + collectionId;
        if (cache.TryGetValue(k, out var c)) return c.Length == 0 ? new() : JsonSerializer.Deserialize<List<string[]>>(c).Select(a => (a[0], a[1])).ToList();
        var o = await Get($"/collection/{collectionId}");
        if (o == null) return new();
        var parts = (o["parts"] as JsonArray)?.Select(p => new[] { p?["title"]?.ToString() ?? "", ((p?["release_date"]?.ToString() ?? "") + "    ")[..4].Trim() })
            .Where(a => a[0].Length > 0).OrderBy(a => a[1]).ToList() ?? new();
        Put(k, JsonSerializer.Serialize(parts));
        return parts.Select(a => (a[0], a[1])).ToList();
    }

    /// <summary>Official TMDB title in the app language, only if it is already cached ("" = not yet / none)</summary>
    public static string Official(string id, bool series)
    {
        var k = "meta2:" + (Loc.Arabic ? "ar" : "en-US") + ":" + VK(id, series);
        if (!cache.TryGetValue(k, out var c) || c.Length == 0) return "";
        try { return JsonSerializer.Deserialize<Meta>(c)?.Title?.Trim() ?? ""; } catch { return ""; }
    }

    /// <summary>The name to show: the official TMDB title when known, else the server name cleaned of tags/quality/year</summary>
    public static string Display(Vod v)
    {
        var o = Official(v.Id, v.Series);
        if (o.Length > 0) return o;
        var n = Clean(v.Name).name;
        return n.Length > 0 ? n : v.Name;
    }

    /// <summary>"4K | The Runner - مترجم (2026)" → ("The Runner", "2026")</summary>
    public static (string name, string year) Clean(string raw)
    {
        var s = raw ?? "";
        // dotted release names: "The.Runner.2026.1080p" → words
        if (!s.Trim().Contains(' ') && Regex.Matches(s, @"\.").Count >= 2) s = s.Replace('.', ' ');
        var m = Regex.Match(s, @"[(\[]\s*((?:19|20)\d{2})\s*[)\]]");
        string year = m.Success ? m.Groups[1].Value : Regex.Matches(s, @"(?<![0-9])(19|20)\d{2}(?![0-9])").LastOrDefault()?.Value;
        if (year != null) s = s.Replace(year, " ");
        s = Regex.Replace(s, @"[(\[{][^)\]}]*[)\]}]", " ");
        if (Regex.IsMatch(s, "[A-Za-z]{2,}")) s = Regex.Replace(s, @"[؀-ۿ]+", " ");
        s = Regex.Replace(s, "(مترجم|مدبلج|مترجمة|مدبلجة|كامل|حصري|بجودة|عالية|فيلم|مسلسل)", " ");
        s = Regex.Replace(s, @"(?i)^\s*[a-z]{2,3}\s*[:|]\s*", "");
        // provider / language tags in front: "AR - Title", "NF | Title", "NETFLIX: Title" (known tags only, so real titles such as "IT" are untouched)
        s = Regex.Replace(s, @"^\s*(?:AR|EN|FR|TR|HI|KR|ES|DE|NF|AMZN|DSNP|HBO|OSN|MBC|SHAHID|NETFLIX|DISNEY\+?|APPLE|ARABIC|ENGLISH|TURKISH|KOREAN|HINDI)\s*[-–—:|]+\s+", "");
        // "Season 2" / "الموسم 2" trailing the series name
        s = Regex.Replace(s, @"(?i)\s*[-–—:]?\s*(season|الموسم)\s*\d+\s*$", "");
        s = Regex.Replace(s, @"(?i)(?<![a-z0-9])(4k|8k|uhd|fhd|hd|sd|hq|hdr|hdr10|dv|sdr|3d|2d|imax|1080p?|720p?|480p?|2160p?|hevc|h\.?26[45]|x26[45]|web-?dl|webrip|bluray|brrip|dvdrip|multi|vip|dolby|atmos|extended|remastered|uncut|s\d{1,2}(e\d{1,3})?)(?![a-z0-9])", " ");
        s = Regex.Replace(s, @"[|_•·~+*#/\\]+", " ");
        s = Regex.Replace(s, @"\s[-–—:.]+\s|\s[-–—:.]+$|^[-–—:.]+\s", " ");
        s = Regex.Replace(s, @"\s+", " ").Trim(' ', '-', '–', '—', ':', '.', ',');
        return (s, year);
    }
}
