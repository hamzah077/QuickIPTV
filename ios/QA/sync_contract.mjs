// عقد المزامنة: حمولة الآيفون الجديدة (بدون روابط) مع كود الخادم الفعلي. بدون شبكة ولا حساب.
//   node ios/QA/sync_contract.mjs      (يرجع 1 لو فشل أي فحص)
import { readFileSync, writeFileSync, mkdtempSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";
const root = join(dirname(fileURLToPath(import.meta.url)), "../..");
const tmp = join(mkdtempSync(join(tmpdir(), "sync-")), "worker.mjs"); writeFileSync(tmp, readFileSync(join(root, "cloudflare/worker.js")));
const worker = (await import(tmp)).default;
const kv = new Map(), env = { SYNC: { get: async k => (kv.has(k) ? JSON.parse(kv.get(k)) : null), put: async (k, v) => void kv.set(k, v) } };
const id = "a".repeat(64);
const call = async (method, body, q = "") => (await worker.fetch(new Request(`https://x/v1/sync/${id}${q}`, { method, headers: { "X-URROX-Key": "urrox-sync-v1" }, body: body && JSON.stringify(body) }), env)).json();
let bad = 0; const ok = (c, w) => { console.log(`${c ? "PASS" : "FAIL"} ${w}`); if (!c) bad++; };
// نفس الحقول اللي ترسلها SyncService.wire — نتأكد إن الكود نفسه يرسل url فاضي
const src = readFileSync(join(root, "ios/URROX/Sync.swift"), "utf8"), wire = src.slice(src.indexOf("static func wire("), src.indexOf("static func wire(") + 700);
ok(/"url": ""/.test(wire) && /"ext":/.test(wire) && !/"url": h\.url/.test(src), "كود الآيفون يرسل الصيغة ورابط فاضي");
ok(/if !g\.urls\.contains\(where: \{ PlayLink\.sensitive/.test(src), "رابط دليل بكلمة مرور ما ينرسل");
const now = Date.now(), phone = (k, ts, x = {}) => ({ key: k, type: "movie", title: "T", sub: "", image: "", url: "", ext: "mkv", seriesId: "", pos: 300, dur: 6000, ts, season: 0, ep: 0, ...x });
const droid = (k, ts, x = {}) => { const h = phone(k, ts, x); delete h.ext; h.url = "http://h:1/movie/USER/PASS/7.mp4"; return h; };
let r = await call("PUT", { history: [phone("movie:1", now)], favs: { "movie:1": { on: true, ts: now } }, removed: {} });
ok(r.history[0].ext === "mkv" && r.history[0].url === "", "الخادم يحفظ الصيغة"); ok(!JSON.stringify(r).includes("PASS"), "ما فيه بيانات دخول من الآيفون");
r = await call("PUT", { history: [droid("movie:2", now + 1)], favs: {}, removed: {} });
ok(r.history.length === 2, "عنصر الأندرويد يندمج");
r = await call("PUT", { history: [phone("movie:2", now + 1)], favs: {}, removed: {} });
ok(r.history.find(h => h.key === "movie:2").url !== "", "نفس الوقت: الخادم يبقي نسخة الأندرويد (رابطها يبقى لين يتحدث الأندرويد أو الخادم)");
r = await call("PUT", { history: [phone("movie:2", now + 9, { pos: 900 })], favs: {}, removed: {} });
ok(r.history.find(h => h.key === "movie:2").pos === 900 && !JSON.stringify(r).includes("PASS"), "كملت بالآيفون: التقدم يتحدث والرابط القديم ينشال");
r = await call("PUT", { history: [], favs: {}, removed: { "movie:1": now + 10 } }); ok(!r.history.some(h => h.key === "movie:1"), "الحذف يوصل");
r = await call("PUT", { history: [], favs: {}, removed: {}, epg: { urls: ["http://e/x.xml"], ts: 5 } }); const e1 = r.epg.urls.length;
r = await call("PUT", { history: [phone("movie:3", now + 20)], favs: {}, removed: {} }); ok(e1 === 1 && r.epg.urls.length === 1, "طلب بدون قائمة الدليل ما يمسحها");
const u = (await call("GET", null, "?since=1")).updated; ok((await call("GET", null, `?since=${u}`)).unchanged === true, "الاستعلام الخفيف");
console.log(`${bad ? "FAIL" : "PASS"} sync contract, failed=${bad}`); process.exit(bad ? 1 : 0);
