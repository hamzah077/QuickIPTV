package com.urrox.player

import android.app.Activity
import android.content.Intent
import android.os.Bundle
import android.view.Gravity
import android.view.KeyEvent
import android.view.View
import android.widget.FrameLayout
import android.widget.ImageView
import coil.load
import android.widget.LinearLayout
import android.widget.TextView
import android.widget.Toast
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** شاشة داخل التطبيق (أخف من Fragments). */
interface Screen {
    val view: View
    fun onShow() {}
    fun onHide() {}
    fun onKey(keyCode: Int, event: KeyEvent): Boolean = false
    /** رجوع داخل الشاشة نفسها (مثل الرجوع من "الكل" لصفوف الأفلام). true = تعامل معه. */
    fun onBack(): Boolean = false
    /** التلفزيون: رجوع من الصفحة للقائمة الجانبية = يوقف أي تشغيل فيها (الصفحة نفسها تبقى). */
    fun stopPlayback() {}
    fun focusDefault() { view.requestFocus() }
    /** الجوال انقلب (عمودي ↔ أفقي). */
    fun onConfig() {}
}

/**
 * الواجهة الرئيسية: على التلفزيون قائمة أيقونات جانبية، على الجوال شريط تحت.
 * الشاشات تنبني مرة وحدة وتبقى بالذاكرة (التنقل بينها فوري).
 */
class MainActivity : Activity() {
    val scope: CoroutineScope = MainScope()
    val tv by lazy { isTv() }
    /** التلفزيون: إعلان كبير فوق الصفوف وصورة العمل خلف الشاشة (الثيمين: الكلاسيكي وليكود جلاس). */
    val nf by lazy { tv }
    /** الكلاسيكي = أسلوب تطبيق Apple TV: قائمة جانبية زجاجية عائمة (بدون بلر حي = خفيف على الأجهزة الضعيفة). */
    val apple by lazy { tv && Store.tvTheme == "classic" }
    private lateinit var content: FrameLayout
    private lateinit var nav: LinearLayout
    private val screens = HashMap<String, Screen>()
    private val navButtons = HashMap<String, View>()
    /** ليكود جلاس: فقاعة القائمة الجانبية + فقاعة المحتوى (تنزلق مع التنقل) */
    private var railLens: Glass.Slider? = null
    private var bubble: Glass.Slider? = null
    private var bubbleView: View? = null
    private var bubbleBlur: Glass.GlassBlur? = null
    private var bubbleTarget: java.lang.ref.WeakReference<View>? = null
    private var liveBlur: Glass.Live? = null
    var current: String = ""
        private set

    /** التابلت: واجهة مخصصة (شريط جانبي قابل للطي بالطول والعرض) مثل IPadShell */
    val tablet by lazy { !tv && resources.configuration.smallestScreenWidthDp >= 600 }
    /** عرض البوستر (مثل ShelfSize بالآيفون): التابلت ١٧٦dp، الجوال ٢٦٪ من عرض النافذة الحالية (يتبع تغيير حجم النافذة) */
    fun shelfPosterW(): Int = when {
        tv -> dp(100)
        tablet -> dp(176)
        else -> (resources.displayMetrics.widthPixels * 0.262f).toInt().coerceIn(dp(96), dp(150))
    }
    private var sbOpen = true
    private var sbHeader: View? = null
    private var sbNow: LinearLayout? = null
    private var sbSpacer: View? = null
    private var sbNowThumb: ImageView? = null
    private var sbNowTitle: android.widget.TextView? = null
    private var sbNowSub: android.widget.TextView? = null
    private var sbNowPlay: ImageView? = null
    private var sbNowBtns: View? = null

    private val sections get() = if (tablet) listOf(
        Triple("home", "الرئيسية", R.drawable.ic_home),
        Triple("live", "مباشر", R.drawable.ic_live),
        Triple("movie", "أفلام", R.drawable.ic_movie),
        Triple("series", "مسلسلات", R.drawable.ic_series),
        Triple("history", "سجل المشاهدة", R.drawable.ic_history),
        Triple("downloads", "التنزيلات", R.drawable.ic_download),
        Triple("settings", "الإعدادات", R.drawable.ic_settings),
        Triple("search", "بحث", R.drawable.ic_search),
    ) else if (tv) listOf(
        Triple("home", "الرئيسية", R.drawable.ic_home),
        Triple("search", "بحث", R.drawable.ic_search),
        Triple("favorites", "المفضلة", R.drawable.ic_heart),
        Triple("live", "مباشر", R.drawable.ic_live),
        Triple("movie", "أفلام", R.drawable.ic_movie),
        Triple("series", "مسلسلات", R.drawable.ic_series),
        Triple("settings", "الإعدادات", R.drawable.ic_settings),
    ) else listOf(
        Triple("home", "الرئيسية", R.drawable.ic_home),
        Triple("live", "مباشر", R.drawable.ic_live),
        Triple("movie", "أفلام", R.drawable.ic_movie),
        Triple("series", "مسلسلات", R.drawable.ic_series),
        Triple("search", "بحث", R.drawable.ic_search),
        Triple("settings", "المزيد", R.drawable.ic_menu),
    )

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        applyAppearance()
        Perf.init(this)                  // جهاز ضعيف؟ (الإعلان المتحرك يطفى افتراضياً والتحميل أخف)
        ChannelLogos.init(this)          // شعارات القنوات (iptv-org): الفهرس المحفوظ + تحديث بالخلفية
        Glass.tv = isTv()
        // اختيار ثيم التلفزيون بالتشغيل (للتجربة بالمحاكي): am start ... -e tvTheme glass|classic
        intent?.getStringExtra("tvTheme")?.let { if (it == "glass" || it == "classic") Store.tvTheme = it }
        window.decorView.layoutDirection = View.LAYOUT_DIRECTION_RTL
        edgeToEdge()
        installFocusMotion()
        val accSaved = Store.current
        intent?.getStringExtra("open")?.let { pendingOpen = it }
        intent?.getStringExtra("resume")?.let { pendingResume = it }      // من صف "متابعة المشاهدة" بشاشة التلفزيون
        // إضافة حساب بالتشغيل (بدون كتابة بالريموت): am start ... -e server URL -e user U -e pass P
        val qs = intent?.getStringExtra("server"); val qu = intent?.getStringExtra("user"); val qp = intent?.getStringExtra("pass")
        val acc = if (!qs.isNullOrBlank() && !qu.isNullOrBlank() && !qp.isNullOrBlank()) {
            val srv = Xtream.normalizeServer(qs)
            val id = Store.accounts.firstOrNull { it.server == srv && it.username == qu }?.id ?: java.util.UUID.randomUUID().toString().take(10)
            Account(id, qu, srv, qu, qp).also { Store.saveAccount(it) }
        } else accSaved
        if (acc == null) showLogin() else enter(acc, checkLogin = true)
        Downloads.pump()        // يكمل التحميلات اللي ما خلصت
    }

    override fun onNewIntent(intent: Intent?) {
        super.onNewIntent(intent)
        intent?.getStringExtra("open")?.let { pendingOpen = it }
        intent?.getStringExtra("resume")?.let { pendingResume = it }
    }

    /** يغير شكل الواجهة (تلقائي/جوال/تلفزيون) ويعيد فتح الشاشة بالشكل الجديد. */
    fun setUiMode(mode: String) {
        Store.uiMode = mode
        Device.reset()
        recreate()
    }

    companion object {
        /** الشريط الجانبي (Material 3): لون الحاويات الثابتة، وكبسولة المختار، ولون غير المختار */
        private const val SB_OPEN = 248
        private const val SB_COMPACT = 84
        private val RAIL_BG get() = 0xFF1C1C1E.toInt()
        private const val RAIL_INDICATOR = 0xFF3A3A3F.toInt()
        private val RAIL_MUTED get() = 0xFFC4C6CC.toInt()
        private const val REQ_AVATAR = 7731
        private const val REQ_BACKUP = 7732
        private const val REQ_VOICE = 7733
        /** درجة البلر الموحدة (الخلفية + القائمة الجانبية + صفحة الفيلم) — «3» */
        const val BACK_BLUR = 15f
        private val DPAD_KEYS = setOf(KeyEvent.KEYCODE_DPAD_UP, KeyEvent.KEYCODE_DPAD_DOWN, KeyEvent.KEYCODE_DPAD_LEFT, KeyEvent.KEYCODE_DPAD_RIGHT, KeyEvent.KEYCODE_DPAD_CENTER)

        /** شاشة نفتحها أول ما نرجع (مثلا التحميلات من صفحة الفيلم أو الإشعار). */
        var pendingOpen: String? = null
        /** شاشة التلفزيون الرئيسية (Watch Next): مفتاح السجل اللي نكمله أول ما يفتح التطبيق */
        var pendingResume: String? = null
    }

    fun showLogin(edit: Account? = null) {
        screens.values.forEach { it.onHide() }
        screens.clear(); navButtons.clear(); current = ""
        setContentView(LoginScreen(this, edit).view)        // الحواف والكيبورد تنحسب داخل الشاشة نفسها
    }

    /** يفتح الحساب فورا من الكاش، ويتحقق من الاشتراك بالخلفية. */
    fun enter(acc: Account, checkLogin: Boolean) {
        Session.open(this, acc)
        buildShell()
        show("home")
        scope.launch {
            delay(2500)      // نخلي الواجهة تفتح وتستقر أول
            withContext(Bg.io) {
                Epg.load(Store.epgUrls, cacheDir)
                // نطابق القنوات مع الدليل هنا بالخلفية مرة وحدة (كانت تنحسب وقت التمرير = تقطيع بالتلفزيون)
                runCatching { Session.api?.let { if (it.hasLive()) Epg.warm(it.liveStreams()) } }
            }
            screens.values.forEach { (it as? EpgAware)?.onEpgLoaded() }
        }
        // تجهيز مسبق: نقرا القوائم بالخلفية (بأولوية منخفضة) عشان المباشر والأفلام والمسلسلات تفتح فورا
        // التحديث التلقائي (لو جا موعده) — وإلا نجهز القوائم المحفوظة بالخلفية
        if (autoUpdateIfDue(acc)) Unit else scope.launch {
            delay(1500)
            val api = Session.api ?: return@launch
            withContext(Bg.io) {
                runCatching { api.liveCategories(); api.liveStreams() }
                runCatching { api.vodCategories(); api.vods(false) }
                runCatching { api.seriesCategories(); api.vods(true) }
            }
        }
        autoCheckAppUpdate()      // تحديث التطبيق: فحص مع كل فتح للتطبيق
        if (checkLogin) scope.launch {
            try {
                Session.userInfo = withContext(Dispatchers.IO) { (Session.api ?: error("لا يوجد حساب")).login() }.optJSONObject("user_info")
            } catch (e: Exception) {
                toast(e.message ?: "تعذر التحقق من الاشتراك")
            }
        }
    }

    private fun buildShell() {
        screens.clear(); navButtons.clear()
        content = FrameLayout(this)
        nav = LinearLayout(this).apply {
            orientation = if (tv) LinearLayout.VERTICAL else LinearLayout.HORIZONTAL
            setBackgroundColor(C.RAIL)
            gravity = Gravity.CENTER
        }
        if (tv) {
            // التلفزيون: قائمة جانبية فوق المحتوى — أيقونات بس، وتتوسع بأسمائها لما توقف عليها (مثل Google TV)
            val root = FrameLayout(this).apply {
                setBackgroundColor(C.BG); layoutDirection = View.LAYOUT_DIRECTION_RTL
                if (Glass.on) background = Glass.ambient()        // ليكود جلاس: ألوان ناعمة ورا الزجاج بكل الصفحات
            }
            nav.gravity = Gravity.CENTER_VERTICAL or Gravity.START
            // حافة الشاشة (يمين): مسافة أمان أكبر لأن بعض التلفزيونات تقص الأطراف — التحديد ما ينقص
            nav.setPaddingRelative(dp(26), dp(16), dp(10), dp(16))
            nav.clipToPadding = false
            // حواف آمنة: بعض التلفزيونات تقص أطراف الصورة
            // حواف آمنة (دليل Google: ~48 من الجنب و27 من فوق وتحت) — بعض التلفزيونات تقص أطراف الصورة
            content.setPadding(0, dp(27), dp(48), dp(27))
            // نمط نتفلكس: صورة كبيرة خلف كل شي (حتى خلف القائمة الجانبية) للعمل المحدد بالرئيسية، مع تظليل
            // الكلاسيكي: بدون صورة خلفية ولا تظليل — خلفية ثابتة وقائمة جانبية صلبة
            if (nf) {
            val bd = ImageView(this).apply {
                scaleType = ImageView.ScaleType.CENTER_CROP; alpha = 0f
                // ليكود جلاس (بلر 3 · إضاءة 3): الصورة نفسها مموهة بدرجة متوسطة وعليها تظليل خفيف
                if (Glass.on) {
                    setColorFilter(0x12000000, android.graphics.PorterDuff.Mode.SRC_ATOP)      // إضاءة 5
                    if (android.os.Build.VERSION.SDK_INT >= 31)
                        setRenderEffect(android.graphics.RenderEffect.createBlurEffect(dpf(BACK_BLUR), dpf(BACK_BLUR), android.graphics.Shader.TileMode.CLAMP))
                }
            }
            backdrop = bd
            root.addView(bd, FrameLayout.LayoutParams(MATCH, MATCH))
            if (Glass.on) {
                // ليكود جلاس: نسخة مموهة من الصورة فوقها (تطلع بتلاشي) — Blur خفيف بدون ما يثقل
                val bl = ImageView(this).apply {
                    scaleType = ImageView.ScaleType.CENTER_CROP; alpha = if (android.os.Build.VERSION.SDK_INT >= 31) 0f else 1f
                    // بلر: طبقة سوداء خفيفة (25%) فوق الصورة المموهة — أفتح
                    setColorFilter(0x12000000, android.graphics.PorterDuff.Mode.SRC_ATOP)      // إضاءة 5
                }
                blurView = bl
                root.addView(bl, FrameLayout.LayoutParams(MATCH, MATCH))
                val cb: (android.graphics.Bitmap?) -> Unit = { b -> bl.setImageBitmap(b) }
                blurCb = cb; Glass.onBlurred = cb
                Glass.setBackdrop(Glass.ambient())       // من أول لحظة: الزجاج يعكس الألوان اللي ورا
            }
            // إعلان العمل المحدد بالخلفية (يطلع مكان الصورة بعد ما يطول الريموت عليه)
            FrameLayout(this).also { s -> root.addView(s, FrameLayout.LayoutParams(MATCH, MATCH)); tvTrailer = TvTrailer(this, s) }
            val bg = C.BG and 0x00FFFFFF
            backdropScrim = FrameLayout(this).apply {
                alpha = 0f
                addView(View(this@MainActivity).apply {
                    // ليكود جلاس: جهة القائمة الجانبية (يمين) أفتح بكثير — تظليل خفيف يكفي للكلام فوق البلر
                    background = android.graphics.drawable.GradientDrawable(android.graphics.drawable.GradientDrawable.Orientation.RIGHT_LEFT,
                        if (Glass.on) intArrayOf(bg or 0x45000000, bg or 0x1F000000, bg or 0x08000000)
                        else intArrayOf(bg or 0xC7000000.toInt(), bg or 0x59000000, bg or 0x00000000))
                }, FrameLayout.LayoutParams(MATCH, MATCH))
                addView(View(this@MainActivity).apply {
                    background = android.graphics.drawable.GradientDrawable(android.graphics.drawable.GradientDrawable.Orientation.BOTTOM_TOP,
                        if (Glass.on) intArrayOf(bg or 0xA3000000.toInt(), bg or 0x69000000, bg)
                        else intArrayOf(bg or 0xFF000000.toInt(), bg or 0xE0000000.toInt(), bg))
                }, FrameLayout.LayoutParams(MATCH, (resources.displayMetrics.heightPixels * 0.62f).toInt(), Gravity.BOTTOM))
            }
            root.addView(backdropScrim, FrameLayout.LayoutParams(MATCH, MATCH))
            if (Glass.on) {
                // الإعدادات: الصفحة كلها غامقة فوق الصورة المموهة
                settingsDim = View(this).apply { setBackgroundColor(0xB8050609.toInt()); alpha = 0f; visibility = View.GONE }
                root.addView(settingsDim, FrameLayout.LayoutParams(MATCH, MATCH))
            }
            }
            root.addView(content, FrameLayout.LayoutParams(MATCH, MATCH).apply { marginStart = dp(RAIL_W) })
            // الساعة فوق (الرئيسية والمباشر): بالطرف المقابل للقائمة الجانبية
            clock = TextView(this).apply {
                typeface = Fonts.bold; textSize = 14f; setTextColor(0xE6FFFFFF.toInt())
                setShadowLayer(dpf(6f), 0f, dpf(1f), 0x99000000.toInt())
                layoutDirection = View.LAYOUT_DIRECTION_RTL; textDirection = View.TEXT_DIRECTION_RTL
                isFocusable = false; importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
                visibility = View.GONE
            }
            root.addView(clock, FrameLayout.LayoutParams(WRAP, WRAP, Gravity.TOP or Gravity.END).apply { topMargin = dp(20); marginEnd = dp(48) })
            clock?.post(clockTick)
            if (Glass.on) {
                // قطرة المحتوى فوق الصفحة: وهي تنتقل تمر فوق الأفلام اللي بطريقها (ما تختفي وراها)، ووسطها شفاف
                val bv = View(this).apply { isFocusable = false; isClickable = false; importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO }
                val sl = Glass.Slider(bv, dpf(22f), backdrop = false, lens = true)
                bv.background = sl
                bubble = sl; bubbleView = bv
                // زجاج كامل متصل «ورا» البطاقة المحددة (تحت المحتوى): البوستر واسمه فوقه صافيين، والزجاج يموه
                // ويلون الخلفية اللي وراه (أندرويد 12+). (قبل: كان فوق المحتوى = يغطي الاسم ويخربطه)
                // (تجربة الزجاج الكامل/الضبابية ورا البطاقة: متوقفة — رجعنا العدسة الأصلية)
                val ci = root.indexOfChild(content)
                if (false && android.os.Build.VERSION.SDK_INT >= 31) {
                    val behind = ArrayList<View>()
                    for (i in 0 until ci) behind.add(root.getChildAt(i))       // الخلفية بس (اللي ورا المحتوى)
                    val gb = Glass.GlassBlur(this, { behind }, dpf(12f))
                    bubbleBlur = gb
                    root.addView(gb, ci, FrameLayout.LayoutParams(1, 1, Gravity.TOP or Gravity.LEFT))
                    val tmp = android.graphics.RectF()
                    sl.onFrame = { r, rad, a -> tmp.set(r); tmp.offset(bv.left.toFloat(), bv.top.toFloat()); gb.place(tmp, rad, a) }
                }
                // الحافة واللمعة فوق المحتوى (تبان دايما) — بس مقصوص مكان البطاقة (البوستر واسمه ما يتغطون)،
                // والضبابية تحت المحتوى (تبان ورا البطاقة وحولها)
                root.addView(bv, FrameLayout.LayoutParams(MATCH, MATCH).apply { marginStart = dp(RAIL_W) })
            }
            // القائمة مفتوحة: المحتوى يغمق وراها (نمط نتفلكس)
            railScrim = View(this).apply { setBackgroundColor(SCRIM_DARK); alpha = 0f; visibility = View.GONE }      // تغميق + بلر (أندرويد 11 وأقل: صورة مموهة للصفحة)
            root.addView(railScrim, FrameLayout.LayoutParams(MATCH, MATCH))
            if (nf) nav.setBackgroundColor(android.graphics.Color.TRANSPARENT)
            if (Glass.on) {
                // ليكود جلاس: القائمة كبسولة زجاج عائمة بالنص
                // زجاج «مثلج»: صورة مموهة + طبقة غامقة كثيفة = ما يبان اللي وراها
                // (أ) شريط جانبي زي iOS 27: زجاج يبان وراه المحتوى مموه، والحساب فوق
                val lens = Glass.Slider(nav, dpf(24f), backdrop = false, quick = true)
                railLens = lens
                nav.background = android.graphics.drawable.LayerDrawable(arrayOf(Glass.Pane(nav, dpf(30f)), lens))
                nav.addOnLayoutChangeListener { _, _, _, _, _, _, _, _, _ -> moveRailLens() }
                nav.setPaddingRelative(dp(8), dp(14), dp(8), dp(14))
                // ضبابية حية للي ورا القائمة (الصفحة نفسها، مو بس الصورة) — والقائمة شفافة فوقها.
                // أندرويد 12+ بتغبيش النظام، والأقدم بلقطة صغيرة مموهة (نفس الشكل)
                run {
                    val behind = ArrayList<View>()
                    for (i in 0 until root.childCount) behind.add(root.getChildAt(i))
                    val lb = Glass.liveBlur(this, { behind }, dpf(30f), dpf(BACK_BLUR))
                    liveBlur = lb as Glass.Live
                    root.addView(lb, FrameLayout.LayoutParams(0, 0, Gravity.START or Gravity.CENTER_VERTICAL).apply { marginStart = dp(14) })
                    nav.addOnLayoutChangeListener { v, _, _, _, _, _, _, _, _ ->
                        val p = lb.layoutParams as FrameLayout.LayoutParams
                        if (p.width != v.width || p.height != v.height) { p.width = v.width; p.height = v.height; lb.layoutParams = p }
                        (lb as Glass.Live).pulse()
                    }
                    (nav.background as? android.graphics.drawable.LayerDrawable)?.let { ld ->
                        ld.setDrawable(0, Glass.Pane(nav, dpf(30f), backdrop = false))       // الضبابية الحية تحتها بدل الصورة الثابتة
                    }
                }
                root.addView(nav, FrameLayout.LayoutParams(WRAP, WRAP, Gravity.START or Gravity.CENTER_VERTICAL).apply { marginStart = dp(14) })
            } else if (apple) {
                // أسلوب Apple TV: كبسولة زجاجية عائمة بالنص (لون ثابت شفاف بحافة لامعة — بدون بلر حي)
                nav.background = appleRailBg()
                nav.setPaddingRelative(dp(8), dp(14), dp(8), dp(14))
                root.addView(nav, FrameLayout.LayoutParams(WRAP, WRAP, Gravity.START or Gravity.CENTER_VERTICAL).apply { marginStart = dp(14) })
            } else root.addView(nav, FrameLayout.LayoutParams(WRAP, MATCH, Gravity.START))
            root.padForSystemBars()
            if (Glass.on || apple) {
                // فوق: دائرة بأول حرف من الحساب + اسمه (الاسم يطلع لما تنفتح القائمة)، وتحته خط
                val accName = Store.current?.name.orEmpty()
                val head = LinearLayout(this).apply {
                    orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL
                    setPadding(dp(6), dp(2), dp(6), dp(10))
                    importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
                }
                // صورة الحساب (أول حرف أو اللي اخترته من صفحة الحساب) — تتحدث لما تغيرها
                val accId = Store.current?.id.orEmpty()
                val av = android.widget.TextView(this).also { Avatar.apply(it, accId, accName, dpf(20f), 16f, 20f) }
                Avatar.onChange = { Avatar.apply(av, accId, accName, dpf(20f), 16f, 20f); (screens["settings"] as? SettingsScreen)?.let { if (current == "settings") it.onShow() } }
                head.addView(av, LinearLayout.LayoutParams(dp(40), dp(40)))
                val names = LinearLayout(this).apply {
                    orientation = LinearLayout.VERTICAL; visibility = View.GONE; setPadding(dp(12), 0, dp(6), 0)
                    addView(text(accName, 14.5f, C.TEXT, bold = true).apply { maxLines = 1 })
                    addView(text("الحساب", 11.5f, 0xFFC4C8D0.toInt()))
                }
                railHeadText = names
                head.addView(names)
                nav.addView(head, LinearLayout.LayoutParams(MATCH, WRAP))
                nav.addView(railDivider(), LinearLayout.LayoutParams(MATCH, dp(1)).apply { setMargins(dp(10), 0, dp(10), dp(10)) })
            }
            for ((key, label, ic) in sections) {
                val b = railButton(key, label, ic)
                navButtons[key] = b
                // الإعدادات منفصلة بخط فوقها (زي الشريط الجانبي في iOS 27)
                if ((Glass.on || apple) && key == "settings") nav.addView(railDivider(), LinearLayout.LayoutParams(MATCH, dp(1)).apply { setMargins(dp(10), dp(4), dp(10), dp(10)) })
                nav.addView(b)
            }
            setContentView(root)
            if (Glass.on) {
                // فقاعة المحتوى تلحق البطاقة المحددة (تنقل، تمرير، تكبير البطاقة)
                root.viewTreeObserver.addOnGlobalFocusChangeListener { _, f -> onFocusMoved(f); liveBlur?.pulse() }
                root.viewTreeObserver.addOnScrollChangedListener { liveBlur?.pulse(300) }
                root.viewTreeObserver.addOnGlobalLayoutListener { liveBlur?.pulse(300) }
                root.viewTreeObserver.addOnPreDrawListener { updateBubble(); true }
                nav.post { moveRailLens(snap = true) }
            }
            return
        }
        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(C.BG)
            layoutDirection = View.LAYOUT_DIRECTION_RTL
        }
        phoneRoot = root
        arrangePhone()
        // مكان الشريط السفلي: النافذة العائمة تكون فوقه (بالعرض الشريط على الجنب = النافذة لين تحت)
        nav.addOnLayoutChangeListener { v, _, _, _, _, _, _, _, _ ->
            val loc = IntArray(2); v.getLocationOnScreen(loc)
            MiniDock.navTop = if (landscape || tablet) resources.displayMetrics.heightPixels - navInsetB else loc[1]      // بالعرض الشريط على الجنب = النافذة لين تحت
            placeDock(false)
            screens[current]?.view?.let { padForPill(it) }
        }
        // القوائم اللي تنبني بعدين (شبكة تصنيف، نتايج البحث) تاخذ مسافة الكبسولة بعد
        content.viewTreeObserver.addOnGlobalLayoutListener { screens[current]?.view?.let { padForPill(it) } }
        // الشريط السفلي يمتد خلف أزرار الجوال (بنفس لونه) والأزرار نفسها فوقها
        // بالطول: كبسولة عائمة فوق أزرار الجوال (مسافتها تحت = ارتفاع الأزرار) — بالعرض: شريط جانبي
        nav.onSystemInsets { _, _, _, b -> navInsetB = b; placePill() }
        // المحتوى ما يدخل تحت الساعة ولا تحت نتوء الكاميرا
        root.padForSystemBars(bottom = false)
        for ((key, label, ic) in sections) {
            val b = tabButton(key, label, ic)
            navButtons[key] = b
            nav.addView(b)
        }
        // بدأ بالعرض: الأزرار انضافت بعد ترتيب الشريط الجانبي (كانت بمقاسات الكبسولة = عرضها صفر = الشريط يختفي)
        if (landscape || tablet) arrangePhone()
        // الكيبورد مفتوح (بالطول): الكبسولة تختفي — ما تطلع فوق الكيبورد وتغطي النتائج (زي iOS)
        root.viewTreeObserver.addOnGlobalLayoutListener {
            val r = android.graphics.Rect(); window.decorView.getWindowVisibleDisplayFrame(r)
            val h = window.decorView.height
            val kb = h > 0 && h - r.bottom > h * 0.18f
            val vis = if (kb) View.GONE else View.VISIBLE
            val pv = if (landscape || tablet) null else (pillBox ?: nav)
            if (pv != null && pv.visibility != vis) pv.visibility = vis
        }
        // النافذة العائمة (زي يوتيوب) فوق كل شي
        val shell = FrameLayout(this)
        shell.addView(root, FrameLayout.LayoutParams(MATCH, MATCH))
        buildDock(shell)
        setContentView(shell)
    }

    // ---------- المشغل العائم (الجوال — زي يوتيوب الجديد) ----------
    // نافذة فيديو صغيرة بزوايا مدورة: ضغطة = زر إيقاف وإغلاق فوقها، ضغطة ثانية = تكبير للصفحة.
    // تسحبها لأي مكان وتلتصق بأقرب زاوية، وترميها على الحافة = تنخبى بلسان ويوقف الفيديو.
    private var dockBox: FrameLayout? = null
    private var dockPv: androidx.media3.ui.PlayerView? = null
    private var dockBtns: View? = null
    private var dockPlay: android.widget.ImageView? = null
    private var dockProg: View? = null
    private var dockHandle: FrameLayout? = null
    private var dockJob: kotlinx.coroutines.Job? = null
    private var btnsJob: kotlinx.coroutines.Job? = null
    private var dockCorner = 3            // 0 فوق يسار، 1 فوق يمين، 2 تحت يسار، 3 تحت يمين
    private var dockHidden = 0            // -1 يسار، 1 يمين
    private var pausedByHide = false

    private fun floatW(): Int = ((dockBox?.parent as? View)?.width ?: resources.displayMetrics.widthPixels) / 2
    private fun floatH(): Int = floatW() * 9 / 16

    /** مكان زاوية النافذة بالشاشة */
    private fun cornerXY(c: Int): Pair<Float, Float> {
        val w = (dockBox?.parent as? View)?.width ?: resources.displayMetrics.widthPixels
        val x = if (c % 2 == 0) dp(10).toFloat() else (w - floatW() - dp(10)).toFloat()
        val navTop = if (MiniDock.navTop > 0) MiniDock.navTop else resources.displayMetrics.heightPixels - dp(70)
        val top = if (android.os.Build.VERSION.SDK_INT >= 23) window.decorView.rootWindowInsets?.systemWindowInsetTop ?: dp(24) else dp(24)
        val y = if (c < 2) (top + dp(8)).toFloat() else (navTop - dp(10) - floatH()).toFloat()
        return x to y
    }

    /** نضع النافذة بزاويتها (أو على الحافة لو مخبية) — ونخبر صفحة التشغيل وين تنزل بالضبط */
    private fun placeDock(animate: Boolean) {
        val box = dockBox ?: return
        val fw = floatW(); val fh = floatH()
        (box.layoutParams as FrameLayout.LayoutParams).let { lp -> if (lp.width != fw || lp.height != fh) { lp.width = fw; lp.height = fh; box.layoutParams = lp } }
        val (cx, cy) = cornerXY(dockCorner)
        MiniDock.floatX = cx; MiniDock.floatY = cy; MiniDock.floatW = fw.toFloat()
        val w = (box.parent as? View)?.width ?: resources.displayMetrics.widthPixels
        val x = when (dockHidden) { -1 -> -fw - dp(6).toFloat(); 1 -> w + dp(6).toFloat(); else -> cx }
        if (animate) box.animate().translationX(x).translationY(cy).setDuration(340)
            .setInterpolator(android.view.animation.PathInterpolator(0.2f, 0f, 0f, 1f)).start()
        else { box.translationX = x; box.translationY = cy }
        dockHandle?.let { hnd ->
            hnd.visibility = if (dockHidden != 0 && box.visibility == View.VISIBLE) View.VISIBLE else View.GONE
            hnd.translationX = if (dockHidden < 0) 0f else (w - dp(24)).toFloat()
            hnd.translationY = cy + fh / 2f - dp(30)
            hnd.background = rounded(0xFF2A2D33.toInt(), 0f).also { d ->
                val r = dpf(12f)
                d.cornerRadii = if (dockHidden < 0) floatArrayOf(0f, 0f, r, r, r, r, 0f, 0f) else floatArrayOf(r, r, 0f, 0f, 0f, 0f, r, r)
            }
            (hnd.getChildAt(0) as? android.widget.ImageView)?.setImageResource(if (dockHidden < 0) R.drawable.ic_chev_left else R.drawable.ic_chev_right)
        }
    }

    private fun buildDock(shell: FrameLayout) {
        val pv = (layoutInflater.inflate(R.layout.mini_player, null) as androidx.media3.ui.PlayerView).apply {
            useController = false; isClickable = false; isFocusable = false
            setShutterBackgroundColor(0xFF000000.toInt())
        }
        val playBtn = iconButton(R.drawable.ic_pause, "إيقاف مؤقت", 40) {
            val p = MiniDock.player ?: (if (MiniDock.live) LivePlayer.player else null)
            p?.let { it.playWhenReady = !it.playWhenReady; syncDock(); flashBtns() }
        }.apply { background = rounded(0x80000000.toInt(), dpf(20f)) }
        val closeBtn = iconButton(R.drawable.ic_close, "إغلاق", 40) { MiniDock.stop() }
            .apply { background = rounded(0x80000000.toInt(), dpf(20f)) }
        // الزرين ثابتين فوق الفيديو (زي يوتيوب)، والتظليل وراهم يختفي بعد شوي
        val scrim = View(this).apply { setBackgroundColor(0x52000000); alpha = 0f }
        val btns = FrameLayout(this).apply {
            layoutDirection = View.LAYOUT_DIRECTION_LTR
            addView(playBtn, FrameLayout.LayoutParams(dp(40), dp(40), Gravity.TOP or Gravity.LEFT).apply { setMargins(dp(4), dp(4), 0, 0) })
            addView(closeBtn, FrameLayout.LayoutParams(dp(40), dp(40), Gravity.TOP or Gravity.RIGHT).apply { setMargins(0, dp(4), dp(4), 0) })
        }
        val prog = View(this).apply { setBackgroundColor(C.LIVE) }
        val box = FrameLayout(this).apply {
            background = rounded(0xFF000000.toInt(), dpf(12f)); clipToOutline = true
            elevation = dp(10).toFloat()
            visibility = View.GONE
            addView(pv, FrameLayout.LayoutParams(MATCH, MATCH))
            addView(scrim, FrameLayout.LayoutParams(MATCH, MATCH))
            addView(btns, FrameLayout.LayoutParams(MATCH, MATCH))
            addView(prog, FrameLayout.LayoutParams(0, dp(2), Gravity.BOTTOM or Gravity.LEFT))
            // ضغطة = الأزرار (والثانية = تكبير). سحب = تحركها، وتلتصق بأقرب زاوية أو تنخبى على الحافة
            var downX = 0f; var downY = 0f; var startX = 0f; var startY = 0f; var moved = false
            var lastX = 0f; var lastAt = 0L; var velX = 0f
            setOnTouchListener { v, e ->
                when (e.actionMasked) {
                    android.view.MotionEvent.ACTION_DOWN -> {
                        downX = e.rawX; downY = e.rawY; startX = v.translationX; startY = v.translationY; moved = false
                        lastX = e.rawX; lastAt = e.eventTime; velX = 0f; v.animate().cancel()
                    }
                    android.view.MotionEvent.ACTION_MOVE -> {
                        val dx = e.rawX - downX; val dy = e.rawY - downY
                        if (!moved && kotlin.math.hypot(dx, dy) > dp(6)) moved = true
                        if (moved) {
                            val dt = (e.eventTime - lastAt).coerceAtLeast(1L)
                            velX = (e.rawX - lastX) / dt * 1000f; lastX = e.rawX; lastAt = e.eventTime
                            v.translationX = startX + dx; v.translationY = startY + dy
                        }
                    }
                    android.view.MotionEvent.ACTION_UP, android.view.MotionEvent.ACTION_CANCEL -> {
                        if (!moved) { if (e.actionMasked == android.view.MotionEvent.ACTION_UP) expandDock() }      // ضغطة = تكبير
                        else dropDock(v.translationX, v.translationY, velX)
                    }
                }
                true
            }
        }
        val handle = FrameLayout(this).apply {
            visibility = View.GONE; elevation = dp(10).toFloat(); isClickable = true
            addView(icon(R.drawable.ic_chev_left, C.TEXT, 18), FrameLayout.LayoutParams(dp(18), dp(18), Gravity.CENTER))
            setOnClickListener { unhideDock() }
        }
        shell.addView(box, FrameLayout.LayoutParams(dp(180), dp(101), Gravity.TOP or Gravity.LEFT))
        shell.addView(handle, FrameLayout.LayoutParams(dp(24), dp(60), Gravity.TOP or Gravity.LEFT))
        box.layoutDirection = View.LAYOUT_DIRECTION_LTR
        dockBox = box; dockPv = pv; dockBtns = scrim; dockPlay = playBtn.getChildAt(0) as? android.widget.ImageView; dockProg = prog; dockHandle = handle
        MiniDock.onChange = { refreshDock() }
    }

    /** التظليل يطلع لحظة (لما تظهر النافذة أو تضغط إيقاف) ويختفي بهدوء — الزرين يبقون */
    private fun flashBtns() {
        val sc = dockBtns ?: return
        sc.animate().cancel(); sc.alpha = 1f
        btnsJob?.cancel()
        btnsJob = scope.launch { delay(2500); sc.animate().alpha(0f).setDuration(450).start() }
    }

    /** تركت النافذة: رمية على الحافة = تنخبى، وإلا تلتصق بأقرب زاوية */
    private fun dropDock(x: Float, y: Float, velX: Float) {
        val fw = floatW()
        val w = (dockBox?.parent as? View)?.width ?: resources.displayMetrics.widthPixels
        when {
            x < -fw * 0.35f || velX < -dp(1200) -> hideDock(-1, y)
            x > w - fw * 0.65f || velX > dp(1200) -> hideDock(1, y)
            else -> {
                if (dockHidden != 0) unhideDock(false)
                dockCorner = (0..3).minByOrNull { c -> val (cx, cy) = cornerXY(c); kotlin.math.hypot(cx - x, cy - y) } ?: dockCorner
                placeDock(true)
            }
        }
    }

    private fun hideDock(side: Int, y: Float) {
        val top = y < (cornerXY(0).second + cornerXY(2).second) / 2
        dockCorner = if (side < 0) (if (top) 0 else 2) else (if (top) 1 else 3)
        dockHidden = side
        val p = MiniDock.player ?: (if (MiniDock.live) LivePlayer.player else null)
        if (p?.playWhenReady == true) { p.playWhenReady = false; pausedByHide = true }   // انخبت = يوقف (زي يوتيوب)
        placeDock(true)
    }

    private fun unhideDock(place: Boolean = true) {
        if (dockHidden == 0) return
        dockHidden = 0
        if (pausedByHide) { pausedByHide = false; (MiniDock.player ?: (if (MiniDock.live) LivePlayer.player else null))?.playWhenReady = true }
        if (place) placeDock(true)
    }

    /** يطلع/يخفي المشغل العائم حسب اللي شغال فيه. */
    private fun refreshDock() {
        val box = dockBox ?: return
        refreshNow()
        val p = if (tv || tablet) null else (MiniDock.player ?: (if (MiniDock.live) LivePlayer.player else null))
        if (p == null) {
            dockJob?.cancel(); dockJob = null
            dockPv?.player = null
            dockHandle?.visibility = View.GONE
            dockHidden = 0; pausedByHide = false
            if (box.visibility == View.VISIBLE) {
                box.animate().scaleX(0.85f).scaleY(0.85f).alpha(0f).setDuration(160)
                    .withEndAction { box.visibility = View.GONE; box.scaleX = 1f; box.scaleY = 1f; box.alpha = 1f }.start()
            }
            return
        }
        if (dockPv?.player !== p) { dockPv?.player = null; dockPv?.attachSmooth(p) }
        if (MiniDock.instant) {
            // صفحة التشغيل صغرت لين صارت النافذة نفسها: تظهر بمكانها على طول (بدون حركة ثانية)
            MiniDock.instant = false
            box.animate().cancel(); box.alpha = 1f; box.scaleX = 1f; box.scaleY = 1f
            box.visibility = View.VISIBLE; placeDock(false)
        } else if (box.visibility != View.VISIBLE) {
            box.visibility = View.VISIBLE; placeDock(false)
            box.alpha = 0f; box.scaleX = 0.85f; box.scaleY = 0.85f
            box.animate().alpha(1f).scaleX(1f).scaleY(1f).setDuration(220).setInterpolator(android.view.animation.DecelerateInterpolator()).start()
        } else placeDock(false)
        if (box.visibility == View.VISIBLE && (dockBtns?.alpha ?: 0f) == 0f && btnsJob == null) flashBtns()
        syncDock()
        dockJob?.cancel()
        dockJob = scope.launch {
            var n = 0
            while (true) { delay(500); syncDock(); if (++n % 20 == 0) MiniDock.save() }
        }
    }

    private fun syncDock() {
        val p = (MiniDock.player ?: if (MiniDock.live) LivePlayer.player else null) ?: return
        dockPlay?.setImageResource(if (p.playWhenReady) R.drawable.ic_pause else R.drawable.ic_play)
        val box = dockBox ?: return
        val d = p.duration
        val frac = if (!MiniDock.live && d > 0 && d != androidx.media3.common.C.TIME_UNSET) (p.currentPosition.toFloat() / d).coerceIn(0f, 1f) else 0f
        dockProg?.let { v -> (v.layoutParams as FrameLayout.LayoutParams).let { lp -> val w = (box.width * frac).toInt(); if (lp.width != w) { lp.width = w; v.layoutParams = lp } } }
    }

    private var snapshotFresh = false

    /** تكبير النافذة: القناة ترجع لصفحة المباشر، والفيلم/الحلقة ترجع لصفحته بنفس المشغل (تكبر من مكان النافذة). */
    private fun expandDock() {
        if (MiniDock.live) {
            if (current == "live") { MiniDock.undockLive(); screens["live"]?.onShow() } else show("live")
            return
        }
        val i = MiniDock.reopen ?: return
        startActivity(Intent(i).putExtra("fromDock", true).putExtra("fromT", 1f))
        @Suppress("DEPRECATION")
        overridePendingTransition(0, 0)
    }

    /** طالع من صفحة المباشر (لقسم ثاني) والقناة شغالة؟ تكمل في المشغل الصغير. */
    private fun leaving(old: String, new: String) {
        if (tv || old != "live" || new == "live") return
        (screens["live"] as? LiveScreen)?.dockIfPlaying()
    }

    private val RAIL_W = 92
    private var railOpen = false
    private var backdrop: ImageView? = null
    private var backdropScrim: View? = null
    /** التلفزيون: إعلان الفيلم/المسلسل المحدد بالخلفية (null = الجوال). */
    var tvTrailer: TvTrailer? = null
        private set
    private var settingsDim: View? = null

    /** ليكود جلاس (التلفزيون): الإعدادات = آخر صورة تبقى مموهة وعليها تظليل غامق. */
    private fun settingsLook(on: Boolean) {
        val v = settingsDim ?: return
        v.animate().cancel()
        if (on) {
            backdrop?.let { bd -> if (bd.drawable != null) bd.animate().alpha(1f).setDuration(200).start() }
            v.visibility = View.VISIBLE; v.animate().alpha(1f).setDuration(220).start()
        } else if (v.visibility == View.VISIBLE) v.animate().alpha(0f).setDuration(180).withEndAction { v.visibility = View.GONE }.start()
        liveBlur?.pulse(700)
    }
    private var railScrim: View? = null
    private val SCRIM_DARK = 0x99000000.toInt()

    /** أندرويد 11 وأقل (بدون بلر بالنظام): صورة صغيرة للصفحة مموهة، مكانها بالضبط، وفوقها تغميق */
    private fun blurredContent(): android.graphics.drawable.Drawable {
        val dark = android.graphics.drawable.ColorDrawable(SCRIM_DARK)
        val sc = railScrim ?: return dark
        val w = content.width; val h = content.height
        if (w < 16 || h < 16 || sc.width < 16) return dark
        val k = 8          // 1/8 من المقاس: خفيف وسريع (والتمويه يخفي النعومة)
        val bmp = runCatching { android.graphics.Bitmap.createBitmap(w / k, h / k, android.graphics.Bitmap.Config.ARGB_8888) }.getOrNull() ?: return dark
        runCatching {
            val c = android.graphics.Canvas(bmp)
            c.drawColor(C.BG)
            c.scale(1f / k, 1f / k)
            content.draw(c)
        }
        Glass.boxBlur(bmp, 3)
        val img = android.graphics.drawable.BitmapDrawable(resources, bmp).apply { isFilterBitmap = true }
        return android.graphics.drawable.LayerDrawable(arrayOf(img, dark)).apply {
            // الصورة بمكان الصفحة بالضبط (القائمة الجانبية على الطرف الثاني)
            setLayerInset(0, content.left, content.top, sc.width - content.right, sc.height - content.bottom)
        }
    }
    private var backdropUrl: String? = null
    private var blurView: ImageView? = null
    private var railHeadText: View? = null
    /** خط فاصل بالقائمة: ما يفرض عرضه (View عادي ياخذ عرض الشاشة كلها = القائمة كانت تتمدد بكامل الصفحة). */
    private fun railDivider() = object : View(this) {
        override fun onMeasure(w: Int, h: Int) {
            setMeasuredDimension(if (MeasureSpec.getMode(w) == MeasureSpec.EXACTLY) MeasureSpec.getSize(w) else 0, dp(1))
        }
    }.apply { setBackgroundColor(0x2EFFFFFF) }
    private var blurCb: ((android.graphics.Bitmap?) -> Unit)? = null
    private var blurLevel = 0f

    /** ليكود جلاس: مقدار تمويه الخلفية (0 واضحة … 1 مموهة). القائمة الجانبية المفتوحة = مموهة كاملة. */
    fun setBlur(level: Float) {
        blurLevel = level
        val bl = blurView ?: return
        // ليكود جلاس: أندرويد 12+ الصورة نفسها مموهة (النسخة الصغيرة ما نحتاجها) — الأقدم: النسخة المموهة فوقها بنص الشفافية
        bl.animate().cancel(); bl.animate().alpha(if (android.os.Build.VERSION.SDK_INT >= 31) 0f else 1f).setDuration(260).start()
    }
    private var lastContentFocus: java.lang.ref.WeakReference<View>? = null
    private var bleed = false

    // ---------- البحث بالصوت ----------
    private var voicePicked: ((String) -> Unit)? = null

    /** يفتح التعرف على الكلام (عربي) ويرجع النص. لو الجهاز ما يدعمه: رسالة */
    fun voiceSearch(prompt: String, done: (String) -> Unit) {
        val i = android.content.Intent(android.speech.RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
            putExtra(android.speech.RecognizerIntent.EXTRA_LANGUAGE_MODEL, android.speech.RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
            putExtra(android.speech.RecognizerIntent.EXTRA_LANGUAGE, "ar-SA")
            putExtra(android.speech.RecognizerIntent.EXTRA_PROMPT, prompt)
            putExtra(android.speech.RecognizerIntent.EXTRA_MAX_RESULTS, 1)
        }
        voicePicked = done
        runCatching { startActivityForResult(i, REQ_VOICE) }.onFailure { voicePicked = null; toast("البحث بالصوت غير متوفر على هذا الجهاز") }
    }

    // ---------- تذكير البرامج: نتأكد كل 20 ثانية وهو مفتوح ----------
    private val reminderTick = object : Runnable {
        override fun run() {
            val now = System.currentTimeMillis() / 1000
            val due = Store.reminders().filter { it.start - now <= 120 }
            if (due.isNotEmpty()) {
                Store.removeReminders { r -> due.any { it.chId == r.chId && it.start == r.start } }
                due.filter { now - it.start < 600 }.forEach { r ->
                    val mins = ((r.start - now + 59) / 60).coerceAtLeast(0)
                    toast(if (mins > 0) "يبدأ بعد $mins د: ${r.title} على ${r.chName}" else "بدأ الآن: ${r.title} على ${r.chName}")
                }
            }
            window.decorView.removeCallbacks(this)
            window.decorView.postDelayed(this, 20_000)
        }
    }

    // ---------- الساعة (التلفزيون: الرئيسية والمباشر) ----------
    private var clock: TextView? = null
    private val days = arrayOf("الأحد", "الاثنين", "الثلاثاء", "الأربعاء", "الخميس", "الجمعة", "السبت")
    private val clockTick = object : Runnable {
        override fun run() {
            val c = clock ?: return
            val cal = java.util.Calendar.getInstance()
            val h24 = android.text.format.DateFormat.is24HourFormat(this@MainActivity)
            val h = cal.get(java.util.Calendar.HOUR_OF_DAY)
            val m = cal.get(java.util.Calendar.MINUTE)
            val time = if (h24) String.format(java.util.Locale.US, "%d:%02d", h, m)
                else String.format(java.util.Locale.US, "%d:%02d", if (h % 12 == 0) 12 else h % 12, m) + if (h < 12) " ص" else " م"
            c.text = "\u2067$time\u2069  ·  ${days[cal.get(java.util.Calendar.DAY_OF_WEEK) - 1]}"
            c.removeCallbacks(this)
            c.postDelayed(this, 60_000L - System.currentTimeMillis() % 60_000L + 200)      // أول الدقيقة الجاية
        }
    }
    private fun showClock(key: String) {
        val c = clock ?: return
        c.visibility = if (!bleed && (key == "home" || key == "live")) View.VISIBLE else View.GONE
        if (c.visibility == View.VISIBLE) clockTick.run()
    }

    /**
     * التلفزيون: الصفحة تملى الشاشة كاملة (بدون القائمة الجانبية ولا الهوامش) — مثل المباشر «البث يملى الشاشة»
     * لما تخفي اللوحة. false = ترجع طبيعية.
     */
    fun setBleed(on: Boolean) {
        if (!tv || bleed == on) return
        bleed = on
        nav.visibility = if (on) View.GONE else View.VISIBLE
        if (on) railScrim?.visibility = View.GONE
        showClock(current)
        content.setPadding(0, if (on) 0 else dp(27), if (on) 0 else dp(48), if (on) 0 else dp(27))
        (content.layoutParams as? FrameLayout.LayoutParams)?.let { it.marginStart = if (on) 0 else dp(RAIL_W); content.layoutParams = it }
    }

    /** التلفزيون: الصورة الكبيرة خلف الشاشة (null = تختفي). تتبدل بتلاشي ناعم. */
    fun setBackdrop(url: String?) {
        liveBlur?.pulse(900)                   // الصورة تتغير بتلاشي: الضبابية الحية تلحقها
        val bd = backdrop ?: return
        val u = url?.takeIf { it.isNotBlank() }
        if (u == backdropUrl) return
        backdropUrl = u
        if (u == null) {
            // ليكود جلاس: الصفحات بدون صورة (الإعدادات وغيرها) تبقى على نفس البلر الغامق لآخر صورة — شكل واحد بكل التطبيق
            if (Glass.on && Glass.blurred == null) Glass.setBackdrop(Glass.ambient())
            bd.animate().alpha(0f).setDuration(250).start()
            backdropScrim?.animate()?.alpha(0f)?.setDuration(250)?.start()
            return
        }
        val old = bd.drawable
        bd.load(u) {
            size(1280, 720); crossfade(160)            // أسرع (الصورة جاهزة غالبا من التجهيز المسبق)
            placeholder(old); error(old)
            if (Glass.on) listener(onSuccess = { _, r -> Glass.setBackdrop(r.drawable) })
        }
        bd.animate().alpha(if (Glass.on) 1f else 0.85f).setDuration(160).start()
        backdropScrim?.animate()?.alpha(1f)?.setDuration(160)?.start()
    }

    /** القائمة الجانبية: تتوسع بأسماء الأقسام لما يوقف عليها الريموت، وترجع أيقونات لما يطلع منها. */
    private fun railExpand(open: Boolean) {
        if (open == railOpen) return
        railOpen = open
        railHeadText?.let { h -> h.animate().cancel(); h.visibility = if (open) View.VISIBLE else View.GONE; h.alpha = if (open) 0f else 1f; if (open) h.animate().alpha(1f).setDuration(160).start() }
        navButtons.values.forEach { b ->
            val tx = b.findViewWithTag<View?>("tx") ?: return@forEach
            tx.animate().cancel()
            if (open) {
                tx.visibility = View.VISIBLE
                tx.alpha = 0f; tx.translationX = dp(12).toFloat()
                tx.animate().alpha(1f).translationX(0f).setDuration(160).setInterpolator(android.view.animation.DecelerateInterpolator()).start()
            } else {
                tx.visibility = View.GONE; tx.alpha = 1f; tx.translationX = 0f
            }
        }
        if (apple) nav.background = appleRailBg(open)
        else if (!Glass.on) nav.setBackgroundColor(if (open) 0xF20C0E11.toInt() else if (nf) android.graphics.Color.TRANSPARENT else C.RAIL)
        nav.elevation = if (open) dp(12).toFloat() else 0f
        if (Glass.on) {
            setBlur(blurLevel)
            liveBlur?.pulse(400)
        }
        // الصفحة وراء القائمة المفتوحة: بلر وتغميق (كل الثيمات)
        // أندرويد 12+: بلر حقيقي للصفحة. أندرويد 11 وأقل: صورة صغيرة مموهة للصفحة تحت التغميق
        if (android.os.Build.VERSION.SDK_INT >= 31) content.setRenderEffect(
            if (open) android.graphics.RenderEffect.createBlurEffect(dpf(10f), dpf(10f), android.graphics.Shader.TileMode.CLAMP) else null)
        railScrim?.let { sc ->
            sc.animate().cancel()
            if (open && android.os.Build.VERSION.SDK_INT < 31 && sc.visibility != View.VISIBLE) sc.background = blurredContent()
            if (open) { sc.visibility = View.VISIBLE; sc.animate().alpha(1f).setDuration(180).start() }
            else sc.animate().alpha(0f).setDuration(150).withEndAction { sc.visibility = View.GONE }.start()
        }
    }

    private fun railButton(key: String, label: String, ic: Int): View = LinearLayout(this).apply {
        orientation = LinearLayout.HORIZONTAL
        gravity = Gravity.CENTER_VERTICAL
        // عرض القائمة (على قد أطول اسم) = كل الكبسولات نفس العرض
        layoutParams = LinearLayout.LayoutParams(MATCH, dp(48)).apply { bottomMargin = dp(6) }
        setPadding(dp(14), 0, dp(14), 0)
        minimumWidth = dp(52)
        // التركيز: كبسولة بيضاء والأيقونة والكتابة داكنة (مثل Google TV) — بدون أزرق
        background = android.graphics.drawable.StateListDrawable().apply {
            setEnterFadeDuration(120); setExitFadeDuration(100)
            // ليكود جلاس (iOS 27): المحدد زجاج ساطع بحافة لامعة (مو أبيض)، والضغط يخففه لحظة
            // ليكود جلاس: مثل قوائم الآيفون — المحدد رمادي غامق شفاف (بدون أبيض)، والضغط أغمق لحظة
            // ليكود جلاس: التحديد فقاعة وحدة تنزلق بين الأزرار (railLens) — الزر نفسه بدون خلفية
            if (apple) {
                // Apple TV: المحدد أبيض، والقسم اللي أنت فيه كبسولة فاتحة شفافة
                addState(intArrayOf(android.R.attr.state_focused), rounded(0xFFFFFFFF.toInt(), dpf(24f)))
                addState(intArrayOf(android.R.attr.state_selected), rounded(0x2EFFFFFF, dpf(24f)))
            } else if (!Glass.on) addState(intArrayOf(android.R.attr.state_focused), rounded(C.FOCUS, dpf(24f)))
            addState(intArrayOf(), rounded(android.graphics.Color.TRANSPARENT, dpf(24f)))
        }
        isFocusable = true
        isClickable = true
        contentDescription = label
        addView(icon(ic, C.MUTED, 24).apply { tag = "ic" })
        addView(text(label, 15f, C.MUTED, bold = true).apply { tag = "tx"; setPadding(dp(12), 0, dp(6), 0); visibility = View.GONE })
        setOnClickListener { show(key) }
        setOnFocusChangeListener { v, has ->
            railTint(v, key, has)
            if (Glass.on) nav.post { moveRailLens() }
            if (has) {
                // دخلت القائمة من المحتوى؟ نوقفك على القسم اللي أنت فيه (مثل Google TV)
                if (!railOpen && key != current) navButtons[current]?.let { cur -> post { cur.requestFocus() } }
                railExpand(true)
            } else nav.post { if (!nav.hasFocus()) railExpand(false) }
        }
    }

    /**
     * أسلوب Apple TV: خلفية القائمة الجانبية — زجاج غامق شفاف بحافة لامعة فوق (ضوء) وخط رفيع حولها.
     * مفتوحة = أغمق شوي عشان الأسماء تنقرى فوق الصفحة.
     */
    private fun appleRailBg(open: Boolean = false): android.graphics.drawable.Drawable {
        val r = dpf(30f)
        val body = android.graphics.drawable.GradientDrawable(android.graphics.drawable.GradientDrawable.Orientation.TOP_BOTTOM,
            if (open) intArrayOf(0xF2303238.toInt(), 0xF21A1B1F.toInt()) else intArrayOf(0xC7303238.toInt(), 0xC71A1B1F.toInt())).apply {
            cornerRadius = r
            setStroke(dp(1), 0x29FFFFFF)
        }
        // لمعة رفيعة فوق (الضوء على حافة الزجاج)
        val shine = android.graphics.drawable.GradientDrawable(android.graphics.drawable.GradientDrawable.Orientation.TOP_BOTTOM,
            intArrayOf(0x24FFFFFF, 0x00FFFFFF)).apply { cornerRadius = r }
        return android.graphics.drawable.LayerDrawable(arrayOf(body, shine)).apply { setLayerInset(1, dp(1), dp(1), dp(1), dp(60)) }
    }

    /** فقاعة القائمة: على الزر المركز (أوضح) أو على القسم الحالي (أخف) */
    private fun moveRailLens(snap: Boolean = false) {
        val lens = railLens ?: return
        val focused = navButtons.values.firstOrNull { it.hasFocus() }
        val b = focused ?: navButtons[current] ?: return
        lens.strong = focused != null
        if (b.width == 0) return
        lens.moveTo(b.left.toFloat(), b.top.toFloat(), b.right.toFloat(), b.bottom.toFloat(), snap)
    }

    /** التركيز انتقل: بطاقة بالمحتوى = الفقاعة تنزلق لها، غير كذا تختفي */
    private fun onFocusMoved(f: View?) {
        if (Glass.on) moveRailLens()
        if (f != null && f.getTag(R.id.own_focus_anim) == true && f.background == null && TvHero.isIn(content, f)) {
            bubbleTarget = java.lang.ref.WeakReference(f); updateBubble()
            spreadAround(f)
        } else { bubbleTarget = null; bubble?.hide(); spreadAround(null) }
    }

    /** اللي جنب البطاقة المحددة (بنفس الصف) يبتعدون عنها لين يطلعون برا القطرة — ويرجعون لما تطلع */
    private var spreadParent: java.lang.ref.WeakReference<android.view.ViewGroup>? = null
    private val spreadInterp = android.view.animation.OvershootInterpolator(1.1f)
    private fun spreadAround(f: View?) {
        val parent = f?.parent as? android.view.ViewGroup
        spreadParent?.get()?.let { old -> if (old !== parent) for (i in 0 until old.childCount) old.getChildAt(i).let { c ->
            if (c.translationX != 0f) c.animate().translationX(0f).setDuration(520).setInterpolator(spreadInterp).start() } }
        spreadParent = parent?.let { java.lang.ref.WeakReference(it) }
        if (f == null || parent == null) return
        val shift = maxOf(dpf(10f), f.width * 0.06f) + f.width * 0.03f + dpf(2f)
        val fc = f.left + f.width / 2f
        for (i in 0 until parent.childCount) {
            val c = parent.getChildAt(i)
            val tx = when {
                c === f -> 0f
                kotlin.math.abs(c.top - f.top) > f.height / 2 -> 0f          // صف ثاني بالشبكة: مكانه
                c.left + c.width / 2f < fc -> -shift
                else -> shift
            }
            if (c.translationX != tx) c.animate().translationX(tx).setDuration(520).setInterpolator(spreadInterp).start()
        }
    }

    private val bLoc = IntArray(2); private val vLoc = IntArray(2)
    private var bubbleLastView: View? = null; private var bubbleLastL = 0f; private var bubbleLastT = 0f
    /** مكان البطاقة المحددة (بعد التكبير والتمرير) → هدف الفقاعة، أكبر منها شوي والاسم داخلها */
    private fun updateBubble() {
        val sl = bubble ?: return; val host = bubbleView ?: return
        val v = bubbleTarget?.get()
        if (v == null || !v.isAttachedToWindow || !v.isShown || !v.hasFocus()) { if (v != null) { bubbleTarget = null; sl.hide() }; return }
        host.getLocationOnScreen(bLoc); v.getLocationOnScreen(vLoc)
        val w = v.width * v.scaleX; val h = v.height * v.scaleY
        val l = (vLoc[0] - bLoc[0]).toFloat(); val t = (vLoc[1] - bLoc[1]).toFloat()
        // نفس البطاقة تحركت (الصفحة/الصف تمرر)؟ القطرة تمشي معها بنفس المقدار — فالنابض يحركها بس
        // باتجاه تنقلك (قبل: لما تنزل والصفحة تطلع، القطرة كانت تجي من تحت لفوق = عكس اتجاهك)
        if (bubbleLastView === v) sl.shift(l - bubbleLastL, t - bubbleLastT)
        bubbleLastView = v; bubbleLastL = l; bubbleLastT = t
        val px = maxOf(dpf(8f), w * 0.05f)
        // البطاقة كاملة (البوستر واسمه) فوق الزجاج: نقص مكانها من طبقة الحافة اللي فوق المحتوى
        sl.holeOn = false; bubbleBlur?.holeOn = false
        sl.moveTo(l - px, t - dpf(8f), l + w + px, t + h + dpf(10f))
    }

    /** ألوان زر القائمة: مركز = داكن على أبيض، القسم الحالي = أبيض، الباقي = رمادي. */
    private fun railOn() = 0xFFFFFFFF.toInt()

    private fun railTint(b: View, key: String, focused: Boolean = b.hasFocus()) {
        // القسم اللي أنت فيه: أحمر (نمط نتفلكس)، والمحدد داكن على أبيض
        val glass = Glass.on
        b.isSelected = (glass || apple) && key == current
        val col = when {
            focused -> if (glass) 0xFFFFFFFF.toInt() else if (apple) 0xFF111214.toInt() else C.PRIMARY_TEXT
            key == current -> if (glass || apple || !nf) 0xFFFFFFFF.toInt() else 0xFFE50914.toInt()
            else -> if (glass || apple) 0xFFC9CDD4.toInt() else C.MUTED
        }
        b.findViewWithTag<android.widget.ImageView>("ic")?.imageTintList = android.content.res.ColorStateList.valueOf(col)
        b.findViewWithTag<android.widget.TextView>("tx")?.setTextColor(col)
    }

    // ---------- الجوال: الشريط تحت (طولي) أو على الجنب (بالعرض) ----------
    private var phoneRoot: LinearLayout? = null
    /** بالطول: المحتوى ورا الكبسولة العائمة (يتمرر من تحتها) */
    private var phoneStage: FrameLayout? = null
    /** الكبسولة = ضبابية خفيفة للي وراها (زجاج زي ليكود جلاس) + الأزرار فوقها */
    private var pillBox: FrameLayout? = null
    private var pillBlur: View? = null
    private var navInsetB = 0

    /** الكبسولة العائمة (أسلوب Apple TV): زجاج غامق شفاف بحافة خفيفة، فوق المحتوى */
    private fun placePill() {
        if (tv || landscape || tablet) return             // بالعرض: الشريط الجانبي له حشوته (ما نكتب فوقها)
        // Material 3 Expressive: شريط تنقل ثابت تحت (مؤشر كبسولة للقسم المحدد) — يمتد خلف أزرار الجوال
        nav.setPadding(dp(8), dp(12), dp(8), dp(16) + navInsetB)
        val box = pillBox ?: return
        (box.layoutParams as? FrameLayout.LayoutParams)?.let { p ->
            if (p.bottomMargin != 0) { p.bottomMargin = 0; box.layoutParams = p }
        }
    }

    /** مسافة الكبسولة: آخر شي بالقوائم ما يتغطى وراها (والمحتوى يكمل يتمرر من تحتها) */
    private fun pillSpace(): Int = if (tv || landscape || tablet) 0 else nav.height + dp(8)
    private val basePad = java.util.WeakHashMap<View, Int>()

    fun padForPill(v: View) {
        if (tv) return
        val extra = pillSpace()
        fun walk(x: View) {
            val vertical = when (x) {
                is androidx.recyclerview.widget.RecyclerView -> x.layoutManager?.canScrollVertically() == true
                is android.widget.ScrollView, is androidx.core.widget.NestedScrollView -> true
                else -> false
            }
            if (vertical) {
                val base = basePad.getOrPut(x) { x.paddingBottom }
                if (x.paddingBottom != base + extra) x.setPadding(x.paddingLeft, x.paddingTop, x.paddingRight, base + extra)
                if (extra > 0) (x as? android.view.ViewGroup)?.clipToPadding = false
                return
            }
            if (x is androidx.recyclerview.widget.RecyclerView) return      // صف أفقي: ما فيه قوائم عمودية
            if (x is android.view.ViewGroup) for (i in 0 until x.childCount) walk(x.getChildAt(i))
        }
        walk(v)
    }

    /** بالعرض: الشريط عمودي على الجنب (يمين) والمحتوى جنبه. بالطول: الشريط تحت */
    private fun arrangePhone() {
        val root = phoneRoot ?: return
        root.removeAllViews()
        (content.parent as? android.view.ViewGroup)?.removeView(content)
        (nav.parent as? android.view.ViewGroup)?.removeView(nav)
        (pillBox?.parent as? android.view.ViewGroup)?.removeView(pillBox)
        if (tablet) { arrangeSidebar(root); return }
        if (landscape) { arrangeRail(root); return }
        root.orientation = LinearLayout.VERTICAL
        nav.orientation = LinearLayout.HORIZONTAL
        nav.gravity = Gravity.CENTER
        // أسلوب Apple TV (بالطول والعرض): كبسولة زجاج عائمة تحت، والمحتوى يتمرر من تحتها.
        // بالعرض: الكبسولة بعرض محدود بالنص (ما تمتد على الشاشة كلها)
        val stage = phoneStage ?: FrameLayout(this).also { phoneStage = it }
        stage.removeAllViews()
        stage.addView(content, FrameLayout.LayoutParams(MATCH, MATCH))
        // زجاج: ضبابية خفيفة حية للصفحة اللي ورا الكبسولة + لون غامق شفاف + حافة ولمعة رفيعة فوق
        val box = pillBox ?: FrameLayout(this).also { b ->
            pillBox = b
            val r = 0f
            b.outlineProvider = object : android.view.ViewOutlineProvider() {
                override fun getOutline(v: View, o: android.graphics.Outline) { o.setRoundRect(0, 0, v.width, v.height, r) }
            }
            b.clipToOutline = true
            b.elevation = dpf(3f)
            val lb = Glass.liveBlur(this, { listOf(content) }, r, dpf(16f))
            pillBlur = lb
            // تحديث الضبابية: مع اللمس والتمرير (ولين يوقف التمرير)، وكل ثانية خفيف (صور تتحمل، إعلان يتقلب)
            val tick = object : Runnable {
                override fun run() {
                    if (!b.isAttachedToWindow) return
                    if (b.visibility == View.VISIBLE) lb.invalidate()
                    b.postDelayed(this, 1000)
                }
            }
            b.addOnAttachStateChangeListener(object : View.OnAttachStateChangeListener {
                override fun onViewAttachedToWindow(v: View) { v.removeCallbacks(tick); v.postDelayed(tick, 1000) }
                override fun onViewDetachedFromWindow(v: View) { v.removeCallbacks(tick) }
            })
        }
        box.removeAllViews()
        nav.setBackgroundColor(M3.SURFACE_CONTAINER)
        nav.elevation = 0f
        box.addView(nav, FrameLayout.LayoutParams(MATCH, WRAP, Gravity.BOTTOM))
        val w = if (landscape) minOf(resources.displayMetrics.widthPixels - dp(48), dp(520)) else MATCH
        stage.addView(box, FrameLayout.LayoutParams(w, WRAP, Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL).apply {
            setMargins(0, 0, 0, 0)
        })
        root.addView(stage, lp(MATCH, 0, 1f))
        placePill()
        navButtons.values.forEach { b ->
            b.layoutParams = tabLp()
            // بالعرض: الأيقونة وجنبها الاسم (زي iOS) — بالطول: الاسم تحت
            (b as? LinearLayout)?.orientation = if (landscape) LinearLayout.HORIZONTAL else LinearLayout.VERTICAL
            b.findViewWithTag<android.widget.ImageView>("ic")?.let { ic -> ic.layoutParams = lp(dp(56), dp(32)); ic.setPadding(dp(16), dp(4), dp(16), dp(4)); ic.background = null }
            b.findViewWithTag<android.widget.TextView>("tx")?.let { t ->
                t.layoutParams = lp(MATCH, WRAP)
                t.setPadding(0, dp(4), 0, 0)
                t.textSize = 12f
            }
        }
        tintTabs()
        nav.requestApplyInsets()
        nav.post { screens[current]?.view?.let { padForPill(it) } }
    }

    /**
     * العرض (جوال وتابلت) — Material 3 Navigation rail: شريط جانبي بعرض 80dp (يمين — عربي)، لونه لون الحاويات الثابتة،
     * كل قسم أيقونة واسمه تحتها، والمختار خلف أيقونته كبسولة 56×32. والمحتوى صفحة وحدة جنبه.
     */
    private fun arrangeRail(root: LinearLayout) {
        root.orientation = LinearLayout.HORIZONTAL           // عربي: أول عنصر يمين = الشريط
        nav.orientation = LinearLayout.VERTICAL
        nav.gravity = Gravity.CENTER
        nav.background = android.graphics.drawable.ColorDrawable(RAIL_BG)
        nav.elevation = 0f
        nav.visibility = View.VISIBLE
        // جوال بالعرض (الارتفاع قصير): أزرار أصغر عشان الستة يكفون بدون ما ينقص منهم شي
        val short = resources.configuration.screenHeightDp < 480
        nav.setPadding(0, dp(if (short) 6 else 12), 0, navInsetB + dp(if (short) 6 else 12))
        navButtons.values.forEach { b ->
            b.layoutParams = LinearLayout.LayoutParams(dp(80), WRAP).apply { val m = dp(if (short) 2 else 6); setMargins(0, m, 0, m) }
            b.minimumHeight = if (short) 0 else dp(56)
            (b as? LinearLayout)?.orientation = LinearLayout.VERTICAL
            b.findViewWithTag<android.widget.ImageView>("ic")?.let { ic ->
                ic.layoutParams = lp(dp(56), dp(if (short) 28 else 32))
                ic.setPadding(dp(16), dp(if (short) 3 else 4), dp(16), dp(if (short) 3 else 4))
            }
            b.findViewWithTag<android.widget.TextView>("tx")?.let { t ->
                t.layoutParams = lp(MATCH, WRAP)
                t.setPadding(dp(2), dp(if (short) 2 else 4), dp(2), 0)
                t.textSize = if (short) 11f else 12f
            }
        }
        root.addView(nav, LinearLayout.LayoutParams(dp(80), MATCH))
        val stage = phoneStage ?: FrameLayout(this).also { phoneStage = it }
        stage.removeAllViews()
        stage.addView(content, FrameLayout.LayoutParams(MATCH, MATCH))
        root.addView(stage, lp(0, MATCH, 1f))
        tintTabs()
        nav.requestApplyInsets()
        nav.post { screens[current]?.view?.let { padForPill(it) } }
    }

    /**
     * شريط التابلت الجانبي (مثل PadTabs): مفتوح بالأسماء أو مصغر بالأيقونات، بالطول والعرض، ويتذكر اختيارك.
     * أسفله «يعرض الآن» (مثل SidebarNowPlaying) على نفس المشغل الحالي بدون مشغل ثاني.
     */
    private fun arrangeSidebar(root: LinearLayout) {
        sbOpen = Store.getString("padSidebar", "1") == "1"
        root.orientation = LinearLayout.HORIZONTAL
        nav.orientation = LinearLayout.VERTICAL
        nav.gravity = Gravity.TOP
        nav.background = android.graphics.drawable.ColorDrawable(RAIL_BG)
        nav.elevation = 0f
        nav.visibility = View.VISIBLE
        nav.setPadding(dp(10), dp(8), dp(10), navInsetB + dp(12))
        nav.clipToPadding = false
        // رأس: زر الطي/الفتح
        val head = sbHeader ?: LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL
            addView(icon(R.drawable.ic_menu, 0xFFE6E8EC.toInt(), 24).apply {
                setPadding(dp(8), dp(8), dp(8), dp(8)); background = focusBg(radius = 20)
                isClickable = true; isFocusable = true; contentDescription = "الشريط الجانبي"
                setOnClickListener {
                    sbOpen = !sbOpen
                    Store.putString("padSidebar", if (sbOpen) "1" else "0")
                    applySidebar(true)
                }
            }, LinearLayout.LayoutParams(dp(44), dp(44)))
        }.also { sbHeader = it }
        nav.removeView(head); nav.addView(head, 0, LinearLayout.LayoutParams(WRAP, dp(48)).apply { setMargins(dp(4), 0, 0, dp(6)) })
        navButtons.values.forEach { b ->
            b.layoutParams = LinearLayout.LayoutParams(MATCH, dp(48)).apply { setMargins(0, dp(2), 0, dp(2)) }
            b.minimumHeight = 0
            (b as? LinearLayout)?.apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL }
            b.findViewWithTag<ImageView>("ic")?.let { ic -> ic.layoutParams = lp(dp(24), dp(24)); ic.setPadding(0, 0, 0, 0) }
            b.findViewWithTag<android.widget.TextView>("tx")?.let { t ->
                t.layoutParams = lp(0, WRAP, 1f); t.setPadding(dp(14), 0, 0, 0); t.textSize = 15f; t.gravity = Gravity.START or Gravity.CENTER_VERTICAL
            }
        }
        // «يعرض الآن» أسفل الشريط
        val spacer = sbSpacer ?: View(this).also { sbSpacer = it }
        nav.removeView(spacer); nav.addView(spacer, LinearLayout.LayoutParams(MATCH, 0, 1f))
        val now = sbNow ?: buildNowPlaying().also { sbNow = it }
        (now.parent as? android.view.ViewGroup)?.removeView(now)
        nav.addView(now, LinearLayout.LayoutParams(MATCH, WRAP))
        root.addView(nav, LinearLayout.LayoutParams(dp(if (sbOpen) SB_OPEN else SB_COMPACT), MATCH))
        val stage = phoneStage ?: FrameLayout(this).also { phoneStage = it }
        stage.removeAllViews()
        stage.addView(content, FrameLayout.LayoutParams(MATCH, MATCH))
        root.addView(stage, lp(0, MATCH, 1f))
        applySidebar(false)
        tintTabs()
        nav.requestApplyInsets()
        nav.post { screens[current]?.view?.let { padForPill(it) } }
    }

    /** يفتح/يطوي الشريط بحركة سلسة (إلا مع تقليل الحركة) */
    private fun applySidebar(animate: Boolean) {
        val to = dp(if (sbOpen) SB_OPEN else SB_COMPACT)
        val lpn = nav.layoutParams ?: return
        fun labels(v: Int) {
            navButtons.values.forEach { b ->
                b.findViewWithTag<android.widget.TextView>("tx")?.visibility = v
                (b as? LinearLayout)?.gravity = if (v == View.VISIBLE) Gravity.CENTER_VERTICAL else Gravity.CENTER
            }
            sbNowTitle?.parent?.let { (it as? View)?.visibility = v }
            sbNowBtns?.visibility = v
        }
        val reduce = android.provider.Settings.Global.getFloat(contentResolver, android.provider.Settings.Global.ANIMATOR_DURATION_SCALE, 1f) == 0f
        if (!animate || reduce) { lpn.width = to; nav.layoutParams = lpn; labels(if (sbOpen) View.VISIBLE else View.GONE); return }
        if (sbOpen) labels(View.VISIBLE)
        val from = lpn.width
        android.animation.ValueAnimator.ofInt(from, to).apply {
            duration = 240; interpolator = android.view.animation.DecelerateInterpolator()
            addUpdateListener { lpn.width = it.animatedValue as Int; nav.layoutParams = lpn }
            addListener(object : android.animation.AnimatorListenerAdapter() {
                override fun onAnimationEnd(a: android.animation.Animator) { if (!sbOpen) labels(View.GONE) }
            })
            start()
        }
        nav.performHapticFeedback(android.view.HapticFeedbackConstants.CLOCK_TICK)
    }

    private fun buildNowPlaying(): LinearLayout {
        val box = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL; visibility = View.GONE
            background = rounded(0xFF2A2A2E.toInt(), dpf(16f)); setPadding(dp(8), dp(8), dp(8), dp(8))
            gravity = Gravity.CENTER_HORIZONTAL
        }
        val row = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL }
        val th = ImageView(this).apply {
            scaleType = ImageView.ScaleType.CENTER_CROP; background = rounded(0xFF3A3A3F.toInt(), dpf(8f)); clipToOutline = true
            isClickable = true; contentDescription = "افتح المشغل"; setOnClickListener { expandDock() }
        }
        sbNowThumb = th
        row.addView(th, LinearLayout.LayoutParams(dp(44), dp(44)))
        val col = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; setPadding(dp(10), 0, 0, 0) }
        sbNowTitle = text("", 13.5f, 0xFFFFFFFF.toInt(), bold = true).apply { maxLines = 1; ellipsize = android.text.TextUtils.TruncateAt.END; textDirection = View.TEXT_DIRECTION_FIRST_STRONG }
        sbNowSub = text("", 11.5f, 0xFFB0B3BA.toInt()).apply { maxLines = 1; ellipsize = android.text.TextUtils.TruncateAt.END }
        col.addView(sbNowTitle); col.addView(sbNowSub)
        row.addView(col, lp(0, WRAP, 1f))
        box.addView(row, lp(MATCH, WRAP))
        val btns = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER }
        sbNowBtns = btns
        fun btn(ic: Int, desc: String, click: () -> Unit) = icon(ic, 0xFFFFFFFF.toInt(), 22).apply {
            setPadding(dp(9), dp(9), dp(9), dp(9)); background = focusBg(radius = 18); isClickable = true; isFocusable = true
            contentDescription = desc; setOnClickListener { click() }
        }
        sbNowPlay = btn(R.drawable.ic_pause, "إيقاف مؤقت/تشغيل") {
            (MiniDock.player ?: LivePlayer.player)?.let { it.playWhenReady = !it.playWhenReady }; refreshNow()
        }
        btns.addView(sbNowPlay, LinearLayout.LayoutParams(dp(40), dp(40)))
        btns.addView(btn(R.drawable.ic_fullscreen, "افتح المشغل") { expandDock() }, LinearLayout.LayoutParams(dp(40), dp(40)))
        btns.addView(btn(R.drawable.ic_close, "إغلاق التشغيل") { MiniDock.stop() }, LinearLayout.LayoutParams(dp(40), dp(40)))
        box.addView(btns, lp(MATCH, WRAP).apply { topMargin = dp(4) })
        return box
    }

    private var nowKey = ""
    /** يحدث «يعرض الآن» من جلسة التشغيل الحالية (نفس المشغل، بدون اتصال ثاني) */
    private fun refreshNow() {
        val box = sbNow ?: return
        val p = MiniDock.player ?: (if (MiniDock.live) LivePlayer.player else null)
        if (!tablet || p == null) { box.visibility = View.GONE; nowKey = ""; return }
        box.visibility = View.VISIBLE
        sbNowTitle?.text = MiniDock.title; sbNowSub?.text = MiniDock.sub
        sbNowPlay?.setImageResource(if (p.playWhenReady) R.drawable.ic_pause else R.drawable.ic_play)
        val key = MiniDock.vod?.key ?: "live"
        if (key != nowKey) {
            nowKey = key
            val img = MiniDock.vod?.let { r -> Store.history().firstOrNull { it.key == r.key }?.image }
            sbNowThumb?.load(img?.ifEmpty { null }) { size(120, 120) }
        }
        val v = if (sbOpen) View.VISIBLE else View.GONE
        (sbNowTitle?.parent as? View)?.visibility = v
        sbNowBtns?.visibility = v
    }

    private fun tabLp() = lp(0, dp(if (landscape) 44 else 50), 1f).apply { setMargins(dp(1), 0, dp(1), 0) }


    /** المختار: بالكبسولة = خلفية فاتحة شفافة بشكل كبسولة ولون مميز، بالجنب = اللون بس */
    private fun tintTabs() {
        if (tv) return
        navButtons.forEach { (k, b) ->
            val on = k == current
            b.isSelected = on
            val col = if (on) C.ACCENT else 0xFFC9CCD2.toInt()
            b.findViewWithTag<android.widget.ImageView>("ic")?.imageTintList = android.content.res.ColorStateList.valueOf(col)
            b.findViewWithTag<android.widget.TextView>("tx")?.setTextColor(col)
            if (tablet) {
                // شريط التابلت: الصف كله مظلل للمختار
                val icv = b.findViewWithTag<android.widget.ImageView>("ic")
                icv?.imageTintList = android.content.res.ColorStateList.valueOf(if (on) railOn() else RAIL_MUTED)
                icv?.background = null
                b.findViewWithTag<android.widget.TextView>("tx")?.let { t ->
                    t.setTextColor(if (on) railOn() else RAIL_MUTED); t.typeface = if (on) Fonts.bold else Fonts.regular
                }
                b.background = if (on) rounded(RAIL_INDICATOR, dpf(14f)) else focusBg(radius = 14, selected = 0)
            } else if (landscape) {
                // الشريط الجانبي: الكبسولة خلف الأيقونة بس (Material 3)
                val icv = b.findViewWithTag<android.widget.ImageView>("ic")
                icv?.imageTintList = android.content.res.ColorStateList.valueOf(if (on) railOn() else RAIL_MUTED)
                icv?.background = if (on) rounded(RAIL_INDICATOR, dpf(16f)) else null
                b.findViewWithTag<android.widget.TextView>("tx")?.let { t ->
                    t.setTextColor(if (on) railOn() else RAIL_MUTED); t.typeface = if (on) Fonts.bold else Fonts.regular
                }
                b.background = focusBg(radius = 16, selected = 0)
            } else {
                // Material 3: مؤشر كبسولة 56×32 خلف أيقونة القسم المحدد
                val icv = b.findViewWithTag<android.widget.ImageView>("ic")
                icv?.imageTintList = android.content.res.ColorStateList.valueOf(if (on) M3.ON_SECONDARY_CONTAINER else M3.ON_TONAL)
                icv?.background = if (on) rounded(M3.SECONDARY_CONTAINER, dpf(16f)) else null
                b.findViewWithTag<android.widget.TextView>("tx")?.let { t ->
                    t.setTextColor(if (on) M3.ON_SURFACE else M3.ON_TONAL); t.typeface = if (on) Fonts.bold else Fonts.regular
                }
                b.background = focusBg(radius = 24, selected = 0)
            }
        }
    }

    private fun tabButton(key: String, label: String, ic: Int): View = LinearLayout(this).apply {
        orientation = LinearLayout.VERTICAL
        gravity = Gravity.CENTER
        layoutParams = tabLp()
        isClickable = true
        background = focusBg(radius = 0, selected = 0)
        addView(icon(ic, C.MUTED, 22).apply { tag = "ic" })
        // اسم القسم: بعرض الخانة كامل وفي النص (بدون قص على الأطراف)
        addView(text(label, 9.5f, C.MUTED, lines = 0).apply {
            tag = "tx"; maxLines = 1; gravity = Gravity.CENTER; setPadding(0, dp(2), 0, 0)
        }, lp(MATCH, WRAP))
        setOnClickListener { show(key) }
    }

    private fun screen(key: String): Screen = screens.getOrPut(key) {
        when (key) {
            "home" -> HomeScreen(this)
            "live" -> LiveScreen(this)
            "movie" -> LibraryScreen(this, series = false)
            "series" -> LibraryScreen(this, series = true)
            "search" -> SearchScreen(this)
            "favorites" -> FavoritesScreen(this)
            "history" -> HistoryScreen(this)
            "epg" -> EpgScreen(this)
            "downloads" -> DownloadsScreen(this)
            else -> SettingsScreen(this)
        }
    }

    fun show(key: String) {
        if (key == current) { screens[key]?.focusDefault(); return }
        tvTrailer?.clear()
        leaving(current, key)
        screens[current]?.onHide()
        if (key == "live") MiniDock.undockLive()         // رجعت للمباشر: البث يرجع لشاشته
        current = key
        bubbleTarget = null; bubble?.hide(); spreadAround(null)
        if (Glass.on) nav.post { moveRailLens() }
        val dark = tv && Glass.on && (key == "settings" || key == "search")          // الإعدادات والبحث: غامق ومموه
        if (key != "home" && !dark) setBackdrop(null)
        settingsLook(dark)
        setBlur(0f)
        setBleed(false)
        showClock(key)
        val s = screen(key)
        content.removeAllViews()
        (s.view.parent as? FrameLayout)?.removeView(s.view)
        content.addView(s.view, FrameLayout.LayoutParams(MATCH, MATCH))
        s.view.fadeIn(dp(10))       // انتقال خفيف بين الأقسام
        if (tv) navButtons.forEach { (k, b) -> railTint(b, k) } else tintTabs()
        s.view.post { padForPill(s.view) }
        (pillBlur as? Glass.Live)?.pulse(700)
        s.onShow()
        s.view.post { s.focusDefault() }
    }

    /** تنبني الشاشة من جديد أول ما تفتحها (مثلا تغير شكل صفحة المباشر من الإعدادات). */
    fun dropScreen(key: String) {
        if (key == current) return
        screens.remove(key)?.onHide()
    }

    /** من بطاقات البحث: يفتح الأفلام/المسلسلات على تصنيف معين */
    fun openCategory(series: Boolean, id: String) {
        val k = if (series) "series" else "movie"
        show(k)
        (screens[k] as? LibraryScreen)?.openCategory(id)
    }

    /** يرجع شاشة (مثل البحث أو المفضلة) من شاشة "المزيد" على الجوال. */
    fun openExtra(key: String) {
        if (!tv && key in navButtons) { show(key); return }      // البحث صار قسم بالشريط
        leaving(current, key)
        screens[current]?.onHide()
        current = key
        if (key != "home") setBackdrop(null)
        setBlur(0f)
        setBleed(false)
        showClock(key)
        val s = screen(key)
        content.removeAllViews()
        (s.view.parent as? FrameLayout)?.removeView(s.view)
        content.addView(s.view, FrameLayout.LayoutParams(MATCH, MATCH))
        s.view.fadeIn(dp(10))       // انتقال خفيف بين الأقسام
        s.view.post { padForPill(s.view) }
        s.onShow()
    }

    // ---------- قائمة الضغطة الطويلة (ليكود جلاس): فقاعة زجاج تطلع من البطاقة نفسها ----------
    private class Popup(val rows: List<View>, var idx: Int, val slider: Glass.Slider, val close: (after: (() -> Unit)?) -> Unit) {
        /** الضغطة الطويلة نفسها لسه ماسكة OK: ما نختار شي لين تشيل إصبعك وتضغط من جديد */
        var armed = false
        var glass = true
    }

    /** الكلاسيكي: الخيار المحدد يتلون (بدل القطرة المنزلقة) */
    private fun paintRows(rows: List<View>, sel: Int) {
        rows.forEachIndexed { i, r ->
            val on = i == sel
            r.background = if (!on) null else rounded(0xFFE8EAED.toInt(), dpf(10f))
            val ink = if (on) 0xFF111214.toInt() else 0xFFFFFFFF.toInt()
            fun tint(v: View) {
                if (v is android.widget.TextView && v.currentTextColor != C.LIVE) v.setTextColor(ink)
                if (v is android.widget.ImageView && v.imageTintList?.defaultColor != C.LIVE) v.imageTintList = android.content.res.ColorStateList.valueOf(ink)
                if (v is android.view.ViewGroup) for (k in 0 until v.childCount) tint(v.getChildAt(k))
            }
            tint(r)
        }
    }
    private var popup: Popup? = null
    private var swallowBackUp = false

    /** فقاعة زجاج (بلر بس — الصفحة ما تغمق) تطلع من صورة البطاقة وتكبر فوقها، والريموت ينتقل لها. */
    fun bubbleMenu(anchor: View, items: List<Triple<Int, String, Pair<Boolean, () -> Unit>>>) {
        if (popup != null) return
        val host = findViewById<FrameLayout>(android.R.id.content) ?: return
        val base = host.getChildAt(0) ?: return
        val layer = FrameLayout(this)
        host.addView(layer, FrameLayout.LayoutParams(MATCH, MATCH))
        val box = (anchor.getTag(R.id.poster_box) as? View)?.takeIf { it.isShown } ?: anchor
        val hl = IntArray(2); host.getLocationOnScreen(hl)
        val bl = IntArray(2); box.getLocationOnScreen(bl)
        val sx = anchor.scaleX; val sy = anchor.scaleY
        val from = android.graphics.RectF((bl[0] - hl[0]).toFloat(), (bl[1] - hl[1]).toFloat(),
            (bl[0] - hl[0]) + box.width * sx, (bl[1] - hl[1]) + box.height * sy)
        val w = dp(220)
        val bubble = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL; layoutDirection = View.LAYOUT_DIRECTION_RTL
            setPadding(dp(8), dp(8), dp(8), dp(8))
        }
        // شكل النافذة حسب الثيم: ليكود جلاس = زجاج وبلر وقطرة تنزلق · الكلاسيكي = لوح رمادي غامق وتحديد رمادي فاتح
        val g = Glass.on
        val radius = if (g) 22f else 14f
        val sl = Glass.Slider(bubble, dpf(14f), backdrop = false, calm = true)
        val panelBg = android.graphics.drawable.GradientDrawable().apply {
            cornerRadius = dpf(radius)
            if (g) { setColor(0x80101218.toInt()); setStroke(dp(1), 0x99FFFFFF.toInt()) }      // زجاج غامق شوي (والبلر تحته)
            else { setColor(0xF21C1F25.toInt()); setStroke(dp(1), 0x1FFFFFFF) }
        }
        bubble.background = if (g) android.graphics.drawable.LayerDrawable(arrayOf(panelBg, sl)) else panelBg
        val rows = ArrayList<View>()
        lateinit var close: (after: (() -> Unit)?) -> Unit
        items.forEach { (ic, label, act) ->
            val row = listRow(ic, label, chevron = false, danger = act.first) { close(act.second) }
            row.background = null; row.isFocusable = false; row.minimumHeight = dp(46)
            rows += row
            bubble.addView(row, LinearLayout.LayoutParams(MATCH, WRAP))
        }
        bubble.pivotX = 0f; bubble.pivotY = 0f
        layer.addView(bubble, FrameLayout.LayoutParams(w, WRAP, Gravity.TOP or Gravity.LEFT))
        bubble.measure(View.MeasureSpec.makeMeasureSpec(w, View.MeasureSpec.EXACTLY), View.MeasureSpec.makeMeasureSpec(0, View.MeasureSpec.UNSPECIFIED))
        val h = bubble.measuredHeight
        val sw = resources.displayMetrics.widthPixels
        val tx = (from.centerX() - w / 2f).coerceIn(dpf(12f), sw - w - dpf(12f))
        val ty = (from.top - h - dpf(12f)).let { if (it >= dpf(12f)) it else from.bottom + dpf(12f) }
        val to = android.graphics.RectF(tx, ty, tx + w, ty + h)
        val gb = if (g && android.os.Build.VERSION.SDK_INT >= 31) Glass.GlassBlur(this, { listOf(base) }, dpf(16f)).also {
            layer.addView(it, 0, FrameLayout.LayoutParams(1, 1, Gravity.TOP or Gravity.LEFT))
        } else null
        val cur = android.graphics.RectF()
        fun frame(t: Float) {
            cur.set(from.left + (to.left - from.left) * t, from.top + (to.top - from.top) * t,
                from.right + (to.right - from.right) * t, from.bottom + (to.bottom - from.bottom) * t)
            bubble.x = cur.left; bubble.y = cur.top
            bubble.scaleX = (cur.width() / w).coerceAtLeast(0.01f); bubble.scaleY = (cur.height() / h).coerceAtLeast(0.01f)
            val ra = ((t - 0.45f) / 0.4f).coerceIn(0f, 1f)
            rows.forEach { it.alpha = ra }
            gb?.place(cur, dpf(radius) * minOf(bubble.scaleX, bubble.scaleY).coerceAtMost(1f).coerceAtLeast(0.5f), 1f)
        }
        fun moveSel(i: Int, snap: Boolean = false) {
            if (!g) { paintRows(rows, i); return }
            val r = rows[i]; val d = dpf(2f)
            if (r.width == 0) { r.post { moveSel(i, snap) }; return }
            sl.moveTo(r.left + d, r.top + d, r.right - d, r.bottom - d, snap)
        }
        var closing = false
        close = { after ->
            if (!closing) {
                closing = true
                popup = null
                android.animation.ValueAnimator.ofFloat(1f, 0f).apply {
                    duration = 260; interpolator = android.view.animation.AccelerateInterpolator(1.2f)
                    addUpdateListener { frame(it.animatedValue as Float) }
                    addListener(object : android.animation.AnimatorListenerAdapter() {
                        override fun onAnimationEnd(an: android.animation.Animator) {
                            host.removeView(layer)
                            after?.invoke()
                        }
                    })
                    start()
                }
            }
        }
        frame(0f)
        android.animation.ValueAnimator.ofFloat(0f, 1f).apply {
            // الجلاس: نابضة · الثيمات الثانية: حركة أندرويد العادية (سريعة وبدون ارتداد)
            duration = if (g) 420 else 220
            interpolator = if (g) android.view.animation.OvershootInterpolator(1.15f) else android.view.animation.DecelerateInterpolator(1.6f)
            addUpdateListener { frame(it.animatedValue as Float) }
            addListener(object : android.animation.AnimatorListenerAdapter() {
                override fun onAnimationEnd(an: android.animation.Animator) { moveSel(popup?.idx ?: 0, snap = true) }
            })
            start()
        }
        popup = Popup(rows, 0, sl, close).also { it.glass = g }
        bubble.post { moveSel(0, snap = true) }
    }

    /** الفقاعة مفتوحة: فوق/تحت بين الخيارات، OK يختار، رجوع يقفل — وباقي الأزرار ما تطلع منها */
    private fun popupKey(event: KeyEvent): Boolean {
        val p = popup
        if (p == null) {
            if (swallowBackUp && event.keyCode == KeyEvent.KEYCODE_BACK && event.action == KeyEvent.ACTION_UP) { swallowBackUp = false; return true }
            return false
        }
        val ok = event.keyCode == KeyEvent.KEYCODE_DPAD_CENTER || event.keyCode == KeyEvent.KEYCODE_ENTER
        // (قبل: ضغطة OK الطويلة اللي فتحت القائمة تكرر نفسها = تختار «نقل» على طول وتختفي الفقاعة)
        if (ok && event.action == KeyEvent.ACTION_UP) { p.armed = true; return true }
        if (event.action != KeyEvent.ACTION_DOWN) return true
        if (ok && (!p.armed || event.repeatCount > 0)) return true
        when (event.keyCode) {
            KeyEvent.KEYCODE_DPAD_UP -> if (p.idx > 0) { p.idx--; selRow(p) }
            KeyEvent.KEYCODE_DPAD_DOWN -> if (p.idx < p.rows.size - 1) { p.idx++; selRow(p) }
            KeyEvent.KEYCODE_DPAD_CENTER, KeyEvent.KEYCODE_ENTER -> p.rows[p.idx].performClick()
            KeyEvent.KEYCODE_BACK, KeyEvent.KEYCODE_ESCAPE -> { swallowBackUp = true; p.close(null) }
        }
        return true
    }
    private fun selRow(p: Popup) {
        if (!p.glass) { paintRows(p.rows, p.idx); return }
        val r = p.rows[p.idx]; val d = dpf(2f)
        p.slider.moveTo(r.left + d, r.top + d, r.right - d, r.bottom - d)
    }

    /** آخر لمسة (الجوال): منها نعرف البوستر اللي انضغط عشان صفحة التفاصيل تكبر منه */
    var lastTouchX = -1f; var lastTouchY = -1f
    override fun dispatchTouchEvent(ev: android.view.MotionEvent): Boolean {
        if (ev.actionMasked == android.view.MotionEvent.ACTION_DOWN) { lastTouchX = ev.rawX; lastTouchY = ev.rawY }
        // ضبابية الكبسولة تلحق التمرير (وتكمل شوي بعد ما ترفع إصبعك عشان السحبة الطويلة)
        (pillBlur as? Glass.Live)?.pulse(when (ev.actionMasked) {
            android.view.MotionEvent.ACTION_UP, android.view.MotionEvent.ACTION_CANCEL -> 2200L
            else -> 400L
        })
        return super.dispatchTouchEvent(ev)
    }

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        // أي ضغطة بالريموت: إعلان الخلفية يختفي بهدوء ويرجع يعد (لو بقيت على نفس العمل)
        if (event.action == KeyEvent.ACTION_DOWN) tvTrailer?.poke()
        if (popupKey(event)) return true
        if (event.action == KeyEvent.ACTION_DOWN && !tv && Store.uiMode == "auto" && !Store.tvAsked && event.keyCode in DPAD_KEYS) {
            Store.tvAsked = true
            android.app.AlertDialog.Builder(this, dialogTheme)
                .setTitle("واجهة التلفزيون")
                .setMessage("يبدو أنك تستخدم جهاز تحكم عن بعد. هل تريد واجهة التلفزيون؟ (خط أكبر وتنقل بالأسهم)\nيمكنك تغييرها لاحقا من الإعدادات ← شكل الواجهة.")
                .setPositiveButton("نعم") { _, _ -> setUiMode("tv") }
                .setNegativeButton("لا", null).show()
        }
        // صفحة تسجيل الدخول (أول مرة): القائمة الجانبية والصفحات ما انبنت للحين — الأزرار تشتغل عادي
        // (قبل: أي زر بالريموت يوصل لـ nav قبل لا تنبني = التطبيق يطفي)
        if (current == "" || !::nav.isInitialized || !::content.isInitialized) return super.dispatchKeyEvent(event)
        if (event.action == KeyEvent.ACTION_DOWN && screens[current]?.onKey(event.keyCode, event) == true) return true
        // التلفزيون: سهم يمين من آخر شي على اليمين بالصفحة = القائمة الجانبية على طول (مو ينزل تحت)
        if (tv && event.action == KeyEvent.ACTION_DOWN && event.keyCode == KeyEvent.KEYCODE_DPAD_RIGHT && !nav.hasFocus()) {
            val f = currentFocus
            if (f != null && TvHero.isIn(content, f) && !canGoRight(f)) { lastContentFocus = java.lang.ref.WeakReference(f); (navButtons[current] ?: nav).requestFocus(); return true }
        }
        // التلفزيون: يمين/يسار سريع داخل صف — لو البطاقة اللي بعدها ما انرسمت للحين، التركيز كان يطلع فوق (للأزرار/صف ثاني).
        // الحين: يبقى بنفس الصف — نروح للي بعدها، أو نمرر الصف لين تنرسم، وآخر الصف يوقف
        if (tv && event.action == KeyEvent.ACTION_DOWN && !nav.hasFocus() &&
            (event.keyCode == KeyEvent.KEYCODE_DPAD_LEFT || event.keyCode == KeyEvent.KEYCODE_DPAD_RIGHT)) {
            val f = currentFocus
            val row = f?.let { horizontalRow(it) }
            if (f != null && row != null && TvHero.isIn(content, f)) {
                val left = event.keyCode == KeyEvent.KEYCODE_DPAD_LEFT
                val next = android.view.FocusFinder.getInstance().findNextFocus(row, f, if (left) View.FOCUS_LEFT else View.FOCUS_RIGHT)
                if (next != null) { next.requestFocus(); return true }
                val dir = if (left) -1 else 1
                if (row.canScrollHorizontally(dir)) { row.scrollBy(dir * dp(220), 0); return true }
                if (left) return true            // آخر الصف يسار: يوقف (يمين من أول الصف = القائمة، تحت)
            }
        }
        // التلفزيون: نزول/طلوع سريع بالريموت — لو الرف اللي بعده ما انرسم للحين، التركيز كان يقفز للقائمة الجانبية.
        // الحين: يبقى داخل الصفحة، ونمرر الصفحة شوي لين ينرسم الرف ويكمل النزول
        if (tv && event.action == KeyEvent.ACTION_DOWN && !nav.hasFocus() &&
            (event.keyCode == KeyEvent.KEYCODE_DPAD_DOWN || event.keyCode == KeyEvent.KEYCODE_DPAD_UP)) {
            val f = currentFocus
            if (f != null && TvHero.isIn(content, f)) {
                val down = event.keyCode == KeyEvent.KEYCODE_DPAD_DOWN
                val next = android.view.FocusFinder.getInstance().findNextFocus(content, f, if (down) View.FOCUS_DOWN else View.FOCUS_UP)
                if (next == null) {
                    verticalScroller(f, down)?.scrollBy(0, if (down) dp(220) else -dp(220))
                    return true
                }
            }
        }
        // التلفزيون: داخل القائمة الجانبية — فوق/تحت يتنقل بين أقسامها بس (آخرها = يوقف، ما يطلع)، ويمين ما يسوي شي.
        // الطلوع منها يسار بس، والدخول لها يمين بس
        if (tv && event.action == KeyEvent.ACTION_DOWN && nav.hasFocus() &&
            (event.keyCode == KeyEvent.KEYCODE_DPAD_DOWN || event.keyCode == KeyEvent.KEYCODE_DPAD_UP || event.keyCode == KeyEvent.KEYCODE_DPAD_RIGHT)) {
            if (event.keyCode == KeyEvent.KEYCODE_DPAD_RIGHT) return true
            val f = currentFocus
            val next = f?.let { android.view.FocusFinder.getInstance().findNextFocus(nav, it,
                if (event.keyCode == KeyEvent.KEYCODE_DPAD_DOWN) View.FOCUS_DOWN else View.FOCUS_UP) }
            if (next != null) next.requestFocus()
            return true
        }
        // التلفزيون: من القائمة الجانبية يسار = تدخل القسم من أوله (أو من اللي اخترته فيه)
        if (tv && event.action == KeyEvent.ACTION_DOWN && event.keyCode == KeyEvent.KEYCODE_DPAD_LEFT && nav.hasFocus()) {
            // يرجعك لنفس المكان اللي طلعت منه للقائمة (لو لسه بنفس القسم)، وإلا أول القسم
            val back = lastContentFocus?.get()
            lastContentFocus = null
            if (back != null && back.isAttachedToWindow && back.isShown && TvHero.isIn(content, back) && back.requestFocus()) return true
            screens[current]?.focusDefault(); return true
        }
        if (axisLocked(event)) return true          // يمين/يسار ما يطلع فوق/تحت، والعكس
        return super.dispatchKeyEvent(event)
    }

    /** الصف الأفقي اللي فيه العنصر (قائمة أفقية أو شريط يتمرر بالعرض) — null لو مو داخل صف */
    private fun horizontalRow(f: View): android.view.ViewGroup? {
        var p: View? = f.parent as? View
        while (p != null && p !== content) {
            if (p is android.widget.HorizontalScrollView) return p
            if (p is androidx.recyclerview.widget.RecyclerView) {
                val lm = p.layoutManager
                if (lm is androidx.recyclerview.widget.LinearLayoutManager && lm !is androidx.recyclerview.widget.GridLayoutManager &&
                    lm.orientation == androidx.recyclerview.widget.RecyclerView.HORIZONTAL) return p
                return null                      // شبكة/قائمة بالطول: التنقل العادي
            }
            p = p.parent as? View
        }
        return null
    }

    /** أقرب قائمة/صفحة تتمرر بالطول حول العنصر (للنزول السريع) */
    private fun verticalScroller(f: View, down: Boolean): View? {
        var p: View? = f.parent as? View
        while (p != null && p !== content) {
            if (p.canScrollVertically(if (down) 1 else -1)) return p
            p = p.parent as? View
        }
        return null
    }

    /** فيه شي على يمين العنصر المحدد داخل الصفحة؟ (صف يقدر يتمرر لليمين، أو عنصر فعلا على يمينه) */
    private fun canGoRight(f: View): Boolean {
        var p: View? = f.parent as? View
        while (p != null && p !== content) {
            if ((p is androidx.recyclerview.widget.RecyclerView || p is android.widget.HorizontalScrollView) && p.canScrollHorizontally(1)) return true
            p = p.parent as? View
        }
        val next = android.view.FocusFinder.getInstance().findNextFocus(content, f, View.FOCUS_RIGHT) ?: return false
        val a = IntArray(2); val b = IntArray(2)
        f.getLocationOnScreen(a); next.getLocationOnScreen(b)
        return b[0] >= a[0] + f.width / 2
    }

    /** صورة الحساب من الجهاز (مدير الملفات / المعرض) */
    private var avatarPick: Pair<String, () -> Unit>? = null
    fun pickAvatarImage(accId: String, done: () -> Unit) {
        val open = android.content.Intent(android.content.Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(android.content.Intent.CATEGORY_OPENABLE); type = "image/*"
        }
        val get = android.content.Intent(android.content.Intent.ACTION_GET_CONTENT).apply {
            addCategory(android.content.Intent.CATEGORY_OPENABLE); type = "image/*"
        }
        val intent = listOf(open, get).firstOrNull { it.resolveActivity(packageManager) != null }
        if (intent == null) {
            android.widget.Toast.makeText(this, "لا يوجد مدير ملفات في الجهاز — ثبت واحدا (مثل X-plore) وحاول مرة أخرى", android.widget.Toast.LENGTH_LONG).show()
            return
        }
        avatarPick = accId to done
        runCatching { startActivityForResult(intent, REQ_AVATAR) }.onFailure {
            avatarPick = null
            android.widget.Toast.makeText(this, "تعذر فتح الملفات", android.widget.Toast.LENGTH_SHORT).show()
        }
    }

    // ---------- النسخة الاحتياطية ----------
    private var backupPicked: ((org.json.JSONObject) -> Unit)? = null

    /** يحفظ نسخة (كل الإعدادات، ومع بيانات الحساب لو مختار) بالتحميلات ← URROX — يشتغل على كل الأجهزة */
    fun backupSave(done: () -> Unit = {}) {
        if (Backup.needWrite(this)) {
            if (android.os.Build.VERSION.SDK_INT >= 23) requestPermissions(arrayOf(android.Manifest.permission.WRITE_EXTERNAL_STORAGE), 41)
            toast("اسمح بالوصول إلى الملفات، ثم اضغط «حفظ نسخة» مرة أخرى"); return
        }
        Thread {
            val where = runCatching { Backup.save(this, Backup.build(this, Store.backupWithAccount)) }.getOrNull()
            runOnUiThread {
                if (where == null) toast("تعذر حفظ النسخة")
                else { Store.lastBackup = System.currentTimeMillis(); toast("تم حفظ النسخة: $where"); done() }
            }
        }.start()
    }

    /** يختار نسخة: اللي لقيناها بالجهاز (الأحدث أول) أو ملف تختاره بنفسك (لو الجهاز فيه نافذة ملفات) */
    fun backupPick(onPicked: (org.json.JSONObject) -> Unit) {
        if (Backup.needRead(this)) {
            if (android.os.Build.VERSION.SDK_INT >= 23) requestPermissions(arrayOf(android.Manifest.permission.READ_EXTERNAL_STORAGE), 42)
            toast("اسمح بالوصول إلى الملفات، ثم اضغط «استرجاع» مرة أخرى"); return
        }
        Thread {
            val found = runCatching { Backup.find(this) }.getOrDefault(emptyList())
            runOnUiThread {
                val labels = found.map { f ->
                    val acc = f.json.optJSONObject("account")
                    "${acc?.optString("username").orEmpty().ifEmpty { "نسخة" }} · ${Backup.summary(f.json)}"
                } + "اختيار ملف من الجهاز…"
                android.app.AlertDialog.Builder(this, dialogTheme)
                    .setTitle(if (found.isEmpty()) "لم نعثر على نسخ في التحميلات ← URROX" else "اختر النسخة")
                    .setItems(labels.toTypedArray()) { _, w ->
                        if (w < found.size) onPicked(found[w].json) else pickBackupFile(onPicked)
                    }
                    .setNegativeButton("إلغاء", null).show()
            }
        }.start()
    }

    private fun pickBackupFile(onPicked: (org.json.JSONObject) -> Unit) {
        val i = android.content.Intent(android.content.Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(android.content.Intent.CATEGORY_OPENABLE); type = "*/*"
        }
        if (i.resolveActivity(packageManager) == null) { toast("لا يحتوي الجهاز على نافذة لاختيار الملفات — ضع الملف في التحميلات ← URROX"); return }
        backupPicked = onPicked
        runCatching { startActivityForResult(i, REQ_BACKUP) }.onFailure { backupPicked = null; toast("تعذر فتح الملفات") }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: android.content.Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == REQ_VOICE) {
            val cb = voicePicked; voicePicked = null
            val t = data?.getStringArrayListExtra(android.speech.RecognizerIntent.EXTRA_RESULTS)?.firstOrNull()
            if (resultCode == RESULT_OK && !t.isNullOrBlank()) cb?.invoke(t)
            return
        }
        if (requestCode == REQ_BACKUP) {
            val cb = backupPicked; backupPicked = null
            val uri = data?.data ?: return
            Thread {
                val o = Backup.read(this, uri)
                runOnUiThread { if (o == null) toast("هذا الملف ليس نسخة احتياطية من URROX") else cb?.invoke(o) }
            }.start()
            return
        }
        if (requestCode != REQ_AVATAR) return
        val (accId, done) = avatarPick ?: return
        avatarPick = null
        val uri = data?.data ?: return
        Thread {
            val ok = Avatar.saveCustom(this, accId, uri)
            runOnUiThread {
                if (ok) { Avatar.notifyChanged(); done() } else android.widget.Toast.makeText(this, "تعذرت قراءة الصورة", android.widget.Toast.LENGTH_SHORT).show()
            }
        }.start()
    }

    @Deprecated("Deprecated in Java")
    override fun onBackPressed() {
        when {
            current == "" -> super.onBackPressed()
            // التلفزيون: رجوع وأنت على القائمة الجانبية = "هل تريد الخروج؟"
            tv && ::nav.isInitialized && nav.hasFocus() -> confirmExit()
            tablet && (current == "history" || current == "downloads" || current == "epg" || current == "favorites") -> show("home")
            current == "epg" || current == "history" || current == "downloads" || (!tv && current == "favorites") -> show("settings")
            screens[current]?.onBack() == true -> {}
            // التلفزيون: رجوع من الصفحة = يوقف المشغل والتحديد ينتقل للقائمة الجانبية (الصفحة تبقى)
            tv -> backToRail()
            current != "home" -> show("home")
            else -> super.onBackPressed()
        }
    }

    /** التلفزيون: يوقف التشغيل بالصفحة وينقل التحديد للقسم الحالي بالقائمة الجانبية (يسار يرجعك لنفس المكان) */
    private fun backToRail() {
        screens[current]?.stopPlayback()
        lastContentFocus = currentFocus?.takeIf { TvHero.isIn(content, it) }?.let { java.lang.ref.WeakReference(it) }
        (navButtons[current] ?: nav).requestFocus()
    }

    /** التلفزيون: رجوع وأنت على القائمة الجانبية = إشعار "اضغط مرة أخرى للخروج"، والثانية خلال ثانيتين تطلع */
    private var lastBack = 0L
    private var exitToast: android.widget.Toast? = null
    private fun confirmExit() {
        val now = android.os.SystemClock.elapsedRealtime()
        if (now - lastBack <= 2000) { exitToast?.cancel(); finish(); return }
        lastBack = now
        exitToast?.cancel()
        exitToast = android.widget.Toast.makeText(this, "اضغط مرة أخرى للخروج", android.widget.Toast.LENGTH_SHORT).also { it.show() }
    }

    override fun onConfigurationChanged(newConfig: android.content.res.Configuration) {
        super.onConfigurationChanged(newConfig)
        screens.values.forEach { it.onConfig() }
        // الجوال: بالعرض الشريط ينتقل للجنب، وبالطول يرجع تحت
        if (!tv) arrangePhone()
    }

    override fun onResume() {
        super.onResume()
        Sync.startPolling()          // مزامنة مباشرة وهو مفتوح
        if (!Store.syncIntroShown && Store.current != null && !isFinishing) {
            Store.syncIntroShown = true
            android.app.AlertDialog.Builder(this, dialogTheme)
                .setTitle("مزامنة مباشرة")
                .setMessage("صارت المزامنة مباشرة بين كل أجهزتك: أي حذف أو إضافة أو مشاهدة ينتقل فورا.\nزامن الآن عشان ينتقل سجل المشاهدة القديم للنظام الجديد.")
                .setPositiveButton("مزامنة الآن") { _, _ -> Store.syncOn = true; Sync.kick(0) }
                .setNegativeButton("لاحقا", null).show()
        }
        tvTrailer?.rearm()          // رجعت من صفحة الفيلم/المشغل: يرجع يعد للعمل اللي واقف عليه
        if (clock?.visibility == View.VISIBLE) clockTick.run()       // رجع من النوم: الوقت يتحدث على طول
        window.decorView.post(reminderTick)
        resumeAppUpdate()          // رجع بعد ما عطى صلاحية التثبيت: نافذة التحديث ترجع
        // ليكود جلاس: صفحة الفيلم غيرت الصورة المموهة — نرجع صورة هالشاشة
        if (Glass.on) {
            val d = if (backdropUrl != null) backdrop?.drawable else null
            Glass.setBackdrop(d ?: Glass.ambient())
        }
        if (MiniDock.live) LivePlayer.player?.playWhenReady = true     // رجعت للتطبيق: البث الصغير يكمل
        // المزامنة: نسحب آخر سجل ومفضلة من الأجهزة الثانية، والصفحة الحالية تتحدث بعدها
        Sync.onSynced = { if (current == "home" || current == "history" || current == "favorites") screens[current]?.onShow() }
        Sync.onEpgChanged = {
            scope.launch {
                withContext(Bg.io) {
                    Epg.load(Store.epgUrls, cacheDir, force = true)
                    runCatching { Session.api?.let { if (it.hasLive()) Epg.warm(it.liveStreams()) } }
                }
                screens.values.forEach { (it as? EpgAware)?.onEpgLoaded() }
                if (current == "epg" || current == "settings") screens[current]?.onShow()
            }
        }
        Sync.kick(300)
        refreshDock()
        if (tv) WatchNext.sync(this)          // صف "متابعة المشاهدة" بشاشة التلفزيون الرئيسية
        pendingResume?.let { k ->
            if (current != "") {
                pendingResume = null
                Store.history().firstOrNull { it.key == k }?.let { playHistory(it) }
            }
        }
        val p = pendingOpen
        if (p != null && current != "") { pendingOpen = null; if (p != current) { openExtra(p); return } }
        screens[current]?.onShow()
    }

    override fun onPause() {
        super.onPause()
        Sync.stopPolling()
        tvTrailer?.stop(now = true)
        // فتحت فيديو/قناة/فيلم من البحث: الكيبورد ينزل (ما يبقى فوق الصفحة الجديدة ولا لما ترجع)
        currentFocus?.let { v ->
            (getSystemService(INPUT_METHOD_SERVICE) as android.view.inputmethod.InputMethodManager).hideSoftInputFromWindow(v.windowToken, 0)
            v.clearFocus()
        }
        // صورة للصفحة الحالية: تبان ورا صفحة التشغيل وهي تنسحب لتحت (لو أخذناها قبل السحب لفوق، نخليها)
        // (أندرويد 8.0 بس: صفحة الفيلم ما تقدر تكون شفافة — نحتاج صورة للصفحة اللي تحت)
        if (!tv && !snapshotFresh && android.os.Build.VERSION.SDK_INT == 26) PageSnapshot.take(this)
        snapshotFresh = false
        screens[current]?.onHide()
        // طلعت من التطبيق: المشغل الصغير يوقف (ونحفظ وين وقفت)
        MiniDock.save()
        if (MiniDock.live) LivePlayer.player?.playWhenReady = false
        MiniDock.player?.playWhenReady = false
        dockJob?.cancel(); dockJob = null
    }

    override fun onDestroy() {
        tvTrailer?.clear()
        // الصفحة انقفلت (مثلا تغيير الثيم): ما نخلي الزجاج ماسك فيها (تسريب ذاكرة/رسم على صفحة ميتة)
        if (Glass.onBlurred === blurCb) Glass.onBlurred = null
        window.decorView.removeCallbacks(reminderTick)
        scope.cancel()
        super.onDestroy()
    }

    fun toast(msg: String) = Toast.makeText(this, msg, Toast.LENGTH_LONG).show()
}

/** شاشات تتحدث لما يخلص تحميل دليل البرامج. */
interface EpgAware {
    fun onEpgLoaded()
}
