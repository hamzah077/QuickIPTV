using System.IO.Compression;
using System.Net.Http;
using System.Text.RegularExpressions;
using System.Xml;

namespace Urrox.Services;

/// <summary>
/// Program guide from XMLTV (.xml or .xml.gz): guide URLs added in Settings and, if enabled, the subscription's own
/// xmltv.php. Downloaded at most every 12 hours (cached on disk), parsed off the UI thread, matched to channels by
/// epg id, else by a normalized name (quality tags, country prefixes and punctuation ignored — same idea as Android/iOS).
/// No per-channel requests: nothing is fetched while browsing.
/// </summary>
public static class Guide
{
    public record Prog(DateTime Start, DateTime End, string Title, string Desc);

    static readonly HttpClient http = new(new HttpClientHandler { AutomaticDecompression = System.Net.DecompressionMethods.All }) { Timeout = TimeSpan.FromMinutes(3) };
    static Dictionary<string, List<Prog>> byId = new(StringComparer.OrdinalIgnoreCase);
    static Dictionary<string, string> nameToId = new();
    static Task loading;
    public static string Status { get; private set; } = "";
    public static bool Busy => loading is { IsCompleted: false };
    public static event Action Loaded;
    public static int ChannelCount => byId.Count;
    public static int ProgramCount => byId.Values.Sum(l => l.Count);

    static string Dir { get { var d = Path.Combine(Store.Dir, "epg"); Directory.CreateDirectory(d); return d; } }

    static List<string> Sources()
    {
        var list = Store.Data.EpgUrls.Where(u => !string.IsNullOrWhiteSpace(u)).ToList();
        if (Store.Data.EpgFromServer && Catalog.Api != null) list.Add(Catalog.Api.XmltvUrl);
        return list;
    }

    public static Task Load(bool force = false) => loading = loading is { IsCompleted: false } ? loading : Task.Run(() => LoadCore(force));

    static async Task LoadCore(bool force)
    {
        var srcs = Sources();
        if (srcs.Count == 0) { byId = new(StringComparer.OrdinalIgnoreCase); nameToId = new(); Status = ""; Raise(); return; }
        var ids = new Dictionary<string, List<Prog>>(StringComparer.OrdinalIgnoreCase);
        var names = new Dictionary<string, string>();
        var from = DateTime.Now.AddHours(-6); var to = DateTime.Now.AddHours(36);
        foreach (var u in srcs)
        {
            try
            {
                var f = Path.Combine(Dir, Convert.ToHexString(System.Security.Cryptography.SHA1.HashData(System.Text.Encoding.UTF8.GetBytes(u))) + ".xml");
                if (force || !File.Exists(f) || DateTime.Now - File.GetLastWriteTime(f) > TimeSpan.FromHours(12))
                {
                    using var r = await http.GetAsync(u, HttpCompletionOption.ResponseHeadersRead);
                    r.EnsureSuccessStatusCode();
                    await using var s = await r.Content.ReadAsStreamAsync();
                    await using var o = File.Create(f + ".tmp");
                    await s.CopyToAsync(o);
                    o.Close();
                    File.Move(f + ".tmp", f, true);
                }
                Parse(f, ids, names, from, to);
            }
            catch (Exception e) { Diag.Error("epg", e); }
        }
        foreach (var l in ids.Values) l.Sort((a, b) => a.Start.CompareTo(b.Start));
        byId = ids; nameToId = names;
        Status = Loc.F("{0} channels, {1} programs", ids.Count, ids.Values.Sum(l => l.Count));
        Raise();
    }

    static void Raise() { var a = Loaded; if (a != null) System.Windows.Application.Current?.Dispatcher.BeginInvoke(a); }

    static void Parse(string file, Dictionary<string, List<Prog>> ids, Dictionary<string, string> names, DateTime from, DateTime to)
    {
        using var fs = File.OpenRead(file);
        Stream s = fs;
        var head = new byte[2];
        if (fs.Read(head, 0, 2) == 2 && head[0] == 0x1F && head[1] == 0x8B) { fs.Position = 0; s = new GZipStream(fs, CompressionMode.Decompress); }
        else fs.Position = 0;
        using var x = XmlReader.Create(s, new XmlReaderSettings { DtdProcessing = DtdProcessing.Ignore, IgnoreWhitespace = true, IgnoreComments = true });
        while (x.Read())
        {
            if (x.NodeType != XmlNodeType.Element) continue;
            if (x.Name == "channel")
            {
                var id = x.GetAttribute("id") ?? "";
                using var sub = x.ReadSubtree();
                while (sub.Read())
                    if (sub.NodeType == XmlNodeType.Element && sub.Name == "display-name")
                    {
                        var n = Key(sub.ReadElementContentAsString());
                        if (n.Length > 0) names.TryAdd(n, id);
                    }
            }
            else if (x.Name == "programme")
            {
                var ch = x.GetAttribute("channel") ?? "";
                var st = Time(x.GetAttribute("start")); var en = Time(x.GetAttribute("stop"));
                if (en < from || st > to) { x.Skip(); continue; }
                string title = "", desc = "";
                using (var sub = x.ReadSubtree())
                    while (sub.Read())
                    {
                        if (sub.NodeType != XmlNodeType.Element) continue;
                        if (sub.Name == "title" && title.Length == 0) title = sub.ReadElementContentAsString();
                        else if (sub.Name == "desc" && desc.Length == 0) desc = sub.ReadElementContentAsString();
                    }
                if (!ids.TryGetValue(ch, out var list)) ids[ch] = list = new();
                list.Add(new Prog(st, en, title, desc));
            }
        }
    }

    static DateTime Time(string s)
    {
        // "20261216180000 +0300"
        if (string.IsNullOrEmpty(s) || s.Length < 14) return DateTime.MinValue;
        if (!DateTime.TryParseExact(s[..14], "yyyyMMddHHmmss", null, System.Globalization.DateTimeStyles.None, out var t)) return DateTime.MinValue;
        var tz = s.Length >= 20 ? s[15..].Trim() : "+0000";
        if (tz.Length == 5 && int.TryParse(tz[1..3], out var hh) && int.TryParse(tz[3..5], out var mm))
        {
            var off = new TimeSpan(hh, mm, 0) * (tz[0] == '-' ? -1 : 1);
            return new DateTimeOffset(t, off).LocalDateTime;
        }
        return DateTime.SpecifyKind(t, DateTimeKind.Utc).ToLocalTime();
    }

    static readonly Regex quality = new(@"(?i)\b(fhd|uhd|hd|sd|4k|8k|hevc|h265|1080p?|720p?|backup|raw|vip|\+)\b");
    static readonly Regex prefix = new(@"^\s*[A-Za-z]{2,4}\s*[:|]\s*");

    /// <summary>"AR: MBC 1 HD" → "mbc1"; "Sports" ≈ "Sport"</summary>
    public static string Key(string name)
    {
        var n = prefix.Replace(name ?? "", "");
        n = quality.Replace(n, " ");
        n = SearchNorm.Norm(n).Replace(" ", "");
        n = n.Replace("sports", "sport");
        return n;
    }

    static List<Prog> For(Channel c)
    {
        if (c == null || byId.Count == 0) return null;
        if (!string.IsNullOrEmpty(c.EpgId) && byId.TryGetValue(c.EpgId, out var l)) return l;
        return nameToId.TryGetValue(Key(c.Name), out var id) && byId.TryGetValue(id, out var l2) ? l2 : null;
    }

    public static (DateTime s, DateTime e, string t)? Now(Channel c)
    {
        var l = For(c); if (l == null) return null;
        var now = DateTime.Now;
        var p = l.FirstOrDefault(x => x.Start <= now && x.End > now);
        return p == null ? null : (p.Start, p.End, p.Title);
    }

    public static List<Prog> Programs(Channel c, DateTime from, DateTime to) =>
        For(c)?.Where(p => p.End > from && p.Start < to).ToList() ?? new();
}
