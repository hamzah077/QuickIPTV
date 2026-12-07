namespace Urrox.Services;

/// <summary>قوائم الحساب الحالي بالذاكرة (تنحمل مرة وحدة، والملف المحفوظ يخليها فورية بالمرة الجاية)</summary>
public static class Catalog
{
    public static Xtream Api { get; private set; }
    static Task<List<Channel>> live;
    static Task<List<Vod>> movies, series;
    static Task<List<Category>> liveCats, movieCats, seriesCats;
    static Dictionary<string, string> norm = new();

    public static void Use(Account a)
    {
        Api = a == null ? null : new Xtream(a);
        live = null; movies = null; series = null; liveCats = null; movieCats = null; seriesCats = null;
        lock (norm) norm = new();
    }

    public static Task<List<Channel>> Live() => live ??= Safe(Api.LiveStreams());
    public static Task<List<Vod>> Movies() => movies ??= Safe(Api.Vods(false));
    public static Task<List<Vod>> Series() => series ??= Safe(Api.Vods(true));
    public static Task<List<Category>> LiveCats() => liveCats ??= Safe(Api.LiveCategories());
    public static Task<List<Category>> MovieCats() => movieCats ??= Safe(Api.VodCategories());
    public static Task<List<Category>> SeriesCats() => seriesCats ??= Safe(Api.SeriesCategories());
    public static Task<List<Vod>> Vods(bool s) => s ? Series() : Movies();
    public static Task<List<Category>> Cats(string kind) => kind == "live" ? LiveCats() : kind == "series" ? SeriesCats() : MovieCats();

    static async Task<List<T>> Safe<T>(Task<List<T>> t)
    {
        try { return await t ?? new(); } catch { return new(); }
    }

    /// <summary>تحديث من السيرفر (زر التحديث)</summary>
    public static void Refresh()
    {
        if (Api == null) return;
        live = Safe(Api.LiveStreams(true)); movies = Safe(Api.Vods(false, true)); series = Safe(Api.Vods(true, true));
        liveCats = Safe(Api.LiveCategories(true)); movieCats = Safe(Api.VodCategories(true)); seriesCats = Safe(Api.SeriesCategories(true));
    }

    public static string N(string name)
    {
        name ??= "";
        lock (norm)
        {
            if (norm.TryGetValue(name, out var v)) return v;
            v = SearchNorm.Norm(name);
            norm[name] = v;
            return v;
        }
    }

    public static async Task<Vod> FindVod(bool s, string id) => (await Vods(s)).FirstOrDefault(v => v.Id == id);
    public static async Task<Channel> FindChannel(string id) => (await Live()).FirstOrDefault(c => c.Id == id);
}
