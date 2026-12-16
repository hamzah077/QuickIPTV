using System.Net.Http;
using System.Text.Json;

namespace Urrox.Services;

/// <summary>عنصر تحميل (فيلم أو حلقة) — ينحفظ بملف downloads.json</summary>
public class DownloadItem
{
    public string Key { get; set; } = "";        // movie:123 | ep:456 (نفس مفتاح السجل: التقدم مشترك)
    public string Type { get; set; } = "";       // movie | episode
    public string Title { get; set; } = "";
    public string Sub { get; set; } = "";
    public string Image { get; set; } = "";
    public string Url { get; set; } = "";
    public string File { get; set; } = "";
    public string SeriesId { get; set; } = "";
    public int Season { get; set; }
    public int Ep { get; set; }
    public long Size { get; set; }
    public long Got { get; set; }
    public string State { get; set; } = "queued"; // queued | running | paused | done | failed
    public string Error { get; set; } = "";
    public long Added { get; set; }
    [System.Text.Json.Serialization.JsonIgnore] public double Speed;     // بايت/ثانية
    [System.Text.Json.Serialization.JsonIgnore] public double Progress => Size > 0 ? Math.Clamp((double)Got / Size, 0, 1) : 0;
}

/// <summary>
/// التحميلات: وحدة وحدة بالترتيب (أغلب الاشتراكات تسمح باتصال واحد)، وتكمل من حيث وقفت لو انقطعت.
/// </summary>
public static class Downloads
{
    static readonly string listFile = Path.Combine(Store.Dir, "downloads.json");
    static readonly HttpClient http = new(new SocketsHttpHandler { ConnectTimeout = TimeSpan.FromSeconds(15) }) { Timeout = Timeout.InfiniteTimeSpan };
    public static List<DownloadItem> Items { get; private set; } = new();
    public static event Action Changed;
    static CancellationTokenSource cts;
    static DownloadItem running;
    static DateTime lastNotify;

    public static string Dir
    {
        get
        {
            var d = Store.Data.DownloadDir;
            if (string.IsNullOrWhiteSpace(d)) d = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.MyVideos), "URROX");
            try { Directory.CreateDirectory(d); } catch { }
            return d;
        }
    }

    static Downloads()
    {
        http.DefaultRequestHeaders.UserAgent.ParseAdd("URROX/1.0 (Windows)");
        try { if (System.IO.File.Exists(listFile)) Items = JsonSerializer.Deserialize<List<DownloadItem>>(System.IO.File.ReadAllText(listFile)) ?? new(); } catch { }
        foreach (var i in Items) if (i.State == "running") i.State = "queued";
    }

    static void Save()
    {
        try { System.IO.File.WriteAllText(listFile, JsonSerializer.Serialize(Items)); } catch { }
    }

    static void Notify(bool force = true)
    {
        if (!force && DateTime.Now - lastNotify < TimeSpan.FromMilliseconds(400)) return;
        lastNotify = DateTime.Now;
        var a = Changed;
        if (a != null) System.Windows.Application.Current?.Dispatcher.BeginInvoke(a);
    }

    public static DownloadItem Find(string key) => Items.FirstOrDefault(i => i.Key == key);

    /// <summary>الملف المحمل لو خالص (عشان التشغيل بدون نت)</summary>
    public static string LocalFile(string key)
    {
        var i = Find(key);
        return i != null && i.State == "done" && System.IO.File.Exists(i.File) ? i.File : null;
    }

    static string Safe(string s)
    {
        foreach (var c in Path.GetInvalidFileNameChars()) s = s.Replace(c, ' ');
        s = s.Trim();
        return s.Length > 90 ? s[..90] : s;
    }

    public static void Add(DownloadItem it, string ext)
    {
        if (Find(it.Key) is { } old && old.State != "failed") { Resume(old); return; }
        Items.RemoveAll(x => x.Key == it.Key);
        var name = Safe(it.Title + (string.IsNullOrEmpty(it.Sub) ? "" : " - " + it.Sub));
        if (name.Length == 0) name = it.Key.Replace(':', '-');
        it.File = Path.Combine(Dir, name + "." + (string.IsNullOrEmpty(ext) ? "mp4" : ext));
        it.State = "queued"; it.Added = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds();
        Items.Insert(0, it);
        Save(); Notify();
        Pump();
    }

    public static void Pause(DownloadItem it)
    {
        if (it.State == "running") cts?.Cancel();
        if (it.State is "running" or "queued") it.State = "paused";
        Save(); Notify(); Pump();
    }

    public static void Resume(DownloadItem it)
    {
        if (it.State is "paused" or "failed") { it.State = "queued"; it.Error = ""; Save(); Notify(); }
        Pump();
    }

    public static void Remove(DownloadItem it)
    {
        if (it == running) cts?.Cancel();
        Items.Remove(it);
        try { if (System.IO.File.Exists(it.File + ".part")) System.IO.File.Delete(it.File + ".part"); } catch { }
        try { if (System.IO.File.Exists(it.File)) System.IO.File.Delete(it.File); } catch { }
        Save(); Notify();
    }

    // ---- connection coordination: playback can hold the IPTV connection ----
    static bool held;
    public static bool Held => held;
    /// <summary>Playback needs the connection: the running download is stopped (it resumes later from where it was).</summary>
    public static void Hold()
    {
        held = true;
        if (running != null) { var r = running; cts?.Cancel(); r.State = "queued"; }
        Notify();
    }
    public static void Release() { held = false; Notify(); Pump(); }
    public static bool Active => running != null;

    static void Pump()
    {
        if (running != null || held) return;
        var next = Items.LastOrDefault(i => i.State == "queued");      // الأقدم أول
        if (next == null) return;
        running = next;
        _ = Run(next);
    }

    static async Task Run(DownloadItem it)
    {
        cts = new CancellationTokenSource();
        var ct = cts.Token;
        it.State = "running"; Notify();
        var part = it.File + ".part";
        try
        {
            long have = System.IO.File.Exists(part) ? new FileInfo(part).Length : 0;
            using var req = new HttpRequestMessage(HttpMethod.Get, it.Url);
            if (have > 0) req.Headers.Range = new System.Net.Http.Headers.RangeHeaderValue(have, null);
            using var res = await http.SendAsync(req, HttpCompletionOption.ResponseHeadersRead, ct);
            if (have > 0 && res.StatusCode != System.Net.HttpStatusCode.PartialContent) have = 0;      // السيرفر ما يدعم الإكمال: من البداية
            res.EnsureSuccessStatusCode();
            var len = res.Content.Headers.ContentLength ?? 0;
            it.Size = len > 0 ? have + len : 0;
            it.Got = have;
            await using (var src = await res.Content.ReadAsStreamAsync(ct))
            await using (var dst = new FileStream(part, have > 0 ? FileMode.Append : FileMode.Create, FileAccess.Write, FileShare.Read, 1 << 16, true))
            {
                var buf = new byte[1 << 17];
                var sw = System.Diagnostics.Stopwatch.StartNew();
                long win = 0;
                int n;
                while ((n = await src.ReadAsync(buf, ct)) > 0)
                {
                    await dst.WriteAsync(buf.AsMemory(0, n), ct);
                    it.Got += n; win += n;
                    if (sw.ElapsedMilliseconds >= 1000) { it.Speed = win * 1000.0 / sw.ElapsedMilliseconds; win = 0; sw.Restart(); Save(); }
                    Notify(false);
                }
            }
            if (it.Size > 0 && it.Got < it.Size) throw new IOException("انقطع التحميل");
            if (System.IO.File.Exists(it.File)) System.IO.File.Delete(it.File);
            System.IO.File.Move(part, it.File);
            it.Size = it.Got; it.State = "done"; it.Speed = 0;
        }
        catch (OperationCanceledException) { if (it.State == "running") it.State = held ? "queued" : "paused"; it.Speed = 0; }
        catch (Exception e) { it.State = "failed"; it.Error = e is HttpRequestException ? "ما قدر يوصل للسيرفر" : e.Message; it.Speed = 0; }
        finally
        {
            running = null;
            Save(); Notify();
            if (!Items.Contains(it)) { try { System.IO.File.Delete(part); } catch { } }
            Pump();
        }
    }
}
