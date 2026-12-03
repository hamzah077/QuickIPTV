// URROX Player — مزامنة سجل المشاهدة والمفضلة بين الأجهزة (Cloudflare Worker + KV)
// المفتاح syncId = SHA-256 لـ (السيرفر|اسم المستخدم|سر ثابت) — ما يوصل هنا لا اسم مستخدم ولا كلمة مرور ولا سيرفر.
const APP_KEY = "urrox-sync-v1";
const MAX_BODY = 512 * 1024;
const MAX_HISTORY = 300;
const TOMB_DAYS = 60;

export default {
  async fetch(req, env) {
    const url = new URL(req.url);
    const m = url.pathname.match(/^\/v1\/sync\/([a-f0-9]{64})$/);
    if (!m) return json({ error: "not found" }, 404);
    if (req.headers.get("X-URROX-Key") !== APP_KEY) return json({ error: "forbidden" }, 403);
    const id = m[1];
    const cur = (await env.SYNC.get(id, "json")) || { history: [], favs: {}, removed: {}, updated: 0 };
    if (req.method === "GET") return json(cur);
    if (req.method !== "PUT") return json({ error: "method" }, 405);
    const len = Number(req.headers.get("content-length") || 0);
    if (len > MAX_BODY) return json({ error: "too large" }, 413);
    const text = await req.text();
    if (text.length > MAX_BODY) return json({ error: "too large" }, 413);
    let inc;
    try { inc = JSON.parse(text); } catch { return json({ error: "bad json" }, 400); }
    const out = merge(cur, inc);
    // نكتب بـ KV بس لو تغيّر شي (الخطة المجانية فيها حد يومي للكتابة — وأغلب الطلبات ما فيها جديد)
    if (same(cur, out)) return json(cur);
    await env.SYNC.put(id, JSON.stringify(out));
    return json(out);
  },
};

function merge(a, b) {
  const removed = { ...(a.removed || {}) };
  for (const [k, t] of Object.entries(b.removed || {})) if (!(removed[k] >= t)) removed[k] = t;
  const byKey = {};
  for (const h of [...(a.history || []), ...(b.history || [])]) {
    if (!h || typeof h.key !== "string") continue;
    const o = byKey[h.key];
    if (!o || (h.ts || 0) > (o.ts || 0)) byKey[h.key] = h;
  }
  let history = Object.values(byKey).filter(h => !(removed[h.key] >= (h.ts || 0)));
  history.sort((x, y) => (y.ts || 0) - (x.ts || 0));
  history = history.slice(0, MAX_HISTORY);
  const favs = { ...(a.favs || {}) };
  for (const [k, v] of Object.entries(b.favs || {})) if (!favs[k] || (v.ts || 0) > (favs[k].ts || 0)) favs[k] = v;
  const old = Date.now() - TOMB_DAYS * 86400000;
  for (const k of Object.keys(removed)) if (removed[k] < old) delete removed[k];
  for (const k of Object.keys(favs)) if (!favs[k].on && (favs[k].ts || 0) < old) delete favs[k];
  // روابط الدليل (EPG): القائمة كاملة — الأحدث يفوز
  const ea = a.epg && typeof a.epg.ts === "number" ? a.epg : null;
  const eb = b.epg && typeof b.epg.ts === "number" && Array.isArray(b.epg.urls) ? b.epg : null;
  let epg = ea;
  if (eb && (!ea || eb.ts > ea.ts)) epg = { urls: eb.urls.filter(u => typeof u === "string" && /^https?:\/\//.test(u)).slice(0, 20), ts: eb.ts };
  const out = { history, favs, removed, updated: Date.now() };
  if (epg) out.epg = epg;
  return out;
}

function same(a, b) {
  const pick = o => JSON.stringify([o.history || [], sorted(o.favs), sorted(o.removed), o.epg || null]);
  return pick(a) === pick(b);
}

function sorted(o) {
  const r = {};
  for (const k of Object.keys(o || {}).sort()) r[k] = o[k];
  return r;
}

function json(o, status = 200) {
  return new Response(JSON.stringify(o), { status, headers: { "content-type": "application/json; charset=utf-8" } });
}
