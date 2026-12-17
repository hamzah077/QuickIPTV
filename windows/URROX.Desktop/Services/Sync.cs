using System.Net.Http;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace Urrox.Services;

/// <summary>
/// مزامنة السجل والمفضلة مع الأجهزة الثانية (نفس خادم وقواعد الأندرويد والآيفون): الأحدث يفوز لكل عنصر.
/// للخادم يوصل رمز مشفر بس (syncId) — ما يوصل اسم المستخدم ولا كلمة المرور ولا السيرفر.
/// </summary>
public static class Sync
{
    public const string DefaultUrl = "https://urrox-sync.lf2nx3.workers.dev";
    const string AppKey = "urrox-sync-v1";
    const string Secret = "URROX·sync·2026";
    static readonly HttpClient http = new() { Timeout = TimeSpan.FromSeconds(15) };
    static int running;
    static System.Threading.Timer timer;
    public static event Action Synced;

    public static string SyncId(Account a)
    {
        // v3: اسم المستخدم + كلمة المرور فقط (بدون الخادم) — نفس معرّف الآيفون والأندرويد
        var raw = $"v3|{a.Username.Trim().ToLowerInvariant()}|{a.Password}|{Secret}";
        return Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(Encoding.UTF8.GetBytes(raw))).ToLowerInvariant();
    }

    static bool Ready => Store.Data.SyncOn && !string.IsNullOrWhiteSpace(Store.Data.SyncUrl) && Store.Current != null;

    /// <summary>مزامنة بعد مهلة قصيرة (التغييرات المتتالية = مزامنة وحدة)</summary>
    public static void Kick(int delayMs = 400)
    {
        if (!Ready) return;
        timer?.Dispose();
        queued = true;
        timer = new System.Threading.Timer(_ => { queued = false; _ = Run(); }, null, delayMs, Timeout.Infinite);
    }

    // ── المزامنة المباشرة ──
    static volatile bool queued;
    static long serverUpdated;
    static System.Threading.Timer poll;

    /// <summary>والتطبيق مفتوح: كل 6 ثواني نسأل الخادم "تغير شي؟" (طلب خفيف). تغير = نسحب وندمج.</summary>
    public static void StartPolling()
    {
        if (poll != null) return;
        poll = new System.Threading.Timer(async _ =>
        {
            try
            {
                var acc = Store.Current;
                if (acc == null || !Ready || queued || Volatile.Read(ref running) == 1) return;
                var url = Store.Data.SyncUrl.Trim().TrimEnd('/') + "/v1/sync/" + SyncId(acc) + "?since=" + serverUpdated;
                using var req = new HttpRequestMessage(HttpMethod.Get, url);
                req.Headers.Add("X-URROX-Key", AppKey);
                using var r = await http.SendAsync(req);
                if (!r.IsSuccessStatusCode) return;
                var o = JsonNode.Parse(await r.Content.ReadAsStringAsync());
                if (o?["unchanged"]?.GetValue<bool>() == true) return;
                await Run();
            }
            catch { }
        }, null, 3000, 6000);
    }

    public static async Task<bool> Run()
    {
        var acc = Store.Current;
        if (acc == null || !Ready) return false;
        if (Interlocked.Exchange(ref running, 1) == 1) return false;
        try
        {
            var before = Snapshot();
            var body = Local().ToJsonString();
            var url = Store.Data.SyncUrl.Trim().TrimEnd('/') + "/v1/sync/" + SyncId(acc);
            using var req = new HttpRequestMessage(HttpMethod.Put, url) { Content = new StringContent(body, Encoding.UTF8, "application/json") };
            req.Headers.Add("X-URROX-Key", AppKey);
            using var r = await http.SendAsync(req);
            if (!r.IsSuccessStatusCode) return false;
            var o = JsonNode.Parse(await r.Content.ReadAsStringAsync());
            if (Store.Current?.Id != acc.Id) return false;
            try { serverUpdated = o?["updated"]?.GetValue<long>() ?? serverUpdated; } catch { }
            System.Windows.Application.Current?.Dispatcher.Invoke(() =>
            {
                Apply(o);
                if (Snapshot() != before) Synced?.Invoke();
            });
            return true;
        }
        catch { return false; }
        finally { Interlocked.Exchange(ref running, 0); }
    }

    static string Snapshot() => string.Join(",", Store.Data.History.Select(h => $"{h.Key}:{h.Pos}:{h.Ts}")) + "|" +
        string.Join(",", Store.Data.FavOn.Where(kv => kv.Value).Select(kv => kv.Key));

    static JsonObject Local()
    {
        var hist = new JsonArray();
        foreach (var h in Store.Data.History) hist.Add(JsonSerializer.SerializeToNode(h));
        var favs = new JsonObject();
        foreach (var kv in Store.Data.FavTimes)
            favs[kv.Key] = new JsonObject { ["on"] = Store.Data.FavOn.GetValueOrDefault(kv.Key), ["ts"] = kv.Value };
        var removed = new JsonObject();
        foreach (var kv in Store.Data.Removed) removed[kv.Key] = kv.Value;
        return new JsonObject { ["history"] = hist, ["favs"] = favs, ["removed"] = removed };
    }

    static void Apply(JsonNode o)
    {
        if (o == null) return;
        var removed = new Dictionary<string, long>(Store.Data.Removed);
        if (o["removed"] is JsonObject rem)
            foreach (var kv in rem)
            {
                long t = 0; try { t = kv.Value?.GetValue<long>() ?? 0; } catch { long.TryParse(kv.Value?.ToString(), out t); }
                if (removed.GetValueOrDefault(kv.Key) < t) removed[kv.Key] = t;
            }
        var server = new List<HistoryItem>();
        if (o["history"] is JsonArray arr)
            foreach (var n in arr)
            {
                try { var h = n.Deserialize<HistoryItem>(); if (h != null) server.Add(h); } catch { }
            }
        Store.MergeHistory(server, removed);

        if (o["favs"] is JsonObject favs)
            foreach (var kv in favs)
            {
                if (kv.Value is not JsonObject v) continue;
                long ts = 0; bool on = false;
                try { ts = v["ts"]?.GetValue<long>() ?? 0; } catch { }
                try { on = v["on"]?.GetValue<bool>() ?? false; } catch { }
                var lt = Store.Data.FavTimes.GetValueOrDefault(kv.Key);
                if (ts > lt) { Store.Data.FavTimes[kv.Key] = ts; Store.Data.FavOn[kv.Key] = on; }
            }
        Store.Save();
    }
}
