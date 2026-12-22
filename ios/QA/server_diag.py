"""تشخيص طلبات القوائم بالحساب الفعلي: أرقام فقط (رقم العنوان، كود الرد، نوعه، حجمه، زمنه). ما يطبع عنوان ولا اسم ولا رد.
طلب واحد بالمرة وبينها ثانية، بنفس رؤوس التطبيق."""
import json, os, re, socket, sys, time, urllib.error, urllib.parse, urllib.request
S, U, P = (os.environ.get(k, "").strip() for k in ("SRV", "USR", "PWD_"))
src = open("ios/URROX/Models.swift", encoding="utf-8").read()
codes = {k: re.findall(r'"([^"]+)"', v) for k, v in re.findall(r'"(\d+)":\s*\[(.*?)\]', src, re.S)}
norm = lambda h: (h if h.lower().startswith("http") else "http://" + h).rstrip("/")
hosts = [norm(h) for h in (codes.get(S) or re.split(r"[\s,;]+", S)) if h]
print(f"DIAG|hosts={len(hosts)}|from_code={S in codes}|all_same_as_code={[h in map(norm, codes.get('111', [])) for h in hosts]}")

def get(h, action=None, t=45):
    q = {"username": U, "password": P}
    if action: q["action"] = action
    r = urllib.request.Request(h + "/player_api.php?" + urllib.parse.urlencode(q, quote_via=urllib.parse.quote), headers={"User-Agent": "IPTVSmartersPro", "Accept": "*/*"})
    t0 = time.time(); first = None
    try:
        with urllib.request.urlopen(r, timeout=t) as x:
            code, ct, cl = x.status, x.headers.get("Content-Type", "-").split(";")[0], x.headers.get("Content-Length", "-"); first = time.time() - t0
            b = x.read(); red = x.geturl().split("?")[0] != h + "/player_api.php"
        try:
            j = json.loads(b); kind = f"array:{len(j)}" if isinstance(j, list) else "object:" + ",".join(sorted(k for k in j if k in ("user_info", "server_info", "error", "message"))) if isinstance(j, dict) else type(j).__name__
            if isinstance(j, dict) and isinstance(j.get("user_info"), dict):
                i = j["user_info"]; kind += f" auth={i.get('auth')} status={i.get('status')} active={i.get('active_cons')} max={i.get('max_connections')}"
        except ValueError: kind = "NOT-JSON"
        return f"{code}|{ct}|len={cl}|bytes={len(b)}|{kind}|redirect={red}|first={first:.1f}s|total={time.time() - t0:.1f}s", kind
    except urllib.error.HTTPError as e: b = e.read()[:4000]; return f"HTTP {e.code}|{e.headers.get('Content-Type', '-').split(';')[0]}|cf={'cloudflare' in (e.headers.get('Server') or '').lower()}|body={len(b)}|{time.time() - t0:.1f}s", "x"
    except Exception as e:
        w = getattr(e, "reason", e); return f"ERR {type(w).__name__}|{getattr(w, 'errno', '')}|{time.time() - t0:.1f}s", "x"
good = []
for i, h in enumerate(hosts):
    r, k = get(h, t=15); print(f"DIAG|host{i}|login|{r}", flush=True); time.sleep(1)
    if "auth=1" in k: good.append(i)
ACT = ["get_live_categories", "get_live_streams", "get_vod_categories", "get_vod_streams", "get_series_categories", "get_series"]
for i in dict.fromkeys(good[:1] + ([0] if hosts else [])):      # الشغال، والأول (التطبيق يبدأ منه بعد كل فتحة)
    for a in ACT: print(f"DIAG|host{i}|{a}|{get(hosts[i], a)[0]}", flush=True); time.sleep(1)
