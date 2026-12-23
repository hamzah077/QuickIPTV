"""سيرفر Xtream وهمي لاختبارات الآيفون (بيانات وهمية فقط، بدون أي حساب حقيقي).
- مكتبة كبيرة، HTTP Range، HLS وTS، دليل XMLTV، ومزامنة محلية.
- يعد الطلبات وأقصى عدد اتصالات بث متزامنة، ويكتبها في /tmp/qa_stats.json
- أوضاع أعطال من /tmp/qa_mode.json : {"api_down":true} {"media":"403"|"500"|"cut"|"down"} {"rate":bytes_per_sec} {"latency":s} {"norange":true}
  {"auth0":host} {"login_slow":host} {"no_episodes":true} {"deny_action":...}
"""
import json, os, select, socket, struct, sys, threading, time, zlib
from http.server import ThreadingHTTPServer, BaseHTTPRequestHandler
from urllib.parse import urlparse, parse_qs, unquote

PORT = int(os.environ.get("PORT", "8000"))
HOST = f"http://127.0.0.1:{PORT}"
MEDIA = os.environ.get("MEDIA", "/tmp/qa-media")
NV, NC, NS = int(os.environ.get("NV", "20000")), int(os.environ.get("NC", "6000")), int(os.environ.get("NS", "3000"))
lock = threading.Lock()
conns = {}; socks = {}
stats = {"api": {}, "media": 0, "active": 0, "max_active": 0, "overlap_ms": 0, "real_overlap_ms": 0, "ranges": [], "img": 0, "bytes": 0, "sync": 0}
sync = {"history": [], "favs": {}, "removed": {}, "updated": 0}

def flush():
    tmp = "/tmp/qa_stats.json.tmp"
    json.dump(stats, open(tmp, "w")); os.replace(tmp, "/tmp/qa_stats.json")
def mode():
    try: return json.load(open("/tmp/qa_mode.json"))
    except Exception: return {}

def png(w, h, a, b):
    rows = []
    for y in range(h):
        t = y / h; c = bytes(int(a[i] * (1 - t) + b[i] * t) for i in range(3)); rows.append(b"\0" + c * w)
    ch = lambda t, d: struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xffffffff)
    return b"\x89PNG\r\n\x1a\n" + ch(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) + ch(b"IDAT", zlib.compress(b"".join(rows))) + ch(b"IEND", b"")
cache = {}
def img(k):
    k %= 60
    if k not in cache: cache[k] = png(240, 360, ((k * 47) % 200 + 40, (k * 91) % 200 + 40, (k * 23) % 200 + 40), ((k * 13) % 90, (k * 31) % 90, (k * 71) % 90))
    return cache[k]

now = int(time.time())
VC = [("101", "أفلام أجنبية 2026"), ("102", "أفلام عربية"), ("103", "4K UHD"), ("104", "Action"), ("105", "كل الأفلام")]
SC = [("201", "مسلسلات عربية"), ("202", "English Series")]
LC = [(str(i), n) for i, n in enumerate(["رياضة", "أخبار", "أطفال", "Movies", "Documentary"], 1)]
OPEN = ["Sintel (2010)", "Tears of Steel (2012)", "Big Buck Bunny (2008)", "Elephants Dream (2006)", "AR | فيلم الاختبار الطويل جدا جدا مع عنوان فرعي طويل - مترجم 4K (2026)", "Cosmos Laundromat (2015)"]
vods, series, live = [], [], []
for i, n in enumerate(OPEN):
    vods.append(dict(num=i, name=n, stream_id=1000 + i, stream_icon=f"{HOST}/img/{i}.png", rating="7.5", added=str(now - i * 3600), category_id=VC[i % 4][0], container_extension="mp4" if i != 1 else "mkv"))
for i in range(NV):
    vods.append(dict(num=i + 10, name=f"Film Number {i} Story ({1990 + i % 36})" if i % 3 else f"فيلم رقم {i} مترجم", stream_id=10000 + i, stream_icon=f"{HOST}/img/{i}.png", rating=str(i % 10), added=str(now - 86400 - i * 600), category_id=VC[i % 5][0], container_extension="mp4"))
for i in range(NS):
    series.append(dict(num=i, name=f"مسلسل {i + 1}" if i % 2 == 0 else f"Series {i + 1}", series_id=50000 + i, cover=f"{HOST}/img/{i + 7}.png", genre="دراما", rating="8", last_modified=str(now - i * 5000), category_id=SC[i % 2][0]))
for i in range(1, NC):
    live.append(dict(num=i, name=f"قناة {i}" if i < 30 else f"AR | Channel {i} HD", stream_id=i, stream_icon=f"{HOST}/img/{i}.png", epg_channel_id=f"ch{i}.sa" if i < 400 else "", category_id=LC[i % 5][0]))
BODY = {"get_live_categories": [dict(category_id=c, category_name=n) for c, n in LC], "get_vod_categories": [dict(category_id=c, category_name=n) for c, n in VC],
        "get_series_categories": [dict(category_id=c, category_name=n) for c, n in SC], "get_live_streams": live, "get_vod_streams": vods, "get_series": series}
BODY = {k: json.dumps(v, ensure_ascii=False).encode() for k, v in BODY.items()}

def xmltv():
    f = lambda t: time.strftime("%Y%m%d%H%M%S +0000", time.gmtime(t)); out = ['<?xml version="1.0"?><tv>']
    for i in range(1, 400): out.append(f'<channel id="ch{i}.sa"><display-name>قناة {i}</display-name></channel>')
    base = now // 1800 * 1800 - 1800
    for i in range(1, 400):
        for j in range(12): out.append(f'<programme start="{f(base + j * 1800)}" stop="{f(base + (j + 1) * 1800)}" channel="ch{i}.sa"><title>برنامج {j + 1} على القناة {i}</title></programme>')
    return ("".join(out) + "</tv>").encode()
EPG = xmltv(); BIG = png(2000, 3000, (200, 60, 60), (20, 20, 90)); PASS = {"test", "S3cret/P+w d"}
BODY2 = {"get_vod_streams": json.dumps([dict(v, name="SECOND " + v["name"]) for v in vods[:1500]], ensure_ascii=False).encode(), "get_live_streams": json.dumps(live[:700], ensure_ascii=False).encode(), "get_series": json.dumps(series[:300], ensure_ascii=False).encode()}

class H(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def log_message(self, *a): pass
    def out(self, body, ct="application/json", code=200, extra=()):
        if not isinstance(body, bytes): body = json.dumps(body, ensure_ascii=False).encode()
        self.send_response(code); self.send_header("Content-Type", ct); self.send_header("Content-Length", str(len(body)))
        for k, v in extra: self.send_header(k, v)
        self.end_headers()
        if self.command != "HEAD": self.wfile.write(body)

    def media(self, path, ct):
        m = mode(); kind = m.get("media"); t0 = time.time()
        # تداخل فعلي: فيه اتصال بث ثاني لسا مفتوح على مستوى الشبكة لحظة ما وصل هذا؟ (مو «خيطنا ما لاحظ إقفاله لسا»)
        def shut(c):
            try: return bool(select.select([c], [], [], 0)[0]) and c.recv(1, socket.MSG_PEEK) == b""
            except Exception: return True
        with lock: others = list(socks.values())
        n = len(others)
        while others and time.time() - t0 < 1:
            others = [c for c in others if not shut(c)]
            if others: time.sleep(0.001)
        if n:
            with lock: stats["real_overlap_ms"] = max(stats["real_overlap_ms"], int((time.time() - t0) * 1000))
        with lock:
            socks[id(self)] = self.connection
            stats["media"] += 1; stats["active"] += 1; conns[id(self)] = t0; stats["max_active"] = max(stats["max_active"], stats["active"])
            stats["ranges"] = (stats["ranges"] + [f"{path.rsplit('/', 1)[-1]} {self.headers.get('Range')}"])[-60:]; flush()
        sent, end = 0, "full"
        try:
            if kind in ("403", "500"): return self.out(b"", code=int(kind))
            if kind == "down": self.close_connection = True; return
            size = os.path.getsize(path); a, b = 0, size - 1; rng = None if m.get("norange") else self.headers.get("Range")
            if m.get("latency"): time.sleep(m["latency"])
            if rng and rng.startswith("bytes="):
                x, _, y = rng[6:].partition("-"); a = int(x or 0); b = min(int(y), b) if y else b
                if a >= size: return self.out(b"", code=416, extra=[("Content-Range", f"bytes */{size}")])
                self.send_response(206); self.send_header("Content-Range", f"bytes {a}-{b}/{size}")
            else: self.send_response(200)
            self.send_header("Content-Type", ct); self.send_header("Accept-Ranges", "none" if m.get("norange") else "bytes"); self.send_header("Connection", "close") if m.get("nolen") else self.send_header("Content-Length", str(b - a + 1)); self.end_headers()
            if m.get("nolen"): self.close_connection = True
            rate = m.get("rate", 2_000_000); step = 65536
            with open(path, "rb") as f:
                f.seek(a)
                while sent < b - a + 1:
                    # التطبيق قفل الاتصال؟ نعرف على طول (بدون ما ننتظر فشل الكتابة)
                    if select.select([self.connection], [], [], 0)[0] and self.connection.recv(1, socket.MSG_PEEK) == b"": self.close_connection = True; end = "client-closed"; return
                    d = f.read(min(step, b - a + 1 - sent))
                    if not d: break
                    self.wfile.write(d); sent += len(d); stats["bytes"] += len(d)
                    # ننتظر على الاتصال نفسه (مو نوم): إقفال التطبيق ينعرف بلحظته = قياس تداخل دقيق
                    if select.select([self.connection], [], [], len(d) / rate)[0] and self.connection.recv(1, socket.MSG_PEEK) == b"": self.close_connection = True; end = "client-closed"; return
                    if sent % 1048576 < step and mode().get("kill"): self.close_connection = True; end = "killed"; self.connection.shutdown(socket.SHUT_RDWR); return
                    if kind == "cut" and sent > 400_000: self.close_connection = True; return
        except (BrokenPipeError, ConnectionResetError, TimeoutError) as e: self.close_connection = True; end = type(e).__name__
        finally:
            with lock:
                stats["active"] -= 1; conns.pop(id(self), None); socks.pop(id(self), None)
                for t in conns.values(): stats["overlap_ms"] = max(stats["overlap_ms"], int((time.time() - max(t, t0)) * 1000))
                flush()
                open("/tmp/qa_media.log", "a").write(f"{t0:.1f} +{time.time() - t0:.1f}s {path[-11:]} {self.headers.get('Range')} mode={m} sent={sent} {end} UA={(self.headers.get('User-Agent') or '')[:24]}\n")

    def do_HEAD(self): self.do_GET()
    def do_PUT(self):
        b = json.loads(self.rfile.read(int(self.headers.get("Content-Length", 0))) or b"{}")
        if mode().get("sync_latency"): time.sleep(mode()["sync_latency"])
        with lock:
            stats["sync"] += 1
            for k, t in (b.get("removed") or {}).items(): sync["removed"][k] = max(t, sync["removed"].get(k, 0))
            by = {}
            for h in sync["history"] + b.get("history", []):
                if h["key"] not in by or h["ts"] > by[h["key"]]["ts"]: by[h["key"]] = h
            sync["history"] = [h for h in by.values() if sync["removed"].get(h["key"], -1) < h["ts"]]
            for k, v in (b.get("favs") or {}).items():
                if k not in sync["favs"] or v["ts"] > sync["favs"][k]["ts"]: sync["favs"][k] = v
            if b.get("epg"): sync["epg"] = b["epg"]
            sync["updated"] = int(time.time() * 1000); body = json.dumps(sync, ensure_ascii=False).encode(); flush()
        self.out(body)

    def do_GET(self):
        u = urlparse(self.path); q = {k: v[0] for k, v in parse_qs(u.query).items()}; p = unquote(u.path)
        try:
            if p == "/qa/reset":
                with lock: stats.update(media=0, active=len(conns), max_active=len(conns), overlap_ms=0, real_overlap_ms=0, ranges=[], bytes=0); flush()
                return self.out({})
            if p == "/qa/stats": return self.out(stats)
            if p.startswith("/v1/sync/"): return self.out({"unchanged": True, "updated": sync["updated"]})
            if p == "/qa/sync": return self.out(sync)
            if p.startswith("/big/"):
                if mode().get("img") == "500": return self.out(b"", code=500)
                return self.out(BIG, "image/png")
            if p.startswith("/img/"):
                stats["img"] += 1; return self.out(img(int(p.split("/")[-1].split(".")[0])), "image/png")
            if p == "/epg.xml": return self.out(EPG, "application/xml")
            if p.startswith("/movie/") or p.startswith("/series/"):
                ext = p.rsplit(".", 1)[-1]
                return self.media(f"{MEDIA}/{'episode' if p.startswith('/series/') else 'movie_fast' if '/fast' in p else 'movie'}.{ext}", "video/mp4" if ext == "mp4" else "video/x-matroska")
            if p.startswith("/live/"):
                n = p.rsplit("/", 1)[-1]
                if n.endswith(".m3u8"): return self.out(open(f"{MEDIA}/index.m3u8", "rb").read(), "application/vnd.apple.mpegurl")
                if n.startswith("seg"): return self.out(open(f"{MEDIA}/{n}", "rb").read(), "video/mp2t")
                return self.media(f"{MEDIA}/live.ts", "video/mp2t")
            if p != "/player_api.php": return self.out({}, code=404)
            a = q.get("action", "login"); tag = a + ("#" + (q.get("vod_id") or q.get("series_id")) if "info" in a else "")
            with lock: stats["api"][tag] = stats["api"].get(tag, 0) + 1; flush()
            if mode().get("api_down"): return self.out(b"", code=503)
            m = mode()          # رفض عنوان واحد (Host) أو طلب واحد
            if a != "login" and (m.get("deny") and self.headers.get("Host", "").startswith(m["deny"]) or a == m.get("deny_action")): return self.out(b"", code=m.get("deny_code", 403))
            if m.get("empty") and a in BODY: return self.out([])
            if a == "login":
                ok = q.get("password") in PASS and not (m.get("auth0") and self.headers.get("Host", "").startswith(m["auth0"]))          # عنوان يرد بسرعة «auth=0» والثاني سليم
                if m.get("login_slow") and self.headers.get("Host", "").startswith(m["login_slow"]): time.sleep(1.5)
                return self.out({"user_info": dict(username=q.get("username"), auth=1 if ok else 0, status="Active", exp_date="1900000000", created_at="1700000000", max_connections="1", active_cons="0")})
            if mode().get("api_latency"): time.sleep(mode()["api_latency"])
            if q.get("username") == "second" and a in BODY2: return self.out(BODY2[a])
            if a in BODY: return self.out(BODY[a])
            if a == "get_series_info":
                if m.get("no_episodes"): return self.out(dict(info=dict(name="x", plot="قصة"), episodes=[]))
                sid = int(q["series_id"]); eps = {str(s): [dict(id=str(sid * 100 + s * 10 + e), episode_num=e, title=f"الحلقة {e}", container_extension="mp4", season=s, info=dict(movie_image=f"{HOST}/img/{e + s}.png", duration="00:00:24", plot="قصة الحلقة")) for e in range(1, 6)] for s in (1, 2)}
                return self.out(dict(info=dict(name="x", plot="قصة المسلسل التجريبي للاختبار", genre="دراما, أكشن", releaseDate="2025-01-01", rating="8"), episodes=eps))
            if a == "get_vod_info":
                return self.out(dict(info=dict(plot="قصة الفيلم التجريبي للاختبار. " * 6, genre="أكشن, دراما", releasedate="2026-02-06", duration="00:02:00", rating="7.4", cast="ممثل أول, ممثل ثاني", director="المخرج"), movie_data=dict(stream_id=q.get("vod_id"))))
            return self.out([])
        except (BrokenPipeError, ConnectionResetError): self.close_connection = True

if __name__ == "__main__":
    flush(); ThreadingHTTPServer.daemon_threads = True
    ThreadingHTTPServer(("127.0.0.1", PORT), H).serve_forever()
