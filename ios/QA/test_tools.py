"""اختبار أدوات الاختبار نفسها: فيديوهات مصنوعة لكل عيب، وxcodebuild وهمي. بدون محاكي ولا نت.
python3 ios/QA/test_tools.py      (يحتاج ffmpeg وnumpy؛ يرجع 1 لو فشل شي)"""
import os, pathlib, re, subprocess, sys, tempfile
import numpy as np
Q = pathlib.Path(__file__).resolve().parent; T = pathlib.Path(tempfile.mkdtemp()); bad = 0
def ok(c, w):
    global bad; print(("PASS " if c else "FAIL ") + w); bad += not c
W, H, FPS = 132, 286, 60
rng = np.random.default_rng(1); HOME = np.kron(rng.integers(60, 230, (22, 11, 3), np.uint8), np.ones((13, 12, 1), np.uint8))
PAGE = np.full((H, W, 3), (30, 60, 120), np.uint8)
def mix(p):          # p = كم باقي من الصفحة (1 مفتوحة، 0 مقفولة)
    o = HOME.copy(); h = int(H * p); 
    if h: o[H - h:] = PAGE[H - h:]
    return o
def video(name, prog, drop=(), black=()):
    f = T / f"{name}.mkv"; keep = [i for i in range(len(prog)) if i not in drop]
    raw = b"".join((np.zeros_like(HOME) if i in black else mix(prog[i])).tobytes() for i in keep)
    # كل فريم بوقته الفعلي: الفريمات الناقصة تبقى فجوة
    ts = "+".join(f"eq(N,{n})*{i}" for n, i in enumerate(keep) if i)
    r = subprocess.run(["ffmpeg", "-v", "error", "-y", "-f", "rawvideo", "-pix_fmt", "rgb24", "-s", f"{W}x{H}", "-r", str(FPS), "-i", "-", "-filter_script:v", str(T / "s"), "-fps_mode", "passthrough", "-c:v", "ffv1", "-pix_fmt", "bgr0", str(f)], input=raw, capture_output=True) if (T / "s").write_text(f"setpts='({ts})/{FPS}/TB'") else None
    assert r.returncode == 0, r.stderr.decode()[-400:]
    return f
def run(f, end, name="x"):
    r = subprocess.run([sys.executable, str(Q / "dismiss_frames.py"), str(f), "--win", f"{name}:0:{end}"], capture_output=True, text=True); return r.returncode, r.stdout + r.stderr
ease = lambda n: [(1 - i / n) ** 2 for i in range(n)]
hold, tail = [1.0] * 12, [0.0] * 60
good = hold + ease(20) + tail; sec = lambda p: len(p) / FPS
rc, o = run(video("good", good), sec(good)); ok(rc == 0, "إغلاق سليم ينجح"); 
if rc: print(o)
def fails(w, f, end, word): rc, o = run(f, end); ok(rc == 1 and word in o, f"{w} ← يفشل ({word})"); (rc == 1 and word in o) or print(o)
fails("فجوة ١٥٠ مللي وسط الحركة", video("gap", good, drop=range(17, 26)), sec(good), "frame gap")
fails("قفزة بدون حركة", video("jump", hold + tail), sec(hold + tail), "missing motion")
fails("ما فيه أي حركة", video("none", [0.0] * 60), 1, "no motion")
twice = hold + ease(14) + [0.6, 0.8] + ease(14) + tail; fails("إغلاق مرتين", video("twice", twice), sec(twice), "repeated")
fails("فريم أسود بالنص", video("black", good, black=[20, 21]), sec(good), "black frame")
fails("ومضة سودا بعد ما خلصت", video("late", good, black=[70]), sec(good), "black frame")
short = hold + ease(20) + [0.0] * 12; fails("التسجيل وقف قبل ٥٠٠ مللي", video("short", short), 3, "verified after")
v = video("m", good); (T / "r").write_text("100"); mk = T / "marks"
def marks(s): mk.write_text(s); return subprocess.run([sys.executable, str(Q / "dismiss_frames.py"), str(v), str(mk), str(T / "r")], capture_output=True, text=True).returncode
ok(marks(f"a 100\nend_a {100 + sec(good)}\n") == 0, "ملف العلامات: إغلاق كامل ينجح"); ok(marks("a 100\n") == 1, "إغلاق بدأ وما انتهى ← يفشل"); ok(marks("") == 1, "ولا إغلاق انفحص ← يفشل")

fake = T / "xcodebuild"; fake.write_text('#!/bin/bash\nprintf "$OUT"\nexit ${RC:-0}\n'); fake.chmod(0o755)
def xc(out, rc=0, want=2): return subprocess.run([str(Q / "run_xctest.sh"), str(want), r"^QA\||Test Case", "-", str(fake)], env={**os.environ, "OUT": out, "RC": str(rc)}, capture_output=True, text=True).returncode
two = "Test Case 'a' passed (1 s)\\nTest Case 'b' passed (1 s)\\n"
ok(xc(two) == 0, "اختبارين نجحوا = نجاح"); ok(xc(two, 65) != 0, "xcodebuild رجع 65 ← يفشل"); ok(xc("Test Case 'a' passed\\nTest Case 'b' failed\\n") != 0, "اختبار فاشل ← يفشل")
ok(xc("Test Case 'a' passed\\n") != 0, "اختبار ما اشتغل (انهيار) ← يفشل"); ok(xc("") != 0, "ولا اختبار ← يفشل"); ok(xc("QA|FAIL|x\\n" + two) != 0, "QA|FAIL ← يفشل")

# ما فيه ملف فحص للآيفون يبلع الفشل
for y in ["iphone-qa.yml", "iphone-live.yml"]:
    s = (Q.parents[1] / ".github/workflows" / y).read_text(); L = [l for l in s.splitlines() if "test-without-building" in l]
    ok(L and all("run_xctest.sh" in l for l in L), f"{y}: الاختبارات عن طريق run_xctest.sh")
    i = s.index("test-without-building"); ok("|| true" not in s[i:i + 420].split("if [ -n")[0].split("xcrun simctl erase")[0], f"{y}: ما فيه || true بعد الاختبارات")
print(f"{'PASS' if not bad else 'FAIL'} tools, failed={bad}"); sys.exit(1 if bad else 0)
