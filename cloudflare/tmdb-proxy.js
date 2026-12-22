// وسيط TMDB: المفتاح يبقى سر بالخادم (wrangler secret put TMDB_KEY) والتطبيق ما فيه مفتاح.
// قراءة فقط، لمسارات محددة، والرد ينحفظ يوم بكاش Cloudflare. ما ينشر لحاله — النشر قرار صاحب المشروع.
const OK = /^\/3\/(search\/(movie|tv)|collection\/\d+|(movie|tv)\/\d+(\/(images|videos|credits|aggregate_credits|season\/\d+))?)$/;
export default {
  async fetch(req, env, ctx) {
    const u = new URL(req.url);
    if (req.method !== "GET" || !OK.test(u.pathname)) return new Response("not found", { status: 404 });
    u.searchParams.delete("api_key");
    const hit = await caches.default.match(u.toString());
    if (hit) return hit;
    const t = new URL("https://api.themoviedb.org" + u.pathname + u.search);
    t.searchParams.set("api_key", env.TMDB_KEY);
    const r = await fetch(t);
    const out = new Response(r.body, { status: r.status, headers: { "content-type": "application/json; charset=utf-8", "cache-control": r.ok ? "public, max-age=86400" : "no-store" } });
    if (r.ok) ctx.waitUntil(caches.default.put(u.toString(), out.clone()));
    return out;
  },
};
