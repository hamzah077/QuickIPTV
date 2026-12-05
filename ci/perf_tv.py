"""سلاسة واجهة التلفزيون بالريموت: لكل ثيم (الكلاسيكي + ليكود جلاس) نمشي نفس التنقلات ونقيس الإطارات
(dumpsys gfxinfo) ونصوّر + نسجل فيديو. الأنيميشن شغال (مو مطفي) عشان نقيس الحركة الحقيقية."""
import subprocess, time, sys, os, re, json
OUT = sys.argv[1]; os.makedirs(OUT, exist_ok=True)
PKG = "com.urrox.player"
def sh(*a): return subprocess.run(["adb", *a], capture_output=True).stdout
def shot(n): open(f"{OUT}/{n}.png", "wb").write(sh("exec-out", "screencap", "-p")); print("shot", n, flush=True)
def key(k, n=1, gap=0.45):
    for _ in range(n): sh("shell", "input", "keyevent", str(k)); time.sleep(gap)
UP, DOWN, LEFT, RIGHT, OK, BACK = 19, 20, 21, 22, 23, 4
results = {}

def gfx_reset(): sh("shell", "dumpsys", "gfxinfo", PKG, "reset")
def gfx(name):
    t = sh("shell", "dumpsys", "gfxinfo", PKG).decode(errors="ignore")
    def g(p):
        m = re.search(p, t); return m.group(1) if m else None
    r = {"frames": g(r"Total frames rendered: (\d+)"), "janky": g(r"Janky frames: (\d+ \([\d.]+%\))"),
         "p50": g(r"50th percentile: (\d+)ms"), "p90": g(r"90th percentile: (\d+)ms"),
         "p95": g(r"95th percentile: (\d+)ms"), "p99": g(r"99th percentile: (\d+)ms"),
         "slow_ui": g(r"Number Slow UI thread: (\d+)"), "slow_draw": g(r"Number Slow issue draw commands: (\d+)"),
         "slow_bitmap": g(r"Number Slow bitmap uploads: (\d+)")}
    results[name] = r; print(name, r, flush=True)
    open(f"{OUT}/gfx_{name}.txt", "w").write(t)

def scenario(name, fn, rec=False):
    if rec: rp = subprocess.Popen(["adb", "shell", "screenrecord", "--time-limit", "25", "--bit-rate", "6000000", f"/sdcard/{name}.mp4"])
    gfx_reset(); fn(); time.sleep(0.8); gfx(name)
    if rec:
        rp.wait(); time.sleep(1); sh("pull", f"/sdcard/{name}.mp4", f"{OUT}/{name}.mp4")

for theme in ["classic", "glass"]:
    sh("shell", "am", "force-stop", PKG); time.sleep(1)
    sh("logcat", "-c")
    sh("shell", "am", "start", "-n", f"{PKG}/.MainActivity", "-e", "server", "http://10.0.2.2:8000", "-e", "user", "test", "-e", "pass", "test", "-e", "tvTheme", theme)
    time.sleep(12); shot(f"{theme}_01_home")
    T = theme
    # ١) الرئيسية: نزول بين الصفوف ورجوع لفوق
    scenario(f"{T}_a_rows_down_up", lambda: (key(DOWN, 6), key(UP, 6)), rec=True)
    shot(f"{T}_02_after_rows")
    # ٢) تمرير سريع داخل صف (ضغطات متتالية مثل ضغط مطوّل)
    key(DOWN, 1)
    scenario(f"{T}_b_row_fast", lambda: (key(LEFT, 12, gap=0.12), key(RIGHT, 12, gap=0.12)), rec=True)
    shot(f"{T}_03_row")
    # ٣) فتح القائمة الجانبية وقفلها والتنقل فيها
    scenario(f"{T}_c_rail", lambda: (key(RIGHT, 8, gap=0.15), time.sleep(0.6), key(DOWN, 3), key(UP, 3), key(LEFT, 1), time.sleep(0.6)), rec=True)
    shot(f"{T}_04_rail_closed")
    # ٤) صفحة فيلم/مسلسل: فتح ورجوع
    key(UP, 6); key(DOWN, 1)
    scenario(f"{T}_d_details", lambda: (key(OK), time.sleep(3), key(DOWN, 2), key(LEFT, 4, gap=0.25), key(BACK, 1), time.sleep(1.5)), rec=True)
    # ٥) الأفلام: من القائمة
    key(RIGHT, 8, gap=0.15); key(DOWN, 4); key(OK); time.sleep(5); shot(f"{T}_05_section")
    scenario(f"{T}_e_section_scroll", lambda: (key(DOWN, 5), key(LEFT, 6, gap=0.2), key(UP, 5)), rec=True)
    # ٦) المباشر: تنقل بالقنوات وتشغيل معاينة
    key(RIGHT, 8, gap=0.15); key(UP, 1); key(OK); time.sleep(6); shot(f"{T}_06_live")
    scenario(f"{T}_f_live_list", lambda: (key(DOWN, 10, gap=0.15), key(UP, 10, gap=0.15)), rec=True)
    key(OK); time.sleep(6); shot(f"{T}_07_live_preview")
    scenario(f"{T}_g_full_and_back", lambda: (key(OK), time.sleep(4), key(BACK), time.sleep(3)), rec=True)
    shot(f"{T}_08_back_live")
    lc = sh("logcat", "-d").decode(errors="ignore")
    skipped = [int(m) for m in re.findall(r"Choreographer.*Skipped (\d+) frames", lc)]
    results[f"{T}_choreographer_skipped"] = {"count": len(skipped), "max": max(skipped) if skipped else 0, "total": sum(skipped)}
    crashes = re.findall(r"FATAL EXCEPTION.*", lc)
    results[f"{T}_crashes"] = len(crashes)
    open(f"{OUT}/{T}_logcat.txt", "w").write(lc)

json.dump(results, open(f"{OUT}/perf.json", "w"), ensure_ascii=False, indent=1)
