package com.urrox.player

import android.app.Dialog
import android.content.Context
import android.content.Intent
import android.graphics.drawable.ColorDrawable
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.TextView
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONArray
import java.io.File
import java.net.HttpURLConnection
import java.net.URL

/**
 * تحديث التطبيق نفسه من إصدارات GitHub:
 * يفحص آخر إصدار (رامون من إصدارات رامون، والعادي من العادية) → يحمّله داخل التطبيق بالتقدم → يفتح المثبت.
 */
object AppUpdate {
    private const val API = "https://api.github.com/repos/hamzah077/QuickIPTV/releases?per_page=15"

    class Release(val build: Int, val name: String, val url: String, val size: Long, val notes: String)

    /** حالة التحميل (تعيش حتى لو انقفلت النافذة) */
    var job: Job? = null
    var done = 0L; var total = 0L; var speed = 0L   // بايت، بايت/ثانية
    var ready: File? = null
    var pending: Release? = null
    var awaitingPermission = false
    private var listener: (() -> Unit)? = null
    fun listen(l: (() -> Unit)?) { listener = l }
    private fun notifyUi() = listener?.invoke()

    fun ramon(c: Context) = c.resources.getBoolean(R.bool.is_ramon)

    fun versionName(c: Context): String = runCatching {
        c.packageManager.getPackageInfo(c.packageName, 0).versionName
    }.getOrNull() ?: "1.0"

    /** رقم البناء من "1.0.N" */
    fun currentBuild(c: Context): Int = versionName(c).substringAfterLast('.').toIntOrNull() ?: 0

    /** يرجع الإصدار الأحدث لو فيه (على خيط الخلفية) */
    fun check(c: Context): Release? {
        val con = (URL(API).openConnection() as HttpURLConnection).apply {
            connectTimeout = 12000; readTimeout = 15000
            setRequestProperty("Accept", "application/vnd.github+json")
            setRequestProperty("User-Agent", "URROX-Player")
        }
        val body = try {
            if (con.responseCode !in 200..299) error("تعذر الاتصال بخادم التحديثات (${con.responseCode})")
            con.inputStream.bufferedReader().use { it.readText() }
        } finally { con.disconnect() }
        val ram = ramon(c)
        val asset = if (ram) "URROX-RaMoN-universal-release.apk" else "URROX-universal-release.apk"
        val arr = JSONArray(body)
        var best: Release? = null
        for (i in 0 until arr.length()) {
            val r = arr.getJSONObject(i)
            if (r.optBoolean("draft") || r.optBoolean("prerelease")) continue
            val tag = r.optString("tag_name")
            if (tag.endsWith("-ramon") != ram) continue
            val n = Regex("""v1\.0\.(\d+)""").find(tag)?.groupValues?.get(1)?.toIntOrNull() ?: continue
            val assets = r.optJSONArray("assets") ?: continue
            for (j in 0 until assets.length()) {
                val a = assets.getJSONObject(j)
                if (a.optString("name") != asset) continue
                if (best == null || n > best.build)
                    best = Release(n, "1.0.$n", a.optString("browser_download_url"), a.optLong("size"), r.optString("body").trim())
            }
        }
        Store.appLastCheck = System.currentTimeMillis()
        return best?.takeIf { it.build > currentBuild(c) }
    }

    fun file(c: Context): File = File(c.externalCacheDir ?: c.cacheDir, "update.apk")

    fun start(a: MainActivity, r: Release, onReady: () -> Unit) {
        if (job?.isActive == true) return
        pending = r; ready = null; done = 0; total = r.size; speed = 0
        job = a.scope.launch {
            val f = file(a)
            val ok = withContext(Bg.io) {
                runCatching {
                    f.delete()
                    var url = r.url; var con: HttpURLConnection
                    var hops = 0
                    while (true) {         // GitHub يحوّل لخادم التخزين
                        con = (URL(url).openConnection() as HttpURLConnection).apply {
                            instanceFollowRedirects = false; connectTimeout = 15000; readTimeout = 20000
                            setRequestProperty("User-Agent", "URROX-Player")
                        }
                        val code = con.responseCode
                        if (code in 300..399 && hops++ < 6) { url = con.getHeaderField("Location"); con.disconnect(); continue }
                        if (code !in 200..299) error("HTTP $code")
                        break
                    }
                    con.getHeaderField("Content-Length")?.toLongOrNull()?.takeIf { it > 0 }?.let { total = it }
                    val buf = ByteArray(64 * 1024)
                    var lastT = System.currentTimeMillis(); var lastB = 0L; var lastUi = 0L
                    con.inputStream.use { inp ->
                        f.outputStream().use { out ->
                            while (isActive) {
                                val n = inp.read(buf); if (n < 0) break
                                out.write(buf, 0, n); done += n
                                val now = System.currentTimeMillis()
                                if (now - lastT >= 700) { speed = (done - lastB) * 1000 / (now - lastT); lastT = now; lastB = done }
                                if (now - lastUi >= 250) { lastUi = now; a.runOnUiThread { notifyUi() } }
                            }
                        }
                    }
                    con.disconnect()
                    isActive && (total <= 0 || done >= total)
                }.getOrDefault(false)
            }
            if (ok) { ready = f; notifyUi(); onReady() }
            else if (isActive) { f.delete(); a.toast("تعذر تحميل التحديث — تأكد من الإنترنت") }
        }
    }

    fun cancel(c: Context) { job?.cancel(); job = null; pending = null; ready = null; file(c).delete() }

    /** يفتح مثبت النظام (ويطلب صلاحية "تثبيت التطبيقات" لو ما عطاها) */
    fun install(a: MainActivity, f: File) {
        if (Build.VERSION.SDK_INT >= 26 && !a.packageManager.canRequestPackageInstalls()) {
            a.toast("فعّل «السماح من هذا المصدر» وارجع")
            awaitingPermission = true          // لما يرجع للتطبيق تنفتح نافذة التحديث من جديد
            runCatching {
                a.startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:${a.packageName}")))
            }
            return
        }
        val uri = if (Build.VERSION.SDK_INT >= 24)
            androidx.core.content.FileProvider.getUriForFile(a, "${a.packageName}.update", f)
        else Uri.fromFile(f)
        val i = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, "application/vnd.android.package-archive")
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        runCatching { a.startActivity(i) }.onFailure { a.toast("تعذر فتح المثبت") }
    }

    fun mb(b: Long) = String.format(java.util.Locale.US, "%.1f", b / 1048576.0)
    fun eta(): String {
        if (speed <= 0 || total <= 0) return "—"
        val s = ((total - done) / speed).toInt()
        return if (s >= 60) "${s / 60} د ${s % 60} ث" else "$s ث"
    }
}

// ---------------- الواجهة ----------------

private fun MainActivity.updateBox(): LinearLayout = LinearLayout(this).apply {
    orientation = LinearLayout.VERTICAL; layoutDirection = View.LAYOUT_DIRECTION_RTL
    // مسافة كافية حول الأزرار: التحديد يكبرها شوي (ما تنقص من الأطراف) — وبدون قص على حدود اللوحة
    setPadding(dp(22), dp(20), dp(22), dp(22))
    background = if (Glass.on && tv) Glass.Pane(this, dpf(22f), dark = true) else rounded(0xFF1C1F25.toInt(), dpf(22f))
    clipChildren = false; clipToPadding = false
}

/** أزرار اللوحة: ارتفاع ثابت يكفي الكتابة (ما تنقص)، وتكبير التحديد أخف */
private fun MainActivity.dialogButton(label: String, primary: Boolean = false, onClick: () -> Unit): View =
    button(label, primary = primary, onClick = onClick).apply {
        minimumHeight = dp(48)
        setPadding(dp(14), dp(12), dp(14), dp(12))
        focusScale(1.02f)
    }

private fun MainActivity.showDialog(d: Dialog, box: View, focus: View?) {
    d.requestWindowFeature(android.view.Window.FEATURE_NO_TITLE)
    d.setContentView(box)
    d.installFocusInk()
    d.window?.setBackgroundDrawable(ColorDrawable(0))
    d.window?.setLayout(minOf(dp(if (tv) 480 else 380), resources.displayMetrics.widthPixels - dp(32)), ViewGroup.LayoutParams.WRAP_CONTENT)
    Glass.blurDialog(d)
    d.show()
    focus?.requestFocus()
}

/** الفحص: يدوي (من الإعدادات) يطلع تنبيه لو ما فيه جديد، وتلقائي يسكت */
fun MainActivity.checkAppUpdate(manual: Boolean, onChecked: () -> Unit = {}) {
    AppUpdate.ready?.let { if (manual) { showUpdateReady(it); return } }
    if (AppUpdate.job?.isActive == true) { if (manual) showUpdateProgress(); return }
    if (manual) toast("جار البحث عن تحديثات…")
    scope.launch {
        val r = runCatching { withContext(Bg.io) { AppUpdate.check(this@checkAppUpdate) } }
        onChecked()
        r.onSuccess { rel ->
            if (rel != null) showUpdateOffer(rel)
            else if (manual) toast("عندك آخر إصدار ${AppUpdate.versionName(this@checkAppUpdate)}")
        }.onFailure { if (manual) toast(it.message ?: "تعذر البحث عن تحديثات") }
    }
}

private var checkedThisLaunch = false

/** كل ما ينفتح التطبيق: فحص صامت، ولو فيه تحديث تطلع النافذة */
fun MainActivity.autoCheckAppUpdate() {
    if (!Store.appAutoCheck || checkedThisLaunch) return
    checkedThisLaunch = true
    scope.launch { delay(3000); checkAppUpdate(manual = false) }
}

private fun MainActivity.showUpdateOffer(r: AppUpdate.Release) {
    val d = Dialog(this)
    val box = updateBox()
    box.addView(text("تحديث جديد", 18f, C.TEXT, bold = true))
    box.addView(text("الإصدار ${r.name} · الحالي ${AppUpdate.versionName(this)}", 13f, C.MUTED), lp(MATCH, WRAP).apply { topMargin = dp(4) })
    if (r.size > 0) box.addView(text("الحجم ${AppUpdate.mb(r.size)} MB", 12.5f, C.MUTED), lp(MATCH, WRAP).apply { topMargin = dp(10) })
    val go = dialogButton("تحديث الآن", primary = true) { d.dismiss(); AppUpdate.start(this, r) { onUpdateReady() }; showUpdateProgress() }
    val later = dialogButton("لاحقا") { d.dismiss() }
    box.addView(go, lp(MATCH, WRAP).apply { topMargin = dp(16) })
    box.addView(later, lp(MATCH, WRAP).apply { topMargin = dp(10) })
    showDialog(d, box, go)
}

private var miniBar: View? = null

private fun MainActivity.showUpdateProgress() {
    hideMiniBar()
    val r = AppUpdate.pending ?: return
    val d = Dialog(this)
    val box = updateBox()
    val head = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL }
    head.addView(text("جار تحميل التحديث", 17f, C.TEXT, bold = true), lp(0, WRAP, 1f))
    val pct = text("0٪", 17f, C.TEXT, bold = true)
    head.addView(pct)
    box.addView(head)
    box.addView(text("الإصدار ${r.name}", 13f, C.MUTED), lp(MATCH, WRAP).apply { topMargin = dp(2) })
    val bar = ProgressBar(this, null, android.R.attr.progressBarStyleHorizontal).apply {
        max = 1000; progressTintList = android.content.res.ColorStateList.valueOf(C.TEXT)
        progressBackgroundTintList = android.content.res.ColorStateList.valueOf(0x33FFFFFF)
    }
    box.addView(bar, lp(MATCH, dp(10)).apply { topMargin = dp(14) })
    val sizeT = text("", 12.5f, C.MUTED)
    val etaT = text("", 12.5f, C.MUTED)
    val info = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL }
    info.addView(sizeT, lp(0, WRAP, 1f)); info.addView(etaT)
    box.addView(info, lp(MATCH, WRAP).apply { topMargin = dp(8) })
    fun refresh() {
        val t = AppUpdate.total; val p = if (t > 0) (AppUpdate.done * 1000 / t).toInt() else 0
        bar.progress = p; pct.text = "${p / 10}٪"
        sizeT.text = "${AppUpdate.mb(AppUpdate.done)} من ${AppUpdate.mb(t)} MB"
        etaT.text = "${AppUpdate.mb(AppUpdate.speed)} MB/ث · باقي ${AppUpdate.eta()}"
    }
    refresh()
    val hide = dialogButton("إخفاء — يكمل بالخلفية") { d.dismiss() }
    val cancel = dialogButton("إلغاء") { AppUpdate.cancel(this); d.dismiss() }
    box.addView(hide, lp(MATCH, WRAP).apply { topMargin = dp(16) })
    box.addView(cancel, lp(MATCH, WRAP).apply { topMargin = dp(10) })
    d.setOnDismissListener {
        AppUpdate.listen(null)
        if (AppUpdate.job?.isActive == true && AppUpdate.ready == null) showMiniBar()
    }
    AppUpdate.listen {
        if (AppUpdate.ready != null) { if (d.isShowing) d.dismiss() } else refresh()
    }
    showDialog(d, box, hide)
}

/** شريط صغير بالزاوية وقت التحميل بالخلفية (يفتح النافذة باللمس) */
private fun MainActivity.showMiniBar() {
    hideMiniBar()
    val root = window.decorView as? FrameLayout ?: return
    val pill = LinearLayout(this).apply {
        orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL; layoutDirection = View.LAYOUT_DIRECTION_RTL
        setPadding(dp(14), dp(8), dp(14), dp(8))
        background = if (Glass.on && tv) Glass.Pane(this, dpf(20f), dark = true) else rounded(0xE61C1F25.toInt(), dpf(20f))
        elevation = dpf(6f)
    }
    val t = text("تحديث 0٪", 12.5f, C.TEXT, bold = true)
    pill.addView(ProgressBar(this).apply { indeterminateTintList = android.content.res.ColorStateList.valueOf(C.TEXT) }, lp(dp(16), dp(16)).apply { marginEnd = dp(8) })
    pill.addView(t)
    if (!tv) pill.setOnClickListener { showUpdateProgress() }
    root.addView(pill, FrameLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.BOTTOM or Gravity.START).apply {
        marginStart = dp(if (tv) 40 else 16); bottomMargin = dp(if (tv) 30 else 90)
    })
    miniBar = pill
    AppUpdate.listen {
        val tt = AppUpdate.total
        t.text = "تحديث ${if (tt > 0) AppUpdate.done * 100 / tt else 0}٪"
    }
}

private fun hideMiniBar() {
    miniBar?.let { (it.parent as? ViewGroup)?.removeView(it) }
    miniBar = null
}

private fun MainActivity.onUpdateReady() {
    hideMiniBar(); AppUpdate.listen(null)
    AppUpdate.ready?.let { showUpdateReady(it) }
}

/** رجع من إعدادات «تثبيت التطبيقات»: نفتح نافذة «التحديث جاهز» من جديد */
fun MainActivity.resumeAppUpdate() {
    if (!AppUpdate.awaitingPermission) return
    AppUpdate.awaitingPermission = false
    val f = AppUpdate.ready?.takeIf { it.exists() } ?: return
    window.decorView.post { showUpdateReady(f) }
}

private var readyDialog: Dialog? = null

private fun MainActivity.showUpdateReady(f: File) {
    if (isFinishing) return
    readyDialog?.takeIf { it.isShowing }?.dismiss()
    val d = Dialog(this)
    readyDialog = d
    val box = updateBox()
    box.addView(text("التحديث جاهز", 18f, C.TEXT, bold = true))
    box.addView(text("الإصدار ${AppUpdate.pending?.name ?: ""} نزل — اضغط تثبيت لإكمال التحديث", 13.5f, C.MUTED, lines = 0), lp(MATCH, WRAP).apply { topMargin = dp(10) })
    val inst = dialogButton("تثبيت", primary = true) { d.dismiss(); AppUpdate.install(this, f) }
    val later = dialogButton("لاحقا") { d.dismiss() }
    box.addView(inst, lp(MATCH, WRAP).apply { topMargin = dp(16) })
    box.addView(later, lp(MATCH, WRAP).apply { topMargin = dp(10) })
    showDialog(d, box, inst)
}

/** صف الإعدادات: «تحديث التطبيق» */
fun MainActivity.appUpdateRow(): LinearLayout {
    fun sub(): String {
        val last = Store.appLastCheck
        val when_ = if (last <= 0) "لم يتم الفحص" else "آخر فحص " + java.text.SimpleDateFormat("yyyy/MM/dd HH:mm", java.util.Locale.US).format(java.util.Date(last))
        return "الإصدار ${AppUpdate.versionName(this)} · $when_"
    }
    lateinit var row: LinearLayout
    row = listRow(R.drawable.ic_refresh, "تحديث التطبيق", subtitle = sub()) {
        checkAppUpdate(manual = true) { row.findViewWithTag<TextView>("subtitle")?.text = sub() }
    }
    return row
}

/** صف الإعدادات: «فحص تلقائي للتحديثات» */
fun MainActivity.appAutoCheckRow(): LinearLayout {
    fun v() = if (Store.appAutoCheck) "تشغيل" else "إيقاف"
    lateinit var row: LinearLayout
    row = listRow(R.drawable.ic_refresh, "فحص تلقائي للتحديثات", v()) {
        Store.appAutoCheck = !Store.appAutoCheck
        row.findViewWithTag<TextView>("value")?.text = v()
    }
    return row
}
