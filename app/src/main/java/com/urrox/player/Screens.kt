package com.urrox.player

import androidx.core.graphics.drawable.toBitmap
import android.app.AlertDialog
import android.content.Intent
import android.text.InputType
import android.view.Gravity
import android.view.KeyEvent
import android.view.View
import android.view.inputmethod.EditorInfo
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.HorizontalScrollView
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import androidx.recyclerview.widget.GridLayoutManager
import androidx.recyclerview.widget.LinearLayoutManager
import androidx.recyclerview.widget.RecyclerView
import coil.load
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.util.UUID

fun MainActivity.field(hint: String, value: String = "", password: Boolean = false, rtl: Boolean = false): EditText = EditText(this).apply {
    typeface = Fonts.regular
    setText(value)
    this.hint = hint
    setHintTextColor(C.MUTED)          // تباين كافي للقراءة (الباهت كان أقل من المطلوب)
    setTextColor(C.TEXT)
    textSize = 15f
    isSingleLine = true
    minimumHeight = dp(48)
    layoutDirection = if (rtl) View.LAYOUT_DIRECTION_RTL else View.LAYOUT_DIRECTION_LTR
    textDirection = if (rtl) View.TEXT_DIRECTION_FIRST_STRONG else View.TEXT_DIRECTION_LTR
    setPadding(dp(14), dp(12), dp(14), dp(12))
    background = focusBg(normal = C.SURFACE, radius = 10)
    inputType = when {
        password -> InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_PASSWORD
        rtl -> InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_PERSON_NAME or InputType.TYPE_TEXT_FLAG_CAP_WORDS
        else -> InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_URI
    }
    imeOptions = EditorInfo.IME_ACTION_NEXT or EditorInfo.IME_FLAG_NO_EXTRACT_UI
    // كلمة المرور: ما تنقرى لتطبيقات الوصول الغريبة (أندرويد 14+)
    if (password && android.os.Build.VERSION.SDK_INT >= 34) setAccessibilityDataSensitive(View.ACCESSIBILITY_DATA_SENSITIVE_YES)
}

fun MainActivity.sectionTitle(t: String): TextView = text(t, 17f, C.TEXT, bold = true).apply {
    setPadding(dp(4), dp(18), dp(4), dp(10))
}

/** صف أفقي من البوسترات (للرئيسية). */
fun MainActivity.posterRow(items: List<Vod>, posterW: Int, onClick: (Vod) -> Unit): RecyclerView =
    RecyclerView(this).apply {
        // ليكود جلاس: الفقاعة تمشي لين نص الشاشة وبعدها تثبت والصف يتحرك (نتفلكس: المحدد أول الصف)
        layoutManager = SmoothLM(this@posterRow, LinearLayoutManager.HORIZONTAL).apply { initialPrefetchItemCount = 5; alignStart = false }      // كل الثيمات: التحديد يمشي لين النص وبعدها الصف يتحرك
        setRecycledViewPool(posterPool(posterW))
        adapter = PosterAdapter(this@posterRow, posterW, onClick).also { it.items = items }
        setHasFixedSize(true)
        itemAnimator = null
        clipToPadding = false
        overScrollMode = View.OVER_SCROLL_NEVER
        setPadding(dp(if (tv) 24 else 12), dp(8), dp(if (tv) 24 else 12), dp(8))
        layoutDirection = View.LAYOUT_DIRECTION_RTL
        horizontalInVertical()
    }

fun MainActivity.openDetails(v: Vod) {
    startActivity(Intent(this, DetailsActivity::class.java)
        .putExtra("id", v.id).putExtra("series", v.isSeries).putExtra("name", v.name)
        .putExtra("icon", v.icon).putExtra("ext", v.ext).putExtra("src", touchedRect()), zoomFromTouched())
}

/** مكان البوستر اللي انضغط بالشاشة [x, y, عرض, طول] — الرجوع يتصغر له */
fun MainActivity.touchedRect(): IntArray? {
    if (tv || lastTouchX < 0) return null
    val v = viewAt(window.decorView, lastTouchX.toInt(), lastTouchY.toInt()) ?: return null
    if (v.width <= 0 || v.height <= 0) return null
    val loc = IntArray(2); v.getLocationOnScreen(loc)
    return intArrayOf(loc[0], loc[1], v.width, v.height)
}

/**
 * الجوال (أسلوب Apple TV): الصفحة الجديدة تكبر من البوستر/البطاقة اللي ضغطتها (بدل ما تطلع من الجنب).
 * نلقى العنصر اللي تحت آخر لمسة ونكبر منه. التلفزيون/بدون لمسة = الحركة العادية.
 */
fun MainActivity.zoomFromTouched(): android.os.Bundle? {
    if (tv || lastTouchX < 0) return null
    val v = viewAt(window.decorView, lastTouchX.toInt(), lastTouchY.toInt()) ?: return null
    if (v.width <= 0 || v.height <= 0) return null
    return android.app.ActivityOptions.makeScaleUpAnimation(v, 0, 0, v.width, v.height).toBundle()
}

/** أعمق عنصر قابل للضغط تحت النقطة (إحداثيات الشاشة) */
private fun viewAt(v: View, x: Int, y: Int): View? {
    if (v.visibility != View.VISIBLE) return null
    val loc = IntArray(2); v.getLocationOnScreen(loc)
    if (x < loc[0] || y < loc[1] || x >= loc[0] + v.width || y >= loc[1] + v.height) return null
    if (v is android.view.ViewGroup) for (i in v.childCount - 1 downTo 0) viewAt(v.getChildAt(i), x, y)?.let { return it }
    return if (v.isClickable) v else null
}

fun MainActivity.playHistory(h: HistoryItem) {
    // خلصت الحلقة اللي وصلت لها: نفتح المسلسل ونشغل الحلقة التالية (عمودي = المشغل الصغير، أفقي = ملء الشاشة)
    if (h.type == "episode" && h.finished && h.seriesId.isNotEmpty()) {
        startActivity(Intent(this, DetailsActivity::class.java)
            .putExtra("id", h.seriesId).putExtra("series", true)
            .putExtra("name", h.title).putExtra("icon", h.image).putExtra("autoResume", true), zoomFromTouched())
        return
    }
    // «متابعة المشاهدة»: المشغل يفتح مباشرة (بدون صفحة الفيلم/المسلسل قبله) — الجوال والتلفزيون
    // (رابط الحلقة/الفيلم ناقص بالسجل القديم: صفحة الفيلم وتشغيل تلقائي)
    val detailsId = when (h.type) { "episode" -> h.seriesId; "movie" -> h.key.substringAfter("movie:", ""); else -> "" }
    if (h.url.isEmpty() && detailsId.isNotEmpty()) {
        startActivity(Intent(this, DetailsActivity::class.java)
            .putExtra("id", detailsId).putExtra("series", h.type == "episode")
            .putExtra("name", h.title).putExtra("icon", h.image)
            .putExtra("autoResume", h.type == "episode"), zoomFromTouched())
        return
    }
    startActivity(Intent(this, PlayerActivity::class.java)
        .putExtra("url", h.url).putExtra("key", h.key).putExtra("title", h.title).putExtra("sub", h.sub)
        .putExtra("image", h.image).putExtra("type", h.type).putExtra("seriesId", h.seriesId)
        .putExtra("start", Store.resumePoint(h.key)))
}

// =====================================================================
/** إضافة/تعديل الحساب. يقبل لصق رابط الاشتراك كامل (get.php…). */
class LoginScreen(private val a: MainActivity, edit: Account?) : Screen {
    override val view: View
    // الترتيب: الاسم ← اسم المستخدم ← كلمة المرور ← عنوان السيرفر
    private val name = a.field("أي اسم تريده (يظهر في الترحيب)", edit?.name ?: "", rtl = true)
    private val user = a.field("اسم المستخدم", edit?.username ?: "")
    private val pass = a.field("كلمة المرور", edit?.password ?: "", password = true)
    private val server = a.field("عنوان الخادم أو الرمز  (أو الصق رابط الاشتراك كامل)", edit?.server ?: "").apply {
        imeOptions = EditorInfo.IME_ACTION_DONE or EditorInfo.IME_FLAG_NO_EXTRACT_UI
    }
    private val err = a.text("", 13f, C.LIVE, lines = 3)
    private val id = edit?.id ?: UUID.randomUUID().toString().take(10)

    init {
        val col = LinearLayout(a).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(a.dp(28), a.dp(28), a.dp(28), a.dp(28))
            layoutDirection = View.LAYOUT_DIRECTION_RTL
        }
        col.addView(a.text("URROX PLAYER", 26f, C.TEXT, bold = true))
        val subtitle = a.text("أضف حساب Xtream Codes للبدء", 14f, C.MUTED).apply { setPadding(0, a.dp(6), 0, a.dp(20)) }
        col.addView(subtitle)
        // زر "التالي" بالكيبورد ينقلك للخانة اللي بعدها، وآخر خانة "دخول"
        listOf(name, user, pass).forEach { it.imeOptions = EditorInfo.IME_ACTION_NEXT or EditorInfo.IME_FLAG_NO_EXTRACT_UI }
        for ((label, f) in listOf("الاسم" to name, "اسم المستخدم" to user, "كلمة المرور" to pass, "عنوان الخادم" to server)) {
            col.addView(a.text(label, 13f, C.MUTED).apply { setPadding(a.dp(4), 0, a.dp(4), a.dp(4)) })
            col.addView(f, lp(MATCH, WRAP).apply { bottomMargin = a.dp(12) })
        }
        server.setOnEditorActionListener { _, act, _ -> if (act == EditorInfo.IME_ACTION_DONE) { submit(); true } else false }
        col.addView(err, lp(MATCH, WRAP).apply { bottomMargin = a.dp(8) })
        val ok = a.button("دخول", R.drawable.ic_play, primary = true) { submit() }
        col.addView(ok, lp(MATCH, WRAP))
        // استرجاع نسخة احتياطية: يطلع اسم المستخدم والسيرفر اللي فيها، ويرجع الحساب وكل إعداداته
        col.addView(a.button("استرجاع نسخة احتياطية", R.drawable.ic_refresh) { restoreBackup() }, lp(MATCH, WRAP).apply { topMargin = a.dp(8) })
        val others = Store.accounts.filter { it.id != id }
        if (others.isNotEmpty()) {
            col.addView(a.sectionTitle("حساباتك"))
            others.forEach { acc ->
                col.addView(a.button("${acc.name.ifEmpty { acc.username }}  ·  ${acc.server}") {
                    Store.currentId = acc.id; a.enter(acc, true)
                }, lp(MATCH, WRAP).apply { bottomMargin = a.dp(6) })
            }
        }
        val sc = ScrollView(a).apply { setBackgroundColor(C.BG); isFillViewport = true }
        val box = FrameLayout(a)
        box.addView(col, FrameLayout.LayoutParams(minOf(a.dp(520), a.resources.displayMetrics.widthPixels), WRAP, Gravity.CENTER))
        sc.addView(box)
        view = sc
        // الكيبورد: الصفحة ترتفع فوقه (نضيف مكانه تحت) والخانة اللي تكتب فيها تتمرر لين تبان مع زر الدخول تحتها
        var kbOpen = false
        sc.setOnApplyWindowInsetsListener { v, ins ->
            val e = IntArray(5)       // يسار، فوق، يمين، تحت، الكيبورد
            if (android.os.Build.VERSION.SDK_INT >= 30) {
                val bars = ins.getInsets(android.view.WindowInsets.Type.systemBars() or android.view.WindowInsets.Type.displayCutout())
                e[4] = ins.getInsets(android.view.WindowInsets.Type.ime()).bottom
                e[0] = bars.left; e[1] = bars.top; e[2] = bars.right; e[3] = maxOf(bars.bottom, e[4])
            } else {
                @Suppress("DEPRECATION") e[0] = ins.systemWindowInsetLeft
                @Suppress("DEPRECATION") e[1] = ins.systemWindowInsetTop
                @Suppress("DEPRECATION") e[2] = ins.systemWindowInsetRight
                @Suppress("DEPRECATION") e[3] = ins.systemWindowInsetBottom
                e[4] = if (e[3] > a.dp(120)) e[3] else 0
            }
            val ime = e[4]
            v.setPadding(e[0], e[1], e[2], e[3])
            val open = ime > a.dp(80)
            if (open != kbOpen) {
                kbOpen = open
                subtitle.visibility = if (open) View.GONE else View.VISIBLE      // مساحة أكثر وقت الكتابة
            }
            if (open) v.post { showFocused(sc) }
            ins
        }
        listOf(name, user, pass, server).forEach { f -> f.setOnFocusChangeListener { _, has -> if (has) sc.post { showFocused(sc) }; if (!has && f === server) splitLink() } }
    }

    /** الخانة اللي تكتب فيها (ومعها زر الدخول لو يتسع) تبان فوق الكيبورد */
    private fun showFocused(sc: ScrollView) {
        val f = sc.findFocus() ?: return
        val r = android.graphics.Rect(0, 0, f.width, f.height)
        sc.offsetDescendantRectToMyCoords(f, r)
        val visTop = sc.scrollY + sc.paddingTop
        val visBottom = sc.scrollY + sc.height - sc.paddingBottom
        val want = r.bottom + a.dp(if (f === server) 96 else 24)          // آخر خانة: نبين زر الدخول تحتها
        val dy = when {
            want > visBottom -> want - visBottom
            r.top < visTop -> r.top - visTop - a.dp(12)
            else -> 0
        }
        if (dy != 0) sc.smoothScrollBy(0, dy)
    }

    private fun splitLink() {
        Xtream.parseLink(server.text.toString())?.let { (s, u, p) ->
            server.setText(s); user.setText(u); pass.setText(p)
        }
    }

    /** نسخة احتياطية مختارة من شاشة الدخول: تنطبق أول ما ينجح الدخول */
    private var pendingBackup: org.json.JSONObject? = null

    private fun restoreBackup() {
        a.backupPick { o ->
            val acc = Backup.account(o)
            val info = buildString {
                append("اسم المستخدم: ${acc?.username.orEmpty().ifEmpty { "—" }}\n")
                append("الخادم: ${acc?.server.orEmpty().ifEmpty { "—" }}\n")
                append(Backup.summary(o))
                if (acc != null && acc.password.isEmpty()) append("\n\nلا تحتوي النسخة على كلمة المرور — اكتبها ثم اضغط دخول.")
            }
            AlertDialog.Builder(a, dialogTheme)
                .setTitle("استرجاع النسخة")
                .setMessage(info)
                .setPositiveButton(if (acc?.password.isNullOrEmpty()) "تعبئة البيانات" else "استرجاع ودخول") { _, _ ->
                    pendingBackup = o
                    acc?.let { name.setText(it.name); user.setText(it.username); server.setText(it.servers.joinToString(", ")); if (it.password.isNotEmpty()) pass.setText(it.password) }
                    if (!acc?.password.isNullOrEmpty()) submit() else pass.requestFocus()
                }
                .setNegativeButton("إلغاء", null).show()
        }
    }

    private fun submit() {
        splitLink()
        val s = server.text.toString().trim()
        val u = user.text.toString().trim()
        val p = pass.text.toString()
        if (s.isEmpty() || u.isEmpty() || p.isEmpty()) { err.text = "أكمل رابط الخادم واسم المستخدم وكلمة المرور"; return }
        val list = Xtream.resolveServers(s)
        if (list.isEmpty()) { err.text = "الرمز غير معروف — اكتب عنوان الخادم أو رمز صحيح"; return }
        val acc = Account(id, name.text.toString().trim().ifEmpty { u }, list.first(), u, p, list.drop(1))
        err.setTextColor(C.MUTED); err.text = "جار التحقق…"
        a.scope.launch {
            try {
                val info = withContext(Dispatchers.IO) { Xtream(acc, a.cacheDir).login() }
                Store.saveAccount(acc)
                Session.userInfo = info.optJSONObject("user_info")
                Store.currentId = acc.id
                pendingBackup?.let { o -> withContext(Dispatchers.IO) { Backup.apply(a, o, acc.id) }; pendingBackup = null }      // النسخة الاحتياطية
                a.showFirstUpdate(acc)          // أول دخول: صفحة التحديث (المباشر ← الأفلام ← المسلسلات) ثم التطبيق
            } catch (e: Exception) {
                err.setTextColor(C.LIVE); err.text = e.message ?: "تعذر الدخول"
            }
        }
    }

    override fun focusDefault() { name.requestFocus() }
}

// =====================================================================
/** الرئيسية: متابعة المشاهدة، قنواتك المفضلة، أفلامك ومسلسلاتك المفضلة. بدون طلبات ثقيلة. */
/** صور TMDB: المقاس الأصلي بدل الصغير (w185/w500…) — غير كذا نفس الرابط */
fun tmdbHiRes(u: String): String = Regex("/t/p/[^/]+/").let { r -> if (u.contains("image.tmdb.org/t/p/")) r.replaceFirst(u, "/t/p/original/") else u }

class HomeScreen(private val a: MainActivity, private val only: String? = null) : Screen, EpgAware {
    /** اسم التبويب اللي الإعلان فيه ("home" أو "movie" أو "series") — الإعلان يشتغل بس وهو قدامك */
    private val tab get() = only ?: "home"
    /** وضع الأفلام/المسلسلات (الجوال): الإعلان بس، يتركب فوق رفوف المكتبة */
    private var libItems: List<Vod> = emptyList()
    val libHero: View get() = heroSlot
    fun setLibraryItems(l: List<Vod>) {
        libItems = l
        slot("hero", "lib:" + l.take(5).joinToString { it.id } + "|" + a.landscape, heroSlot) { fillHero(it, null) }
    }
    var onLibRefresh: (() -> Unit)? = null
    fun libConfig() { sigs.remove("hero"); setLibraryItems(libItems) }
    fun libHide() { heroStop?.invoke() }

    private companion object {
        /** كود تريلر يوتيوب لكل فيلم/مسلسل (فاضي = ما له) — طلب واحد للسيرفر لكل عنصر */
        val trailerIds = HashMap<String, String>()
        /** تفاصيل الإعلان (سطر السنة·التصنيف·المدة·التقييم، والقصة) لكل فيلم/مسلسل — طلب واحد لكل عنصر */
        val heroInfo = HashMap<String, Pair<String, String>>()
        /** البوستر الأكبر من تفاصيل السيرفر (غالبا TMDB — بأعلى جودة) */
        val heroPoster = HashMap<String, String>()
        /** العرض: خلفية الإعلان العريضة بدون كتابة (TMDB) — "" = ما فيه (صورة السيرفر) */
        val heroBackdrop = HashMap<String, String>()
        /** صور TMDB: المقاس الأصلي بدل الصغير (w185/w500…) — غير كذا نفس الرابط */
        fun hiRes(u: String): String = tmdbHiRes(u)
        /** متصفح مجهز مسبقا (يبقى بالذاكرة: محرك الويب وسكربت يوتيوب جاهزين للتريلر) */
        @android.annotation.SuppressLint("StaticFieldLeak") var warmWeb: android.webkit.WebView? = null
    }
    // التلفزيون: مسافة كبيرة تحت عشان آخر صف يقدر يطلع لفوق (كل صف تنزل له يصير أول الشاشة — نمط نتفلكس)
    private val col = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL; setPadding(0, a.dp(6), 0, a.dp(if (a.nf) 220 else 24)); clipChildren = false }
    // التلفزيون: التمرير الرأسي كله منا (الصف المحدد يطلع لأول الشاشة) — نوقف تمرير ScrollView التلقائي عشان ما يتعاركون
    private val scroll = object : ScrollView(a) {
        override fun computeScrollDeltaToGetChildRectOnScreen(rect: android.graphics.Rect): Int =
            if (a.nf) 0
            // الكلاسيكي (التلفزيون): اللي عليه التحديد يصير بنص الشاشة (أول الصفحة/آخرها يوقفون لحالهم = اللي فوق يبان كامل)
            else if (a.tv) rect.centerY() - (scrollY + height / 2)
            else super.computeScrollDeltaToGetChildRectOnScreen(rect)
        override fun getBottomFadingEdgeStrength(): Float = if (a.nf) 0f else super.getBottomFadingEdgeStrength()
        // الجوال (أسلوب Apple TV): السحب لتحت بأول الصفحة = صورة الإعلان تكبر والصفحة تنزل مع إصبعك (بدل ما تتمطط كلها)
        override fun onInterceptTouchEvent(e: android.view.MotionEvent): Boolean {
            val sup = super.onInterceptTouchEvent(e)
            return pullIntercept(e) || sup
        }
        override fun onTouchEvent(e: android.view.MotionEvent): Boolean {
            if (pullTouch(e)) {
                if (e.actionMasked == android.view.MotionEvent.ACTION_UP || e.actionMasked == android.view.MotionEvent.ACTION_CANCEL)
                    android.view.MotionEvent.obtain(e).also { c -> c.action = android.view.MotionEvent.ACTION_CANCEL; super.onTouchEvent(c); c.recycle() }
                return true
            }
            return super.onTouchEvent(e)
        }
        override fun onScrollChanged(l: Int, t: Int, oldl: Int, oldt: Int) { super.onScrollChanged(l, t, oldl, oldt); heroParallax(t) }
    }.apply {
        addView(col); isFillViewport = true; isVerticalScrollBarEnabled = false
        if (!a.tv) overScrollMode = View.OVER_SCROLL_NEVER        // (تمطيط الصفحة كاملة انشال — السحب لتحت صار للإعلان)

        if (a.nf) {
            // الصفوف تقص على حدودها (ما تطلع فوق الإعلان) والصف اللي فوق يذوب بنعومة
            clipToPadding = true; setTag(R.id.keep_clip, true)
            isVerticalFadingEdgeEnabled = true; setFadingEdgeLength(a.dp(40))
        } else clipToPadding = false
    }
    private val tvRoot: LinearLayout? = if (a.nf) LinearLayout(a).apply {
        orientation = LinearLayout.VERTICAL; layoutDirection = View.LAYOUT_DIRECTION_RTL
        clipChildren = false; clipToPadding = false
    } else null
    override val view: View = tvRoot ?: scroll
    private var first: View? = null
    private val padH get() = a.dp(if (a.tv) 28 else 16)

    // القوائم (من الكاش) — نجيبها مرة وحدة
    private var live: List<Channel>? = null
    private var quickLive: List<Channel>? = null       // أول القنوات من الملخص الصغير (قبل ما تنقرا القائمة كاملة)
    private var loadingLists = false
    private var newMovies: List<Vod>? = null
    private var newSeries: List<Vod>? = null
    private var movieMap: Map<String, Vod> = emptyMap()
    private var seriesMap: Map<String, Vod> = emptyMap()
    private var liveSlot: LinearLayout? = null

    // الصفحة تنبني مرة وحدة، وكل قسم يتحدث لحاله بس لو تغير محتواه (ما ترمش ولا تعيد تحميل الصور).
    private var shell = false
    private val sigs = HashMap<String, String>()
    private val contSlot = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL }
    private val movSlot = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL }
    private val serSlot = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL }
    private val favSlot = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL }
    /** الجوال: «الأكثر مشاهدة عندك» — ترتيب حقيقي من سجلك (السيرفر ما يعطي ترتيب عام) */
    private val rankSlot = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL }
    /** الجوال: الإعلان الكبير فوق (بأسلوب تطبيق Apple TV) */
    private val heroSlot = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL; clipChildren = false; clipToPadding = false }

    // ---------- سحب الإعلان (الجوال، أسلوب Apple TV) ----------
    private val phonePull get() = !a.tv && !a.nf
    private var heroPager: RecyclerView? = null
    private var heroJob: kotlinx.coroutines.Job? = null          // تحميل صور الإعلان (يتلغى لما ينبني من جديد)
    private var heroJob2: kotlinx.coroutines.Job? = null         // تحميل تفاصيل الإعلان
    private val heroHolders = ArrayList<HeroVH>()
    /** الإعلان المحدد (يبقى بعد الدوران وإعادة البناء) */
    private var heroSelKey: String? = null
    /** صورة وصلت من TMDB: تتبدل بمكانها بالصفحة (حتى لو مخزنة خارج الشاشة) بدون إعادة بناء */
    private fun heroArtUpdate(i: Int) { for (h in heroHolders) if (h.bindingAdapterPosition == i || h.layoutPosition == i) heroArt(h) }
    private var heroH = 1
    private var pull = 0f
    private var rawPull = 0f
    private var pulling = false
    private var downX = 0f; private var downY = 0f; private var lastY = 0f
    private var pullAnim: android.animation.ValueAnimator? = null
    private val slop by lazy { android.view.ViewConfiguration.get(a).scaledTouchSlop }
    private val pullMax get() = a.dpf(240f)
    private val pullK get() = a.dpf(300f)
    /** كل ما سحبت أكثر يثقل (زي iOS) */
    private fun resist(r: Float) = pullMax * (1f - kotlin.math.exp(-r / pullK))
    private fun unresist(p: Float) = if (p <= 0f) 0f else -pullK * kotlin.math.ln((1f - p / pullMax).coerceAtLeast(0.001f))

    private fun pullIntercept(e: android.view.MotionEvent): Boolean {
        if (!phonePull) return false
        when (e.actionMasked) {
            android.view.MotionEvent.ACTION_DOWN -> {
                downX = e.x; downY = e.y; lastY = e.y; pulling = false
                pullAnim?.cancel(); pullAnim = null; rawPull = unresist(pull)
            }
            android.view.MotionEvent.ACTION_MOVE -> {
                val dy = e.y - downY
                if (scroll.scrollY == 0 && dy > slop && dy > kotlin.math.abs(e.x - downX)) { pulling = true; lastY = e.y; return true }
            }
        }
        return false
    }

    private fun pullTouch(e: android.view.MotionEvent): Boolean {
        if (!phonePull) return false
        when (e.actionMasked) {
            android.view.MotionEvent.ACTION_DOWN -> {
                downX = e.x; downY = e.y; lastY = e.y; pulling = false
                pullAnim?.cancel(); pullAnim = null; rawPull = unresist(pull)
            }
            android.view.MotionEvent.ACTION_MOVE -> {
                val dy = e.y - lastY; lastY = e.y
                // وصلت أول الصفحة وإصبعك نازل = يبدأ السحب (حتى لو كنت تمرر قبلها)
                if (!pulling && scroll.scrollY == 0 && dy > 0 && kotlin.math.abs(e.y - downY) > slop) pulling = true
                if (pulling) { rawPull = (rawPull + dy).coerceAtLeast(0f); setPull(resist(rawPull)); return true }
            }
            android.view.MotionEvent.ACTION_UP, android.view.MotionEvent.ACTION_CANCEL -> {
                if (pulling || pull > 0f) { pulling = false; releasePull(); return true }
            }
        }
        return false
    }

    /** الصفحة تنزل [p] مع إصبعك، وصورة الإعلان (وتظليلها) تكبر من تحت وتعبي الفراغ فوق — الكتابة والأزرار ما تكبر */
    private fun setPull(p: Float) {
        pull = p
        col.translationY = p
        heroPager?.let { pg -> for (i in 0 until pg.childCount) (pg.getChildAt(i) as? FrameLayout)?.let { heroFx(it) } }
    }

    private fun releasePull() {
        pullAnim?.cancel()
        if (pull <= 0f) { setPull(0f); return }
        pullAnim = android.animation.ValueAnimator.ofFloat(pull, 0f).apply {
            duration = 420; interpolator = android.view.animation.PathInterpolator(0.2f, 0.8f, 0.2f, 1f)
            addUpdateListener { setPull(it.animatedValue as Float) }
            start()
        }
        rawPull = 0f
    }

    /** صفحة الإعلان: الصورة والتظليل (أول عنصرين) — تكبر مع السحب، وتتحرك أبطأ وتغمق مع التمرير لفوق */
    /** الصفحة اللي تغطي أكبر جزء من الإعلان (مو لازم تظهر كاملة) */
    private fun heroCurOf(rv: RecyclerView): Int {
        val lm = rv.layoutManager as? LinearLayoutManager ?: return -1
        var best = -1; var bestW = 0
        for (k in 0 until lm.childCount) {
            val v = lm.getChildAt(k) ?: continue
            val w = minOf(v.right, rv.width) - maxOf(v.left, 0)
            if (w > bestW) { bestW = w; best = lm.getPosition(v) }
        }
        return best
    }

    /**
     * متحكم الإعلان الوحيد: كل التنقل (يدوي، تلقائي، نهاية التريلر) يمر من هنا.
     * - ما يقاطع حركة شغالة أبدا: لو الإعلان يتحرك (سحب أو انزلاق أو تلاشي) أي طلب انتقال يتجاهل
     * - التثبيت على الصفحة بالضبط من PagerSnapHelper بس (ما فيه تثبيت يدوي ولا حارس يوقف التمرير)
     * - يعلن بداية الحركة ونهايتها مرة وحدة لكل انتقال، والكتابة والنقاط والتريلر تتبعه
     */
    private inner class HeroCtl(val rv: RecyclerView) {
        var fading = false
        private var wasBusy = false
        val startListeners = ArrayList<() -> Unit>()
        val settleListeners = ArrayList<(Int) -> Unit>()
        val busy get() = fading || rv.scrollState != RecyclerView.SCROLL_STATE_IDLE
        fun cur() = heroCurOf(rv)
        /** مثبّت الصفحات الوحيد (نستعمله كمان لقياس المسافة الحقيقية لمكان التثبيت) */
        val snap = androidx.recyclerview.widget.PagerSnapHelper().also { it.attachToRecyclerView(rv) }
        private var lastW = -1
        /** المسافة (بالبكسل) بين الصفحة الأقرب وموضع التثبيت النهائي؛ null لو ما انبنت صفحات */
        fun snapDistance(): Int? {
            val lm = rv.layoutManager as? LinearLayoutManager ?: return null
            val v = snap.findSnapView(lm) ?: return null
            return snap.calculateDistanceToFinalSnap(lm, v)?.get(0)
        }
        /** الصفحة الظاهرة مثبتة بالضبط (فرق ≤ بكسل) وما فيه حركة — الشرط الوحيد لبدء التقليب التلقائي والتريلر */
        fun aligned(): Boolean {
            if (rv.width <= 0 || rv.childCount == 0 || busy) return false
            val d = snapDistance() ?: return false
            return kotlin.math.abs(d) <= 1
        }
        /** تصحيح واحد مباشر (بدون حلقة ولا مؤقت): يحصل بعد قياس/تخطيط جديد */
        private fun alignNow() {
            if (rv.scrollState != RecyclerView.SCROLL_STATE_IDLE || fading || rv.isComputingLayout) return
            val d = snapDistance() ?: return
            if (kotlin.math.abs(d) > 1) rv.scrollBy(d, 0)
        }

        init {
            rv.addOnScrollListener(object : RecyclerView.OnScrollListener() {
                override fun onScrollStateChanged(rv: RecyclerView, st: Int) {
                    if (st != RecyclerView.SCROLL_STATE_IDLE) { begin(); return }
                    // PagerSnapHelper ممكن يبدأ انزلاق التثبيت داخل نفس الإشعار: نتأكد إن الحالة الحقيقية خاملة
                    if (rv.scrollState == RecyclerView.SCROLL_STATE_IDLE && wasBusy && !fading) { alignNow(); end() }
                }
            })
            rv.addOnAttachStateChangeListener(object : View.OnAttachStateChangeListener {
                override fun onViewAttachedToWindow(v: View) {}
                override fun onViewDetachedFromWindow(v: View) { reset(); lastW = -1 }
            })
            // أول تخطيط صحيح (وأي تغيير بعرض الإعلان: دوران، الشريط الجانبي، تقسيم الشاشة): نثبت الصفحة ونقص الأفقي على حدود الإعلان
            rv.addOnLayoutChangeListener { v, l, t, r, b, ol, _, orr, _ ->
                val w = r - l
                if (w <= 0) return@addOnLayoutChangeListener
                // القص الأفقي على حدود الإعلان بالضبط (أي صورة جارة ما تتسرب)، والرأسي مفتوح لسحب التكبير لفوق
                v.clipBounds = android.graphics.Rect(0, -100_000, w, b - t)
                if (w == lastW && w == orr - ol) return@addOnLayoutChangeListener
                lastW = w
                alignNow()
                android.util.Log.d("URROX.hero", "layout vw=$w pages=" + (0 until rv.childCount).joinToString { k -> rv.getChildAt(k).let { c -> "[pos=${rv.getChildAdapterPosition(c)} w=${c.width} l=${c.left} r=${c.right}]" } } + " snapDist=${snapDistance()} cur=${cur()}")
                // ما فيه إشعار حركة بالتخطيط الأول: نعلن الثبات بنفسنا (النقاط والنص والعد والتريلر تبدأ من هنا، مو قبل)
                if (aligned()) { val c = cur(); if (c >= 0) settleListeners.forEach { it(c) } }
            }
        }
        private fun begin() { if (!wasBusy) { wasBusy = true; startListeners.forEach { it() } } }
        private fun end() { wasBusy = false; val c = cur(); if (c >= 0) settleListeners.forEach { it(c) } }

        /** يروح لصفحة [pos] (انزلاق صفحة كاملة بالضبط). يرجع false لو فيه حركة شغالة أو الطلب ما ينفع — ما نقاطع أي حركة */
        fun go(pos: Int): Boolean {
            val lm = rv.layoutManager as? LinearLayoutManager ?: return false
            val cur = cur()
            if (busy || !aligned() || !rv.isAttachedToWindow || rv.width == 0 || cur < 0 || pos == cur || pos !in 0 until (rv.adapter?.itemCount ?: 0)) return false
            begin()
            if (pos < cur && cur - pos > 1) {
                // من الأخير للأول: تلاشي بدل ما يمر على كل الصفحات
                fading = true
                rv.animate().alpha(0f).setDuration(180).withEndAction {
                    rv.scrollToPosition(pos)
                    rv.post {
                        rv.animate().alpha(1f).setDuration(260).withEndAction { fading = false; if (rv.scrollState == RecyclerView.SCROLL_STATE_IDLE) end() }.start()
                    }
                }.start()
                return true
            }
            // المسافة من مكان الصفحة الفعلي (يشمل العربي/الإنجليزي وأي عرض)، وإذا ما انبنت بعد: صفحة كاملة باتجاه اللغة
            val sign = if (rv.layoutDirection == View.LAYOUT_DIRECTION_RTL) -1 else 1
            val dx = lm.findViewByPosition(pos)?.left ?: (sign * (pos - cur) * rv.width)
            rv.smoothScrollBy(dx, 0, android.view.animation.DecelerateInterpolator(1.4f), 520)
            return true
        }

        /** انشال الإعلان/انبنى من جديد: نلغي أي حركة وتلاشي معلق */
        fun reset() {
            rv.animate().cancel(); rv.alpha = 1f; fading = false; wasBusy = false
        }
    }

    /** صفحة الإعلان (خلية RecyclerView): نحتفظ بالصورتين عشان الصورة الجاية من TMDB تتبدل بمكانها بدون إعادة بناء الصفحة */
    private class HeroVH(f: FrameLayout) : RecyclerView.ViewHolder(f) {
        var img: ImageView? = null; var blur: ImageView? = null; var x: HeroItem? = null; var artKey: String? = null
        var shade: View? = null; var tint = 0
    }

    /** الصورة الكبيرة المناسبة للصفحة من اللي تحمل لحد الآن (null = لسا ما وصلت، "" = صورة السيرفر) */
    private fun heroBig(x: HeroItem): String? =
        if (x.tId.isEmpty()) "" else (if (a.landscape) heroBackdrop else heroPoster)[(if (x.tSeries) "series:" else "movie:") + x.tId]

    /** يحمل الصورة بمكانها (بدون ما يبني الصفحة ولا يعيد حركة التقريب). نفس الصورة مرتين = ما يسوي شي */
    private fun heroArt(h: HeroVH) {
        val x = h.x ?: return
        val img = h.img ?: return; val blur = h.blur ?: return
        val big = heroBig(x)
        val k = big ?: "-"
        if (h.artKey == k) return
        h.artKey = k
        val wide = a.landscape
        when {
            big == null -> {}
            big.isNotEmpty() -> {
                img.load(big) { if (wide) size(1280, 720) else size(1080, 1620); crossfade(250) }       // تلاشي خفيف وسريع
                blur.load(big) { size(540, 810); listener(onSuccess = { _, r -> heroTint(h, r.drawable) }) }
            }
            else -> {
                img.load(hiRes(x.image).ifEmpty { null }) { size(720, 1080); crossfade(250) }
                blur.load(hiRes(x.image).ifEmpty { null }) { size(360, 540); listener(onSuccess = { _, r -> heroTint(h, r.drawable) }) }
            }
        }
    }

    /** لون ديناميكي من البوستر (جوال عمودي): أسفل التظليل يميل للون البوستر الغالب بنعومة بدل الرمادي الثابت */
    private fun heroTint(h: HeroVH, d: android.graphics.drawable.Drawable) {
        if (a.landscape || a.tv) return
        val shade = h.shade ?: return
        val bmp = try { d.toBitmap(12, 18) } catch (_: Throwable) { return }
        var r = 0; var g = 0; var b = 0; var n = 0
        for (y in 9 until 18) for (x in 0 until 12) { val c = bmp.getPixel(x, y); r += (c shr 16) and 255; g += (c shr 8) and 255; b += c and 255; n++ }
        if (n == 0) return
        val hsv = FloatArray(3)
        android.graphics.Color.RGBToHSV(r / n, g / n, b / n, hsv)
        hsv[1] = (hsv[1] * 1.15f).coerceAtMost(0.75f); hsv[2] = hsv[2].coerceIn(0.25f, 0.45f)      // غامق مشبع خفيف: النص يبقى مقروء
        val tint = android.graphics.Color.HSVToColor(hsv)
        val mixed = androidx.core.graphics.ColorUtils.blendARGB(C.BG, tint, 0.38f)
        val from = h.tint.takeIf { it != 0 } ?: C.BG
        h.tint = mixed
        android.animation.ValueAnimator.ofObject(android.animation.ArgbEvaluator(), from, mixed).apply {
            duration = 450
            addUpdateListener { v ->
                val c = v.animatedValue as Int
                shade.background = android.graphics.drawable.GradientDrawable(android.graphics.drawable.GradientDrawable.Orientation.TOP_BOTTOM,
                    intArrayOf(0x40000000, 0x00000000, 0x00000000, 0x00000000, (c and 0x00FFFFFF) or 0x6B000000.toInt(), c))
            }
        }.start()
    }

    private fun heroFx(f: FrameLayout) {
        val h = heroH.toFloat().coerceAtLeast(1f)
        val s = (h + pull) / h
        val t = scroll.scrollY.toFloat()
        for (i in 0 until minOf(2, f.childCount)) {
            val v = f.getChildAt(i)
            v.pivotX = v.width / 2f; v.pivotY = h
            v.scaleX = s; v.scaleY = s
            v.translationY = t * 0.45f
        }
        f.getChildAt(0)?.alpha = 1f - (t / (h * 1.3f)).coerceIn(0f, 0.5f)
        // تطلع لفوق وللجنب وقت السحب، بس مو تحت (ما تغطي الصفوف اللي تحت الإعلان)
        if (f.width > 0) f.clipBounds = android.graphics.Rect(0, -100_000, f.width, f.height)
    }

    private fun heroParallax(@Suppress("UNUSED_PARAMETER") t: Int) {
        // الإعلان طلع من الشاشة (أكثر من نصه): يكتم التيزر، ويرجع صوته لما يظهر
        trailerWeb?.let { w ->
            val pg = heroPager
            val cov = pg != null && pg.height > 0 && IntArray(2).also { pg.getLocationOnScreen(it) }.let { it[1] + pg.height < pg.height / 2 }
            if (w.getTag(R.id.hero_item) != cov) { w.setTag(R.id.hero_item, cov); HeroTeaser.cover(w, cov) }
        }
        if (!phonePull) return
        heroPager?.let { pg -> for (i in 0 until pg.childCount) (pg.getChildAt(i) as? FrameLayout)?.let { heroFx(it) } }
    }
    private val spinner by lazy {
        android.widget.ProgressBar(a).apply { indeterminateTintList = android.content.res.ColorStateList.valueOf(C.ACCENT) }
    }

    /** الجوال: لفّيت الجهاز = الإعلان ينبني من جديد بطول يناسب الوضع (بالعرض ما يطلع أطول من الشاشة) */
    override fun onConfig() {
        if (a.tv || !shell) return
        sigs.remove("hero")
        refresh()
    }

    /** طلعت من الرئيسية: الإعلان (والتيزر وصوته) يوقف ويختفي على طول، والتجهيز يوقف */
    override fun onHide() {
        heroBox?.onHide()
        heroStop?.invoke()
    }
    private var heroStop: (() -> Unit)? = null

    override fun onShow() {
        heroBox?.restore()        // رجعت للرئيسية: صورة الخلفية ترجع
        refresh()
        if (live == null || movieMap.isEmpty() || seriesMap.isEmpty()) loadLists()
    }

    private fun refresh() {
        if (only != null) { libConfig(); onLibRefresh?.invoke(); return }       // وضع الأفلام/المسلسلات: الإعلان بس (ما نبني صفحة الرئيسية)
        if (!shell) buildShell()
        val hist = Store.history()
        val cont = Store.continueWatching().ifEmpty { Store.displayHistory().filter { it.type != "live" } }.take(15)   // مسلسل = مدخل واحد
        if (!a.tv) {
            val hc = cont.firstOrNull()
            slot("hero", (hc?.let { "${it.key}:${it.pos / 30}" } ?: "") + "|" + newMovies?.take(3)?.joinToString { it.id } + "|" +
                newSeries?.take(2)?.joinToString { it.id } + "|" + Store.favs("movie").size + "," + Store.favs("series").size, heroSlot) { fillHero(it, hc) }
        }
        slot("cont", cont.joinToString { "${it.key}:${it.pos / 30}" }, contSlot) { v ->
            if (cont.isNotEmpty()) {
                v.addView(header("متابعة المشاهدة", more = "السجل") { a.openExtra("history") })
                val (sc, row) = hRow()
                cont.forEach { row.addView(continueCard(it)) }
                v.addView(sc)
            }
        }
        slot("live", hist.filter { it.type == "live" }.take(16).joinToString { it.key } + "|" + Store.favs("live").joinToString() +
            "|" + (live?.size ?: -1) + "|" + (quickLive?.size ?: -1), liveSlot!!) { fillLive(it) }
        if (!a.tv || a.apple) {
            val top = topWatched(hist)
            slot("rank", top.joinToString { it.id } + "|" + movieMap.size + "," + seriesMap.size, rankSlot) { v ->
                if (top.size >= 3) {
                    v.addView(header("الأكثر مشاهدة عندك", more = ""))
                    val (sc, row) = hRow()
                    top.forEachIndexed { i, x -> row.addView(rankedCard(x, i + 1)) }
                    v.addView(sc)
                }
            }
        }
        val w = if (a.tv) a.dp(96) else a.shelfPosterW()      // التلفزيون: أصغر (يطلع محتوى أكثر بالشاشة)
        slot("mov", newMovies?.joinToString { it.id } ?: "", movSlot) { v ->
            newMovies?.takeIf { it.isNotEmpty() }?.let { l ->
                v.addView(header("أحدث الأفلام") { a.show("movie") }); v.addView(a.posterRow(l, w) { a.openDetails(it) })
            }
        }
        slot("ser", newSeries?.joinToString { it.id } ?: "", serSlot) { v ->
            newSeries?.takeIf { it.isNotEmpty() }?.let { l ->
                v.addView(header("أحدث المسلسلات") { a.show("series") }); v.addView(a.posterRow(l, w) { a.openDetails(it) })
            }
        }
        val favs = Store.favs("movie").mapNotNull { movieMap[it] } + Store.favs("series").mapNotNull { seriesMap[it] }
        slot("fav", favs.joinToString { it.id }, favSlot) { v ->
            if (favs.isNotEmpty()) {
                v.addView(header("مفضلتك", more = "الكل") { a.openExtra("favorites") }); v.addView(a.posterRow(favs.take(20), w) { a.openDetails(it) })
            }
        }
        spinner.visibility = if (newMovies == null && newSeries == null && quickLive == null && live == null) View.VISIBLE else View.GONE
        if (a.nf) pickFeatured(cont)
        // أول ما ينفتح التطبيق: لو ما فيه شي محدد فعلا (أو التحديد على الصفحة نفسها) نحدد أول عنصر
        val cf = a.currentFocus
        if (a.current == "home" && (cf == null || cf is ScrollView || cf === view || !cf.isShown)) focusDefault()
    }

    /** يعيد بناء قسم واحد بس لو تغيرت بصمته. */
    private fun slot(name: String, sig: String, v: LinearLayout, fill: (LinearLayout) -> Unit) {
        if (sigs[name] == sig) return
        sigs[name] = sig
        v.removeAllViews()
        fill(v)
    }

    private fun buildShell() {
        shell = true
        col.removeAllViews()
        if (a.nf) {
            // التلفزيون (نتفلكس): بدون ترحيب — الإعلان الكبير فوق هو أول الشاشة
            val ls = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL }
            liveSlot = ls
            // الكلاسيكي (Apple TV): «الأكثر مشاهدة عندك» بالأرقام الكبيرة بعد متابعة المشاهدة
            for (v in if (a.apple) listOf(contSlot, ls, rankSlot, movSlot, serSlot, favSlot) else listOf(contSlot, ls, movSlot, serSlot, favSlot)) col.addView(v, lp(MATCH, WRAP))
            col.addView(spinner, lp(a.dp(32), a.dp(32)).apply { gravity = Gravity.CENTER_HORIZONTAL; topMargin = a.dp(40) })
            return
        }
        if (!a.tv) {
            // الجوال (أسلوب Apple TV): الإعلان الكبير أول الصفحة بدل الترحيب
            col.setPadding(0, 0, 0, a.dp(24))
            col.addView(heroSlot, lp(MATCH, WRAP))
            val ls = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL }
            liveSlot = ls
            for (v in listOf(contSlot, ls, rankSlot, movSlot, serSlot, favSlot)) col.addView(v, lp(MATCH, WRAP))
            col.addView(spinner, lp(a.dp(32), a.dp(32)).apply { gravity = Gravity.CENTER_HORIZONTAL; topMargin = a.dp(40) })
            return
        }
        val head = LinearLayout(a).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL; setPadding(padH, a.dp(8), a.dp(6), 0) }
        val hour = java.util.Calendar.getInstance().get(java.util.Calendar.HOUR_OF_DAY)
        val who = Store.current?.name?.trim().orEmpty()
        val hello = if (hour in 4..11) "صباح الخير" else "مساء الخير"
        head.addView(a.text(if (who.isEmpty()) hello else "$hello، $who", 21f, C.TEXT, bold = true).apply {
            maxLines = 1; ellipsize = android.text.TextUtils.TruncateAt.END
        }, lp(0, WRAP, 1f))
        head.addView(a.iconButton(R.drawable.ic_download, "التحميلات") { a.openExtra("downloads") })
        col.addView(head)
        val ls = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL }
        liveSlot = ls
        for (v in listOf(contSlot, ls, movSlot, serSlot, favSlot)) col.addView(v, lp(MATCH, WRAP))
        col.addView(spinner, lp(a.dp(32), a.dp(32)).apply { gravity = Gravity.CENTER_HORIZONTAL; topMargin = a.dp(40) })
    }

    // ---------- الإعلان الكبير (الجوال) ----------
    private class HeroItem(val title: String, val kicker: String, val image: String, val progress: Float?,
                           val label: String, val iconRes: Int, val open: () -> Unit, val favKind: String?, val favId: String?,
                           /** للتريلر: الفيلم/المسلسل (رقمه ونوعه) */
                           val tId: String = "", val tSeries: Boolean = false,
                           /** الوقت الباقي بالثواني («تابع من حيث توقفت») */
                           val left: Long? = null,
                           /** الضغط على البوستر أو الاسم = صفحة الفيلم/المسلسل (الزر = المشغل على طول) */
                           val details: () -> Unit = open)

    /** تشغيل مباشر: الفيلم = المشغل على طول، المسلسل = صفحته تشغل تلقائي (تكمل من وين وصلت أو أول حلقة) */
    private fun playNow(v: Vod) {
        val api = Session.api
        // مسلسل بدأته قبل: يكمل من حلقته على طول (بدون المرور بصفحة المسلسل)
        if (v.isSeries) Store.seriesFrontier(v.id)?.takeIf { it.url.isNotEmpty() && !it.finished }?.let { a.playHistory(it); return }
        if (v.isSeries || api == null) {
            a.startActivity(Intent(a, DetailsActivity::class.java).putExtra("id", v.id).putExtra("series", v.isSeries)
                .putExtra("name", v.name).putExtra("icon", v.icon).putExtra("ext", v.ext).putExtra("autoResume", true))
            return
        }
        val key = "movie:${v.id}"
        a.startActivity(Intent(a, PlayerActivity::class.java)
            .putExtra("url", api.vodUrl(v.id, v.ext.ifEmpty { "mp4" })).putExtra("key", key).putExtra("title", v.name).putExtra("sub", "")
            .putExtra("image", v.icon).putExtra("type", "movie").putExtra("start", Store.resumePoint(key)))
    }

    private fun fillHero(v: LinearLayout, hc: HistoryItem?) {
        val items = ArrayList<HeroItem>()
        hc?.let { h ->
            items += HeroItem(h.title, "تابع من حيث توقفت", h.image, if (h.dur > 0) (h.pos.toFloat() / h.dur).coerceIn(0f, 1f) else null,
                "متابعة", R.drawable.ic_play, { a.playHistory(h) }, null, null,
                tId = if (h.type == "episode") h.seriesId else if (h.type == "movie") h.key.removePrefix("movie:") else "", tSeries = h.type == "episode",
                left = if (h.dur > 0) (h.dur - h.pos).coerceAtLeast(0) else null,
                details = {
                    val did = if (h.type == "episode") h.seriesId else h.key.removePrefix("movie:")
                    if (did.isNotEmpty()) a.openDetails(Vod(did, h.title, h.image, "", h.url.substringAfterLast('.', "mp4").substringBefore('?'), "", 0, h.type == "episode"))
                    else a.playHistory(h)
                })
        }
        (if (only != null) libItems.take(5) else (newMovies ?: emptyList()).take(3) + (newSeries ?: emptyList()).take(2)).forEach { x ->
            // «تشغيل»: المشغل على طول (المسلسل: يكمل من وين وصلت أو أول حلقة) — البوستر/الاسم = صفحته
            items += HeroItem(x.name, if (x.isSeries) "مسلسل جديد" else "فيلم جديد", x.icon, null, "تشغيل", R.drawable.ic_play,
                { playNow(x) }, if (x.isSeries) "series" else "movie", x.id, tId = x.id, tSeries = x.isSeries, details = { a.openDetails(x) })
        }
        // بالعرض: تقريبا طول الشاشة (أسلوب Apple TV) — وتبان بداية الصف اللي تحته
        // بالطول: تقريبا ثلاثة أرباع الشاشة (زي تطبيق Apple TV)
        // ارتفاع نافذة التطبيق الفعلية (مو الشاشة كلها): تقسيم الشاشة والتابلت والنوافذ المتغيرة المقاس
        val winH = a.window.decorView.height.takeIf { it > 0 } ?: a.resources.displayMetrics.heightPixels
        val h = if (a.landscape) (winH * 0.82f).toInt().coerceAtMost(a.dp(420))
            else maxOf(a.dp(460), (winH * 0.74f).toInt())
        heroH = h
        heroPager = null
        heroJob?.cancel()          // إعادة بناء (تدوير/تغير): نوقف تحميل الإعلان القديم
        // ما تقص: صورة الإعلان تكبر لفوق وقت السحب (برا حدود الصفحة)
        val box = FrameLayout(a).apply { clipChildren = false; clipToPadding = false }
        if (items.isEmpty()) {
            // ما فيه شي بعد: مسافة بسيطة والأزرار فوق
            box.addView(View(a), FrameLayout.LayoutParams(MATCH, a.dp(56)))
        } else {
            val pager = RecyclerView(a).apply {
                layoutManager = LinearLayoutManager(a, LinearLayoutManager.HORIZONTAL, false)
                overScrollMode = View.OVER_SCROLL_NEVER
                adapter = object : RecyclerView.Adapter<RecyclerView.ViewHolder>() {
                    override fun getItemCount() = items.size
                    override fun onCreateViewHolder(p: android.view.ViewGroup, t: Int): RecyclerView.ViewHolder = HeroVH(FrameLayout(a).apply {
                        layoutParams = RecyclerView.LayoutParams(MATCH, MATCH)
                        clipChildren = false
                    }).also { heroHolders += it }
                    override fun onBindViewHolder(vh: RecyclerView.ViewHolder, i: Int) {
                        val f = vh.itemView as FrameLayout
                        val hv = vh as HeroVH
                        hv.x = items[i]; hv.artKey = null
                        heroPage(f, items[i], hv)
                        f.post { heroFx(f) }          // صفحة جديدة: نفس التكبير/الحركة الحالية
                    }
                }
                clipChildren = false; clipToPadding = false
            }
            heroPager = pager
            heroHolders.clear()
            // الدوران/إعادة البناء: نرجع لنفس الإعلان اللي كنت عليه (مو الأول)
            val startAt = heroSelKey?.let { k -> items.indexOfFirst { (it.tId.ifEmpty { it.title }) == k } }?.takeIf { it >= 0 } ?: 0
            // تهيئة صريحة للموضع كله (حتى الصفر): أول تخطيط يثبّت المرساة على بداية الصفحة بدل ما يعتمد على مرساة افتراضية (تتأثر باتجاه RTL وقياس الشريط)
            (pager.layoutManager as LinearLayoutManager).scrollToPositionWithOffset(startAt, 0)
            val ctl = HeroCtl(pager)
            // الأفلام/المسلسلات: الإعلان داخل قائمة رأسية — السحب الأفقي لازم يبقى للإعلان (ما تسرقه القائمة)، والرأسي يرجع للقائمة
            if (only != null) pager.addOnItemTouchListener(object : RecyclerView.SimpleOnItemTouchListener() {
                private var dx0 = 0f; private var dy0 = 0f
                override fun onInterceptTouchEvent(rv: RecyclerView, e: android.view.MotionEvent): Boolean {
                    when (e.actionMasked) {
                        android.view.MotionEvent.ACTION_DOWN -> { dx0 = e.x; dy0 = e.y; rv.parent?.requestDisallowInterceptTouchEvent(true) }
                        android.view.MotionEvent.ACTION_MOVE -> {
                            val ax = kotlin.math.abs(e.x - dx0); val ay = kotlin.math.abs(e.y - dy0)
                            if (ay > slop && ay > ax * 1.5f) rv.parent?.requestDisallowInterceptTouchEvent(false)
                        }
                    }
                    return false
                }
            })
            // بدون حركة تبديل العناصر: لما توصل الصورة العريضة (notifyItemChanged) كانت الصفحة الأولى بالعرض تتبدل بحركة وتتلخبط مع التقليب
            pager.itemAnimator = null
            // متى بدأت الصفحة الحالية تبان (يتجدد مع كل ثبات وأول ما توصل صورة الصفحة): العد ٧ ثواني منها مو من بناء الصفحة
            // التثبيت على الصفحة: PagerSnapHelper وحده (ما فيه آلية ثانية تثبت أو تصحح)
            box.addView(pager, FrameLayout.LayoutParams(MATCH, h))
            // أسلوب Apple TV (مثل الآيفون): الكتابة والأزرار ثابتة تحت — تبهت وأنت تسحب، وتتبدل بالتلاشي بمكانها
            // التريلر (بين الصورة والكتابة): بنفس مكان الصورة ومقاسها
            val trailerSlot = FrameLayout(a).apply { clipChildren = true }
            box.addView(trailerSlot, FrameLayout.LayoutParams(MATCH, h))
            val textLayer = FrameLayout(a)
            box.addView(textLayer, FrameLayout.LayoutParams(MATCH, h))
            var shown = -1
            // عرض الكتابة بالعرض = نص عرض الإعلان الفعلي (مو الشاشة كلها: الشريط الجانبي وتقسيم الشاشة)
            fun textW(): Int = ((textLayer.width.takeIf { it > 0 } ?: pager.width.takeIf { it > 0 } ?: a.resources.displayMetrics.widthPixels) * 0.46f).toInt()
            textLayer.addOnLayoutChangeListener { _, l, _, r, _, ol, _, or2, _ ->
                if (a.landscape && r - l != or2 - ol) for (k in 0 until textLayer.childCount) textLayer.getChildAt(k).let { c ->
                    (c.layoutParams as? FrameLayout.LayoutParams)?.let { lpc -> lpc.width = textW(); c.layoutParams = lpc }
                }
            }
            fun showText(i: Int, force: Boolean = false) {
                if ((i == shown && !force) || i !in items.indices) return
                val same = i == shown
                shown = i
                for (k in 0 until textLayer.childCount) {
                    val old = textLayer.getChildAt(k)
                    old.animate().alpha(0f).setDuration(if (same) 450 else 180).setInterpolator(android.view.animation.AccelerateInterpolator())
                        .withEndAction { textLayer.removeView(old) }.start()
                }
                val v2 = heroText(items[i]).apply { alpha = 0f; if (!same) translationY = a.dpf(10f) }
                // العرض: الكتابة بالجهة اليمين (نص الشاشة تقريبا)، بالطول: بعرض الشاشة
                textLayer.addView(v2, if (a.landscape) FrameLayout.LayoutParams(textW(), WRAP, Gravity.BOTTOM or Gravity.START)
                    else FrameLayout.LayoutParams(MATCH, WRAP, Gravity.BOTTOM))
                // إعلان جديد: يطلع بعد ما يختفي القديم ويرتفع شوي. نفس الإعلان (وصلت تفاصيله): تلاشي متداخل هادي
                v2.animate().alpha(1f).translationY(0f).setStartDelay(if (same) 0 else 180).setDuration(if (same) 450 else 380)
                    .setInterpolator(android.view.animation.DecelerateInterpolator()).start()
            }
            showText(startAt)
            heroTrailers(pager, ctl, trailerSlot, items, h)
            // البوستر الكبير من موقع TMDB مباشرة (ما ينتظر السيرفر ولا يعرض صورته قبل): بالترتيب، الأول أول،
            // والصورة نفسها تتحمل قبل ما تنعرض (لما تقلب تطلع على طول). ما لقى = "" = صورة السيرفر
            // الترتيب: المعروض أول، وبعده الأقرب له (اللي بتقلب له) — كل شي يجهز قبل ما توصله
            fun nearFirst(): List<Int> { val c = shown.coerceAtLeast(0); return items.indices.sortedBy { kotlin.math.abs(it - c) } }
            // نقاط الصفحات وعد التقليب التلقائي (يتعرفان تحت): الصورة الجاية للصفحة الحالية تعيد العد من جديد
            var onCurArt: () -> Unit = {}
            // البوستر الكبير وشعار الاسم من TMDB (٣ مع بعض): الرابط وبعده الصورة نفسها بالذاكرة — لما تقلب تطلع على طول
            // ما لقى البوستر = "" = صورة السيرفر
            heroJob = a.scope.launch {
                TMDB.init(a)
                val loader = coil.Coil.imageLoader(a)
                val gate = kotlinx.coroutines.sync.Semaphore(if (Perf.low) 1 else 3)      // الجهاز الضعيف: واحد واحد (ما يثقل التمرير)
                val lw = a.dp(280) * 2; val lh = a.dp(90) * 2          // نفس مقاس الشعار بالإعلان (TitleArt)
                nearFirst().map { i ->
                    val x = items[i]
                    launch {
                        if (x.tId.isEmpty() || !pager.isAttachedToWindow) return@launch
                        val key = (if (x.tSeries) "series:" else "movie:") + x.tId
                        gate.acquire()
                        try {
                            val logo = async(Bg.io) {
                                runCatching { TMDB.logo(x.tId, x.tSeries, x.title, null) }.getOrNull()?.takeIf { it.isNotEmpty() }?.let { l ->
                                    runCatching { loader.execute(coil.request.ImageRequest.Builder(a).data(l).size(lw, lh).build()) }
                                }
                            }
                            if (heroBackdrop[key].isNullOrEmpty()) {
                                val bd = withContext(Bg.io) { runCatching { TMDB.backdrop(x.tId, x.tSeries, x.title, null) }.getOrNull() }.orEmpty()
                                if (bd.isNotEmpty() && a.landscape) runCatching {
                                    loader.execute(coil.request.ImageRequest.Builder(a).data(bd).size(1280, 720).build())
                                }
                                if (heroBackdrop[key].isNullOrEmpty()) { heroBackdrop[key] = bd; if (a.landscape) { heroArtUpdate(i); if (ctl.cur() == i) onCurArt() } }
                            }
                            if (heroPoster[key].isNullOrEmpty()) {
                                val tm = withContext(Bg.io) { runCatching { TMDB.poster(x.tId, x.tSeries, x.title, null) }.getOrNull() }.orEmpty()
                                if (tm.isNotEmpty()) runCatching {
                                    loader.execute(coil.request.ImageRequest.Builder(a).data(tm).size(1080, 1620).build())
                                }
                                if (heroPoster[key].isNullOrEmpty()) { heroPoster[key] = tm; if (!a.landscape) { heroArtUpdate(i); if (ctl.cur() == i) onCurArt() } }
                            }
                            logo.await()
                        } finally { gate.release() }
                    }
                }
            }
            // القصة والتفاصيل (نفس الآيفون): من السيرفر واحد ورا الثاني (السيرفر يرفض الطلبات الكثيرة مع بعض) — الأقرب أول،
            // واللي معروض يتحدث بتلاشي خفيف أول ما توصل تفاصيله
            heroJob2?.cancel()
            heroJob2 = a.scope.launch {
                for (i in nearFirst()) {
                    val x = items[i]
                    if (x.tId.isEmpty() || !pager.isAttachedToWindow) continue
                    val key = (if (x.tSeries) "series:" else "movie:") + x.tId
                    if (heroInfo.containsKey(key)) continue
                    val info = withContext(Bg.io) {
                        runCatching { Session.api?.let { api -> if (x.tSeries) api.seriesInfo(x.tId).first else api.vodInfo(x.tId) } }.getOrNull()
                    } ?: continue
                    if (info.length() == 0) continue
                    // القصة بالعربي من TMDB (لو موجودة) — غير كذا قصة السيرفر
                    TMDB.init(a)
                    val ar = withContext(Bg.io) { runCatching { TMDB.overview(x.tId, x.tSeries, x.title) }.getOrNull() }
                    heroInfo[key] = heroMeta(info, x.tSeries) to (ar ?: info.optString("plot").ifEmpty { info.optString("description") }.trim().takeIf { it != "null" }.orEmpty())
                    // TMDB ما لقى بالاسم (""): برقم TMDB من السيرفر، غير كذا الأكبر من السيرفر
                    if (heroPoster[key] == "") {
                        TMDB.init(a)
                        val tm = withContext(Bg.io) { runCatching { TMDB.poster(x.tId, x.tSeries, x.title, info) }.getOrNull() }
                        (tm ?: listOf("cover_big", "movie_image", "cover").map { info.optString(it).trim() }.firstOrNull { it.startsWith("http") }?.let { hiRes(it) })?.let { u ->
                            if (heroPoster[key] == "") { heroPoster[key] = u; if (!a.landscape) { heroArtUpdate(i); if (ctl.cur() == i) onCurArt() } }
                        }
                    }
                    if (i == shown) showText(i, force = true)
                }
            }
            pager.addOnScrollListener(object : RecyclerView.OnScrollListener() {
                override fun onScrolled(rv: RecyclerView, dx: Int, dy: Int) {
                    val w = rv.width.takeIf { it > 0 } ?: return
                    // كم بعدت الصورة عن مكانها (٠ = بمكانها، ١ = صفحة كاملة)
                    var off = 1f
                    for (k in 0 until rv.childCount) {
                        val c = rv.getChildAt(k)
                        val o = kotlin.math.abs(c.left).toFloat() / w
                        off = minOf(off, o)
                        c.alpha = 1f - 0.45f * o.coerceIn(0f, 1f)        // الصورة اللي تطلع تبهت شوي
                    }
                    textLayer.alpha = (1f - off * 2.4f).coerceAtLeast(0.12f)
                }
            })
            // نهاية كل انتقال (مرة وحدة): الكتابة تظهر، والإعلان الجديد هو المحدد
            ctl.settleListeners += { c ->
                for (k in 0 until pager.childCount) pager.getChildAt(k).alpha = 1f
                textLayer.animate().alpha(1f).setDuration(150).start()
                heroSelKey = items[c].tId.ifEmpty { items[c].title }
                showText(c)
            }
            // نقاط الصفحات
            if (items.size > 1) {
                val dots = LinearLayout(a).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER }
                fun paint(sel: Int) {
                    for (i in 0 until dots.childCount) {
                        val d = dots.getChildAt(i)
                        d.background = rounded(if (i == sel) 0xFFFFFFFF.toInt() else 0x66FFFFFF, a.dpf(3f))
                        (d.layoutParams as LinearLayout.LayoutParams).let { lpd -> lpd.width = a.dp(if (i == sel) 16 else 6); d.layoutParams = lpd }
                    }
                }
                items.indices.forEach { _ -> dots.addView(View(a), lp(a.dp(6), a.dp(6)).apply { marginStart = a.dp(3); marginEnd = a.dp(3) }) }
                paint(0)
                // يتقلب لحاله كل ٧ ثواني من ثبات الصفحة (تقليب بيدك أو تريلر شغال = العد يبدأ من جديد). مؤقت واحد بس
                val tick = object : Runnable {
                    override fun run() {
                        if (!pager.isAttachedToWindow) return
                        if (trailerWeb == null && ctl.aligned() && a.current == tab && a.hasWindowFocus() && items.size > 1) {
                            val cur = ctl.cur()
                            if (cur >= 0 && ctl.go((cur + 1) % items.size)) return          // بدأ الانتقال: العد الجاي من ثباته
                        }
                        pager.postDelayed(this, 7000)
                    }
                }
                fun schedule() { pager.removeCallbacks(tick); if (pager.isAttachedToWindow) pager.postDelayed(tick, 7000) }
                ctl.startListeners += { pager.removeCallbacks(tick) }
                ctl.settleListeners += { c -> paint(c); schedule() }
                onCurArt = { if (!ctl.busy) schedule() }
                pager.addOnAttachStateChangeListener(object : View.OnAttachStateChangeListener {
                    override fun onViewAttachedToWindow(v: View) { schedule() }
                    override fun onViewDetachedFromWindow(v: View) { pager.removeCallbacks(tick) }
                })
                paint(startAt)
                schedule()
                box.addView(dots, FrameLayout.LayoutParams(MATCH, a.dp(6), Gravity.TOP).apply { topMargin = h - a.dp(16) })
            }
        }
        // فوق (زي Apple TV): «الرئيسية» كبيرة، وبالجهة الثانية التحميلات وصورة الحساب (تفتح الإعدادات) — البحث بالشريط تحت
        val bar = LinearLayout(a).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL; setPadding(a.dp(20), a.dp(6), a.dp(16), 0) }
        bar.addView(a.text(when (only) { "movie" -> "الأفلام"; "series" -> "المسلسلات"; else -> "الرئيسية" }, 32f, 0xFFFFFFFF.toInt(), bold = true).apply {
            setShadowLayer(a.dpf(8f), 0f, a.dpf(1f), 0x59000000)
        }, lp(0, WRAP, 1f))
        // زر الصوت: يطلع لما يشتغل تريلر الإعلان (مكتوم من البداية)
        bar.addView(HeroTeaser.ccButton(a), lp(a.dp(40), a.dp(40)).apply { marginStart = a.dp(8) })
        heroMute = HeroTeaser.muteButton(a).also { bar.addView(it, lp(a.dp(40), a.dp(40)).apply { marginStart = a.dp(8) }) }
        for ((ic, label, go) in listOf(Triple(R.drawable.ic_download, "التحميلات", "downloads"))) {
            bar.addView(FrameLayout(a).apply {
                background = rounded(0x59000000, a.dpf(20f), 0x33FFFFFF, a.dp(1))
                isClickable = true; contentDescription = label
                setOnClickListener { a.openExtra(go) }
                addView(a.icon(ic, 0xFFFFFFFF.toInt(), 20), FrameLayout.LayoutParams(a.dp(20), a.dp(20), Gravity.CENTER))
            }, lp(a.dp(40), a.dp(40)).apply { marginStart = a.dp(8) })
        }
        Store.current?.let { acc ->
            bar.addView(android.widget.TextView(a).apply {
                Avatar.apply(this, acc.id, acc.name, a.dpf(21f), 15f, 21f)
                isClickable = true; contentDescription = "الحساب والإعدادات"
                setOnClickListener { a.show("settings") }
            }, lp(a.dp(42), a.dp(42)).apply { marginStart = a.dp(10) })
        }
        box.addView(bar, FrameLayout.LayoutParams(MATCH, WRAP, Gravity.TOP))
        // ترجمة التيزر: بالأعلى تحت صف الأزرار
        box.addView(HeroTeaser.captionView(a), FrameLayout.LayoutParams(MATCH, WRAP, Gravity.TOP).apply { topMargin = a.dp(58); marginStart = a.dp(28); marginEnd = a.dp(28) })
        v.addView(box, lp(MATCH, WRAP))
    }

    // ---------- تريلر الإعلان الكبير: ثبت ثانيتين = يشتغل مكان الصورة (ورا الكتابة والأزرار) بدون صوت من البداية (يطفى من الإعدادات) ----------
    private var trailerWeb: android.webkit.WebView? = null
    private var heroMute: View? = null

    private fun heroTrailers(pager: RecyclerView, ctl: HeroCtl, slot: FrameLayout, items: List<HeroItem>, h: Int) {
        if (a.tv) return
        // الصفحة الظاهرة: أكثر وحدة تغطي الشاشة (ما نشترط ظهورها كاملة: بالعرض كانت تقف بالنص والتيزر ما يشتغل)
        fun cur(): Int = ctl.cur()
        /** رقم الطلب الحالي: أي طلب تريلر قديم (الإعلان تحرك أو تغير) يتجاهل نتيجته */
        var gen = 0
        fun stop() {
            val w = trailerWeb ?: return
            trailerWeb = null
            HeroTeaser.showButton(heroMute, false)
            w.animate().cancel()
            slot.removeAllViews()
            runCatching { w.stopLoading(); w.loadUrl("about:blank"); w.destroy() }
        }
        heroStop = { stop() }          // يبدأ من جديد بس والرئيسية قدامك (ok)
        fun ok() = Store.heroTrailer && pager.isAttachedToWindow && a.current == tab && a.hasWindowFocus() && ctl.aligned()
        lateinit var arm: Runnable
        val start = Runnable {
            if (!ok() || trailerWeb != null) return@Runnable
            val i = cur().takeIf { it >= 0 } ?: return@Runnable
            val x = items[i]
            if (x.tId.isEmpty()) return@Runnable
            val key = (if (x.tSeries) "series:" else "movie:") + x.tId
            val g = ++gen
            a.scope.launch {
                val yt = trailerIds[key] ?: withContext(Bg.io) {
                    runCatching {
                        val api = Session.api ?: return@runCatching ""
                        val info = if (x.tSeries) api.seriesInfo(x.tId).first else api.vodInfo(x.tId)
                        // التريلرات الرسمية من TMDB أول، وتريلر السيرفر آخر واحد (الممنوع تضمينه يتخطاه للي بعده)
                        TMDB.init(a)
                        TMDB.trailerList(x.tId, x.tSeries, x.title, info, teaserFirst = true, vertical = true)
                    }.getOrDefault("")
                }.also { v -> trailerIds[key] = v }
                if (yt.isEmpty() || g != gen || !ok() || cur() != i || trailerWeb != null) return@launch
                play(slot, yt, h) {
                    // خلص (أو يوتيوب رفضه): يرجع البوستر ويتقلب للي بعده — بس لو لسا على نفس الإعلان وما فيه حركة شغالة
                    stop()
                    if (g == gen && items.size > 1 && pager.isAttachedToWindow && cur() == i) ctl.go((i + 1) % items.size)
                }
            }
        }
        // روابط التريلرات للإعلان كله بالخلفية (واحد ورا الثاني): لما يثبت الإعلان يكون رابطه جاهز — يبدأ على طول
        // تجهيز مسبق: أول متصفح ياخذ وقت (محرك الويب + سكربت يوتيوب) — مرة وحدة بالخلفية قبل ما يثبت الإعلان
        if (Store.heroTrailer && warmWeb == null) runCatching {
            warmWeb = android.webkit.WebView(a.applicationContext).apply {
                settings.javaScriptEnabled = true
                loadDataWithBaseURL("https://urrox.app/", "<html><head><script src=\"https://www.youtube.com/iframe_api\"></script></head><body></body></html>", "text/html", "utf-8", null)
            }
        }
        // يوقف ويعيد العد: تحريك الإعلان، أو تطلع من الرئيسية/تفتح صفحة (تفقد التركيز)
        arm = Runnable { pager.removeCallbacks(start); if (trailerWeb == null) pager.postDelayed(start, 300) }
        // أي حركة (سحب أو تقليب تلقائي): نوقف التريلر ونلغي الطلبات المعلقة. ثبتت الصفحة: نعد من جديد
        ctl.startListeners += { gen++; pager.removeCallbacks(start); stop() }
        ctl.settleListeners += { _ -> arm.run() }
        val watch = object : Runnable {
            override fun run() {
                if (!pager.isAttachedToWindow) { stop(); return }
                if (trailerWeb != null && !(Store.heroTrailer && a.current == tab && a.hasWindowFocus())) { stop(); arm.run() }
                pager.postDelayed(this, 1000)
            }
        }
        pager.postDelayed(watch, 1000)
        pager.addOnAttachStateChangeListener(object : View.OnAttachStateChangeListener {
            override fun onViewAttachedToWindow(v: View) { arm.run(); pager.removeCallbacks(watch); pager.postDelayed(watch, 1000) }
            override fun onViewDetachedFromWindow(v: View) { pager.removeCallbacks(start); stop() }
        })
        arm.run()
    }

    @android.annotation.SuppressLint("SetJavaScriptEnabled")
    private fun play(slot: FrameLayout, yt: String, h: Int, onEnd: () -> Unit) {
        // ما ياخذ اللمس: السحب والضغط يروحون للإعلان نفسه
        val w = try {
            object : android.webkit.WebView(a) {
                override fun dispatchTouchEvent(ev: android.view.MotionEvent) = false
                /** ضغطة وهمية داخل مشغل يوتيوب (تخفي زر الإيقاف اللي بالنص) — بعيد عن الزر نفسه */
                override fun performClick(): Boolean {
                    val x = width * 0.17f; val y = height * 0.5f; val t = android.os.SystemClock.uptimeMillis()
                    val d = android.view.MotionEvent.obtain(t, t, android.view.MotionEvent.ACTION_DOWN, x, y, 0)
                    val u = android.view.MotionEvent.obtain(t, t + 60, android.view.MotionEvent.ACTION_UP, x, y, 0)
                    super.dispatchTouchEvent(d); super.dispatchTouchEvent(u); d.recycle(); u.recycle()
                    return true
                }
            }
        } catch (_: Throwable) { return }
        trailerWeb = w
        HeroTeaser.coverVideo(w)
        w.setBackgroundColor(0xFF000000.toInt())
        w.isFocusable = false; w.isVerticalScrollBarEnabled = false; w.isHorizontalScrollBarEnabled = false
        w.settings.javaScriptEnabled = true
        w.settings.domStorageEnabled = true
        w.settings.mediaPlaybackRequiresUserGesture = false
        // (نسخة الجوال من مشغل يوتيوب: الضغطة الوهمية تخفي زر الإيقاف — بنسخة الكمبيوتر الضغطة كانت بتوقف الفيديو)
        w.webChromeClient = android.webkit.WebChromeClient()
        w.webViewClient = android.webkit.WebViewClient()
        w.alpha = 0f
        var done = false
        var tapped = false
        w.addJavascriptInterface(object {
            // أول ما يبدأ: ضغطة وهمية مكان فاضي بالمشغل (يختفي زر الإيقاف)، وبعدها مباشرة يختفي البوستر
            @android.webkit.JavascriptInterface fun playing() { w.post {
                if (trailerWeb !== w) return@post
                HeroTeaser.applyMute(w); HeroTeaser.showButton(heroMute, true)
                if (!tapped) { tapped = true; w.performClick(); w.postDelayed({ if (trailerWeb === w) w.animate().alpha(1f).setDuration(900).start() }, 250) }
                else w.animate().alpha(1f).setDuration(900).start()
            } }
            // وقف/يحمّل (يوتيوب يطلع علاماته): البوستر يرجع فوقه لين يرجع يعرض
            @android.webkit.JavascriptInterface fun hide() { w.post { if (trailerWeb === w) { w.animate().alpha(0f).setDuration(200).start(); HeroTeaser.showButton(heroMute, false) } } }
            @android.webkit.JavascriptInterface fun cc(t: String) { w.post { if (trailerWeb === w) { if (t == HeroTeaser.VMARK) HeroTeaser.skipVertical(w) else HeroTeaser.setCaption(t) } } }
            @android.webkit.JavascriptInterface fun ended() { w.post { if (!done && trailerWeb === w) { done = true; onEnd() } } }
        }, "URROX")
        // بنفس مقاس الصورة بالضبط — الفيديو يتكبر داخله (يتعبى ويتقص: عنوان يوتيوب وعلاماته برا)
        w.setBackgroundColor(0)
        slot.addView(w, FrameLayout.LayoutParams(MATCH, MATCH))
        // تظليل فوق التريلر (زي Apple TV): أسفله رمادي غامق بدل الأسود — يطلع بهدوء مع التريلر ويختفي معه
        slot.addView(View(a).apply {
            background = android.graphics.drawable.GradientDrawable(android.graphics.drawable.GradientDrawable.Orientation.TOP_BOTTOM,
                intArrayOf(0x40000000, 0x00000000, 0x001C1C1E, 0x001C1C1E, 0x991C1C1E.toInt(), 0xFF1C1C1E.toInt()))
            alpha = 0f
            w.animate().setUpdateListener { _ -> alpha = w.alpha }
        }, FrameLayout.LayoutParams(MATCH, MATCH))
        HeroTeaser.track(w)
        w.loadDataWithBaseURL("https://urrox.app/", heroHtml(yt), "text/html", "utf-8", null)
    }

    private fun heroHtml(id: String) = HeroTeaser.html(id)

    /** صفحة الإعلان: الصورة وتظليلها بس (الكتابة والأزرار ثابتة فوق — أسلوب Apple TV مثل الآيفون) */
    private fun heroPage(f: FrameLayout, x: HeroItem, hv: HeroVH) {
        f.removeAllViews()
        // الضغط على البوستر = صفحة الفيلم/المسلسل
        f.isClickable = true
        // الصورة داخل حاوية: الحاوية تكبر مع السحب (heroFx)، والصورة نفسها تقرب بهدوء وهي معروضة (زي Apple TV) لين يطلع التريلر
        val wide = a.landscape
        val img = ImageView(a).apply { scaleType = ImageView.ScaleType.CENTER_CROP }
        // بلر ذايب ورا الاسم (زي Apple TV): نفس الصورة مغبشة من نص الإعلان لتحت — الاسم المكتوب بالبوستر ما يتلخبط مع الشعار
        val blur = BlurFadeImage(a, 0.5f, 0.74f).apply {
            if (wide) visibility = View.GONE          // العرض: التظليل من الجنب بداله
        }
        hv.img = img; hv.blur = blur
        // بوستر الموقع (TMDB) — لين يوصل: خلفية غامقة. ما لقى ("") = صورة السيرفر. لما توصل تتبدل بمكانها (heroArtUpdate)
        heroArt(hv)
        f.addView(FrameLayout(a).apply {
            clipChildren = true
            addView(img, FrameLayout.LayoutParams(MATCH, MATCH))
            addView(blur, FrameLayout.LayoutParams(MATCH, MATCH))
        }, FrameLayout.LayoutParams(MATCH, MATCH))
        for (v in listOf(img, blur)) {
            v.scaleX = 1f; v.scaleY = 1f
            v.animate().scaleX(1.1f).scaleY(1.1f).setDuration(9000).setInterpolator(android.view.animation.DecelerateInterpolator()).start()
        }
        // العرض: جهة الكتابة (يمين) غامقة وتذوب للجهة الثانية
        if (wide) f.addView(View(a).apply {
            val bg = C.BG and 0x00FFFFFF          // الفاتح: الكتابة بيضاء فوق الصورة = التظليل يبقى داكن
            background = android.graphics.drawable.GradientDrawable(android.graphics.drawable.GradientDrawable.Orientation.RIGHT_LEFT,
                intArrayOf(bg or 0xE6000000.toInt(), bg or 0x80000000.toInt(), bg or 0x00000000))
        }, FrameLayout.LayoutParams(MATCH, MATCH))
        // تظليل: غامق خفيف فوق (للأزرار) ويذوب بلون الصفحة تحت
        f.addView(View(a).apply {
            val c0 = hv.tint.takeIf { it != 0 && !wide } ?: C.BG
            background = android.graphics.drawable.GradientDrawable(android.graphics.drawable.GradientDrawable.Orientation.TOP_BOTTOM,
                intArrayOf(0x40000000, 0x00000000, 0x00000000, 0x00000000, (c0 and 0x00FFFFFF) or 0x6B000000.toInt(), c0))
            hv.shade = this
        }, FrameLayout.LayoutParams(MATCH, MATCH))
        f.setOnClickListener { x.open() }
    }

    /** كتابة الإعلان وأزراره (تتبدل بالتلاشي بمكانها لما يتغير الإعلان) */
    /** السنة · التصنيف (أول اثنين) · المدة · ★التقييم — من بيانات السيرفر بس */
    private fun heroMeta(i: org.json.JSONObject, series: Boolean): String {
        fun str(k: String) = i.optString(k).trim().takeIf { it != "null" }.orEmpty()
        val year = (if (series) str("releaseDate") else str("releasedate")).take(4)
        val genres = str("genre").split(',', '/', '،').map { it.trim() }.filter { it.isNotEmpty() }.take(2).joinToString("، ")
        val p = str("duration").split(':').mapNotNull { it.trim().toIntOrNull() }
        val dur = when {
            p.size >= 3 && p[0] > 0 -> "${p[0]}س ${p[1]}د"
            p.size >= 3 && p[1] > 0 -> "${p[1]}د"
            else -> ""
        }
        val r = str("rating").toDoubleOrNull()?.takeIf { it > 0 }?.let { "★ %.1f".format(java.util.Locale.US, it) }.orEmpty()
        return listOf(year, genres, if (series) "" else dur, r).filter { it.isNotEmpty() }.joinToString(" · ")
    }

    private fun heroText(x: HeroItem): View {
        // العرض (جوال/تابلت): الكتابة يمين فوق التظليل الذايب — بالطول: بالنص
        val wide = a.landscape
        val g = if (wide) Gravity.START else Gravity.CENTER
        val colm = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL; gravity = if (wide) Gravity.START else Gravity.CENTER_HORIZONTAL; setPadding(a.dp(24), 0, a.dp(24), a.dp(30)) }
        colm.addView(a.text(x.kicker, 12.5f, 0xCCFFFFFF.toInt(), bold = true).apply { gravity = g })
        // اسم الفيلم بتصميمه (شعار TMDB) — وإذا ما فيه = كتابة
        val tv = a.text(x.title, 25f, 0xFFFFFFFF.toInt(), bold = true, lines = 2).apply {
            gravity = g; textDirection = View.TEXT_DIRECTION_FIRST_STRONG; setPadding(0, a.dp(4), 0, a.dp(8))
            setShadowLayer(a.dpf(8f), 0f, a.dpf(1f), 0x80000000.toInt())
        }
        colm.addView(TitleArt.view(a, x.tId, x.tSeries, x.title, tv, a.dp(280), a.dp(90), start = wide).apply {
            // الضغط على الاسم = صفحة الفيلم/المسلسل
            isClickable = true; contentDescription = x.title; setOnClickListener { x.details() }
        }, lp(MATCH, WRAP).apply { bottomMargin = a.dp(6) })
        heroInfo[(if (x.tSeries) "series:" else "movie:") + x.tId]?.takeIf { x.tId.isNotEmpty() }?.let { (meta, _) ->
            if (meta.isNotEmpty()) colm.addView(a.text(meta, 12.5f, 0xB3FFFFFF.toInt()).apply { gravity = g }, lp(MATCH, WRAP))
            // القصة بصفحة الفيلم بس (الإعلان: التصنيف بس)
            colm.addView(View(a), lp(1, a.dp(12)))
        }
        // الزر: «متابعة» لو بديته، غير كذا «تشغيل» — بدون خط تقدم، ويفتح المشغل على طول
        val inBtn = false
        val btns = LinearLayout(a).apply { orientation = LinearLayout.HORIZONTAL; gravity = g }
        // زر أبيض كبسولة: متابعة / عرض
        btns.addView(LinearLayout(a).apply {
            orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER
            background = rounded(0xFFFFFFFF.toInt(), a.dpf(25f)); setPadding(a.dp(28), 0, a.dp(28), 0)
            isClickable = true; setOnClickListener { x.open() }; pressScale()
            addView(a.icon(R.drawable.ic_play, 0xFF000000.toInt(), 18))
            addView(View(a), lp(a.dp(8), 1))
            if (inBtn) {
                // زي صفحة الفيلم: ▶ وخط التقدم والوقت الباقي داخل الزر
                layoutDirection = View.LAYOUT_DIRECTION_LTR
                val bar = FrameLayout(a).apply { background = rounded(0x33000000, a.dpf(2.5f)) }
                bar.addView(View(a).apply { background = rounded(0xFF000000.toInt(), a.dpf(2.5f)) },
                    FrameLayout.LayoutParams((a.dp(56) * (x.progress ?: 0f)).toInt().coerceAtLeast(a.dp(5)), MATCH))
                addView(bar, lp(a.dp(56), a.dp(5)).apply { marginEnd = a.dp(10) })
                val m = (x.left ?: 0L) / 60
                addView(a.text(if (m >= 60) "${m / 60}س ${m % 60}د" else "${maxOf(1L, m)}د", 15f, 0xFF000000.toInt(), bold = true))
            } else addView(a.text(if (x.progress != null) "متابعة" else "تشغيل", 15f, 0xFF000000.toInt(), bold = true))
        }, lp(WRAP, a.dp(50)))
        if (x.favKind != null && x.favId != null) {
            val fav = Store.isFav(x.favKind, x.favId)
            btns.addView(FrameLayout(a).apply {
                background = rounded(0x40FFFFFF, a.dpf(25f), 0x4DFFFFFF, a.dp(1))
                isClickable = true; contentDescription = if (fav) "إزالة من المفضلة" else "أضف للمفضلة"
                addView(a.icon(if (fav) R.drawable.ic_check else R.drawable.ic_plus, 0xFFFFFFFF.toInt(), 20), FrameLayout.LayoutParams(a.dp(20), a.dp(20), Gravity.CENTER))
                setOnClickListener { Store.toggleFav(x.favKind, x.favId); performHapticFeedback(android.view.HapticFeedbackConstants.CONTEXT_CLICK); refresh() }
                pressScale()
            }, lp(a.dp(50), a.dp(50)).apply { marginStart = a.dp(10) })
        }
        colm.addView(btns)
        return colm
    }

    override fun onEpgLoaded() { sigs.remove("live"); if (shell) refresh() }
    init { Epg.onWarm["home"] = { onEpgLoaded() } }        // قناة تطابقت بالخلفية بعد ما انرسمت الرئيسية

    /**
     * 1) فورا: الملخص الصغير (20 فيلم، 20 مسلسل، أول القنوات) — الرئيسية تفتح بدون ما نقرا القوائم الكاملة.
     * 2) بعدها بهدوء (بخيط منخفض الأولوية): القوائم الكاملة للمفضلة. أول مرة بس (ما فيه ملخص) نقراها على طول.
     */
    private fun loadLists() {
        val api = Session.api ?: return
        if (loadingLists) return
        loadingLists = true
        a.scope.launch {
            try {
                withContext(Bg.io) {
                    if (newMovies == null) newMovies = api.newest(false)
                    if (newSeries == null) newSeries = api.newest(true)
                    if (live == null && quickLive == null) quickLive = api.firstChannels()
                }
                if (a.current == "home") refresh()
                val firstRun = newMovies == null || newSeries == null || quickLive == null
                if (!firstRun) delay(4000)
                withContext(Bg.io) {
                    if (live == null) live = runCatching { api.liveStreams() }.getOrNull()
                    if (movieMap.isEmpty()) runCatching { api.vods(false) }.getOrNull()?.let { l ->
                        movieMap = l.associateBy { it.id }; newMovies = api.newest(false)
                    }
                    if (seriesMap.isEmpty()) runCatching { api.vods(true) }.getOrNull()?.let { l ->
                        seriesMap = l.associateBy { it.id }; newSeries = api.newest(true)
                    }
                }
                if (a.current == "home") refresh()
            } finally {
                loadingLists = false
            }
        }
    }

    private fun header(title: String, dot: Boolean = false, more: String = "الكل", onMore: (() -> Unit)? = null): View {
        val h = LinearLayout(a).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL; setPadding(padH, a.dp(if (a.tv) 12 else 18), a.dp(8), a.dp(if (a.tv) 6 else 8)) }
        if (dot) h.addView(View(a).apply { background = rounded(C.LIVE, a.dpf(4f)) }, lp(a.dp(8), a.dp(8)).apply { marginEnd = a.dp(8) })
        h.addView(a.text(title, if (a.tv) 14f else 16.5f, C.TEXT, bold = true), lp(0, WRAP, 1f))
        if (onMore != null && !(a.tv && Glass.on)) h.addView(a.text("$more  ‹", 13f, if (a.nf) C.TEXT2 else C.ACCENT).apply {      // «الكل»: الكلاسيكي ونتفلكس (مو الليكود جلاس)
            tag = "more"          // التلفزيون: الدخول من القائمة الجانبية يتخطاه ويروح لأول عنصر
            setPadding(a.dp(10), a.dp(6), a.dp(10), a.dp(6)); background = a.focusBg(radius = 8)
            isFocusable = true; isClickable = true; setOnClickListener { onMore() }
        })
        return h
    }

    /**
     * أقسام صفحة الأفلام/المسلسلات (الجوال والتابلت) مثل kindShelves بالآيفون:
     * متابعة المشاهدة (للنوع بس) ← الأكثر مشاهدة عندك (من سجلك الحقيقي، تختفي لو أقل من ٣) ← كبسولات التصنيفات.
     */
    fun kindExtras(all: List<Vod>, cats: List<Category>, onCat: (String?) -> Unit, rebuild: () -> Unit): View {
        val isSeries = only == "series"
        val box = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL }
        val cont = Store.continueWatching().filter { if (isSeries) it.type == "episode" else it.type == "movie" }.take(15)
        if (cont.isNotEmpty()) {
            box.addView(header("متابعة المشاهدة", more = "السجل") { a.openExtra("history") })
            val (sc, row) = hRow()
            cont.forEach { row.addView(continueCard(it)) }
            box.addView(sc)
        }
        // الأكثر مشاهدة: ترتيب حقيقي من وقت المشاهدة المحلي، لكل نوع لحاله
        val byId = all.associateBy { it.id }
        val secs = LinkedHashMap<String, Long>()
        for (h in Store.history()) {
            if (h.type == "live" || (isSeries != (h.type == "episode"))) continue
            val fin = h.dur > 0 && h.pos >= h.dur - 60
            if (h.pos < 120 && !fin) continue
            val id = if (isSeries) h.seriesId else h.key.removePrefix("movie:")
            secs[id] = (secs[id] ?: 0L) + maxOf(h.pos, if (fin) h.dur else 0L)
        }
        val top = secs.entries.sortedByDescending { it.value }.mapNotNull { byId[it.key] }.take(10)
        if (top.size >= 3) {
            box.addView(header("الأكثر مشاهدة عندك", more = ""))
            val (sc, row) = hRow()
            top.forEachIndexed { i, x -> row.addView(rankedCard(x, i + 1)) }
            box.addView(sc)
        }
        // كبسولات التصنيفات: أولها «الكل»
        val has = all.map { it.categoryId }.toSet()
        val chips = cats.filter { it.id in has }
        if (all.isNotEmpty()) {
            box.addView(header("التصنيفات", more = ""))
            val (sc, row) = hRow()
            fun chip(t: String, main: Boolean, id: String?) = a.text(t, 14f, if (main) C.PRIMARY_TEXT else C.TEXT, bold = true).apply {
                setPadding(a.dp(16), a.dp(8), a.dp(16), a.dp(8)); isClickable = true; isFocusable = true
                background = a.focusBg(normal = if (main) C.PRIMARY else C.SURFACE2, radius = 18)
                setOnClickListener { onCat(id) }
            }
            row.addView(chip(if (isSeries) "كل المسلسلات" else "كل الأفلام", true, null), lp(WRAP, WRAP).apply { marginEnd = a.dp(8) })
            chips.forEach { c -> row.addView(chip(c.name, false, c.id), lp(WRAP, WRAP).apply { marginEnd = a.dp(8) }) }
            box.addView(sc)
        }
        return box
    }

    /** أكثر الأفلام والمسلسلات وقت مشاهدة من سجلك (أول 10) */
    private fun topWatched(hist: List<HistoryItem>): List<Vod> {
        val secs = LinkedHashMap<String, Long>()
        val sample = HashMap<String, HistoryItem>()
        for (h in hist) {
            if (h.type == "live" || (h.pos < 120 && !(h.dur > 0 && h.pos >= h.dur - 60))) continue
            val k = if (h.type == "episode") "s:${h.seriesId}" else "m:${h.key}"
            secs[k] = (secs[k] ?: 0L) + maxOf(h.pos, if (h.dur > 0 && h.pos >= h.dur - 60) h.dur else 0L)
            sample.getOrPut(k) { h }
        }
        return secs.entries.sortedByDescending { it.value }.take(10).mapNotNull { (k, _) ->
            val h = sample[k] ?: return@mapNotNull null
            if (h.type == "episode") seriesMap[h.seriesId] ?: Vod(h.seriesId, h.title, h.image, "", "", "", 0, true)
            else { val id = h.key.removePrefix("movie:"); movieMap[id] ?: Vod(id, h.title, h.image, "", h.url.substringAfterLast('.', "mp4").substringBefore('?'), "", 0, false) }
        }.filter { it.id.isNotEmpty() }
    }

    /** بوستر مرقّم (أسلوب Apple TV): الرقم فوق بزاوية البوستر */
    private fun rankedCard(v: Vod, n: Int): View {
        if (a.tv) return tvRankedCard(v, n)
        val w = a.shelfPosterW()
        val card = LinearLayout(a).apply {
            orientation = LinearLayout.VERTICAL; setPadding(a.dp(4), a.dp(2), a.dp(4), a.dp(2))
            isClickable = true; background = a.focusBg(radius = 12); pressScale(0.97f)
            setOnClickListener { a.openDetails(v) }
            contentDescription = "$n. ${v.name}"
        }
        val box = FrameLayout(a).apply { background = rounded(C.SURFACE2, a.dpf(10f)); clipToOutline = true }
        box.addView(ImageView(a).apply { scaleType = ImageView.ScaleType.CENTER_CROP; load(v.icon.ifEmpty { null }) { size(300, 450) } },
            FrameLayout.LayoutParams(MATCH, MATCH))
        box.addView(a.text("$n", 24f, 0xFFFFFFFF.toInt(), bold = true).apply {
            setShadowLayer(a.dpf(5f), 0f, a.dpf(1f), 0xB3000000.toInt()); setPadding(a.dp(7), 0, a.dp(7), 0)
        }, FrameLayout.LayoutParams(WRAP, WRAP, Gravity.TOP or Gravity.START))
        card.addView(box, lp(w, w * 3 / 2))
        card.addView(a.text(v.name, 12.5f, C.TEXT).apply { setPadding(a.dp(2), a.dp(5), 0, 0); ellipsize = android.text.TextUtils.TruncateAt.END }, lp(w, WRAP))
        return card
    }

    /** التلفزيون (Apple TV): رقم كبير شفاف جنب البوستر، والبوستر يدخل عليه شوي — المحدد يكبر ويرتفع */
    private fun tvRankedCard(v: Vod, n: Int): View {
        val w = a.dp(92)
        val card = LinearLayout(a).apply {
            orientation = LinearLayout.HORIZONTAL; gravity = Gravity.BOTTOM
            layoutDirection = View.LAYOUT_DIRECTION_RTL
            setPadding(a.dp(6), a.dp(6), a.dp(6), a.dp(6)); clipChildren = false; clipToPadding = false
            isFocusable = true; isClickable = true
            setOnClickListener { a.openDetails(v) }
            contentDescription = "$n. ${v.name}"
        }
        card.addView(TextView(a).apply {
            text = "$n"; typeface = Fonts.bold; includeFontPadding = false
            setTextSize(android.util.TypedValue.COMPLEX_UNIT_DIP, 92f); setTextColor(0x38FFFFFF)
            importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
        }, lp(WRAP, WRAP).apply { marginEnd = -a.dp(18) })
        val box = FrameLayout(a).apply { background = rounded(C.SURFACE2, a.dpf(10f)); clipToOutline = true }
        box.addView(ImageView(a).apply { scaleType = ImageView.ScaleType.CENTER_CROP; load(v.icon.ifEmpty { null }) { size(300, 450) } },
            FrameLayout.LayoutParams(MATCH, MATCH))
        card.addView(box, lp(w, w * 3 / 2))
        appleCard(card, box, 1.08f)
        return card
    }

    private fun hRow(): Pair<HorizontalScrollView, LinearLayout> {
        val row = LinearLayout(a).apply { orientation = LinearLayout.HORIZONTAL; setPadding(padH - a.dp(4), a.dp(6), padH - a.dp(4), a.dp(6)) }
        // التلفزيون (نتفلكس): المحدد يبقى أول الصف والصف يتحرك
        val sc = object : HorizontalScrollView(a) {
            override fun computeScrollDeltaToGetChildRectOnScreen(rect: android.graphics.Rect): Int {
                // التلفزيون (كل الثيمات): المحدد يمشي لين النص وبعدها يثبت بالنص (والصف يتحرك) — حواف الصف توقف لحالها
                if (a.tv) return rect.centerX() - (scrollX + width / 2)
                if (!a.nf) return super.computeScrollDeltaToGetChildRectOnScreen(rect)
                return if (layoutDirection == View.LAYOUT_DIRECTION_RTL) rect.right + a.dp(6) - (scrollX + width - paddingRight)
                else rect.left - a.dp(6) - (scrollX + paddingLeft)
            }
        }
        return sc.apply { addView(row); isHorizontalScrollBarEnabled = false; overScrollMode = View.OVER_SCROLL_NEVER; clipToPadding = false } to row
    }

    /** المباشر: المفضلة ثم آخر القنوات اللي شاهدتها ثم أول قنوات القائمة. */
    private fun fillLive(slot: LinearLayout) {
        slot.removeAllViews()
        val all = live ?: quickLive ?: emptyList()
        val byId = HashMap<String, Channel>(all.size * 2).apply { all.forEach { put(it.id, it) } }
        // القنوات من السجل نعرفها حتى قبل ما تنقرا القائمة (الاسم والصورة محفوظة بالسجل)
        Store.history().filter { it.type == "live" }.forEach { h ->
            val cid = h.key.removePrefix("live:")
            if (cid !in byId) byId[cid] = Channel(cid, 0, h.title, h.image, "", "", false)
        }
        if (byId.isEmpty()) return
        val ids = LinkedHashSet<String>()
        Store.favs("live").forEach { ids.add(it) }
        Store.history().filter { it.type == "live" }.forEach { ids.add(it.key.removePrefix("live:")) }
        val picked = ids.mapNotNull { byId[it] }.toMutableList()
        if (picked.size < 12) all.asSequence().filter { it.id !in ids }.take(12 - picked.size).forEach { picked.add(it) }
        val list = picked.take(16)
        slot.addView(header("مباشر الآن", dot = true) { a.show("live") })
        val (sc, row) = hRow()
        list.forEachIndexed { i, ch -> row.addView(channelCard(ch, list, i)) }
        slot.addView(sc)
    }

    /** شريط تقدم رفيع (وزن بدل حساب العرض = بدون إعادة رسم). */
    private fun progressLine(frac: Float, color: Int): View = LinearLayout(a).apply {
        orientation = LinearLayout.HORIZONTAL
        background = rounded(C.SURFACE3, a.dpf(2f))
        val f = frac.coerceIn(0f, 1f)
        addView(View(a).apply { background = rounded(color, a.dpf(2f)) }, lp(0, MATCH, f))
        addView(View(a), lp(0, MATCH, 1f - f))
    }

    private fun continueCard(h: HistoryItem): View {
        if (!a.tv) return bigContinueCard(h)
        val w = a.dp(if (a.tv) 170 else 172)          // التلفزيون: أصغر (كان 230)
        val ih = w * 9 / 16
        val card = LinearLayout(a).apply {
            orientation = LinearLayout.VERTICAL
            layoutParams = lp(w + a.dp(8), WRAP)
            setPadding(a.dp(4), a.dp(4), a.dp(4), a.dp(6))
            background = a.focusBg(radius = 12)
            isFocusable = true; isClickable = true
            focusScale()
            setOnClickListener { if (moving == null) a.playHistory(h) }
            setTag(R.id.hero_item, h)
            // ضغطة طويلة: نقل (يمين/يسار) أو حذف من السجل
            setOnLongClickListener { v ->
                a.longPressMenu(v, listOf(
                    Triple(R.drawable.ic_move_lr, "نقل", false to { startMove(h) }),
                    Triple(R.drawable.ic_trash, "حذف من السجل", true to { Store.removeHistory(h); refresh(); firstItem()?.requestFocus() }),
                    Triple(R.drawable.ic_close, "إلغاء", false to {}),
                ))
                true
            }
        }
        if (first == null) first = card
        val box = FrameLayout(a).apply { background = rounded(C.SURFACE2, a.dpf(9f)); clipToOutline = true }
        box.addView(ImageView(a).apply {
            scaleType = ImageView.ScaleType.CENTER_CROP
            load(h.image.ifEmpty { null }) { size(w, ih) }
        }, FrameLayout.LayoutParams(MATCH, MATCH))
        box.addView(FrameLayout(a).apply {
            background = rounded(if (Device.tvNow()) 0xE6F1F3F7.toInt() else 0xE6B9C8FF.toInt(), a.dpf(17f))
            addView(a.icon(R.drawable.ic_play, C.PRIMARY_TEXT, 16), FrameLayout.LayoutParams(a.dp(16), a.dp(16), Gravity.CENTER))
        }, FrameLayout.LayoutParams(a.dp(34), a.dp(34), Gravity.CENTER))
        if (h.dur > 0) box.addView(progressLine((h.pos.toFloat() / h.dur).coerceIn(0f, 1f), C.ACCENT),
            FrameLayout.LayoutParams(MATCH, a.dp(3), Gravity.BOTTOM))
        card.addView(box, lp(MATCH, ih))
        if (Glass.on && a.tv) Glass.focusCard(card, box, a.dpf(9f))
        else if (a.apple) appleCard(card, box)
        card.addView(a.text(h.title, if (a.tv) 12f else 13.5f, C.TEXT, bold = true).apply { setPadding(a.dp(2), a.dp(6), a.dp(2), 0); textDirection = View.TEXT_DIRECTION_FIRST_STRONG; maxLines = 1; ellipsize = android.text.TextUtils.TruncateAt.END })
        val sub = listOfNotNull(
            h.sub.replace("الموسم ", "م").replace(" · الحلقة ", " ح").takeIf { it.isNotEmpty() },
            if (h.dur > 0 && h.pos < h.dur - 60) "متبقي ${fmtTime(h.dur - h.pos)}" else if (h.type == "episode" && h.finished) "الحلقة التالية" else null,
        ).joinToString(" · ")
        if (sub.isNotEmpty()) card.addView(a.text(sub, if (a.tv) 10f else 11.5f, C.MUTED).apply { setPadding(a.dp(2), a.dp(2), a.dp(2), 0); maxLines = 1 })
        return card
    }

    /** الجوال (زي Apple TV): بطاقة عريضة كبيرة، الاسم فوق الصورة، وتحت داخلها ▶ وخط التقدم والوقت الباقي و«⋯» */
    private fun bigContinueCard(h: HistoryItem): View {
        val w = minOf(a.dp(300), (a.resources.displayMetrics.widthPixels * 0.68f).toInt())
        val ih = w * 9 / 16
        val card = FrameLayout(a).apply {
            layoutParams = lp(w, ih).apply { marginStart = a.dp(5); marginEnd = a.dp(5) }
            background = rounded(C.SURFACE2, a.dpf(14f)); clipToOutline = true
            isFocusable = true; isClickable = true; pressScale(0.97f)
            setOnClickListener { if (moving == null) a.playHistory(h) }
            setTag(R.id.hero_item, h)
            contentDescription = h.title
            setOnLongClickListener { v ->
                a.longPressMenu(v, listOf(
                    Triple(R.drawable.ic_move_lr, "نقل", false to { startMove(h) }),
                    Triple(R.drawable.ic_trash, "حذف من السجل", true to { Store.removeHistory(h); refresh(); firstItem()?.requestFocus() }),
                    Triple(R.drawable.ic_close, "إلغاء", false to {}),
                ))
                true
            }
        }
        if (first == null) first = card
        card.addView(ImageView(a).apply { scaleType = ImageView.ScaleType.CENTER_CROP; load(h.image.ifEmpty { null }) { size(w, ih) } },
            FrameLayout.LayoutParams(MATCH, MATCH))
        card.addView(View(a).apply {
            background = android.graphics.drawable.GradientDrawable(android.graphics.drawable.GradientDrawable.Orientation.TOP_BOTTOM,
                intArrayOf(0, 0, 0xBF000000.toInt()))
        }, FrameLayout.LayoutParams(MATCH, MATCH))
        card.addView(a.text(h.title, 20f, 0xFFFFFFFF.toInt(), bold = true, lines = 2).apply {
            gravity = Gravity.CENTER; textDirection = View.TEXT_DIRECTION_FIRST_STRONG
            setShadowLayer(a.dpf(6f), 0f, a.dpf(1f), 0x99000000.toInt())
            ellipsize = android.text.TextUtils.TruncateAt.END
            setPadding(a.dp(16), 0, a.dp(16), a.dp(14))
        }, FrameLayout.LayoutParams(MATCH, WRAP, Gravity.CENTER))
        val row = LinearLayout(a).apply {
            orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL
            layoutDirection = View.LAYOUT_DIRECTION_LTR; setPadding(a.dp(10), 0, a.dp(10), a.dp(8))
        }
        row.addView(a.icon(R.drawable.ic_play, 0xFFFFFFFF.toInt(), 11))
        if (h.dur > 0 && !h.finished) row.addView(progressLine((h.pos.toFloat() / h.dur).coerceIn(0f, 1f), 0xFFFFFFFF.toInt()),
            lp(a.dp(30), a.dp(3)).apply { marginStart = a.dp(6) })
        val t = if (h.type == "episode" && h.finished) "الحلقة التالية"
            else listOfNotNull(h.sub.replace("الموسم ", "م").replace(" · الحلقة ", " ح").takeIf { it.isNotEmpty() },
                if (h.dur > 0 && h.pos < h.dur - 60) fmtTime(h.dur - h.pos) else null).joinToString(" · ")
        row.addView(a.text(t, 11f, 0xFFFFFFFF.toInt(), bold = true).apply { setPadding(a.dp(6), 0, 0, 0); maxLines = 1 }, lp(0, WRAP, 1f))
        row.addView(a.text("•••", 11f, 0xFFFFFFFF.toInt(), bold = true))
        card.addView(row, FrameLayout.LayoutParams(MATCH, WRAP, Gravity.BOTTOM))
        return card
    }

    private fun channelCard(ch: Channel, list: List<Channel>, i: Int): View {
        val w = a.dp(if (a.tv) 150 else 118)
        val card = LinearLayout(a).apply {
            orientation = LinearLayout.VERTICAL
            layoutParams = lp(w, WRAP).apply { marginStart = a.dp(4); marginEnd = a.dp(4) }
            setPadding(a.dp(10), a.dp(10), a.dp(10), a.dp(10))
            background = a.focusBg(normal = C.SURFACE, radius = 12)
            isFocusable = true; isClickable = true
            focusScale()
            setOnClickListener { PlayerActivity.playLive(a, list, i, "الرئيسية") }
            setTag(R.id.hero_item, ch)
        }
        if (first == null) first = card
        card.addView(FrameLayout(a).apply {
            background = rounded(C.SURFACE2, a.dpf(7f))
            addView(ImageView(a).apply { scaleType = ImageView.ScaleType.FIT_CENTER; load(ch.icon.ifEmpty { null }) { size(200, 120) } },
                FrameLayout.LayoutParams(MATCH, MATCH).apply { setMargins(a.dp(8), a.dp(5), a.dp(8), a.dp(5)) })
        }, lp(MATCH, a.dp(46)))
        card.addView(a.text(ch.name, 12.5f, C.TEXT, bold = true).apply { setPadding(0, a.dp(7), 0, 0); textDirection = View.TEXT_DIRECTION_FIRST_STRONG })
        val now = Epg.nowFor(ch) ?: Live.nowCache[ch.id]?.takeIf { it.isNow }
        card.addView(a.text(now?.title ?: "مباشر", 11.5f, C.MUTED).apply { setPadding(0, a.dp(2), 0, a.dp(6)) })
        card.addView(progressLine(now?.progress ?: 0f, C.LIVE), lp(MATCH, a.dp(2)))
        return card
    }

    override fun focusDefault() {
        heroBox?.let { h -> if (h.hasFeatured) { setRows(false); h.play.requestFocus(); return } }
        // المحتوى لسه ما انبنى (أول فتح للتطبيق): نحاول شوي بعد بدل ما نحط التحديد على الصفحة نفسها (ما يبان شي محدد)
        firstItem()?.requestFocus() ?: view.postDelayed({
            val cf = a.currentFocus
            if (a.current == "home" && (cf == null || cf is ScrollView || cf === view)) firstItem()?.requestFocus()
        }, 400)
    }

    private fun firstItem(): View? {
        // أول عنصر يتركز عليه (للريموت)
        // التلفزيون: أول عنصر بأول قسم (نتخطى «الكل/السجل ‹» اللي جنب العنوان)
        fun find(v: View): View? {
            if (v.visibility != View.VISIBLE || v.tag == "more") return null
            if (v.isFocusable && v !is ScrollView && v !is HorizontalScrollView && v !is androidx.recyclerview.widget.RecyclerView) return v
            if (v is android.view.ViewGroup) for (i in 0 until v.childCount) find(v.getChildAt(i))?.let { return it }
            return null
        }
        return listOf(contSlot, liveSlot, movSlot, serSlot, favSlot).firstNotNullOfOrNull { it?.let { s -> find(s) } }
    }

    // =================================================================================
    // التلفزيون — نمط نتفلكس: إعلان كبير فوق (TvHero) وخلفه صورة العمل بكامل الشاشة.
    // تنزل للصفوف: الإعلان يتحول لتفاصيل اللي واقف عليه والصف يطلع لأول الشاشة.
    // =================================================================================
    private val heroBox: TvHero? = if (a.nf) TvHero(a, "home") else null

    init {
        val h = heroBox
        tvRoot?.let { r ->
            r.addView(h!!.view, LinearLayout.LayoutParams(MATCH, WRAP))
            r.addView(scroll, LinearLayout.LayoutParams(MATCH, 0, 1f))
            TvHero.watchFocus(r) { nv -> onTvFocus(nv) }
        }
    }

    private val lastPos = HashMap<View, Int>()       // آخر مكان بكل صف
    private fun slots(): List<LinearLayout> = listOfNotNull(contSlot, liveSlot, movSlot, serSlot, favSlot).filter { it.childCount > 0 }

    private fun onTvFocus(nv: View?) {
        val h = heroBox ?: return
        if (nv == null || a.current != "home" || tvRoot?.isAttachedToWindow != true) return
        if (h.contains(nv)) { setRows(false); return }
        if (!TvHero.isIn(scroll, nv)) return
        setRows(true)
        h.showFocused(nv)
        slots().firstOrNull { TvHero.isIn(it, nv) }?.let { sl -> TvHero.rowIn(sl)?.let { r -> TvHero.indexIn(r, nv)?.let { lastPos[sl] = it } } }
        // الصف اللي نزلت له يطلع لأول الشاشة
        slots().firstOrNull { TvHero.isIn(it, nv) }?.let { sl -> scroll.post { scroll.smoothScrollTo(0, sl.top) } }
    }

    private fun setRows(on: Boolean) {
        val h = heroBox ?: return
        if (h.rows == on) return
        h.setRows(on, tvRoot, scroll)
        if (!on) scroll.smoothScrollTo(0, 0)
    }

    // ---------- نقل بطاقة «متابعة المشاهدة» (ضغطة طويلة ← نقل): يمين/يسار يحركها، OK/رجوع = تم ----------
    private var moving: HistoryItem? = null
    private var movingList: List<HistoryItem> = emptyList()

    private fun contItems() = Store.continueWatching().ifEmpty { Store.displayHistory().filter { it.type != "live" } }.take(15)

    private fun startMove(h: HistoryItem) {
        moving = h; movingList = contItems()
        a.toast("◀ ▶ حرك البطاقة · OK = تم")
        // البطاقة اللي تتحرك: مرفوعة شوي بس (بدون إطار، بدون حركات زايدة) والتحديد عليها
        contSlot.post { findCard(contSlot, h.key)?.let { c -> c.requestFocus(); c.animate().translationY(-a.dpf(4f)).setDuration(180).start() } }
    }

    private fun findCard(v: View, key: String): View? {
        if ((v.getTag(R.id.hero_item) as? HistoryItem)?.key == key) return v
        if (v is android.view.ViewGroup) for (i in 0 until v.childCount) findCard(v.getChildAt(i), key)?.let { return it }
        return null
    }

    private fun endMove() {
        val m = moving ?: return
        moving = null
        findCard(contSlot, m.key)?.animate()?.translationY(0f)?.setDuration(180)?.start()
    }

    override fun onBack(): Boolean { if (moving != null) { endMove(); return true }; return false }

    override fun onKey(keyCode: Int, event: android.view.KeyEvent): Boolean {
        moving?.let { m ->
            when (keyCode) {
                android.view.KeyEvent.KEYCODE_DPAD_LEFT, android.view.KeyEvent.KEYCODE_DPAD_RIGHT -> {
                    // نبدل مكان البطاقة بالصف نفسه (بدون ما نبني الصف من جديد = حركة هادية) — يسار = للي بعده
                    val card = findCard(contSlot, m.key) ?: return true
                    val row = card.parent as? android.view.ViewGroup ?: return true
                    val i = row.indexOfChild(card)
                    val j = if (keyCode == android.view.KeyEvent.KEYCODE_DPAD_LEFT) i + 1 else i - 1
                    val other = row.getChildAt(j)?.getTag(R.id.hero_item) as? HistoryItem ?: return true
                    Store.swapHistory(m, other)
                    row.removeView(card); row.addView(card, j)
                    card.requestFocus()
                    return true
                }
                android.view.KeyEvent.KEYCODE_DPAD_CENTER, android.view.KeyEvent.KEYCODE_ENTER -> { endMove(); return true }
                android.view.KeyEvent.KEYCODE_DPAD_UP, android.view.KeyEvent.KEYCODE_DPAD_DOWN -> return true
            }
        }
        // الكلاسيكي ونتفلكس: فوق من صف = «الكل» حق نفس الصف أول (يفتح كل المحتوى)، وتحت من «الكل» = نفس الصف
        if (a.tv && !Glass.on && (keyCode == android.view.KeyEvent.KEYCODE_DPAD_UP || keyCode == android.view.KeyEvent.KEYCODE_DPAD_DOWN)) {
            val f = a.currentFocus
            if (f != null) {
                val sl = slots().firstOrNull { TvHero.isIn(it, f) }
                val more = sl?.findViewWithTag<View>("more")
                if (more != null && more.isShown) {
                    fun keep() {}          // (التمرير: الصفحة تحط المحدد بالنص — computeScrollDeltaToGetChildRectOnScreen)
                    if (keyCode == android.view.KeyEvent.KEYCODE_DPAD_UP && more !== f) { more.requestFocus(); keep(); return true }
                    if (keyCode == android.view.KeyEvent.KEYCODE_DPAD_DOWN && more === f) {
                        TvHero.rowIn(sl)?.let { TvHero.focusItem(it, lastPos[sl] ?: 0); keep(); return true }
                    }
                }
            }
        }
        val h = heroBox ?: return false
        if (!h.hasFeatured) return false
        val f = a.currentFocus ?: return false
        // فوق/تحت بين الصفوف: نروح للصف اللي فوق/تحت مباشرة، لأقرب عنصر لمكانك (بدون قفزات ولا تمرير بدل التنقل)
        if ((keyCode == android.view.KeyEvent.KEYCODE_DPAD_UP || keyCode == android.view.KeyEvent.KEYCODE_DPAD_DOWN) && TvHero.isIn(scroll, f)) {
            val sl = slots()
            val i = sl.indexOfFirst { TvHero.isIn(it, f) }
            if (i < 0) return false
            val j = if (keyCode == android.view.KeyEvent.KEYCODE_DPAD_UP) i - 1 else i + 1
            if (j < 0) { setRows(false); h.play.requestFocus(); return true }       // أول صف + فوق = الإعلان
            if (j >= sl.size) return true                                             // آخر صف: نبقى مكاننا
            // كل صف يتذكر وين وقفت فيه آخر مرة (نتفلكس)، وأول مرة = أول بوستر
            TvHero.rowIn(sl[j])?.let { TvHero.focusItem(it, lastPos[sl[j]] ?: 0) }
            return true
        }
        // من الإعلان تحت = أول عنصر بأول صف
        if (keyCode == android.view.KeyEvent.KEYCODE_DPAD_DOWN && h.contains(f)) {
            firstItem()?.let { it.requestFocus(); return true }
        }
        return false
    }

    /** العمل المميز: آخر شي كنت تتابعه، وإلا أحدث فيلم. */
    private fun pickFeatured(cont: List<HistoryItem>) {
        val h = heroBox ?: return
        val k = h.featuredKey()
        if (k != null && (!k.startsWith("v:") || cont.isEmpty()) && (k.startsWith("v:") || cont.any { it.key == k })) return
        h.setFeatured(cont.firstOrNull() ?: newMovies?.firstOrNull() ?: newSeries?.firstOrNull())
    }
}

// =====================================================================
/** البحث في القنوات والأفلام والمسلسلات (محليا من القوائم المحفوظة). */
class SearchScreen(private val a: MainActivity) : Screen {
    private val input = a.field("ابحث عن قناة أو فيلم أو مسلسل…").apply {
        layoutDirection = View.LAYOUT_DIRECTION_RTL; textDirection = View.TEXT_DIRECTION_FIRST_STRONG
        inputType = InputType.TYPE_CLASS_TEXT; imeOptions = EditorInfo.IME_ACTION_SEARCH or EditorInfo.IME_FLAG_NO_EXTRACT_UI
    }
    private val chAdapter = ChannelAdapter(a, { ch, i -> rememberTyped(); PlayerActivity.playLive(a, chResults, i, "البحث") }, { _, _ -> })
    private var chResults: List<Channel> = emptyList()
    private val vodAdapter = PosterAdapter(a, a.dp(if (a.tv) 130 else 104)) { rememberTyped(); a.openDetails(it) }
    // صفوف النتائج بالتلفزيون (عشان الريموت ينزل لها مباشرة من حقل البحث)
    private var tvVods: RecyclerView? = null
    private var tvChans: RecyclerView? = null
    /** فتحت نتيجة: اللي كتبته ينحفظ بآخر عمليات البحث (الجوال) */
    private fun rememberTyped() { if (!a.tv) remember(input.text.toString()) }
    private val status = a.text("", 13f, C.MUTED)
    private var job: Job? = null
    override val view: View

    /** ليكود جلاس (التلفزيون): بحث بتصميم زجاج — حقل كبسولة بأيقونة، نتائج بألواح، وشاشة فاضية ترشدك */
    private val glass = a.tv && Glass.on
    private val sections = ArrayList<View>()
    private var empty: View? = null
    private var glassRoot: View? = null
    // الجوال (قبل init لأنها تنبني داخله)
    private var home: View? = null
    private var recentRow: LinearLayout? = null
    private var recentBox: View? = null
    private val phoneSecs = ArrayList<View>()

    init {
        if (glass) { initGlass(); view = glassRoot!! } else if (a.tv) {
        val col = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL; setPadding(a.dp(16), a.dp(16), a.dp(16), 0) }
        col.addView(input, lp(MATCH, WRAP))
        col.addView(status.apply { setPadding(a.dp(4), a.dp(10), 0, a.dp(6)) })
        val chList = RecyclerView(a).apply { layoutManager = SmoothLM(a); adapter = chAdapter }
        val grid = RecyclerView(a).apply {
            layoutManager = SmoothLM(a, LinearLayoutManager.HORIZONTAL); adapter = vodAdapter
        }
        col.addView(a.text("الأفلام والمسلسلات", 15f, C.TEXT, bold = true).apply { setPadding(a.dp(4), a.dp(4), 0, a.dp(4)) })
        col.addView(grid, lp(MATCH, WRAP))
        col.addView(a.text("القنوات", 15f, C.TEXT, bold = true).apply { setPadding(a.dp(4), a.dp(10), 0, a.dp(4)) })
        col.addView(chList, lp(MATCH, 0, 1f))
        tvVods = grid; tvChans = chList
        view = col
        } else view = phoneLayout()

        if (a.tv) {
            // التلفزيون: التحديد على الحقل ما يفتح الكيبورد (كان يطلع لحاله وياخذ أسهم الريموت) — OK يفتحه
            input.showSoftInputOnFocus = false
            input.setOnClickListener { keyboard(true) }
            // زر البحث/التم بالكيبورد: يسكر الكيبورد وينزل لأول نتيجة
            input.setOnEditorActionListener { _, _, _ ->
                keyboard(false)
                input.postDelayed({ if (input.hasFocus()) focusResults() }, 350)
                true
            }
        }

        input.addTextChangedListener(object : android.text.TextWatcher {
            override fun afterTextChanged(s: android.text.Editable?) = search(s?.toString() ?: "")
            override fun beforeTextChanged(s: CharSequence?, st: Int, c: Int, af: Int) {}
            override fun onTextChanged(s: CharSequence?, st: Int, b: Int, c: Int) {}
        })
    }

    override fun onShow() {
        // نجهز الفهرس أول ما تفتح الصفحة (بالخلفية) عشان أول حرف تكتبه يطلع نتيجته فورا
        val api = Session.api ?: return
        if (SearchIndex.readyFor(api)) return
        status.text = "جار تجهيز البحث…"
        a.scope.launch {
            withContext(Bg.io) { SearchIndex.build(api) }
            if (input.text.isNullOrBlank()) status.text = "" else search(input.text.toString())
        }
    }

    private fun search(q: String) {
        job?.cancel()
        val api = Session.api ?: return
        job = a.scope.launch {
            val nq = SearchIndex.tokens(q).joinToString("")
            if (nq.length < 2) { chResults = emptyList(); chAdapter.items = emptyList(); vodAdapter.items = emptyList(); status.text = ""; showSections(false, false); phoneResults(false, false); return@launch }
            delay(if (SearchIndex.readyFor(api)) 120 else 250)
            if (!SearchIndex.readyFor(api)) status.text = "جار تجهيز البحث…"
            val idx = withContext(Bg.io) { SearchIndex.build(api) }
            val (ch, vods) = withContext(Dispatchers.Default) { idx.find(q) }
            chResults = ch
            chAdapter.items = ch
            vodAdapter.items = vods
            status.text = if (ch.isEmpty() && vods.isEmpty()) "لا توجد نتائج لـ \"$q\"" else "${ch.size} قناة · ${vods.size} فيلم ومسلسل"
            showSections(vods.isNotEmpty(), ch.isNotEmpty())
            phoneResults(vods.isNotEmpty(), ch.isNotEmpty())
        }
    }

    override fun focusDefault() { if (a.tv) input.requestFocus() }

    private fun keyboard(show: Boolean) {
        val imm = a.getSystemService(android.content.Context.INPUT_METHOD_SERVICE) as android.view.inputmethod.InputMethodManager
        if (show) imm.showSoftInput(input, android.view.inputmethod.InputMethodManager.SHOW_FORCED)
        else imm.hideSoftInputFromWindow(input.windowToken, 0)
    }

    /** أول نتيجة: الأفلام والمسلسلات، وإذا ما فيه فالقنوات. false = ما فيه نتائج */
    private fun focusResults(): Boolean {
        val rv = when {
            vodAdapter.itemCount > 0 -> tvVods
            chAdapter.itemCount > 0 -> tvChans
            else -> null
        } ?: return false
        rv.scrollToPosition(0)
        val first = rv.findViewHolderForAdapterPosition(0)?.itemView
        if (first != null) first.requestFocus() else rv.post { rv.findViewHolderForAdapterPosition(0)?.itemView?.requestFocus() }
        return true
    }

    override fun onKey(keyCode: Int, event: android.view.KeyEvent): Boolean {
        if (!a.tv || keyCode != android.view.KeyEvent.KEYCODE_DPAD_DOWN || !input.hasFocus()) return false
        if (!focusResults()) return false
        keyboard(false)
        return true
    }

    // ---------- الجوال (أسلوب Apple TV): عنوان كبير، حقل كبسولة، آخر عمليات البحث وبطاقات التصنيفات ----------

    private fun phoneLayout(): View {
        val col = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL; setPadding(a.dp(16), a.dp(14), a.dp(16), 0) }
        col.addView(a.text("بحث", 28f, C.TEXT, bold = true).apply { setPadding(a.dp(2), 0, 0, a.dp(10)) })
        input.apply {
            background = rounded(0xFF1C1C1F.toInt(), a.dpf(12f))
            setPaddingRelative(a.dp(12), a.dp(10), a.dp(12), a.dp(10))
            hint = "أفلام، مسلسلات، قنوات"
            val ic = a.getDrawable(R.drawable.ic_search)?.mutate()?.apply { setTint(C.MUTED); setBounds(0, 0, a.dp(18), a.dp(18)) }
            setCompoundDrawablesRelative(ic, null, null, null); compoundDrawablePadding = a.dp(8)
            setOnEditorActionListener { _, id, _ -> if (id == EditorInfo.IME_ACTION_SEARCH) { remember(text.toString()); true } else false }
        }
        col.addView(input, lp(MATCH, WRAP))
        col.addView(status.apply { setPadding(a.dp(4), a.dp(8), 0, a.dp(2)); visibility = View.GONE })
        // قبل الكتابة
        val sc = android.widget.ScrollView(a).apply { isVerticalScrollBarEnabled = false; isFillViewport = true }
        val hc = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL; setPadding(0, a.dp(6), 0, a.dp(20)) }
        val rTitle = LinearLayout(a).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL }
        rTitle.addView(a.text("عمليات البحث الأخيرة", 16f, C.TEXT, bold = true), lp(0, WRAP, 1f))
        rTitle.addView(a.text("مسح", 13.5f, C.MUTED).apply {
            setPadding(a.dp(8), a.dp(6), a.dp(8), a.dp(6)); isClickable = true; background = a.focusBg(radius = 10)
            setOnClickListener { Store.recentSearches = emptyList(); fillRecent() }
        })
        val rr = LinearLayout(a).apply { orientation = LinearLayout.HORIZONTAL }
        recentRow = rr
        val rBox = LinearLayout(a).apply {
            orientation = LinearLayout.VERTICAL
            addView(rTitle, lp(MATCH, WRAP).apply { topMargin = a.dp(10) })
            addView(android.widget.HorizontalScrollView(a).apply { isHorizontalScrollBarEnabled = false; addView(rr) }, lp(MATCH, WRAP).apply { topMargin = a.dp(6) })
        }
        recentBox = rBox
        hc.addView(rBox)
        val tiles = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL }
        hc.addView(tiles)
        sc.addView(hc)
        home = sc
        col.addView(sc, lp(MATCH, 0, 1f))
        // النتائج: البوسترات بصف، والقنوات تحت
        val vodT = a.text("الأفلام والمسلسلات", 16f, C.TEXT, bold = true).apply { setPadding(a.dp(2), a.dp(12), 0, a.dp(4)) }
        val grid = RecyclerView(a).apply { layoutManager = SmoothLM(a, LinearLayoutManager.HORIZONTAL); adapter = vodAdapter; clipToPadding = false }
        val chT = a.text("القنوات", 16f, C.TEXT, bold = true).apply { setPadding(a.dp(2), a.dp(10), 0, a.dp(4)) }
        val chList = RecyclerView(a).apply { layoutManager = SmoothLM(a); adapter = chAdapter }
        col.addView(vodT); col.addView(grid, lp(MATCH, WRAP)); col.addView(chT); col.addView(chList, lp(MATCH, 0, 1f))
        phoneSecs += listOf(vodT, grid, chT, chList)
        phoneResults(false, false)
        fillRecent()
        // بطاقات التصنيفات (من قوائمك)
        a.scope.launch {
            val api = Session.api ?: return@launch
            // من الكاش المحلي (نفس اللي يبني فهرس البحث)
            val d = withContext(Bg.io) {
                listOf(runCatching { api.vodCategories() }.getOrDefault(emptyList()), runCatching { api.seriesCategories() }.getOrDefault(emptyList()),
                    runCatching { api.vods(false) }.getOrDefault(emptyList()), runCatching { api.vods(true) }.getOrDefault(emptyList()))
            }
            @Suppress("UNCHECKED_CAST")
            run {
                addTiles(tiles, "الأفلام", d[0] as List<Category>, d[2] as List<Vod>, false)
                addTiles(tiles, "المسلسلات", d[1] as List<Category>, d[3] as List<Vod>, true)
            }
        }
        return col
    }

    private fun remember(q: String) {
        val t = q.trim(); if (t.length < 2) return
        Store.recentSearches = listOf(t) + Store.recentSearches.filter { it != t }
        fillRecent()
    }

    private fun fillRecent() {
        val rr = recentRow ?: return
        rr.removeAllViews()
        val list = Store.recentSearches
        recentBox?.visibility = if (list.isEmpty()) View.GONE else View.VISIBLE
        list.forEach { t ->
            rr.addView(a.text("🕘 $t", 13.5f, C.TEXT).apply {
                setPadding(a.dp(12), a.dp(7), a.dp(12), a.dp(7)); isClickable = true
                background = a.focusBg(normal = 0xFF1C1C1F.toInt(), radius = 17)
                setOnClickListener { input.setText(t); input.setSelection(t.length) }
            }, lp(WRAP, WRAP).apply { marginEnd = a.dp(8) })
        }
    }


    /** بطاقات الأقسام (أسلوب Apple TV): بوستر طولي ٢:٣ لأحدث عنصر مضاف بالقسم + اسم القسم أسفل البداية.
     *  كله من القوائم المحفوظة بالجهاز (نفس كاش الفهرس) — بدون أي طلب زيادة للسيرفر. الضغط يفتح القسم كامل. */
    private fun addTiles(box: LinearLayout, title: String, cats: List<Category>, vods: List<Vod>, series: Boolean) {
        val newest = HashMap<String, Vod>()
        for (v in vods) {
            if (v.icon.isBlank()) continue
            val cur = newest[v.categoryId]
            if (cur == null || v.added > cur.added) newest[v.categoryId] = v
        }
        val has = vods.mapTo(HashSet()) { it.categoryId }
        val list = cats.filter { it.id in has }
        if (list.isEmpty()) return
        box.addView(a.text(title, 16f, C.TEXT, bold = true).apply { setPadding(a.dp(2), a.dp(18), 0, a.dp(8)) })
        var row: LinearLayout? = null
        list.forEachIndexed { i, c ->
            if (i % 3 == 0) { row = LinearLayout(a).apply { orientation = LinearLayout.HORIZONTAL }; box.addView(row, lp(MATCH, WRAP).apply { bottomMargin = a.dp(10) }) }
            val tile = android.widget.FrameLayout(a).apply {
                background = android.graphics.drawable.GradientDrawable().apply { setColor(0xFF1C1C1F.toInt()); cornerRadius = a.dpf(12f) }
                clipToOutline = true
                outlineProvider = object : android.view.ViewOutlineProvider() {
                    override fun getOutline(v: View, o: android.graphics.Outline) { o.setRoundRect(0, 0, v.width, v.height, a.dpf(12f)) }
                }
                isClickable = true; pressScale(0.97f)
                setOnClickListener { a.openCategory(series, c.id) }
            }
            newest[c.id]?.icon?.takeIf { it.isNotBlank() }?.let { u ->
                tile.addView(ImageView(a).apply { scaleType = ImageView.ScaleType.CENTER_CROP; load(TMDB.cachedPoster(newest[c.id]!!.id, series) ?: u) { size(300, 450) } },
                    android.widget.FrameLayout.LayoutParams(MATCH, MATCH))
            }
            tile.addView(View(a).apply {
                background = android.graphics.drawable.GradientDrawable(android.graphics.drawable.GradientDrawable.Orientation.BOTTOM_TOP,
                    intArrayOf(0xB8000000.toInt(), 0x47000000, 0x00000000))
            }, android.widget.FrameLayout.LayoutParams(MATCH, MATCH))
            tile.addView(a.text(c.name, 13f, 0xFFFFFFFF.toInt(), bold = true, lines = 2).apply {
                gravity = Gravity.BOTTOM or Gravity.START; setPadding(a.dp(8), a.dp(8), a.dp(8), a.dp(8))
            }, android.widget.FrameLayout.LayoutParams(MATCH, MATCH))
            // نسبة ٢:٣ ثابتة
            val holder = object : android.widget.FrameLayout(a) {
                override fun onMeasure(w: Int, h: Int) {
                    val ww = MeasureSpec.getSize(w)
                    super.onMeasure(MeasureSpec.makeMeasureSpec(ww, MeasureSpec.EXACTLY), MeasureSpec.makeMeasureSpec(ww * 3 / 2, MeasureSpec.EXACTLY))
                }
            }
            holder.addView(tile, android.widget.FrameLayout.LayoutParams(MATCH, MATCH))
            row!!.addView(holder, lp(0, WRAP, 1f).apply { if (i % 3 != 2) marginEnd = a.dp(10) })
        }
        val rem = list.size % 3
        if (rem != 0) repeat(3 - rem) { row?.addView(View(a), lp(0, 1, 1f).apply { marginStart = a.dp(10) }) }
    }

    /** الجوال: قبل الكتابة = آخر البحث والتصنيفات، بعدها = النتائج */
    private fun phoneResults(vods: Boolean, chans: Boolean) {
        if (a.tv || phoneSecs.size < 4) return
        val any = vods || chans || SearchIndex.tokens(input.text?.toString().orEmpty()).joinToString("").length >= 2
        home?.visibility = if (any) View.GONE else View.VISIBLE
        status.visibility = if (any && !status.text.isNullOrEmpty()) View.VISIBLE else View.GONE
        phoneSecs[0].visibility = if (vods) View.VISIBLE else View.GONE
        phoneSecs[1].visibility = if (vods) View.VISIBLE else View.GONE
        phoneSecs[2].visibility = if (chans) View.VISIBLE else View.GONE
        phoneSecs[3].visibility = if (chans) View.VISIBLE else View.GONE
    }

    private fun initGlass() {
        val d = a.resources.displayMetrics.density
        // الحقل: كبسولة زجاج كبيرة بأيقونة بحث، والمحدد قطرة الزجاج
        input.apply {
            textSize = 18f; minimumHeight = a.dp(58)
            setPaddingRelative(a.dp(22), a.dp(14), a.dp(22), a.dp(14))
            background = a.focusBg(normal = 0x14FFFFFF, radius = 29)
            val ic = a.getDrawable(R.drawable.ic_search)?.mutate()?.apply { setTint(0xFFC9CDD3.toInt()); setBounds(0, 0, a.dp(22), a.dp(22)) }
            setCompoundDrawablesRelative(ic, null, null, null)
            compoundDrawablePadding = a.dp(14)
        }
        status.apply {
            textSize = 12.5f; setTextColor(0xFFC9CDD3.toInt())
            background = rounded(0x1AFFFFFF, a.dpf(14f)); setPadding(a.dp(14), a.dp(6), a.dp(14), a.dp(6))
        }
        val col = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL; setPadding(a.dp(20), a.dp(8), a.dp(20), a.dp(12)); clipChildren = false; clipToPadding = false }
        col.addView(input, lp(MATCH, WRAP))
        col.addView(FrameLayout(a).apply { addView(status, FrameLayout.LayoutParams(WRAP, WRAP, Gravity.START)) }, lp(MATCH, WRAP).apply { topMargin = a.dp(12) })
        // الشاشة الفاضية: أيقونة كبيرة وإرشاد
        val hint = LinearLayout(a).apply {
            orientation = LinearLayout.VERTICAL; gravity = Gravity.CENTER
            addView(FrameLayout(a).apply {
                background = Glass.Sheet(a.dpf(44f), 0x1FFFFFFF, d)
                addView(a.icon(R.drawable.ic_search, 0xFFFFFFFF.toInt(), 34), FrameLayout.LayoutParams(a.dp(34), a.dp(34), Gravity.CENTER))
            }, lp(a.dp(88), a.dp(88)))
            addView(a.text("ابحث عن قناة أو فيلم أو مسلسل", 19f, C.TEXT, bold = true).apply { gravity = Gravity.CENTER; setPadding(0, a.dp(16), 0, a.dp(4)) })
            addView(a.text("اكتب حرفين على الأقل — تظهر النتائج أثناء الكتابة", 13f, 0xFFA8ADB5.toInt()).apply { gravity = Gravity.CENTER })
        }
        empty = hint
        col.addView(hint, lp(MATCH, 0, 1f))
        // النتائج: الأفلام والمسلسلات صف بوسترات، والقنوات داخل لوح زجاج داكن (ما يطلع منه شي)
        val vodTitle = a.text("الأفلام والمسلسلات", 17f, C.TEXT, bold = true).apply { setPadding(a.dp(4), a.dp(14), 0, a.dp(6)) }
        val grid = RecyclerView(a).apply { layoutManager = SmoothLM(a, LinearLayoutManager.HORIZONTAL); adapter = vodAdapter; clipToPadding = false }
        val chTitle = a.text("القنوات", 17f, C.TEXT, bold = true).apply { setPadding(a.dp(4), a.dp(10), 0, a.dp(6)) }
        val chList = RecyclerView(a).apply {
            layoutManager = SmoothLM(a); adapter = chAdapter
            setTag(R.id.keep_clip, true); clipToPadding = true; setPadding(a.dp(8), a.dp(8), a.dp(8), a.dp(8))
        }
        val chBox = FrameLayout(a).apply {
            background = Glass.Pane(this, a.dpf(24f), dark = true)
            val rad = a.dpf(24f)
            outlineProvider = object : android.view.ViewOutlineProvider() {
                override fun getOutline(v: View, o: android.graphics.Outline) { o.setRoundRect(0, 0, v.width, v.height, rad) }
            }
            clipToOutline = true
            addView(chList, FrameLayout.LayoutParams(MATCH, MATCH))
        }
        col.addView(vodTitle); col.addView(grid, lp(MATCH, WRAP)); col.addView(chTitle); col.addView(chBox, lp(MATCH, 0, 1f).apply { bottomMargin = a.dp(8) })
        sections += listOf(vodTitle, grid, chTitle, chBox)
        showSections(vods = false, chans = false)
        glassRoot = col
    }

    /** ليكود جلاس: نعرض الأقسام اللي فيها نتائج بس، والشاشة الفاضية لما ما فيه بحث */
    private fun showSections(vods: Boolean, chans: Boolean) {
        if (!glass || sections.size < 4) return
        sections[0].visibility = if (vods) View.VISIBLE else View.GONE
        sections[1].visibility = if (vods) View.VISIBLE else View.GONE
        sections[2].visibility = if (chans) View.VISIBLE else View.GONE
        sections[3].visibility = if (chans) View.VISIBLE else View.GONE
        empty?.visibility = if (vods || chans) View.GONE else View.VISIBLE
        status.visibility = if (status.text.isNullOrEmpty()) View.INVISIBLE else View.VISIBLE
    }
}

// =====================================================================
/** المفضلة: القنوات والأفلام والمسلسلات. */
class FavoritesScreen(private val a: MainActivity) : Screen {
    private val col = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL; setPadding(a.dp(16), a.dp(16), a.dp(16), a.dp(16)) }
    override val view: View = ScrollView(a).apply { addView(col) }

    override fun onShow() {
        col.removeAllViews()
        col.addView(a.text("المفضلة", 20f, C.TEXT, bold = true))
        val api = Session.api ?: return
        a.scope.launch {
            val (chans, vods) = withContext(Bg.io) {
                val f = Store.favs("live")
                val c = if (f.isEmpty()) emptyList() else api.liveStreams().associateBy { it.id }.let { m -> f.mapNotNull { m[it] } }
                val fm = Store.favs("movie"); val fs = Store.favs("series")
                val m = if (fm.isEmpty()) emptyList() else api.vods(false).associateBy { it.id }.let { mm -> fm.mapNotNull { mm[it] } }
                val s = if (fs.isEmpty()) emptyList() else api.vods(true).associateBy { it.id }.let { mm -> fs.mapNotNull { mm[it] } }
                c to (m + s)
            }
            if (chans.isEmpty() && vods.isEmpty()) {
                col.addView(a.text("لا يوجد شيء بعد. اضغط مطولا على أي قناة، أو افتح فيلما واضغط المفضلة.", 14f, C.MUTED, lines = 3).apply { setPadding(0, a.dp(20), 0, 0) })
                return@launch
            }
            if (chans.isNotEmpty()) {
                col.addView(a.sectionTitle("القنوات"))
                val ad = ChannelAdapter(a, { _, i -> PlayerActivity.playLive(a, chans, i, "المفضلة") }, { _, _ -> })
                ad.items = chans
                col.addView(RecyclerView(a).apply { layoutManager = SmoothLM(a); adapter = ad; isNestedScrollingEnabled = false })
            }
            if (vods.isNotEmpty()) {
                col.addView(a.sectionTitle("الأفلام والمسلسلات"))
                val w = a.dp(if (a.tv) 130 else 104)
                val span = maxOf(2, (a.resources.displayMetrics.widthPixels - a.dp(if (a.tv) 110 else 32)) / (w + a.dp(10)))
                col.addView(RecyclerView(a).apply {
                    layoutManager = SmoothGridLM(a, span); isNestedScrollingEnabled = false
                    adapter = PosterAdapter(a, w) { a.openDetails(it) }.also { it.items = vods }
                })
            }
        }
    }
}

// =====================================================================
/** "المزيد" (الجوال) / الإعدادات (التلفزيون): قائمة مسطحة بأسطر مرتبة. */
class SettingsScreen(private val a: MainActivity) : Screen {
    private val col = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL; setPadding(0, a.dp(8), 0, a.dp(24)) }
    /** التلفزيون (أقسام + تفاصيل): الصفحة ثابتة ما تطلع وتنزل — التمرير داخل التفاصيل بس. الجوال: تتمرر عادي */
    private var pageLocked = false
    override val view: View = object : ScrollView(a) {
        override fun scrollTo(x: Int, y: Int) { if (pageLocked) super.scrollTo(0, 0) else super.scrollTo(x, y) }
        override fun requestChildRectangleOnScreen(child: View, rect: android.graphics.Rect, immediate: Boolean): Boolean =
            if (pageLocked) false else super.requestChildRectangleOnScreen(child, rect, immediate)
        override fun computeScrollDeltaToGetChildRectOnScreen(rect: android.graphics.Rect): Int =
            if (pageLocked) 0 else super.computeScrollDeltaToGetChildRectOnScreen(rect)
        override fun onInterceptTouchEvent(ev: android.view.MotionEvent): Boolean = if (pageLocked) false else super.onInterceptTouchEvent(ev)
        override fun executeKeyEvent(event: KeyEvent): Boolean = if (pageLocked) false else super.executeKeyEvent(event)
    }.apply { addView(col) }
    private var first: View? = null

    /** ليكود جلاس: قطرة زجاج وحدة تنزلق بين الصفوف (مثل القائمة الجانبية) */
    private var slider: Glass.Slider? = null

    private fun add(v: View) {
        if (slider != null && v.isFocusable) {
            v.background = null                                   // التحديد = القطرة المنزلقة (مو خلفية كل صف)
            v.setOnFocusChangeListener { row, has -> if (has) moveSlider(row) else row.post { if (col.findFocus() == null) slider?.hide() } }
        }
        col.addView(v, lp(MATCH, WRAP)); col.addView(a.divider()); if (first == null && v.isFocusable) first = v
    }

    private fun moveSlider(row: View) {
        val sl = slider ?: return
        if (row.parent !== col || row.width == 0) { row.post { if (row.hasFocus() && row.width > 0) moveSlider(row) }; return }
        // نفس قطرة القائمة الجانبية: نفس السرعة، ومسافة خفيفة عن حواف الصف
        val i = a.dpf(3f)
        sl.moveTo(row.left + i, row.top + i, row.right - i, row.bottom - i)
    }

    override fun onShow() {
        if (a.tv) { buildGlass(); return }          // التلفزيون (كل الثيمات): عمودين — الأقسام وتفاصيلها (بشكل كل ثيم)
        buildPhone(); return                        // الجوال: أسلوب إعدادات iOS
        col.removeAllViews(); first = null
        if (a.tv && Glass.on && col.background == null) {
            // ليكود جلاس: الإعدادات لوح زجاج واحد مثل القائمة الجانبية (خطوط بين الصفوف، والمحدد قطرة تنزلق)
            val sl = Glass.Slider(col, a.dpf(22f), backdrop = false, calm = true)
            slider = sl
            // لوح زجاج داكن (الصفحة نفسها غامقة ومموهة وراه — MainActivity.settingsDim)
            col.background = android.graphics.drawable.LayerDrawable(arrayOf(Glass.Pane(col, a.dpf(30f), dark = true), sl))
            col.setPadding(a.dp(14), a.dp(12), a.dp(14), a.dp(16))
            (col.layoutParams as? android.widget.FrameLayout.LayoutParams)?.let { it.setMargins(a.dp(4), a.dp(4), a.dp(4), a.dp(24)); col.layoutParams = it }
        }
        col.addView(a.text(if (a.tv) "الإعدادات" else "المزيد", 22f, C.TEXT, bold = true).apply { setPadding(a.dp(16), a.dp(10), a.dp(16), a.dp(12)) })

        // الحساب: سطر واحد فيه الحرف الأول والاسم وتاريخ الانتهاء والاتصالات
        val acc = Store.current
        val ui = Session.userInfo
        val exp = ui?.optString("exp_date")?.toLongOrNull()?.let {
            java.text.SimpleDateFormat("yyyy/MM/dd", java.util.Locale.US).format(java.util.Date(it * 1000))
        } ?: "—"
        val accRow = a.listRow(0, acc?.name ?: "", subtitle = "ينتهي $exp · الاتصالات ${ui?.optString("active_cons") ?: "?"} من ${ui?.optString("max_connections") ?: "?"}") { if (a.tv) AccountPage.show(a) else a.showLogin(acc) }      // التلفزيون: صفحة الحساب
        val avatar = android.widget.TextView(a).also { Avatar.apply(it, acc?.id.orEmpty(), acc?.name ?: "?", a.dpf(22f), 16f, 22f) }
        accRow.addView(avatar, 0, lp(a.dp(44), a.dp(44)).apply { marginEnd = a.dp(14) })
        add(accRow)

        if (!a.tv) {
            col.addView(a.sectionHeader("تصفح"))
            add(a.listRow(R.drawable.ic_heart, "المفضلة") { a.openExtra("favorites") })
        }
        val dls = Downloads.snapshot().filter { it.accId == Store.currentId }
        val act = dls.count { it.active }
        add(a.listRow(R.drawable.ic_download, "التحميلات",
            value = if (act > 0) "$act قيد التحميل" else if (dls.isNotEmpty()) "${dls.count { it.status == "completed" }}" else "") { a.openExtra("downloads") })
        add(a.listRow(R.drawable.ic_history, "سجل المشاهدة") { a.openExtra("history") })

        col.addView(a.sectionHeader("الإعدادات"))
        add(a.listRow(R.drawable.ic_settings, "شكل الواجهة", when (Store.uiMode) { "tv" -> "تلفزيون"; "phone" -> "جوال"; else -> "تلقائي" }) { chooseUiMode() })
        add(a.listRow(R.drawable.ic_live, "صيغة البث المباشر", if (Store.liveFormat == "ts") "MPEG-TS" else "HLS") { chooseFormat() })
        if (a.tv) { add(autoPreviewRow()); add(heroTrailerRow()) } else add(heroTrailerRow())
        add(a.listRow(R.drawable.ic_guide, "دليل البرامج", Epg.status.ifEmpty { "—" }) { a.openExtra("epg") })
        syncRows().forEach { add(it) }
        add(a.listRow(R.drawable.ic_refresh, "تحديث القوائم") {
            // نافذة منبثقة بالعداد، ولما يخلص: الأقسام تنبني من جديد بالقوائم الجديدة
            a.showUpdatePopup { listOf("home", "live", "movie", "series").forEach { a.dropScreen(it) } }
        })
        add(a.listRow(R.drawable.ic_refresh, "التحديث التلقائي للقوائم", autoName(Store.autoUpdateDays)) { chooseAutoUpdate() })
        add(a.listRow(R.drawable.ic_user, "تعديل الحساب / حساب آخر") { a.showLogin(acc) })

        col.addView(a.sectionHeader("النسخة الاحتياطية"))
        backupRows().forEach { add(it) }

        col.addView(a.sectionHeader("عن التطبيق"))
        add(a.listRow(R.drawable.ic_info, "URROX PLAYER", AppUpdate.versionName(a), chevron = false))
        add(a.appUpdateRow())
        add(a.appAutoCheckRow())
        add(a.listRow(R.drawable.ic_user, "المطور", "Hamzah Aldini", chevron = false))
        add(a.listRow(R.drawable.ic_logout, "تسجيل خروج", chevron = false, danger = true) {
            AlertDialog.Builder(a, dialogTheme)
                .setMessage("حذف الحساب من الجهاز؟")
                .setPositiveButton("حذف") { _, _ -> acc?.let { Store.removeAccount(it.id) }; Store.current?.let { a.enter(it, true) } ?: a.showLogin() }
                .setNegativeButton("إلغاء", null).show()
        })
    }

    // ---------- الجوال (أسلوب إعدادات iOS): عنوان كبير، مجموعات بكروت مدورة، أيقونات بمربعات ملونة ----------
    private val iosCard get() = 0xFF1C1C1E.toInt()

    private fun buildPhone() {
        col.removeAllViews(); first = null
        col.setPadding(0, a.dp(8), 0, a.dp(24))
        col.addView(a.text("الإعدادات", 30f, C.TEXT, bold = true).apply { setPadding(a.dp(20), a.dp(12), a.dp(20), a.dp(14)) })

        // الحساب: كرت لحاله (الصورة والاسم والاشتراك)
        val acc = Store.current
        val ui = Session.userInfo
        val exp = ui?.optString("exp_date")?.toLongOrNull()?.let {
            java.text.SimpleDateFormat("yyyy/MM/dd", java.util.Locale.US).format(java.util.Date(it * 1000))
        } ?: "—"
        val accRow = a.listRow(0, acc?.name ?: "", subtitle = "ينتهي $exp · الاتصالات ${ui?.optString("active_cons") ?: "?"} من ${ui?.optString("max_connections") ?: "?"}") { a.showLogin(acc) }
        accRow.minimumHeight = a.dp(76)
        (((accRow.getChildAt(0) as? LinearLayout)?.getChildAt(0)) as? TextView)?.apply { textSize = 18f; setTypeface(typeface, android.graphics.Typeface.BOLD) }
        val avatar = android.widget.TextView(a).also { Avatar.apply(it, acc?.id.orEmpty(), acc?.name ?: "?", a.dpf(28f), 20f, 28f) }
        accRow.addView(avatar, 0, lp(a.dp(56), a.dp(56)).apply { marginEnd = a.dp(14) })
        group(null, listOf(accRow))

        val dls = Downloads.snapshot().filter { it.accId == Store.currentId }
        val act = dls.count { it.active }
        group("مكتبتي", listOf(
            ios(a.listRow(R.drawable.ic_heart, "المفضلة") { a.openExtra("favorites") }, 0xFFFF375F.toInt()),
            ios(a.listRow(R.drawable.ic_download, "التحميلات",
                value = if (act > 0) "$act قيد التحميل" else if (dls.isNotEmpty()) "${dls.count { it.status == "completed" }}" else "") { a.openExtra("downloads") }, 0xFF0A84FF.toInt()),
            ios(a.listRow(R.drawable.ic_history, "سجل المشاهدة") { a.openExtra("history") }, 0xFFFF9F0A.toInt()),
        ))
        group("المشاهدة", listOf(
            ios(a.listRow(R.drawable.ic_live, "صيغة البث المباشر", if (Store.liveFormat == "ts") "MPEG-TS" else "HLS") { chooseFormat() }, 0xFFFF453A.toInt()),
            ios(a.listRow(R.drawable.ic_guide, "دليل البرامج", Epg.status.ifEmpty { "—" }) { a.openExtra("epg") }, 0xFF30D158.toInt()),
            ios(a.listRow(R.drawable.ic_settings, "شكل الواجهة", when (Store.uiMode) { "tv" -> "تلفزيون"; "phone" -> "جوال"; else -> "تلقائي" }) { chooseUiMode() }, 0xFF8E8E93.toInt()),
            ios(heroTrailerRow(), 0xFFFF9F0A.toInt()),
        ))
        group("القوائم", listOf(
            ios(a.listRow(R.drawable.ic_refresh, "تحديث القوائم") {
                a.showUpdatePopup { listOf("home", "live", "movie", "series").forEach { a.dropScreen(it) } }
            }, 0xFF5E5CE6.toInt()),
            ios(a.listRow(R.drawable.ic_refresh, "التحديث التلقائي للقوائم", autoName(Store.autoUpdateDays)) { chooseAutoUpdate() }, 0xFF5E5CE6.toInt()),
        ))
        group("المزامنة", syncRows().map { ios(it, 0xFF64D2FF.toInt()) })
        group("النسخة الاحتياطية", backupRows().map { ios(it, 0xFF34C759.toInt()) })
        group("عن التطبيق", listOf(
            ios(a.listRow(R.drawable.ic_info, "URROX PLAYER", AppUpdate.versionName(a), chevron = false), 0xFF8E8E93.toInt()),
            ios(a.appUpdateRow(), 0xFF0A84FF.toInt()),
            ios(a.appAutoCheckRow(), 0xFF0A84FF.toInt()),
            ios(a.listRow(R.drawable.ic_user, "المطور", "Hamzah Aldini", chevron = false), 0xFF8E8E93.toInt()),
        ))
        group(null, listOf(ios(a.listRow(R.drawable.ic_user, "تعديل الحساب / حساب آخر") { a.showLogin(acc) }, 0xFF8E8E93.toInt())))
        // تسجيل الخروج: سطر أحمر بالنص بكرت لحاله (زي iOS)
        val out = LinearLayout(a).apply {
            gravity = Gravity.CENTER; minimumHeight = a.dp(48); isClickable = true; isFocusable = true
            background = a.focusBg(radius = 0)
            addView(a.text("تسجيل خروج", 16f, 0xFFFF453A.toInt()))
            setOnClickListener {
                AlertDialog.Builder(a, dialogTheme)
                    .setMessage("حذف الحساب من الجهاز؟")
                    .setPositiveButton("حذف") { _, _ -> acc?.let { Store.removeAccount(it.id) }; Store.current?.let { a.enter(it, true) } ?: a.showLogin() }
                    .setNegativeButton("إلغاء", null).show()
            }
        }
        group(null, listOf(out))
    }

    /** مجموعة: عنوان صغير فوق + كرت مدور فيه الصفوف وبينها خطوط تبدأ بعد الأيقونة */
    private fun group(header: String?, rows: List<View>) {
        if (rows.isEmpty()) return
        if (header != null) col.addView(a.text(header, 13f, 0xFF8E8E93.toInt()).apply { setPadding(a.dp(32), a.dp(22), a.dp(32), a.dp(7)) })
        else col.addView(View(a), lp(MATCH, a.dp(18)))
        val card = LinearLayout(a).apply {
            orientation = LinearLayout.VERTICAL
            background = rounded(iosCard, a.dpf(12f)); clipToOutline = true
        }
        rows.forEachIndexed { i, r ->
            if (i > 0) card.addView(View(a).apply { setBackgroundColor(0x2EFFFFFF) },
                lp(MATCH, maxOf(1, a.dp(1) / 2)).apply { marginStart = if (r.getTag(R.id.ios_row) == true) a.dp(58) else a.dp(16) })
            (r.parent as? android.view.ViewGroup)?.removeView(r)
            card.addView(r, lp(MATCH, WRAP))
            if (first == null && r.isFocusable) first = r
        }
        col.addView(card, lp(MATCH, WRAP).apply { setMargins(a.dp(16), 0, a.dp(16), 0) })
    }

    /** صف بأسلوب iOS: الأيقونة بيضاء داخل مربع ملون مدور، وخط أكبر شوي (نفس ترتيب العناصر = الكود اللي يحدثها يشتغل) */
    private fun ios(v: View, color: Int): View {
        val r = v as? LinearLayout ?: return v
        r.minimumHeight = a.dp(48)
        r.setPadding(a.dp(14), a.dp(8), a.dp(14), a.dp(8))
        r.background = a.focusBg(radius = 0)
        val ic = r.getChildAt(0) as? android.widget.ImageView
        if (ic != null) {
            r.removeViewAt(0)
            ic.imageTintList = android.content.res.ColorStateList.valueOf(0xFFFFFFFF.toInt())
            val sq = FrameLayout(a).apply { background = rounded(color, a.dpf(7f)) }
            sq.addView(ic, FrameLayout.LayoutParams(a.dp(18), a.dp(18), Gravity.CENTER))
            r.addView(sq, 0, lp(a.dp(30), a.dp(30)))
            r.setTag(R.id.ios_row, true)
        }
        ((r.getChildAt(2) as? LinearLayout)?.getChildAt(0) as? TextView)?.textSize = 16f
        return r
    }

    // ---------- ليكود جلاس (التلفزيون): أقسام يمين، وتفاصيل القسم يسار بلوح زجاج داكن ----------
    private class Cat(val title: String, val sub: String, val icon: Int, val rows: () -> List<View>)
    private var catIdx = 0
    private val catViews = ArrayList<View>()
    private var detail: LinearLayout? = null
    private var catSl: Glass.Slider? = null
    private var detSl: Glass.Slider? = null
    private var cats: List<Cat> = emptyList()

    private fun glassCats(): List<Cat> {
        val acc = Store.current
        val ui = Session.userInfo
        val exp = ui?.optString("exp_date")?.toLongOrNull()?.let {
            java.text.SimpleDateFormat("yyyy/MM/dd", java.util.Locale.US).format(java.util.Date(it * 1000))
        } ?: "—"
        return listOf(
            Cat("الحساب", "اشتراكك ومعلومات الدخول وتحديث القوائم", R.drawable.ic_user) { listOf(
                a.listRow(R.drawable.ic_user, acc?.name ?: "", subtitle = "ينتهي $exp · الاتصالات ${ui?.optString("active_cons") ?: "?"} من ${ui?.optString("max_connections") ?: "?"}") { AccountPage.show(a) },
                a.listRow(R.drawable.ic_user, "تعديل الحساب / حساب آخر") { a.showLogin(acc) },
                // تحديث القوائم (كان قسم لحاله): يجلب القنوات والأفلام من اشتراكك
                a.listRow(R.drawable.ic_refresh, "تحديث القوائم") {
                    a.showUpdatePopup { listOf("home", "live", "movie", "series").forEach { a.dropScreen(it) } }
                },
                a.listRow(R.drawable.ic_refresh, "التحديث التلقائي للقوائم", autoName(Store.autoUpdateDays)) { chooseAutoUpdate() },
                a.listRow(R.drawable.ic_logout, "تسجيل خروج", chevron = false, danger = true) {
                    AlertDialog.Builder(a, dialogTheme)
                        .setMessage("حذف الحساب من الجهاز؟")
                        .setPositiveButton("حذف") { _, _ -> acc?.let { Store.removeAccount(it.id) }; Store.current?.let { a.enter(it, true) } ?: a.showLogin() }
                        .setNegativeButton("إلغاء", null).show()
                },
            ) },
            Cat("مكتبتي", "التحميلات وسجل المشاهدة", R.drawable.ic_download) {
                val dls = Downloads.snapshot().filter { it.accId == Store.currentId }
                val act = dls.count { it.active }
                listOf(
                    a.listRow(R.drawable.ic_download, "التحميلات",
                        value = if (act > 0) "$act قيد التحميل" else if (dls.isNotEmpty()) "${dls.count { it.status == "completed" }}" else "") { a.openExtra("downloads") },
                    a.listRow(R.drawable.ic_history, "سجل المشاهدة") { a.openExtra("history") },
                )
            },
            // البث المباشر + دليل البرامج (كان قسم لحاله) بنفس المكان
            Cat("البث المباشر", "صيغة البث ودليل البرامج", R.drawable.ic_live) {
                listOf<View>(
                    a.listRow(R.drawable.ic_live, "صيغة البث المباشر", if (Store.liveFormat == "ts") "MPEG-TS" else "HLS") { chooseFormat() },
                    autoPreviewRow(),
                    sectionLabel("دليل البرامج"),
                ) + epgRows()
            },
            Cat("الواجهة", "شكل الواجهة", R.drawable.ic_settings) { listOf(
                a.listRow(R.drawable.ic_settings, "شكل الواجهة", when (Store.uiMode) { "tv" -> "تلفزيون"; "phone" -> "جوال"; else -> "تلقائي" }) { chooseUiMode() },
            ) },
            // المزامنة والنسخة الاحتياطية بقسم واحد
            Cat("المزامنة والنسخ الاحتياطي", "سجلك ومفضلتك بين أجهزتك، أو بملف", R.drawable.ic_refresh) {
                listOf<View>(sectionLabel("المزامنة")) + syncRows() + listOf<View>(sectionLabel("النسخة الاحتياطية")) + backupRows()
            },
            Cat("عن التطبيق", "الإصدار وتحديث التطبيق", R.drawable.ic_info) { listOf(
                a.listRow(R.drawable.ic_info, "URROX PLAYER", AppUpdate.versionName(a), chevron = false),
                a.appUpdateRow(),
                a.appAutoCheckRow(),
                a.listRow(R.drawable.ic_user, "المطور", "Hamzah Aldini", chevron = false),
            ) },
        )
    }

    /** عنوان صغير بين مجموعتين داخل قسم واحد (مثلا "دليل البرامج" تحت البث المباشر) — ما يتحدد */
    private fun sectionLabel(t: String): View = a.text(t, 13f, 0xFFA8ADB5.toInt(), bold = true).apply {
        setPadding(a.dp(6), a.dp(14), a.dp(6), a.dp(4)); isFocusable = false
    }

    /** دليل البرامج داخل الإعدادات (التلفزيون): نفس صفوف الثيم، والعد بالخلفية (كان يعلق الصفحة) */
    private fun epgRows(): List<View> {
        val stat = a.listRow(R.drawable.ic_info, "القنوات التي تم التعرف عليها", "…", subtitle = Epg.status.ifEmpty { "—" }, chevron = false) {}
        a.scope.launch {
            val (m, t) = withContext(Bg.io) {
                val chans = runCatching { Session.api?.let { if (it.hasLive()) it.liveStreams() else null } }.getOrNull() ?: emptyList()
                Epg.stats(chans)
            }
            stat.findViewWithTag<TextView>("value")?.text = "$m من $t"
            (((stat.getChildAt(2) as? LinearLayout)?.getChildAt(1)) as? TextView)?.text = Epg.status.ifEmpty { "—" }
        }
        val rows = mutableListOf<View>(stat)
        Store.epgUrls.forEach { u ->
            rows += a.listRow(R.drawable.ic_link, u.removePrefix("https://").removePrefix("http://"), chevron = false) {
                AlertDialog.Builder(a, dialogTheme)
                    .setMessage("حذف هذا الرابط؟\n$u")
                    .setPositiveButton("حذف") { _, _ -> Store.epgUrls = Store.epgUrls - u; reloadEpg() }
                    .setNegativeButton("إلغاء", null).show()
            }.apply { ((getChildAt(2) as? LinearLayout)?.getChildAt(0) as? TextView)?.apply { textSize = 13f; textDirection = View.TEXT_DIRECTION_LTR; maxLines = 2 } }
        }
        rows += a.listRow(R.drawable.ic_plus, "إضافة رابط", chevron = false) {
            val input = a.field("https://…/epg.xml.gz")
            AlertDialog.Builder(a, dialogTheme)
                .setTitle("إضافة رابط دليل").setView(input)
                .setPositiveButton("إضافة") { _, _ ->
                    val u = input.text.toString().trim()
                    if (u.isNotEmpty() && u !in Store.epgUrls) { Store.epgUrls = Store.epgUrls + u; reloadEpg() }
                }
                .setNegativeButton("إلغاء", null).show()
        }
        if (Store.epgUrls.isNotEmpty()) rows += a.listRow(R.drawable.ic_refresh, "تحديث الدليل الآن", chevron = false) { reloadEpg() }
        return rows
    }

    private fun reloadEpg() {
        a.toast(if (Store.epgUrls.isEmpty()) "جار مسح الدليل…" else "جار تحديث الدليل…")
        refreshKeep()
        a.scope.launch {
            withContext(Bg.io) { Epg.load(Store.epgUrls, a.cacheDir, force = true) }
            if (a.current == "settings") refreshKeep()
        }
    }

    /** المزامنة (التلفزيون والجوال): الصفوف تتحدث بمكانها — ما تنبني الصفحة من جديد */
    private fun syncRows(): List<LinearLayout> {
        fun last() = Store.lastSync.takeIf { it > 0 }?.let { "آخر مزامنة: " + java.text.SimpleDateFormat("yyyy/MM/dd HH:mm", java.util.Locale.US).format(java.util.Date(it)) } ?: "لم تتم المزامنة بعد"
        fun host() = Store.syncUrl.removePrefix("https://").removePrefix("http://").ifEmpty { "غير مضبوط" }
        lateinit var onRow: LinearLayout
        lateinit var urlRow: LinearLayout
        lateinit var nowRow: LinearLayout
        fun setVal(r: LinearLayout, t: String) { r.findViewWithTag<TextView>("value")?.text = t }
        fun setSub(r: LinearLayout, t: String) { (((r.getChildAt(2) as? LinearLayout)?.getChildAt(1)) as? TextView)?.text = t }
        fun syncNow() {
            if (Store.syncUrl.isBlank()) { a.toast("أدخل رابط المزامنة أولا"); return }
            setSub(nowRow, "جار المزامنة…")
            a.scope.launch {
                val ok = withContext(Bg.io) { Sync.run() }
                setSub(nowRow, if (ok) last() else "تعذرت المزامنة — تأكد من الرابط والإنترنت")
                if (ok) listOf("home", "history", "favorites").forEach { a.dropScreen(it) }
            }
        }
        onRow = a.listRow(R.drawable.ic_refresh, "مزامنة السجل والمفضلة", if (Store.syncOn) "تشغيل" else "إيقاف") {
            Store.syncOn = !Store.syncOn
            setVal(onRow, if (Store.syncOn) "تشغيل" else "إيقاف")
            if (Store.syncOn) syncNow()
        }
        urlRow = a.listRow(R.drawable.ic_link, "رابط المزامنة", subtitle = host(), chevron = false) {
            val input = a.field("https://urrox-sync.xxx.workers.dev", Store.syncUrl)
            AlertDialog.Builder(a, dialogTheme)
                .setTitle("رابط المزامنة (Cloudflare Worker)").setView(input)
                .setPositiveButton("حفظ") { _, _ ->
                    Store.syncUrl = input.text.toString().trim().trimEnd('/')
                    setSub(urlRow, host())
                    if (Store.syncOn) syncNow()
                }
                .setNegativeButton("إلغاء", null).show()
        }
        nowRow = a.listRow(R.drawable.ic_refresh, "المزامنة الآن", subtitle = last(), chevron = false) { syncNow() }
        return listOf(onRow, nowRow)       // رابط المزامنة مخفي (يبقى المحفوظ يشتغل)
    }

    /** صفوف النسخة الاحتياطية (التلفزيون والجوال) — الضغط يحدث النص بمكانه (ما تنبني الصفحة من جديد = ما تطلع منها) */
    private fun backupRows(): List<View> {
        fun lastText() = "آخر نسخة: " + (Store.lastBackup.takeIf { it > 0 }
            ?.let { java.text.SimpleDateFormat("yyyy/MM/dd HH:mm", java.util.Locale.US).format(java.util.Date(it)) } ?: "لا يوجد")
        lateinit var saveRow: LinearLayout
        lateinit var accRow: LinearLayout
        saveRow = a.listRow(R.drawable.ic_download, "حفظ نسخة", subtitle = lastText()) {
            a.backupSave { (((saveRow.getChildAt(2) as? LinearLayout)?.getChildAt(1)) as? TextView)?.text = lastText() }
        }
        accRow = a.listRow(R.drawable.ic_user, "مع بيانات الحساب", if (Store.backupWithAccount) "تشغيل" else "إيقاف") {
            Store.backupWithAccount = !Store.backupWithAccount
            accRow.findViewWithTag<TextView>("value")?.text = if (Store.backupWithAccount) "تشغيل" else "إيقاف"
        }
        val restoreRow = a.listRow(R.drawable.ic_refresh, "استرجاع من نسخة") {
            a.backupPick { o ->
                AlertDialog.Builder(a, dialogTheme)
                    .setTitle("استرجاع النسخة؟")
                    .setMessage("${Backup.summary(o)}\nستستبدل إعدادات الحساب الحالي بما في النسخة.")
                    .setPositiveButton("استرجاع") { _, _ ->
                        val look = Store.tvTheme to Store.uiMode
                        Store.current?.let { Backup.apply(a, o, it.id) }
                        // الثيم أو شكل الواجهة تغير: لازم تنبني من جديد — وإلا نبقى بنفس الصفحة ونفس الخيار
                        if (look != (Store.tvTheme to Store.uiMode)) a.recreate()
                        else { listOf("home", "live", "movie", "series").forEach { a.dropScreen(it) }; accRow.findViewWithTag<TextView>("value")?.text = if (Store.backupWithAccount) "تشغيل" else "إيقاف"; a.toast("رجعت النسخة") }
                    }
                    .setNegativeButton("إلغاء", null).show()
            }
        }
        return listOf(saveRow, accRow, restoreRow)
    }

    private fun buildGlass() {
        pageLocked = true; view.scrollTo(0, 0)
        col.removeAllViews(); first = null; catViews.clear()
        col.background = null
        col.setPadding(a.dp(4), a.dp(2), a.dp(4), a.dp(20))
        (view as? ScrollView)?.isFillViewport = true
        cats = glassCats()
        if (catIdx !in cats.indices) catIdx = 0
        val acc = Store.current
        val row = LinearLayout(a).apply { orientation = LinearLayout.HORIZONTAL }
        // يمين: صورتك واسمك، وتحتها الأقسام بلوح زجاج داكن
        val side = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL }
        val head = LinearLayout(a).apply {
            orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL
            setPadding(a.dp(8), a.dp(4), a.dp(8), a.dp(14))
            addView(TextView(a).also { Avatar.apply(it, acc?.id.orEmpty(), acc?.name ?: "?", a.dpf(24f), 18f, 24f) }, lp(a.dp(48), a.dp(48)).apply { marginEnd = a.dp(12) })
            val days = Session.userInfo?.optString("exp_date")?.toLongOrNull()?.let { ((it * 1000 - System.currentTimeMillis()) / 86_400_000L).coerceAtLeast(0) }
            addView(LinearLayout(a).apply {
                orientation = LinearLayout.VERTICAL
                addView(a.text(acc?.name ?: "", 16f, C.TEXT, bold = true).apply { maxLines = 1; ellipsize = android.text.TextUtils.TruncateAt.END })
                if (days != null) addView(a.text("باقي $days يوم", 12.5f, 0xFFA8ADB5.toInt()))
            }, lp(0, WRAP, 1f))
        }
        side.addView(head)
        val catPane = LinearLayout(a).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(a.dp(8), a.dp(8), a.dp(8), a.dp(8))
        }
        val cslReal = Glass.Slider(catPane, a.dpf(16f), backdrop = false, calm = true)
        catSl = cslReal
        catPane.background = if (Glass.on) android.graphics.drawable.LayerDrawable(arrayOf(Glass.Pane(catPane, a.dpf(24f), dark = true), cslReal)) else themePane(24f)
        cats.forEachIndexed { i, c ->
            val v = LinearLayout(a).apply {
                orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL
                id = View.generateViewId()
                isFocusable = true; isClickable = true
                minimumHeight = a.dp(50)
                setPadding(a.dp(14), a.dp(10), a.dp(14), a.dp(10))
                addView(a.icon(c.icon, 0xFFE6E8EB.toInt(), 20), lp(a.dp(20), a.dp(20)).apply { marginEnd = a.dp(12) })
                addView(a.text(c.title, 15f, C.TEXT).apply { maxLines = 1 }, lp(0, WRAP, 1f))
                // الكلاسيكي/نتفلكس: تحديد الثيم نفسه (والقسم المختار يبقى مبين وأنت بالتفاصيل)
                if (!Glass.on) { background = a.focusBg(radius = 12); isActivated = i == catIdx }
                setOnFocusChangeListener { cv, has ->
                    if (has) {
                        cslReal.strong = true; detSl?.hide()
                        moveSl(cslReal, cv)
                        if (catIdx != i) { catIdx = i; fillDetail(); if (!Glass.on) catViews.forEachIndexed { k, x -> x.isActivated = k == i } }
                    }
                }
                setOnClickListener { focusDetail() }
            }
            if (i > 0) catPane.addView(thinLine())
            catViews += v
            catPane.addView(v, lp(MATCH, WRAP))
        }
        side.addView(catPane, lp(MATCH, WRAP))
        rtlAll(side)
        row.addView(side, lp(a.dp(250), MATCH).apply { marginEnd = a.dp(14) })
        // يسار: تفاصيل القسم
        val det = LinearLayout(a).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(a.dp(18), a.dp(18), a.dp(18), a.dp(16))
        }
        val dsl = Glass.Slider(det, a.dpf(16f), backdrop = false, calm = true)
        detSl = dsl
        // الأقسام ثابتة مكانها — بس التفاصيل تتمرر مع الريموت (لوحها الزجاج ثابت، والصفوف تمشي داخله)
        val detScroll = ScrollView(a).apply {
            isVerticalScrollBarEnabled = false; isFillViewport = true; overScrollMode = View.OVER_SCROLL_NEVER
            val r = a.dpf(28f)
            outlineProvider = object : android.view.ViewOutlineProvider() {
                override fun getOutline(v: View, o: android.graphics.Outline) { o.setRoundRect(0, 0, v.width, v.height, r) }
            }
            clipToOutline = true
            addView(det, android.widget.FrameLayout.LayoutParams(MATCH, WRAP))
        }
        detScroll.background = if (Glass.on) Glass.Pane(detScroll, a.dpf(28f), dark = true) else themePane(28f)
        det.background = if (Glass.on) dsl else null
        detail = det
        row.addView(detScroll, lp(0, MATCH, 1f))
        col.addView(row, lp(MATCH, MATCH))
        // الصفحة نفسها ما تتمرر: ارتفاع الصف = ارتفاع الشاشة (التمرير داخل التفاصيل بس)
        glassRow = row
        fitGlassRow()
        if (!fitHooked) { fitHooked = true; view.addOnLayoutChangeListener { _, _, t, _, b, _, ot, _, ob -> if (b - t != ob - ot) fitGlassRow() } }
        fillDetail()
        first = catViews.getOrNull(catIdx)
        catViews.getOrNull(catIdx)?.let { cv -> cv.post { moveSl(cslReal, cv); cslReal.strong = !(detail?.hasFocus() ?: false) } }
    }

    private var glassRow: View? = null
    private var fitHooked = false
    private fun fitGlassRow() {
        val r = glassRow ?: return
        if (r.parent !== col) return
        val h = view.height - col.paddingTop - col.paddingBottom
        if (h <= 0) { view.post { if (view.height > 0) fitGlassRow() }; return }
        val lpR = r.layoutParams
        if (lpR.height != h) { lpR.height = h; r.layoutParams = lpR }
    }

    private fun fillDetail() {
        val det = detail ?: return
        val c = cats.getOrNull(catIdx) ?: return
        det.removeAllViews()
        det.addView(a.text(c.title, 21f, C.TEXT, bold = true).apply { setPadding(a.dp(6), 0, a.dp(6), a.dp(2)) })
        det.addView(View(a), LinearLayout.LayoutParams(1, a.dp(10)))     // بدون وصف تحت عنوان القسم
        val catId = catViews.getOrNull(catIdx)?.id ?: View.NO_ID
        var firstId = View.NO_ID
        var n = 0
        for (r in c.rows()) {
            if (n++ > 0) det.addView(thinLine())
            r.background = if (Glass.on) null else a.focusBg(radius = 12)
            if (r.isFocusable) {
                r.id = View.generateViewId()
                if (firstId == View.NO_ID) firstId = r.id
                r.nextFocusRightId = catId                         // يمين = يرجع للقسم
                r.setOnFocusChangeListener { rv, has ->
                    if (has) { catSl?.strong = false; detSl?.let { moveSl(it, rv) } }
                    else rv.post { if (det.findFocus() == null) { detSl?.hide(); catSl?.strong = true } }
                }
            }
            det.addView(r, lp(MATCH, WRAP))
        }
        catViews.getOrNull(catIdx)?.nextFocusLeftId = firstId     // يسار من القسم = أول إعداد فيه
        rtlAll(det)
    }

    /** لوح الكلاسيكي (رمادي غامق) */
    private fun themePane(r: Float) = rounded(0xF21C1F25.toInt(), a.dpf(r), 0x1AFFFFFF, a.dp(1))

    /** يحدث الصفحة ويبقي التحديد على نفس الخيار (ما يطلع منها) */
    private fun refreshKeep() {
        if (!a.tv) { onShow(); return }
        val det = detail ?: return
        val rows = (0 until det.childCount).map { det.getChildAt(it) }.filter { it.isFocusable }
        val i = rows.indexOfFirst { it.hasFocus() }.coerceAtLeast(0)
        // قبل ما نمسح الصفوف: التحديد يروح للقسم نفسه (لو تركناه أندرويد يرميه على القائمة الجانبية = يطلع من الصفحة)
        catViews.getOrNull(catIdx)?.requestFocus()
        fillDetail()
        val now = (0 until det.childCount).map { det.getChildAt(it) }.filter { it.isFocusable }
        (now.getOrNull(i) ?: now.firstOrNull())?.let { r -> r.requestFocus(); r.post { r.requestFocus() } }
    }

    /** خط فاصل خفيف بين عناصر القائمة */
    private fun thinLine(): View = View(a).apply {
        setBackgroundColor(0x14FFFFFF)
        layoutParams = lp(MATCH, maxOf(1, a.dp(1) / 2)).apply { setMargins(a.dp(14), a.dp(1), a.dp(14), a.dp(1)) }
    }

    /**
     * المحاذاة: كل النصوص تبدأ من اليمين (العربي والإنجليزي) — قبل: النص الإنجليزي (اسم الحساب، URROX PLAYER…)
     * كان ينحاذى يسار لأن اتجاهه يتحدد من أول حرف فيه.
     */
    private fun rtlAll(v: View) {
        v.layoutDirection = View.LAYOUT_DIRECTION_RTL
        if (v is TextView) { v.textDirection = View.TEXT_DIRECTION_RTL; v.textAlignment = View.TEXT_ALIGNMENT_VIEW_START }
        if (v is android.view.ViewGroup) for (i in 0 until v.childCount) rtlAll(v.getChildAt(i))
    }

    private fun focusDetail() {
        val det = detail ?: return
        (0 until det.childCount).map { det.getChildAt(it) }.firstOrNull { it.isFocusable }?.requestFocus()
    }

    private fun moveSl(sl: Glass.Slider, v: View) {
        if (v.width == 0) { v.post { if (v.hasFocus() || sl.visible) moveSl(sl, v) }; return }
        val i = a.dpf(3f)
        sl.moveTo(v.left + i, v.top + i, v.right - i, v.bottom - i)
    }

    override fun onKey(keyCode: Int, event: KeyEvent): Boolean {
        if (!a.tv) return false
        val det = detail ?: return false
        // يمين/يسار بين العمودين (ثابت: يرجع للقسم المختار، ويدخل على أول إعداد)
        if (keyCode == KeyEvent.KEYCODE_DPAD_LEFT && catViews.any { it.hasFocus() }) { focusDetail(); return true }
        if (keyCode == KeyEvent.KEYCODE_DPAD_RIGHT && det.hasFocus()) { catViews.getOrNull(catIdx)?.requestFocus(); return true }
        return false
    }

    private fun chooseUiMode() {
        val keys = arrayOf("auto", "phone", "tv")
        val opts = arrayOf("تلقائي (موصى به)", "جوال", "تلفزيون")
        AlertDialog.Builder(a, dialogTheme)
            .setTitle("شكل الواجهة")
            .setSingleChoiceItems(opts, keys.indexOf(Store.uiMode).coerceAtLeast(0)) { d, w ->
                d.dismiss()
                if (keys[w] != Store.uiMode) a.setUiMode(keys[w])
            }.show()
    }

    private fun autoName(d: Int) = when (d) { 0 -> "إيقاف"; 1 -> "كل يوم"; 2 -> "كل يومين"; 3 -> "كل 3 أيام"; 7 -> "كل أسبوع"; 30 -> "كل شهر"; else -> "كل $d أيام" }

    private fun chooseAutoUpdate() {
        val days = intArrayOf(0, 1, 2, 3, 7, 30)
        AlertDialog.Builder(a, dialogTheme)
            .setTitle("التحديث التلقائي للقوائم")
            .setSingleChoiceItems(days.map { autoName(it) }.toTypedArray(), days.indexOf(Store.autoUpdateDays).coerceAtLeast(0)) { d, w ->
                d.dismiss()
                Store.autoUpdateDays = days[w]
                onShow(); first?.requestFocus()
            }.show()
    }

    /** الجوال: تريلر الإعلان الكبير بالرئيسية (مفعل تلقائيا) */
    private fun heroTrailerRow(): View {
        fun v() = if (Store.heroTrailer) "تشغيل" else "إيقاف"
        lateinit var row: LinearLayout
        row = a.listRow(R.drawable.ic_play, "تشغيل الإعلان في الواجهة", v()) {
            Store.heroTrailer = !Store.heroTrailer
            row.findViewWithTag<TextView>("value")?.text = v()
        }
        return row
    }

    /** المباشر (التلفزيون): القناة تشتغل بالمعاينة لما توقف عليها لحظة */
    private fun autoPreviewRow(): View {
        fun v() = if (Store.liveAutoPreview) "تشغيل" else "إيقاف"
        lateinit var row: LinearLayout
        row = a.listRow(R.drawable.ic_play, "معاينة تلقائية للقنوات", v()) {
            Store.liveAutoPreview = !Store.liveAutoPreview
            row.findViewWithTag<TextView>("value")?.text = v()
        }
        return row
    }

    private fun chooseFormat() {
        val opts = arrayOf("HLS (موصى به)", "MPEG-TS")
        AlertDialog.Builder(a, dialogTheme)
            .setTitle("صيغة البث المباشر")
            .setSingleChoiceItems(opts, if (Store.liveFormat == "ts") 1 else 0) { d, w ->
                Store.liveFormat = if (w == 1) "ts" else "m3u8"; d.dismiss(); onShow()
            }.show()
    }

    override fun focusDefault() { (first ?: view).requestFocus() }
}

// =====================================================================
/** دليل البرامج: الحالة، روابط XMLTV (كل رابط سطر مع حذف)، إضافة رابط، تحديث. */
class EpgScreen(private val a: MainActivity) : Screen {
    private val col = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL; setPadding(0, a.dp(8), 0, a.dp(24)) }
    override val view: View = ScrollView(a).apply { addView(col) }
    private var first: View? = null

    override fun onShow() {
        col.removeAllViews(); first = null
        val head = a.listRow(R.drawable.ic_chev_right, "دليل البرامج", chevron = false) { a.show("settings") }
        (head.getChildAt(2) as? LinearLayout)?.let { (it.getChildAt(0) as? TextView)?.apply { textSize = 20f; typeface = Fonts.bold } }
        col.addView(head); first = head

        // العد (قراءة القنوات + مطابقتها) بالخلفية — كان يعلق الصفحة وقت الدخول
        val stat = a.listRow(R.drawable.ic_info, "القنوات التي تم التعرف عليها", "…", subtitle = Epg.status, chevron = false)
        col.addView(stat)
        a.scope.launch {
            val (m, t) = withContext(Bg.io) {
                val chans = runCatching { Session.api?.let { if (it.hasLive()) it.liveStreams() else null } }.getOrNull() ?: emptyList()
                Epg.stats(chans)
            }
            stat.findViewWithTag<TextView>("value")?.text = "$m من $t"
        }
        col.addView(a.divider())

        col.addView(a.sectionHeader("روابط الدليل (XMLTV)"))
        Store.epgUrls.forEach { u ->
            val row = a.listRow(R.drawable.ic_link, u.removePrefix("https://").removePrefix("http://"), chevron = false) {
                AlertDialog.Builder(a, dialogTheme)
                    .setMessage("حذف هذا الرابط؟\n$u")
                    .setPositiveButton("حذف") { _, _ -> Store.epgUrls = Store.epgUrls - u; refresh() }      // يمسح برامجه على طول
                    .setNegativeButton("إلغاء", null).show()
            }
            ((row.getChildAt(2) as? LinearLayout)?.getChildAt(0) as? TextView)?.apply {
                textSize = 13f; textDirection = View.TEXT_DIRECTION_LTR
            }
            row.addView(a.icon(R.drawable.ic_close, C.MUTED, 18))
            col.addView(row); col.addView(a.divider())
        }
        col.addView(a.listRow(R.drawable.ic_plus, "إضافة رابط", chevron = false) { addUrl() }.apply {
            ((getChildAt(2) as? LinearLayout)?.getChildAt(0) as? TextView)?.setTextColor(C.ACCENT)
        })
        col.addView(a.divider())
        if (Store.epgUrls.isNotEmpty()) {
            col.addView(a.listRow(R.drawable.ic_refresh, "تحديث الدليل الآن", chevron = false) { refresh() })
            col.addView(a.divider())
        }
        col.addView(a.text("للربط اليدوي: اضغط مطولا على أي قناة ← ربط دليل البرامج.", 12.5f, C.MUTED, lines = 3)
            .apply { setPadding(a.dp(16), a.dp(4), a.dp(16), 0) })
    }

    private fun addUrl() {
        val input = a.field("https://…/epg.xml.gz")
        AlertDialog.Builder(a, dialogTheme)
            .setTitle("إضافة رابط دليل")
            .setView(input)
            .setPositiveButton("إضافة") { _, _ ->
                val u = input.text.toString().trim()
                if (u.isNotEmpty() && u !in Store.epgUrls) { Store.epgUrls = Store.epgUrls + u; refresh() }
            }
            .setNegativeButton("إلغاء", null).show()
    }

    private fun refresh() {
        a.toast(if (Store.epgUrls.isEmpty()) "جار مسح الدليل…" else "جار تحديث الدليل…")
        a.scope.launch {
            withContext(Bg.io) { Epg.load(Store.epgUrls, a.cacheDir, force = true) }
            if (a.current == "epg") onShow()
        }
    }

    override fun focusDefault() { (first ?: view).requestFocus() }
}

// =====================================================================
/** سجل المشاهدة: أسطر (صورة، الاسم، التفاصيل، المتبقي). */
class HistoryScreen(private val a: MainActivity) : Screen {
    private val col = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL; setPadding(0, a.dp(8), 0, a.dp(24)) }
    override val view: View = ScrollView(a).apply { addView(col) }
    private var first: View? = null

    override fun onShow() {
        col.removeAllViews(); first = null
        col.addView(a.text("سجل المشاهدة", 22f, C.TEXT, bold = true).apply { setPadding(a.dp(16), a.dp(10), a.dp(16), a.dp(8)) })
        val hist = Store.displayHistory()          // مسلسل = مدخل واحد (الحلقة اللي وصلت لها)
        if (hist.isEmpty()) {
            col.addView(a.text("لم تشاهد شيئا بعد.", 14f, C.MUTED).apply { setPadding(a.dp(16), a.dp(20), a.dp(16), 0) })
            return
        }
        val clearRow = a.listRow(R.drawable.ic_trash, "حذف سجل المشاهدة كامل", subtitle = "من هذا الجهاز ومن المزامنة", chevron = false, danger = true) {
            android.app.AlertDialog.Builder(a, dialogTheme)
                .setTitle("حذف سجل المشاهدة كامل؟")
                .setMessage("ما يمكن التراجع عن الحذف، وينحذف من المزامنة (باقي الأجهزة).")
                .setPositiveButton("حذف الكل") { _, _ ->
                    Store.clearHistory()
                    listOf("home", "history").forEach { a.dropScreen(it) }
                    a.toast("تم حذف السجل")
                    onShow()
                }
                .setNegativeButton("إلغاء", null).show()
        }
        col.addView(clearRow); col.addView(a.divider())
        first = clearRow
        val api = Session.api
        hist.forEach { h ->
            val sub = when {
                h.type == "live" -> "مباشر"
                h.dur > 0 && h.pos >= h.dur - 60 -> "✓ شاهدته"
                h.dur > 0 -> "متبقي ${fmtTime(h.dur - h.pos)}" + if (h.sub.isNotEmpty()) " · ${h.sub}" else ""
                else -> h.sub
            }
            val row = a.listRow(0, h.title, subtitle = sub) {
                if (h.type == "live") a.scope.launch {
                    val ch = api?.let { x -> withContext(Bg.io) { runCatching { x.liveStreams() }.getOrNull() } }
                        ?.firstOrNull { "live:${it.id}" == h.key }
                    if (ch != null) PlayerActivity.playLive(a, listOf(ch), 0, "السجل") else a.toast("القناة غير موجودة")
                } else a.playHistory(h)
            }
            val img = ImageView(a).apply {
                scaleType = if (h.type == "live") ImageView.ScaleType.FIT_CENTER else ImageView.ScaleType.CENTER_CROP
                background = rounded(C.SURFACE2, a.dpf(6f)); clipToOutline = true
                load(h.image.ifEmpty { null }) { size(160, 100) }
            }
            row.addView(img, 0, lp(a.dp(64), a.dp(40)).apply { marginEnd = a.dp(12) })
            // ضغطة طويلة (التلفزيون): حذف من السجل
            if (a.tv) row.setOnLongClickListener { v ->
                a.longPressMenu(v, listOf(
                    Triple(R.drawable.ic_trash, "حذف من السجل", true to { Store.removeHistory(h); onShow(); focusDefault() }),
                    Triple(R.drawable.ic_close, "إلغاء", false to {}),
                ))
                true
            }
            col.addView(row); col.addView(a.divider())
            if (first == null) first = row
        }
    }

    override fun focusDefault() { (first ?: view).requestFocus() }
}

/** قائمة اختيار مع بحث (للتصنيفات): ترجع المعرف المختار. */
/**
 * قائمة الضغطة المطولة (التلفزيون): نافذة صغيرة زجاج داكن فوق البطاقة نفسها، واللي وراها مموه وغامق شوي.
 * [items]: (أيقونة، النص، أحمر؟، الفعل).
 */
fun MainActivity.longPressMenu(anchor: View, items: List<Triple<Int, String, Pair<Boolean, () -> Unit>>>) {
    if (tv) { bubbleMenu(anchor, items); return }          // التلفزيون (كل الثيمات): فقاعة تطلع من البطاقة
    val d = android.app.Dialog(this)
    d.requestWindowFeature(android.view.Window.FEATURE_NO_TITLE)
    val box = LinearLayout(this).apply {
        orientation = LinearLayout.VERTICAL; layoutDirection = View.LAYOUT_DIRECTION_RTL
        setPadding(dp(8), dp(8), dp(8), dp(8))
        background = if (Glass.on) Glass.Pane(this, dpf(22f), dark = true) else rounded(0xF21C1F25.toInt(), dpf(18f))
        val rad = dpf(22f)
        outlineProvider = object : android.view.ViewOutlineProvider() {
            override fun getOutline(v: View, o: android.graphics.Outline) { o.setRoundRect(0, 0, v.width, v.height, rad) }
        }
        clipToOutline = true                      // ما يطلع شي من النافذة
    }
    var firstRow: View? = null
    items.forEach { (ic, label, act) ->
        val row = listRow(ic, label, chevron = false, danger = act.first) { d.dismiss(); act.second() }
        row.minimumHeight = dp(48)
        row.background = focusBg(normal = 0, radius = 14)
        box.addView(row, lp(MATCH, WRAP))
        if (firstRow == null) firstRow = row
    }
    d.setContentView(box)
    val w = dp(230)
    box.measure(View.MeasureSpec.makeMeasureSpec(w, View.MeasureSpec.EXACTLY), View.MeasureSpec.makeMeasureSpec(0, View.MeasureSpec.UNSPECIFIED))
    val h = box.measuredHeight
    val loc = IntArray(2); anchor.getLocationOnScreen(loc)
    val sw = resources.displayMetrics.widthPixels
    // فوق البطاقة بالنص (ولو ما فيه مكان فوق: تحتها) — وما تطلع برا الشاشة
    val x = (loc[0] + anchor.width / 2 - w / 2).coerceIn(dp(12), sw - w - dp(12))
    val above = loc[1] - h - dp(10)
    val y = if (above >= dp(12)) above else loc[1] + anchor.height + dp(10)
    d.window?.apply {
        setBackgroundDrawable(android.graphics.drawable.ColorDrawable(0))
        setGravity(Gravity.TOP or Gravity.LEFT)
        attributes = attributes.also { it.x = x; it.y = y; it.width = w; it.height = android.view.ViewGroup.LayoutParams.WRAP_CONTENT; it.dimAmount = 0.35f }
        addFlags(android.view.WindowManager.LayoutParams.FLAG_DIM_BEHIND)
    }
    Glass.blurDialog(d, 14f)
    d.show()
    firstRow?.requestFocus()
}

fun pickDialog(a: MainActivity, title: String, items: List<Pair<String, String>>, selected: String, onPick: (String) -> Unit) {
    var shown = items
    val col = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL; setPadding(a.dp(16), a.dp(6), a.dp(16), 0) }
    val q = a.field("ابحث…").apply { layoutDirection = View.LAYOUT_DIRECTION_RTL; textDirection = View.TEXT_DIRECTION_FIRST_STRONG }
    col.addView(q, lp(MATCH, WRAP))
    val ad = android.widget.ArrayAdapter(a, android.R.layout.simple_list_item_1,
        shown.map { (id, n) -> if (id == selected) "✓  $n" else n }.toMutableList())
    val list = android.widget.ListView(a).apply { adapter = ad }
    col.addView(list, lp(MATCH, a.dp(380)))
    val dlg = AlertDialog.Builder(a, dialogTheme).setTitle(title).setView(col)
        .setNegativeButton("إغلاق", null).create()
    list.setOnItemClickListener { _, _, pos, _ -> onPick(shown[pos].first); dlg.dismiss() }
    q.addTextChangedListener(object : android.text.TextWatcher {
        override fun afterTextChanged(s: android.text.Editable?) {
            val k = Epg.keys(s?.toString() ?: "").first
            shown = if (k.isEmpty()) items else items.filter { Epg.keys(it.second).first.contains(k) }
            ad.clear(); ad.addAll(shown.map { (id, n) -> if (id == selected) "✓  $n" else n }); ad.notifyDataSetChanged()
        }
        override fun beforeTextChanged(s: CharSequence?, st: Int, c: Int, af: Int) {}
        override fun onTextChanged(s: CharSequence?, st: Int, b: Int, c: Int) {}
    })
    dlg.show()
}
