"""يقرا atrace (نص) ويطلع لكل سيناريو: إطارات الخيط الرئيسي (doFrame) وكم واحد تعدى 16/33 م.ث،
وأثقل الأشياء داخل الإطارات البطيئة. الاستخدام: trace_report.py <مجلد النتائج>"""
import re, sys, os, json, glob, collections
D = sys.argv[1]
pids = json.load(open(os.path.join(D, "pids.json")))
LINE = re.compile(r"^\s*(.+?)-(\d+)\s+\(\s*(\d+|-+)\)\s+\[\d+\]\s+\S+\s+([\d.]+): tracing_mark_write: ([BE])\|?(\d*)\|?(.*)$")
LINE2 = re.compile(r"^\s*(.+?)-(\d+)\s+\[\d+\]\s+\S+\s+([\d.]+): tracing_mark_write: ([BE])\|?(\d*)\|?(.*)$")
out = {}
for f in sorted(glob.glob(os.path.join(D, "trace_*.txt"))):
    name = os.path.basename(f)[6:-4]
    theme = name.split("_")[0]; pid = pids.get(theme, "")
    stacks = collections.defaultdict(list); frames = []; slices = []
    for ln in open(f, errors="ignore"):
        m = LINE.match(ln)
        if m: tid, ts, be, mpid, nm = m.group(2), float(m.group(4)), m.group(5), m.group(6), m.group(7)
        else:
            m = LINE2.match(ln)
            if not m: continue
            tid, ts, be, mpid, nm = m.group(2), float(m.group(3)), m.group(4), m.group(5), m.group(6)
        if tid != pid: continue          # الخيط الرئيسي بس
        st = stacks[tid]
        if be == "B": st.append((nm, ts))
        elif st:
            n0, t0 = st.pop(); dur = (ts - t0) * 1000
            slices.append((n0, t0, dur, len(st)))
            if n0.startswith("Choreographer#doFrame"): frames.append((t0, dur))
    durs = sorted(d for _, d in frames)
    def pct(p): return round(durs[min(len(durs) - 1, int(len(durs) * p))], 1) if durs else None
    slow = [(t0, d) for t0, d in frames if d > 16.7]
    heavy = collections.Counter()
    for t0, d in slow:
        for n, s0, sd, depth in slices:
            if s0 >= t0 and s0 <= t0 + d / 1000 and depth >= 1 and not n.startswith("Choreographer"):
                heavy[re.sub(r"\d+", "#", n)[:60]] += sd
    out[name] = {"frames": len(durs), "over16": len(slow), "over33": sum(1 for d in durs if d > 33.4),
                 "p50": pct(.5), "p90": pct(.9), "p99": pct(.99), "max": round(durs[-1], 1) if durs else None,
                 "heavy_ms": [(k, round(v)) for k, v in heavy.most_common(8)]}
json.dump(out, open(os.path.join(D, "trace_report.json"), "w"), ensure_ascii=False, indent=1)
for k, v in out.items(): print(k, v)
