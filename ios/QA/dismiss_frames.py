"""يحلل إغلاق صفحة الفيلم من الفريمات المعروضة فعلا (نص فقط، ما يحفظ صور). يرجع كود 1 لو أي إغلاق فشل أو ما انفحص.
python3 dismiss_frames.py video.mp4 marks.txt recstart   |   python3 dismiss_frames.py video.mp4 --win name:start:end ...
لكل إغلاق نقارن كل فريم بالشاشة النهائية المستقرة، ويفشل لو:
  up     رجع لورا (الفرق عن النهاية زاد بعد ما نزل) = حركة مكررة
  black  نسبة سواد بمكان المفروض فيه محتوى الرئيسية (قبل وبعد نهاية الحركة)
  badge  الشارة (لونها مميز بالاختبار) كبرت عن مساحتها وهي مستقرة
  gap    أطول فجوة بين فريمين والحركة شغالة  (MAXGAP مللي، الافتراضي ٨٤ = ٥ فريمات)
  motion حركة ناقصة: فريمات أقل من MINMOVE أو أقصر من ١٢٠ مللي (قفزة بدل حركة)
  after  أقل من ٥٠٠ مللي ثابتة بعد آخر تغيير، أو التسجيل خلص قبلها"""
import os, re, subprocess, sys
import numpy as np
W = 132
MAXGAP, MINMOVE, MINDUR, STILL = float(os.environ.get("MAXGAP", 84)), int(os.environ.get("MINMOVE", 5)), 120, 500
def probe(v, what, sel=()):
    return subprocess.check_output(["ffprobe", "-v", "error", *sel, "-show_entries", what, "-of", "csv=p=0", v], text=True).strip().strip(",")
def frames(v, a, b):
    w, h = map(int, probe(v, "stream=width,height", ("-select_streams", "v")).split(",")[:2])
    H = round(h * W / w / 2) * 2
    p = subprocess.run(["ffmpeg", "-v", "info", "-ss", str(max(0, a)), "-t", str(b - a), "-i", v, "-an", "-vf", f"scale={W}:{H}:flags=area,showinfo", "-fps_mode", "passthrough", "-f", "rawvideo", "-pix_fmt", "rgb24", "-"], capture_output=True)
    t = [float(x) for x in re.findall(r"pts_time:\s*([\d.]+)", p.stderr.decode())]
    f = np.frombuffer(p.stdout, np.uint8).reshape(-1, H, W, 3).astype(np.int16); n = min(len(f), len(t)); return np.array(t[:n]), f[:n]
def judge(name, v, a, b, drag=False):
    a = max(0, a); t, f = frames(v, a, b); why = []
    if len(f) < 8: print(f"QA|FAIL|{name}|frames={len(f)} (too few to judge)"); return False
    H = f.shape[1]; body = f[:, int(H * .07):int(H * .885)]; end = body[-1]
    d = np.abs(body - end).max(axis=3).mean(axis=(1, 2)); d0 = max(d.max(), 1)
    n = d / d0; low = np.minimum.accumulate(n); up = float((n - low).max()); at = float(t[int((n - low).argmax())] - t[0])
    lit = end.max(axis=2) > 45; bl = np.array([(x.max(axis=2) < 10)[lit].mean() if lit.any() else 0 for x in body])
    mag = lambda x: ((x[..., 0] > 170) & (x[..., 1] < 110) & (x[..., 2] > 170)).mean()
    m = np.array([mag(x) for x in body]); rest = m[-1]
    moving = np.where(d > 0.8)[0]; last = int(moving[-1]) if len(moving) else 0
    first = np.where(np.abs(body - body[0]).mean(axis=(1, 2, 3)) > 1.5)[0]; s = max(int(first[0]) - 1, 0) if len(first) else 0
    done = min(last + 1, len(t) - 1)          # أول فريم مستقر
    # شاشة ثابتة = المسجل ما يرسل فريمات جديدة. الثبات لين نهاية النافذة، بشرط التسجيل نفسه يغطيها
    cover = min(b, float(probe(v, "format=duration"))) - a
    still = max(0.0, cover - float(t[done])) * 1000
    steps = done - s; dur = float(t[done] - t[s]) * 1000; gap = float(np.diff(t[s:done + 1]).max() * 1000) if done > s else 0
    if d.max() <= 0.8 or not len(first): why.append("no motion at all")
    elif steps < MINMOVE or dur < MINDUR: why.append(f"missing motion ({steps} frames, {dur:.0f}ms)")
    if gap > MAXGAP: why.append(f"frame gap {gap:.0f}ms")
    if up >= (.05 if not drag else .12): why.append(f"went back / repeated at {at:.2f}s")
    if bl[s:].max() >= .35: why.append("black frame")
    if rest > 0 and m[s:].max() >= rest * 1.6 + .002: why.append("badge jumped")
    if still < STILL: why.append(f"only {still:.0f}ms verified after the end")
    print(f"QA|{'FAIL' if why else 'PASS'}|{name}|frames={len(f)} moving={steps} dur={dur:.0f}ms maxgap={gap:.0f}ms up={up:.2f}@{at:.2f}s black={bl[s:].max():.2f} badge={'-' if rest == 0 else f'{m[s:].max() / rest:.2f}x'} still_after={still:.0f}ms" + (" | " + "; ".join(why) if why else ""))
    k = np.linspace(s, min(last + 2, len(t) - 1), 16).astype(int); print("QA|INFO|" + name + "|" + " ".join(f"{(t[i] - t[s]) * 1000:.0f}:{n[i]:.2f}/{bl[i]:.2f}" for i in dict.fromkeys(k)))
    return not why
if __name__ == "__main__":
    v = sys.argv[1]; seen = bad = 0
    if sys.argv[2] == "--win":
        for w in sys.argv[3:]: n, a, b = w.split(":"); seen += 1; bad += not judge(n, v, float(a), float(b), "drag" in n)
    else:
        s0 = float(open(sys.argv[3]).read()); L = [l.split() for l in open(sys.argv[2]) if l.strip()]
        E = {n[4:]: float(t) - s0 for n, t in L if n.startswith("end_")}; S = {n: float(t) - s0 for n, t in L if not n.startswith("end_")}
        for n, a in S.items():
            seen += 1
            if n in E: bad += not judge(n, v, a, E[n], "drag" in n)
            else: bad += 1; print(f"QA|FAIL|{n}|started and never finished (test stopped in the middle)")
    if not seen: bad = 1          # ولا إغلاق انفحص = ما نقول نجح
    print(f"QA|{'PASS' if not bad else 'FAIL'}|frames|windows={seen} bad={bad}")
    sys.exit(1 if bad else 0)
