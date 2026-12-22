"""مقارنة إقلاع عادلة: نفس الجهاز، نفس البيانات، والنسخ تتبدل بالتناوب كل جولة (تذبذب الجهاز ينقسم عليهم).
الاستخدام: bench.py UDID ROUNDS name=path.app ..."""
import json, os, statistics as S, subprocess, sys, time
U, R = sys.argv[1], int(sys.argv[2]); V = [a.split("=", 1) for a in sys.argv[3:]]
B = "com.urrox.player"; J = "/tmp/qa_app.json"
A = ["-AppleLanguages", "(ar)", "-AppleLocale", "ar_SA", "-syncUrl", "http://127.0.0.1:8000", "-syncIntroShown2026", "YES", "-heroTrailer", "NO", "-qaProbe", "1", "-qaLogin", "http://127.0.0.1:8000|test|test"]
def sim(*a): return subprocess.run(["xcrun", "simctl", *a], capture_output=True, text=True)
def st():
    try: return json.load(open(J))
    except Exception: return {}
def launch(settle):
    try: os.remove(J)
    except OSError: pass
    sim("launch", U, B, *A); t = time.time()
    while time.time() - t < 60 and st().get("libAt", 0) == 0: time.sleep(0.2)
    time.sleep(settle); o = st(); sim("terminate", U, B); time.sleep(1); return o
def api(): 
    try: return sum(json.load(open("/tmp/qa_stats.json"))["api"].values())
    except Exception: return 0
sim("install", U, V[0][1]); launch(40)          # أول دخول: تحميل المكتبة للجهاز
rows = {}
for r in range(R):
    for n, p in V[r % len(V):] + V[:r % len(V)]:
        sim("install", U, p)
        for kind in ("cold", "warm"):
            a0 = api(); o = launch(6); o["api"] = api() - a0; rows.setdefault((n, kind), []).append(o)
M = [("libAt", "ث لظهور المكتبة"), ("firstFrame", "ث لأول إطار"), ("libCPU", "ث معالج لين المكتبة"), ("mem", "ميقا"), ("stall", "مللي تعليق"), ("over50", "لفات >٥٠مللي معالج"), ("cpuMax", "مللي أطول لفة"), ("api", "طلبات")]
for kind in ("cold", "warm"):
    for k, u in M:
        L = []
        for n, _ in V:
            x = [float(o[k]) for o in rows[(n, kind)] if o.get(k) is not None and o.get("libAt", 0) > 0]
            if x: q = sorted(x); L.append(f"{n}: med={S.median(x):.2f} [{q[0]:.2f}-{q[-1]:.2f}] n={len(x)}")
        print(f"BENCH|{kind}|{k} ({u})| " + " | ".join(L), flush=True)
