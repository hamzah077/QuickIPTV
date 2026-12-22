"""يحلل إغلاق صفحة الفيلم من الفريمات المعروضة فعلا (نص فقط، ما يحفظ صور).
python3 dismiss_frames.py video.mp4 marks.txt recstart   |   python3 dismiss_frames.py video.mp4 --win name:start:end ...
لكل إغلاق نقارن كل فريم بالشاشة النهائية المستقرة:
  up    = أكبر رجوع لورا (الفرق عن النهاية زاد بعد ما نزل). إغلاق واحد = قريب من صفر، إغلاقين = كبير
  black = أكبر نسبة سواد بمكان المفروض فيه محتوى الرئيسية
  badge = أكبر مساحة للشارة (لونها مميز بالاختبار) مقارنة بمساحتها وهي مستقرة
  after = كم مللي ثابتة بعد آخر تغيير، وهل تغير شي بعد الاستقرار"""
import subprocess, sys
import numpy as np
W = 132
def frames(v, a, b):
    w, h = map(int, subprocess.check_output(["ffprobe", "-v", "error", "-select_streams", "v", "-show_entries", "stream=width,height", "-of", "csv=p=0", v], text=True).strip().strip(",").split(","))
    H = round(h * W / w / 2) * 2
    p = subprocess.run(["ffmpeg", "-v", "info", "-ss", str(max(0, a)), "-t", str(b - a), "-i", v, "-an", "-vf", f"scale={W}:{H}:flags=area,showinfo", "-fps_mode", "passthrough", "-f", "rawvideo", "-pix_fmt", "rgb24", "-"], capture_output=True)
    import re
    t = [float(x) for x in re.findall(r"pts_time:\s*([\d.]+)", p.stderr.decode())]
    f = np.frombuffer(p.stdout, np.uint8).reshape(-1, H, W, 3).astype(np.int16); n = min(len(f), len(t)); return np.array(t[:n]), f[:n]
def judge(name, v, a, b, drag=False, strict=True):
    t, f = frames(v, a, b)
    if len(f) < 8: print(f"QA|FAIL|{name}|frames={len(f)}"); return False
    H = f.shape[1]; body = f[:, int(H * .07):int(H * .885)]; end = body[-1]
    d = np.abs(body - end).max(axis=3).mean(axis=(1, 2)); d0 = max(d.max(), 1)
    n = d / d0; low = np.minimum.accumulate(n); up = float((n - low).max()); at = float(t[int((n - low).argmax())] - t[0])
    lit = end.max(axis=2) > 45; bl = np.array([(x.max(axis=2) < 10)[lit].mean() if lit.any() else 0 for x in body])
    mag = lambda x: ((x[..., 0] > 170) & (x[..., 1] < 110) & (x[..., 2] > 170)).mean()
    m = np.array([mag(x) for x in body]); rest = m[-1]
    moving = np.where(d > 0.8)[0]; last = moving[-1] if len(moving) else 0; still = float(t[-1] - t[min(last + 1, len(t) - 1)]) * 1000
    first = np.where(np.abs(body - body[0]).mean(axis=(1, 2, 3)) > 1.5)[0]; s = first[0] if len(first) else 0
    gap = float(np.diff(t[s:last + 1]).max() * 1000) if last > s + 1 else 0
    ok = up < (.05 if not drag else .12) and bl[s:].max() < .35 and (rest == 0 or m[s:].max() < rest * 1.6 + .002) and still >= 500
    print(f"QA|{'PASS' if ok else 'FAIL'}|{name}|frames={len(f)} moving={last - s + 1} dur={float(t[last] - t[s]) * 1000:.0f}ms maxgap={gap:.0f}ms up={up:.2f}@{at:.2f}s black={bl[s:].max():.2f} badge={'-' if rest == 0 else f'{m[s:].max() / rest:.2f}x'} still_after={still:.0f}ms")
    k = np.linspace(s, min(last + 2, len(t) - 1), 16).astype(int); print("QA|INFO|" + name + "|" + " ".join(f"{(t[i] - t[s]) * 1000:.0f}:{n[i]:.2f}/{bl[i]:.2f}" for i in dict.fromkeys(k)))
    return ok
if __name__ == "__main__":
    v = sys.argv[1]
    if sys.argv[2] == "--win":
        for w in sys.argv[3:]: n, a, b = w.split(":"); judge(n, v, float(a), float(b))
    else:
        s0 = float(open(sys.argv[3]).read()); L = [l.split() for l in open(sys.argv[2]) if l.strip()]; bad = 0
        E = {n[4:]: float(t) - s0 for n, t in L if n.startswith("end_")}
        for n, x in L:
            if n in E: bad += not judge(n, v, float(x) - s0, E[n], "drag" in n)
        print(f"QA|{'PASS' if not bad else 'FAIL'}|frames|windows={len(E)} bad={bad}")
