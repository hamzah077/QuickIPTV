"""سلاسة واجهة التلفزيون بالريموت: لكل ثيم (الكلاسيكي + ليكود جلاس) نفس التنقلات.
نقيس شغل الخيط الرئيسي من atrace (Choreographer#doFrame وما تحته) — هذا ما يعتمد على كرت الشاشة
(المحاكي بدون GPU = أرقام الرسم نفسها ما تمثل الجهاز). ونصوّر + نسجل فيديو."""
import subprocess, time, sys, os, re, json
OUT = sys.argv[1]; os.makedirs(OUT, exist_ok=True)
PKG = "com.urrox.player"
def sh(*a): return subprocess.run(["adb", *a], capture_output=True).stdout
def shot(n): open(f"{OUT}/{n}.png", "wb").write(sh("exec-out", "screencap", "-p")); print("shot", n, flush=True)
def key(k, n=1, gap=0.45):
    for _ in range(n): sh("shell", "input", "keyevent", str(k)); time.sleep(gap)
UP, DOWN, LEFT, RIGHT, OK, BACK = 19, 20, 21, 22, 23, 4

def scenario(name, fn, secs=14):
    tr = subprocess.Popen(["adb", "shell", f"atrace -t {secs} -b 32768 gfx view input am"], stdout=open(f"{OUT}/trace_{name}.txt", "wb"))
    rp = subprocess.Popen(["adb", "shell", "screenrecord", "--time-limit", str(secs), "--bit-rate", "4000000", f"/sdcard/{name}.mp4"])
    time.sleep(1.2)
    sh("shell", "dumpsys", "gfxinfo", PKG, "reset")
    fn()
    tr.wait(); rp.wait(); time.sleep(1)
    open(f"{OUT}/gfx_{name}.txt", "wb").write(sh("shell", "dumpsys", "gfxinfo", PKG))
    sh("pull", f"/sdcard/{name}.mp4", f"{OUT}/{name}.mp4")
    print("done", name, flush=True)

# اشتراك حقيقي من أسرار GitHub (لو موجودة) وإلا السيرفر الوهمي
SERVER = os.environ.get("IPTV_SERVER") or "http://10.0.2.2:8000"
USER = os.environ.get("IPTV_USER") or "test"
PASS = os.environ.get("IPTV_PASS") or "test"
REAL = bool(os.environ.get("IPTV_SERVER"))
print("server:", "real" if REAL else "mock", flush=True)
pids = {}
for theme in ["classic", "glass"]:
    sh("shell", "am", "force-stop", PKG); time.sleep(1)
    sh("logcat", "-c")
    sh("shell", "am", "start", "-n", f"{PKG}/.MainActivity", "-e", "server", SERVER, "-e", "user", USER, "-e", "pass", PASS, "-e", "tvTheme", theme)
    time.sleep(60 if REAL and theme == "classic" else (30 if REAL else 14))      # الحقيقي: القوائم كبيرة
    pids[theme] = sh("shell", "pidof", PKG).decode().strip()
    T = theme; shot(f"{T}_01_home")
    # ١) الرئيسية: نزول بين الصفوف ورجوع للإعلان
    scenario(f"{T}_a_rows", lambda: (key(DOWN, 5, gap=0.7), key(UP, 5, gap=0.7)))
    # ٢) صف الأفلام: تمرير سريع (مثل ضغط مطوّل) ورجوع
    key(DOWN, 2, gap=0.8); time.sleep(1); shot(f"{T}_02_movies_row")
    scenario(f"{T}_b_row_fast", lambda: (key(LEFT, 10, gap=0.15), time.sleep(1), key(RIGHT, 10, gap=0.15)))
    # ٣) صفحة الفيلم: فتح، تنقل، رجوع
    scenario(f"{T}_c_details", lambda: (key(OK), time.sleep(3.5), key(DOWN, 1, gap=0.8), key(LEFT, 2, gap=0.6), key(BACK), time.sleep(2.5)), secs=16)
    shot(f"{T}_03_after_details")
    # ٤) القائمة الجانبية: فتح، تنقل، قفل
    scenario(f"{T}_d_rail", lambda: (key(RIGHT, 9, gap=0.2), time.sleep(1), key(DOWN, 3, gap=0.6), key(UP, 3, gap=0.6), key(LEFT), time.sleep(1.5)))
    # ٥) الأفلام: الدخول من القائمة والتمرير
    key(RIGHT, 9, gap=0.2); time.sleep(0.8); key(DOWN, 4, gap=0.5)
    scenario(f"{T}_e_movies", lambda: (key(OK), time.sleep(4), key(DOWN, 3, gap=0.7), key(LEFT, 5, gap=0.3), key(UP, 3, gap=0.7)), secs=16)
    shot(f"{T}_04_movies")
    # ٦) المباشر: القنوات
    key(RIGHT, 9, gap=0.2); time.sleep(0.8); key(UP, 1, gap=0.5)
    scenario(f"{T}_f_live", lambda: (key(OK), time.sleep(5), key(DOWN, 8, gap=0.25), key(UP, 8, gap=0.25)), secs=16)
    shot(f"{T}_05_live")
    lc = sh("logcat", "-d").decode(errors="ignore")
    open(f"{OUT}/{T}_logcat.txt", "w").write(lc)

json.dump(pids, open(f"{OUT}/pids.json", "w"))
