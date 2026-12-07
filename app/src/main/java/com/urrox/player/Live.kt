package com.urrox.player

import android.app.AlertDialog
import android.content.res.ColorStateList
import android.view.Gravity
import android.view.KeyEvent
import android.view.View
import android.view.ViewGroup
import android.widget.ArrayAdapter
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.ListView
import android.widget.ProgressBar
import android.widget.ScrollView
import android.widget.TextView
import androidx.annotation.OptIn
import coil.load
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.ui.AspectRatioFrameLayout
import androidx.media3.ui.PlayerView
import androidx.recyclerview.widget.LinearLayoutManager
import androidx.recyclerview.widget.RecyclerView
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** كاش البرنامج الحالي من دليل السيرفر (للقنوات اللي تشغلت). */
object Live {
    val nowCache = HashMap<String, Program>()
    const val FAV = "__fav"
    const val ALL = "__all"
    const val RECENT = "__recent"
}

/**
 * البث المباشر.
 * تلفزيون: [التصنيفات] [القنوات] [الشاشة + الدليل].  جوال: الشاشة فوق، التصنيفات أفقية، القنوات تحت.
 * ضغطة على قناة = تشغيل في الشاشة الصغيرة، ضغطة ثانية = ملء الشاشة. الأرقام تقفز لرقم القناة.
 */
@OptIn(UnstableApi::class)
class LiveScreen(private val a: MainActivity) : Screen, EpgAware {
    override val view: View
    private val catAdapter = CategoryAdapter(a, horizontal = !a.tv) { browseHome = false; selectCategory(it.id) }
    private val chAdapter = ChannelAdapter(a, { ch, i -> clicked(ch, i) }, { ch, _ -> channelMenu(ch) }, { favChanged() })
    private val catList = RecyclerView(a)
    // الجوال بالوضع الأفقي: التصنيفات قائمة جانبية ظاهرة دايما (بدل زر التصنيف)
    private val catSideAdapter = CategoryAdapter(a, horizontal = false) { selectCategory(it.id) }
    private val catSide = RecyclerView(a)
    private val chList = RecyclerView(a)
    /** ليكود جلاس (تلفزيون أندرويد 7+): TextureView عشان البث ينرسم مموه ورا الألواح */
    private val blurLive = Glass.on && a.tv && Glass.videoBlurSupported
    private val playerView: PlayerView = if (blurLive) a.layoutInflater.inflate(R.layout.mini_player, null) as PlayerView else PlayerView(a)
    private val title = a.text("", 15f, C.TEXT, bold = true)
    private val nowText = a.text("", 12.5f, C.TEXT2, lines = 2)
    private val epgBox = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL }
    private val status = a.text("", 14f, C.MUTED, lines = 3).apply { gravity = Gravity.CENTER }
    private val loading = ProgressBar(a).apply { indeterminateTintList = ColorStateList.valueOf(C.ACCENT); visibility = View.GONE }     // تطلع بس وهي تشغل
    private val catBtn = a.text("", 13f, C.TEXT2)
    // شريط الأزرار الموحد تحت الشاشة الصغيرة: تأخير/إيقاف/تقديم يسار، ومباشر + تكبير يمين (ظاهر دايما)
    private val bar = PlayerBar(a, live = true, autoHide = !a.tv).apply {
        onLive = { goLive() }
        onFullscreen = { current?.let { openFull(it) } }
    }
    private val searchBox = a.field(if (a.tv) "ابحث في كل القنوات…" else "ابحث في هذا التصنيف…").apply {
        layoutDirection = View.LAYOUT_DIRECTION_RTL; textDirection = View.TEXT_DIRECTION_FIRST_STRONG
        addTextChangedListener(object : android.text.TextWatcher {
            override fun afterTextChanged(s: android.text.Editable?) = applyFilter()
            override fun beforeTextChanged(s: CharSequence?, st: Int, c: Int, af: Int) {}
            override fun onTextChanged(s: CharSequence?, st: Int, b: Int, c: Int) {}
        })
    }
    private var inCat: List<Channel> = emptyList()
    private var player: ExoPlayer? = null
    private var all: List<Channel> = emptyList()
    private var visible: List<Channel> = emptyList()
    private var current: Channel? = null
    private var catId = ""
    private var triedTs = false
    private var digits = ""
    private var digitJob: Job? = null
    private var epgJob: Job? = null
    private val numBadge = a.text("", 30f, C.PRIMARY_TEXT, bold = true).apply {
        background = rounded(C.ACCENT, a.dpf(12f)); setPadding(a.dp(18), a.dp(6), a.dp(18), a.dp(6)); visibility = View.GONE
    }

    // ملاحظة: لازم تكون قبل init (كوتلن يهيئ الخصائص بالترتيب)
    private val root = FrameLayout(a)
    private lateinit var screenBox: FrameLayout
    private val phoneBar = LinearLayout(a)
    private val epgScroll by lazy { ScrollView(a).apply { addView(epgBox); isFocusable = false } }
    private var arrangedWide: Boolean? = null
    /** التلفزيون: لوحة التصنيفات (زجاج بثيم ليكود جلاس) — تنطوي كلها وأنت بالقنوات */
    private val catPane = FrameLayout(a)
    /** التلفزيون: سطر البحث (الحقل + زر المايك) */
    private val searchRow = LinearLayout(a).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL }
    private val micBtn = a.iconButton(R.drawable.ic_mic, "بحث بالصوت", 44) { voice() }
    // كبسولات فوق المعاينة (التلفزيون): شعار القناة واسمها، والوقت + مباشر
    private val capLogo = android.widget.ImageView(a).apply { scaleType = android.widget.ImageView.ScaleType.FIT_CENTER }
    private val capName = a.text("", 12f, 0xFFFFFFFF.toInt(), bold = true).apply { maxLines = 1; ellipsize = android.text.TextUtils.TruncateAt.END; textDirection = View.TEXT_DIRECTION_FIRST_STRONG }
    private val capTime = a.text("", 12f, 0xFFFFFFFF.toInt())
    private val capL = LinearLayout(a)
    private val capR = LinearLayout(a)
    // التلفزيون: الشاشة الصغيرة وما فيه بث — معلومات القناة اللي واقف عليها (بدل شاشة سودا كأنها معلقة)
    private val idleLogo = android.widget.ImageView(a).apply { scaleType = android.widget.ImageView.ScaleType.FIT_CENTER }
    private val idleName = a.text("", 14f, 0xFFFFFFFF.toInt(), bold = true).apply { gravity = Gravity.CENTER; maxLines = 1; ellipsize = android.text.TextUtils.TruncateAt.END; textDirection = View.TEXT_DIRECTION_FIRST_STRONG }
    private val idleNow = a.text("", 11.5f, C.MUTED).apply { gravity = Gravity.CENTER; maxLines = 1; ellipsize = android.text.TextUtils.TruncateAt.END }
    private val idleBar = ProgressBar(a, null, android.R.attr.progressBarStyleHorizontal).apply {
        max = 1000; progressTintList = ColorStateList.valueOf(C.ACCENT); progressBackgroundTintList = ColorStateList.valueOf(0x26FFFFFF)
        layoutDirection = View.LAYOUT_DIRECTION_LTR
    }
    private val idleBox = LinearLayout(a)
    // وهي تتصل: شعار القناة واسمها و"جار الاتصال…" (الدائرة بالنص بينهم)
    private val connLogo = android.widget.ImageView(a).apply { scaleType = android.widget.ImageView.ScaleType.FIT_CENTER }
    private val connName = a.text("", 13f, 0xFFFFFFFF.toInt(), bold = true).apply { gravity = Gravity.CENTER; maxLines = 1; ellipsize = android.text.TextUtils.TruncateAt.END }
    private val connBox = FrameLayout(a)
    private var connecting = false
    /** التلفزيون: بحث التصنيفات (فوقها) */
    private val catSearch = a.field("ابحث في التصنيفات…").apply {
        layoutDirection = View.LAYOUT_DIRECTION_RTL; textDirection = View.TEXT_DIRECTION_FIRST_STRONG
        addTextChangedListener(object : android.text.TextWatcher {
            override fun afterTextChanged(s: android.text.Editable?) = filterCats()
            override fun beforeTextChanged(s: CharSequence?, st: Int, c: Int, af: Int) {}
            override fun onTextChanged(s: CharSequence?, st: Int, b: Int, c: Int) {}
        })
    }
    private var allCats: List<Category> = emptyList()
    /** معاينة تلقائية: القناة اللي واقف عليها تشتغل بعد لحظة */
    private var autoRun: Runnable? = null
    /** كل دقيقة: شريط البرنامج والوقت المتبقي بكل قناة + الوقت فوق المعاينة */
    private val minuteTick = object : Runnable {
        override fun run() {
            if (chList.isAttachedToWindow) chAdapter.notifyItemRangeChanged(0, chAdapter.itemCount, "epg")
            capTime.text = "${hhmm(System.currentTimeMillis() / 1000)}  ·  مباشر"
            root.removeCallbacks(this)
            root.postDelayed(this, 60_000L - System.currentTimeMillis() % 60_000L + 300)
        }
    }

    // التلفزيون: التصنيفات المطوية (لازم قبل init لأن arrange ينادى منه)
    private var tvRow: LinearLayout? = null
    private var catsFolded = false
    /** فوق القنوات لما التصنيفات مطوية: التصنيف الحالي + كيف ترجع لها */
    private val catHint = a.text("", 13f, C.MUTED).apply { setPadding(a.dp(4), 0, a.dp(4), 0) }

    // ---------- الجوال عمودي (أسلوب Apple TV) ----------
    // القائمة نفسها فيها رأس فوق القنوات: «تصفح» (تشاهد الآن + التصنيفات + مفضلتك) أو «صفحة القناة» (القناة + الآن + الدليل)
    private val headHolder = FrameLayout(a)
    private val headAdapter = object : RecyclerView.Adapter<RecyclerView.ViewHolder>() {
        override fun getItemCount() = 1
        override fun getItemViewType(position: Int) = 0x11EAD
        override fun onCreateViewHolder(parent: ViewGroup, viewType: Int): RecyclerView.ViewHolder {
            (headHolder.parent as? ViewGroup)?.removeView(headHolder)
            headHolder.layoutParams = RecyclerView.LayoutParams(MATCH, WRAP)
            return object : RecyclerView.ViewHolder(headHolder) {}
        }
        override fun onBindViewHolder(holder: RecyclerView.ViewHolder, position: Int) {}
    }
    private val concat = androidx.recyclerview.widget.ConcatAdapter(headAdapter, chAdapter)
    private var concatHasList = true
    private val browseHead = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL }
    private val chanHead = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL }
    private val searchSlot = FrameLayout(a)
    private val catSlot = FrameLayout(a)
    /** الجوال عمودي: التصنيفات تثبت فوق وأنت تمرر القنوات (تنتقل لهالشريط لما يطلع مكانها برا الشاشة) */
    private val pinBar = FrameLayout(a).apply { setBackgroundColor(C.BG); visibility = View.GONE; elevation = a.dpf(2f) }
    private var pinWatch = false

    private fun updatePin() {
        if (a.tv || !portrait() || chanMode() || catSlot.parent == null || catSlot.visibility != View.VISIBLE) { unpin(); return }
        val lm = chList.layoutManager as? LinearLayoutManager ?: return
        val past = if (!catSlot.isAttachedToWindow) lm.findFirstVisibleItemPosition() > 0
        else {
            val s1 = IntArray(2); val s2 = IntArray(2)
            catSlot.getLocationOnScreen(s1); chList.getLocationOnScreen(s2)
            s1[1] < s2[1]          // مكانها الأصلي طلع فوق حافة القائمة
        }
        if (past) pin() else unpin()
    }

    private fun pin() {
        if (catList.parent === pinBar) return
        catSlot.minimumHeight = maxOf(catSlot.height, a.dp(38))
        (catList.parent as? ViewGroup)?.removeView(catList)
        pinBar.addView(catList, FrameLayout.LayoutParams(MATCH, a.dp(38)).apply { topMargin = a.dp(6); bottomMargin = a.dp(8) })
        pinBar.visibility = View.VISIBLE
    }

    private fun unpin() {
        if (catList.parent !== pinBar) { pinBar.visibility = View.GONE; return }
        pinBar.removeView(catList)
        catSlot.addView(catList, FrameLayout.LayoutParams(MATCH, a.dp(38)))
        pinBar.visibility = View.GONE
    }
    private val nowCardBox = FrameLayout(a)
    /** الجوال (أسلوب Apple Music): الصفحة الأولى = الأخيرة والمفضلة دوائر + التصنيفات مربعات — تختار تصنيف = قنواته */
    private var browseHome = true
    private val circlesBox = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL }
    private val gridBox = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL }
    private val backToCats = a.text("‹ التصنيفات", 15f, C.MUTED).apply {
        setPadding(a.dp(8), a.dp(6), a.dp(8), a.dp(6)); isClickable = true; isFocusable = true
        setOnClickListener { browseHome = true; applyFilter(); chList.scrollToPosition(0) }
    }
    private val favHeader = LinearLayout(a)
    private val favRv = RecyclerView(a)
    private val favAdapter = LiveFavAdapter(a) { preview(it) }
    private val listTitle = a.text("", 20f, C.TEXT, bold = true)
    private var listHead: View? = null
    private val listCount = a.text("", 13f, C.MUTED)
    // صفحة القناة
    private val hLogo = android.widget.ImageView(a).apply { scaleType = android.widget.ImageView.ScaleType.FIT_CENTER }
    private val hName = a.text("", 19f, C.TEXT, bold = true, lines = 2).apply { textDirection = View.TEXT_DIRECTION_FIRST_STRONG }
    private val hSub = a.text("", 13f, C.MUTED)
    private val hFav = android.widget.ImageView(a)
    private val hMore = android.widget.ImageView(a)
    private val nowBox = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL }
    private val nowTime = a.text("", 12f, C.MUTED)
    private val nowTitle = a.text("", 16f, C.TEXT, bold = true, lines = 2).apply { textDirection = View.TEXT_DIRECTION_FIRST_STRONG }
    private val nowLeft = a.text("", 12f, C.MUTED)
    private val nowBar = ProgressBar(a, null, android.R.attr.progressBarStyleHorizontal).apply {
        max = 1000; progressTintList = ColorStateList.valueOf(C.LIVE); progressBackgroundTintList = ColorStateList.valueOf(C.SURFACE3)
        layoutDirection = View.LAYOUT_DIRECTION_LTR
    }
    private val nowRow = LinearLayout(a)
    private val noGuide = LinearLayout(a)
    private val seg = LinearLayout(a)
    private val segGuide = a.text("دليل البرامج", 14f, C.TEXT, bold = true)
    private val segChans = a.text("القنوات", 14f, C.MUTED)
    private val guideBox = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL }
    /** صفحة القناة: الدليل (true) أو قنوات التصنيف */
    private var guideTab = true

    init {
        if (a.tv) root.viewTreeObserver.addOnGlobalFocusChangeListener { _, nv -> onTvFocus(nv) }
        Epg.onWarm["live"] = { if (chList.isAttachedToWindow) chAdapter.notifyItemRangeChanged(0, chAdapter.itemCount, "epg") }
        catList.layoutManager = SmoothLM(a, if (a.tv) LinearLayoutManager.VERTICAL else LinearLayoutManager.HORIZONTAL)
        catList.adapter = catAdapter
        catList.itemAnimator = null          // تحديث الكبسولات بدون حركة تبديل (كانت تضيع التحديد)
        catSide.layoutManager = SmoothLM(a)
        catSide.adapter = catSideAdapter
        catSide.setHasFixedSize(true)
        chList.layoutManager = SmoothLM(a)
        chList.adapter = chAdapter
        chList.setHasFixedSize(true)
        chList.setItemViewCacheSize(20)
        playerView.useController = false
        playerView.resizeMode = AspectRatioFrameLayout.RESIZE_MODE_FIT
        playerView.setBackgroundColor(0xFF000000.toInt())
        playerView.setShutterBackgroundColor(0xFF000000.toInt())
        playerView.setKeepContentOnPlayerReset(true)          // تغيير القناة: آخر صورة تبقى لين تجي الجديدة (بدل شاشة سودا)
        playerView.isFocusable = false

        val screen = DragDownFrame(a).apply {
            background = rounded(0xFF000000.toInt(), a.dpf(12f)); clipToOutline = true
            // الجوال عمودي: اسحب الشاشة لتحت = القناة تكمل في المشغل الصغير والقنوات تاخذ المكان كله
            canDrag = { !a.tv && !a.landscape && current != null && player != null }
            // نفس حركة الأفلام: الشاشة تصغر مع إصبعك لمكان النافذة العائمة بالضبط
            onDrag = { dy, ended -> liveDrag(dy, ended) }
            // اسحب لفوق = الشاشة تكبر وتلف مع إصبعك، وتتركها بعد الحد = ملء الشاشة
            canDragUp = { !a.tv && !a.landscape && current != null && player != null }
            onDragUp = { up, ended -> liveFsDrag(up, ended) }
        }
        screen.addView(playerView, FrameLayout.LayoutParams(MATCH, MATCH))
        screen.addView(bar, FrameLayout.LayoutParams(MATCH, MATCH))
        screen.addView(loading, FrameLayout.LayoutParams(a.dp(36), a.dp(36), Gravity.CENTER))
        screen.addView(status, FrameLayout.LayoutParams(MATCH, WRAP, Gravity.CENTER).apply { setMargins(a.dp(16), 0, a.dp(16), 0) })

        screenBox = screen
        if (a.tv) {
            // التلفزيون: المشغل نفسه يتحدد (يسار من القنوات) — إطار رمادي فاتح ويكبر شوي، و OK = ملء الشاشة
            screen.isFocusable = true
            screen.isClickable = true
            screen.setTag(R.id.own_focus_anim, true)
            screen.foreground = android.graphics.drawable.StateListDrawable().apply {
                setEnterFadeDuration(120); setExitFadeDuration(100)
                addState(intArrayOf(android.R.attr.state_focused), rounded(0x00000000, a.dpf(12f), if (a.apple) 0xFFFFFFFF.toInt() else C.FOCUS, a.dp(3)))
                addState(intArrayOf(), rounded(0x00000000, a.dpf(12f)))
            }
            screen.setOnFocusChangeListener { v, has ->
                // بدون تكبير: تغيير حجم شاشة الفيديو وهي شغالة يجمد الصورة على بعض الشاشات (الإطار يكفي)
                if (has) bar.poke()
            }
            screen.setOnClickListener { current?.let { openFull(it) } }
            // كبسولات زجاج فوق المعاينة: الشعار والاسم (البداية)، والوقت + مباشر (النهاية)
            fun capsule(l: LinearLayout) = l.apply {
                orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL
                background = rounded(0x8C0F1116.toInt(), a.dpf(14f), 0x2EFFFFFF, a.dp(1))
                setPadding(a.dp(8), a.dp(3), a.dp(10), a.dp(3)); visibility = View.GONE
            }
            capsule(capL).apply {
                addView(capLogo, lp(a.dp(24), a.dp(16)).apply { marginEnd = a.dp(6) })
                addView(capName, lp(WRAP, WRAP))
            }
            capsule(capR).addView(capTime)
            screen.addView(capL, FrameLayout.LayoutParams(WRAP, WRAP, Gravity.TOP or Gravity.START).apply { setMargins(a.dp(10), a.dp(10), a.dp(10), 0) })
            screen.addView(capR, FrameLayout.LayoutParams(WRAP, WRAP, Gravity.TOP or Gravity.END).apply { setMargins(a.dp(10), a.dp(10), a.dp(10), 0) })
            capName.maxWidth = a.dp(150)
            fun glow() = android.graphics.drawable.GradientDrawable().apply {
                gradientType = android.graphics.drawable.GradientDrawable.RADIAL_GRADIENT
                colors = intArrayOf(0xFF2A3350.toInt(), 0xFF0B0D12.toInt()); gradientRadius = a.dp(220).toFloat()
            }
            fun logoBox(img: android.widget.ImageView) = FrameLayout(a).apply {
                background = rounded(0x14FFFFFF, a.dpf(10f))
                addView(img, FrameLayout.LayoutParams(MATCH, MATCH).apply { setMargins(a.dp(6), a.dp(6), a.dp(6), a.dp(6)) })
            }
            // ما فيه بث: معلومات القناة اللي واقف عليها
            idleBox.apply {
                orientation = LinearLayout.VERTICAL; gravity = Gravity.CENTER; background = glow(); visibility = View.GONE
                setPadding(a.dp(16), 0, a.dp(16), 0)
                addView(logoBox(idleLogo), lp(a.dp(72), a.dp(48)).apply { bottomMargin = a.dp(8) })
                addView(idleName, lp(MATCH, WRAP))
                addView(idleNow, lp(MATCH, WRAP).apply { topMargin = a.dp(2) })
                addView(idleBar, lp(a.dp(150), a.dp(3)).apply { topMargin = a.dp(8) })
                addView(a.text("OK للتشغيل", 11f, C.MUTED).apply { gravity = Gravity.CENTER }, lp(WRAP, WRAP).apply { topMargin = a.dp(8) })
            }
            // تتصل: الشعار فوق الدائرة، والاسم و"جار الاتصال…" تحتها
            connBox.apply {
                background = glow(); visibility = View.GONE
                addView(logoBox(connLogo), FrameLayout.LayoutParams(a.dp(64), a.dp(42), Gravity.CENTER).apply { bottomMargin = a.dp(56) })
                val col = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL; gravity = Gravity.CENTER_HORIZONTAL }
                col.addView(connName, lp(WRAP, WRAP))
                col.addView(a.text("جار الاتصال…", 11f, C.MUTED), lp(WRAP, WRAP).apply { topMargin = a.dp(2) })
                addView(col, FrameLayout.LayoutParams(WRAP, WRAP, Gravity.CENTER).apply { topMargin = a.dp(58) })
            }
            screen.addView(idleBox, 1, FrameLayout.LayoutParams(MATCH, MATCH))
            screen.addView(connBox, 2, FrameLayout.LayoutParams(MATCH, MATCH))
        }
        // سطر الجوال: "القنوات" + زر التصنيف (يفتح قائمة) + بحث داخل القسم
        phoneBar.apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL; setPadding(a.dp(12), a.dp(8), a.dp(8), a.dp(4)) }
        phoneBar.addView(a.text("القنوات", 17f, C.TEXT, bold = true), lp(WRAP, WRAP))
        phoneBar.addView(View(a), lp(0, 1, 1f))
        catBtn.apply {
            background = a.focusBg(normal = C.SURFACE2, radius = 9)
            setPadding(a.dp(12), a.dp(7), a.dp(12), a.dp(7))
            isFocusable = true; isClickable = true
            setOnClickListener { pickCategory() }
        }
        phoneBar.addView(catBtn, lp(WRAP, WRAP).apply { marginEnd = a.dp(6) })
        phoneBar.addView(a.iconButton(R.drawable.ic_search, "بحث في القنوات", 48) { toggleSearch() })
        searchBox.visibility = View.GONE
        if (a.tv) {
            // التلفزيون: البحث ظاهر دايما فوق القنوات. التحديد عليه ما يفتح الكيبورد — OK يفتحه
            searchBox.visibility = View.VISIBLE
            searchBox.showSoftInputOnFocus = false
            searchBox.setOnClickListener { v ->
                (a.getSystemService(android.content.Context.INPUT_METHOD_SERVICE) as android.view.inputmethod.InputMethodManager)
                    .showSoftInput(v, android.view.inputmethod.InputMethodManager.SHOW_FORCED)
            }
            dimSearch(searchBox); dimSearch(catSearch)
            catSearch.showSoftInputOnFocus = false
            catSearch.setOnClickListener { v ->
                (a.getSystemService(android.content.Context.INPUT_METHOD_SERVICE) as android.view.inputmethod.InputMethodManager)
                    .showSoftInput(v, android.view.inputmethod.InputMethodManager.SHOW_FORCED)
            }
            catSearch.setOnEditorActionListener { _, _, _ ->
                (a.getSystemService(android.content.Context.INPUT_METHOD_SERVICE) as android.view.inputmethod.InputMethodManager)
                    .hideSoftInputFromWindow(catSearch.windowToken, 0)
                catList.post { if (catAdapter.items.isNotEmpty()) focusAt(catList, 0) }
                true
            }
            searchBox.setOnEditorActionListener { _, _, _ ->
                (a.getSystemService(android.content.Context.INPUT_METHOD_SERVICE) as android.view.inputmethod.InputMethodManager)
                    .hideSoftInputFromWindow(searchBox.windowToken, 0)
                chList.post { if (visible.isNotEmpty()) focusAt(chList, 0) }
                true
            }
        }
        if (!a.tv) buildPhoneHeads()
        arrange()
        view = root
        load()
    }


    /**
     * ترتيب الشاشة حسب الاتجاه:
     * - عمودي (جوال): الشاشة فوق والقنوات تحت.
     * - أفقي (جوال) والتلفزيون: عمودين — القنوات بجنب، والشاشة والدليل بجنب (القنوات تبقى ظاهرة دايما).
     */
    // ---------- التلفزيون: التصنيفات تنطوي وأنت بالقنوات (عمودين بدل ثلاثة — المعاينة تكبر) ----------

    private fun foldCats(fold: Boolean) {
        val row = tvRow ?: return
        if (fold == catsFolded || catPane.parent !== row) return
        catsFolded = fold
        android.transition.TransitionManager.beginDelayedTransition(row, android.transition.ChangeBounds().apply {
            duration = 260; interpolator = android.view.animation.PathInterpolator(0.2f, 0f, 0f, 1f)
        })
        catPane.visibility = if (fold) View.GONE else View.VISIBLE
        val name = catAdapter.items.firstOrNull { it.id == catId }?.name ?: ""
        catHint.text = "التصنيف: $name  ·  ${if (row.layoutDirection == View.LAYOUT_DIRECTION_RTL) "يمين" else "يسار"} للتصنيفات"
        catHint.visibility = if (fold) View.VISIBLE else View.GONE
    }

    /** التحديد انتقل: للقنوات = تنطوي التصنيفات، للتصنيفات = ترجع */
    private fun onTvFocus(nv: View?) {
        if (nv == null || tvRow == null) return
        if (isIn(chList, nv)) foldCats(true) else if (isIn(catList, nv)) foldCats(false)
        // ما فيه بث: الشاشة تعرض القناة اللي واقف عليها
        if (player == null && nv.parent === chList) visible.getOrNull(chList.getChildAdapterPosition(nv))?.let { showIdle(it) }
        // معاينة تلقائية (من الإعدادات): وقفت على قناة لحظة = تشتغل بالمعاينة
        autoRun?.let { root.removeCallbacks(it) }; autoRun = null
        if (!Store.liveAutoPreview || nv.parent !== chList) return
        val pos = chList.getChildAdapterPosition(nv)
        val ch = visible.getOrNull(pos) ?: return
        if (ch.id == current?.id) return
        autoRun = Runnable { if (nv.isFocused && current?.id != ch.id) preview(ch) }.also { root.postDelayed(it, 900) }
    }
    private fun isIn(parent: View, v: View): Boolean {
        var p: View? = v
        while (p != null) { if (p === parent) return true; p = p.parent as? View }
        return false
    }

    private fun arrange() {
        val wide = a.tv || a.landscape
        if (arrangedWide == wide) return
        arrangedWide = wide
        listOf<View>(catList, catSide, chList, screenBox, title, nowText, phoneBar, searchBox, epgScroll, numBadge, catPane, searchRow).forEach { (it.parent as? ViewGroup)?.removeView(it) }
        root.removeAllViews()
        tvRow = null; catsFolded = false; catPane.visibility = View.VISIBLE; catHint.visibility = View.GONE
        (catHint.parent as? ViewGroup)?.removeView(catHint)
        if (a.tv || wide) { if (chList.adapter !== chAdapter) chList.adapter = chAdapter }
        if (a.tv) arrangeTv()
        else if (wide) {
            val row = LinearLayout(a).apply {
                orientation = LinearLayout.HORIZONTAL
                setPadding(a.dp(12), a.dp(6), a.dp(12), a.dp(8))
            }
            row.addView(catSide, lp(0, MATCH, 0.62f).apply { marginEnd = a.dp(8) })      // التصنيفات جنب القنوات
            val mid = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL }
            catBtn.visibility = View.GONE          // التصنيفات ظاهرة بالقائمة الجانبية
            phoneBar.setPadding(a.dp(4), a.dp(2), a.dp(4), a.dp(4))
            mid.addView(phoneBar)
            mid.addView(searchBox, lp(MATCH, WRAP).apply { setMargins(a.dp(4), 0, a.dp(4), a.dp(6)) })
            mid.addView(chList, lp(MATCH, 0, 1f))
            row.addView(mid, lp(0, MATCH, 1f).apply { marginEnd = a.dp(12) })
            val right = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL }
            right.addView(screenBox, lp(MATCH, a.dp(120)))
            right.addView(title.apply { setPadding(a.dp(2), a.dp(10), 0, a.dp(2)); textDirection = View.TEXT_DIRECTION_FIRST_STRONG })
            right.addView(nowText.apply { setPadding(a.dp(2), 0, 0, 0) })
            row.addView(right, lp(0, MATCH, 1.15f))
            root.addView(row)
            fit169(right, 0)
        } else {
            // الجوال عمودي (أسلوب Apple TV): الشاشة فوق بس وقناة شغالة (صفحة القناة)، وتحتها قائمة وحدة برأسها
            val colm = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL }
            val w = minOf(a.resources.displayMetrics.widthPixels, a.resources.displayMetrics.heightPixels)
            colm.addView(screenBox, lp(MATCH, w * 9 / 16))
            screenBox.visibility = if (current != null && player != null && !MiniDock.live) View.VISIBLE else View.GONE
            searchSlot.addView(searchBox, FrameLayout.LayoutParams(MATCH, WRAP).apply { setMargins(a.dp(16), a.dp(2), a.dp(16), a.dp(8)) })
            catSlot.addView(catList, FrameLayout.LayoutParams(MATCH, a.dp(38)))
            chList.adapter = concat
            // القائمة وفوقها شريط التصنيفات الثابت (يطلع لما تمرر)
            val listBox = FrameLayout(a)
            (pinBar.parent as? ViewGroup)?.removeView(pinBar)
            pinBar.removeAllViews(); pinBar.visibility = View.GONE
            listBox.addView(chList, FrameLayout.LayoutParams(MATCH, MATCH))
            listBox.addView(pinBar, FrameLayout.LayoutParams(MATCH, WRAP, Gravity.TOP))
            colm.addView(listBox, lp(MATCH, 0, 1f))
            if (!pinWatch) {
                pinWatch = true
                chList.addOnScrollListener(object : RecyclerView.OnScrollListener() {
                    override fun onScrolled(rv: RecyclerView, dx: Int, dy: Int) { updatePin() }
                })
            }
            root.addView(colm)
            refreshHead()
        }
        root.addView(numBadge, FrameLayout.LayoutParams(WRAP, WRAP, Gravity.TOP or Gravity.CENTER_HORIZONTAL).apply { topMargin = a.dp(24) })
    }

    /** الشاشة 16:9 حسب عرض العمود (ونخلي [keep] بكسل تحتها للمعلومات) */
    private fun fit169(col: View, keep: Int) {
        col.addOnLayoutChangeListener { v, l, t, r, b, _, _, _, _ ->
            var h = (r - l) * 9 / 16
            if (keep > 0) h = minOf(h, (b - t) - keep)
            val p = screenBox.layoutParams as? LinearLayout.LayoutParams ?: return@addOnLayoutChangeListener
            if (h > 0 && p.height != h) { p.height = h; v.post { screenBox.layoutParams = p } }
        }
    }

    /** لوحة زجاج (ليكود جلاس) — بالثيم الكلاسيكي بدون خلفية. القائمة داخلها تنقص على حدودها مع هامش للتحديد */
    private fun pane(v: ViewGroup, r: Float, pad: Int = 8) {
        if (!Glass.on) return
        v.background = Glass.Pane(v, a.dpf(r), dark = true, soft = true)          // حواف خفيفة
        v.setPadding(a.dp(pad), a.dp(pad), a.dp(pad), a.dp(pad))
        val rad = a.dpf(r)
        v.outlineProvider = object : android.view.ViewOutlineProvider() {
            override fun getOutline(o: View, out: android.graphics.Outline) { out.setRoundRect(0, 0, o.width, o.height, rad) }
        }
        v.clipToOutline = true
    }

    /**
     * التلفزيون: ثلاث لوحات — [التصنيفات] [البحث + القنوات] [المعاينة + الآن + برامج اليوم].
     * التصنيفات تنطوي وأنت بالقنوات (المعاينة تكبر)، وترجع بالسهم باتجاهها.
     */
    private fun arrangeTv() {
        val row = LinearLayout(a).apply {
            orientation = LinearLayout.HORIZONTAL
            // (الهوامش الآمنة للتلفزيون موجودة أصلا على كل الصفحات — MainActivity.content)
            // فوق: مكان للساعة (MainActivity.clock)
            setPadding(a.dp(12), a.dp(22), a.dp(12), a.dp(8))
        }
        tvRow = row
        for (l in listOf(catList, chList)) { l.setTag(R.id.keep_clip, true); l.clipToPadding = true; l.setPadding(a.dp(4), a.dp(4), a.dp(4), a.dp(4)) }
        // التصنيفات
        catPane.removeAllViews()
        (catSearch.parent as? ViewGroup)?.removeView(catSearch)
        val catCol = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL }
        catCol.addView(catSearch, lp(MATCH, WRAP).apply { setMargins(a.dp(2), a.dp(2), a.dp(2), a.dp(6)) })
        catCol.addView(catList, lp(MATCH, 0, 1f))
        catPane.addView(catCol, FrameLayout.LayoutParams(MATCH, MATCH))
        pane(catPane, 24f, 6)
        row.addView(catPane, lp(a.dp(200), MATCH).apply { marginEnd = a.dp(12) })
        // البحث + القنوات
        val mid = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL }
        pane(mid, 24f, 8)
        mid.addView(catHint.apply { visibility = View.GONE }, lp(MATCH, WRAP).apply { setMargins(a.dp(4), a.dp(2), a.dp(4), a.dp(6)) })
        searchRow.removeAllViews()
        searchRow.addView(searchBox.apply { visibility = View.VISIBLE }, lp(0, WRAP, 1f))
        searchRow.addView(micBtn, lp(a.dp(44), a.dp(44)).apply { marginStart = a.dp(6) })
        mid.addView(searchRow, lp(MATCH, WRAP).apply { setMargins(a.dp(4), a.dp(2), a.dp(4), a.dp(6)) })
        mid.addView(chList, lp(MATCH, 0, 1f))
        row.addView(mid, lp(0, MATCH, 1.1f).apply { marginEnd = a.dp(12) })
        // المعاينة + المعلومات + الدليل
        val right = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL }
        right.addView(screenBox, lp(MATCH, a.dp(120)))
        // (اسم القناة والبرنامج الحالي فوق المعاينة أصلا — تحتها برامج اليوم بس)
        val guide = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL }
        pane(guide, 22f, 12)
        guide.addView(a.text("برامج اليوم", 12.5f, C.MUTED, bold = true).apply { setPadding(a.dp(2), 0, 0, a.dp(6)) })
        // القائمة تنقص على حدودها (كانت البرامج تطلع فوق عنوان "برامج اليوم" وهي تتمرر)
        epgScroll.setTag(R.id.keep_clip, true); epgScroll.clipToPadding = true; epgScroll.clipChildren = true
        epgScroll.isVerticalScrollBarEnabled = false
        guide.addView(epgScroll, lp(MATCH, 0, 1f))
        right.addView(guide, lp(MATCH, 0, 1f).apply { topMargin = a.dp(10) })
        row.addView(right, lp(0, MATCH, 1.4f))
        root.addView(row)
        fit169(right, a.dp(110))
    }

    override fun onConfig() {
        arrange()
        current?.let { ch -> chList.post { visible.indexOfFirst { it.id == ch.id }.takeIf { it >= 0 }?.let { chList.scrollToPosition(chPos(it)) } } }
    }

    override fun onBack(): Boolean {
        if (a.tv) {
            // التلفزيون: فيه بحث مكتوب = رجوع يمسحه ويرجعك للقنوات
            if (!searchBox.text.isNullOrEmpty()) { searchBox.setText(""); focusChannels(); return true }
            if (!catSearch.text.isNullOrEmpty()) { catSearch.setText(""); focusCategories(); return true }
            return false
        }
        if (searchBox.visibility == View.VISIBLE) { toggleSearch(); return true }
        // صفحة القناة (الجوال): رجوع = القناة تكمل بالمشغل الصغير وترجع لصفحة المباشر
        if (chanMode()) {
            val p = player
            if (p != null && p.playbackState != Player.STATE_IDLE) dockIfPlaying()
            if (chanMode()) { stopPlayer(); current = null; chAdapter.playingId = ""; showPreview(false) }
            return true
        }
        return false
    }

    // ---------- الجوال عمودي (أسلوب Apple TV): رأس التصفح وصفحة القناة ----------

    private fun portrait() = !a.tv && !a.landscape
    /** صفحة القناة: الشاشة ظاهرة فوق وفيها قناة */
    private fun chanMode() = portrait() && current != null && ::screenBox.isInitialized && screenBox.visibility == View.VISIBLE
    /** مكان القناة بالقائمة (الجوال عمودي: فيه رأس قبل القنوات) */
    private fun chPos(i: Int) = i + if (chList.adapter === concat && concatHasList) 1 else 0

    private fun favChannels(): List<Channel> { val m = all.associateBy { it.id }; return Store.favs("live").mapNotNull { m[it] } }

    /** القلب تغير (من سطر أو من القائمة): العدد والمفضلة فوق */
    private fun favChanged() {
        updateCounts()
        if (catId == Live.FAV) selectCategory(Live.FAV)
    }

    private fun circleBtn(img: android.widget.ImageView, res: Int, desc: String, click: (View) -> Unit) = FrameLayout(a).apply {
        background = a.focusBg(normal = C.SURFACE2, radius = 23)
        isClickable = true; isFocusable = true; contentDescription = desc
        img.setImageResource(res); img.imageTintList = ColorStateList.valueOf(C.TEXT)
        (img.parent as? ViewGroup)?.removeView(img)
        addView(img, FrameLayout.LayoutParams(a.dp(21), a.dp(21), Gravity.CENTER))
        setOnClickListener { click(it) }
        pressScale(0.9f)
    }

    private fun buildPhoneHeads() {
        // ----- التصفح -----
        val titleRow = LinearLayout(a).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL; setPadding(a.dp(16), a.dp(10), a.dp(8), a.dp(6)) }
        titleRow.addView(a.text("المباشر", 30f, C.TEXT, bold = true), lp(0, WRAP, 1f))
        titleRow.addView(a.iconButton(R.drawable.ic_search, "بحث في القنوات", 48) { toggleSearch() })
        browseHead.addView(titleRow)
        browseHead.addView(searchSlot, lp(MATCH, WRAP))
        browseHead.addView(nowCardBox, lp(MATCH, WRAP).apply { setMargins(a.dp(16), a.dp(4), a.dp(16), a.dp(18)) })
        catList.setPadding(a.dp(16), 0, a.dp(16), 0); catList.clipToPadding = false
        catList.horizontalInVertical()
        browseHead.addView(circlesBox, lp(MATCH, WRAP))
        browseHead.addView(gridBox, lp(MATCH, WRAP))
        browseHead.addView(catSlot, lp(MATCH, WRAP))
        favHeader.apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL; setPadding(a.dp(16), a.dp(22), a.dp(16), a.dp(10)) }
        favHeader.addView(a.text("مفضلتك", 20f, C.TEXT, bold = true), lp(0, WRAP, 1f))
        favHeader.addView(a.text("الكل", 15f, C.MUTED).apply {
            setPadding(a.dp(8), a.dp(6), a.dp(8), a.dp(6)); isClickable = true; background = a.focusBg(radius = 8)
            setOnClickListener { selectCategory(Live.FAV) }
        })
        browseHead.addView(favHeader)
        favRv.layoutManager = SmoothLM(a, LinearLayoutManager.HORIZONTAL)
        favRv.adapter = favAdapter
        favRv.setPadding(a.dp(16), 0, a.dp(16), 0); favRv.clipToPadding = false
        favRv.horizontalInVertical()
        browseHead.addView(favRv, lp(MATCH, WRAP))
        val listHead = LinearLayout(a).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.BOTTOM; setPadding(a.dp(16), a.dp(24), a.dp(16), a.dp(6)) }
        listHead.addView(listTitle, lp(0, WRAP, 1f))
        listHead.addView(listCount)
        listHead.addView(backToCats, lp(WRAP, WRAP).apply { marginStart = a.dp(8) })
        this.listHead = listHead
        browseHead.addView(listHead)

        // ----- صفحة القناة -----
        val pad = a.dp(16)
        val top = LinearLayout(a).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL; setPadding(pad, a.dp(16), pad, 0) }
        val tile = FrameLayout(a).apply { background = rounded(C.SURFACE2, a.dpf(14f)) }
        tile.addView(hLogo, FrameLayout.LayoutParams(MATCH, MATCH).apply { setMargins(a.dp(9), a.dp(9), a.dp(9), a.dp(9)) })
        top.addView(tile, lp(a.dp(64), a.dp(64)).apply { marginEnd = a.dp(12) })
        val names = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL }
        names.addView(hName); names.addView(hSub.apply { setPadding(0, a.dp(2), 0, 0) })
        top.addView(names, lp(0, WRAP, 1f))
        top.addView(circleBtn(hFav, R.drawable.ic_heart, "المفضلة") {
            val ch = current ?: return@circleBtn
            Store.toggleFav("live", ch.id); it.performHapticFeedback(android.view.HapticFeedbackConstants.CONTEXT_CLICK)
            chAdapter.notifyDataSetChanged(); favChanged()
        }, lp(a.dp(46), a.dp(46)).apply { marginStart = a.dp(8) })
        top.addView(circleBtn(hMore, R.drawable.ic_more, "المزيد") { v -> current?.let { channelMenu(it, v) } },
            lp(a.dp(46), a.dp(46)).apply { marginStart = a.dp(8) })
        chanHead.addView(top)

        // الآن
        nowBox.background = rounded(C.SURFACE, a.dpf(16f))
        nowBox.setPadding(a.dp(14), a.dp(12), a.dp(14), a.dp(14))
        val nowTop = LinearLayout(a).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL }
        nowTop.addView(a.text("الآن", 12f, C.LIVE, bold = true), lp(0, WRAP, 1f))
        nowTop.addView(nowTime)
        nowBox.addView(nowTop)
        nowBox.addView(nowTitle, lp(MATCH, WRAP).apply { topMargin = a.dp(4) })
        nowRow.apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL }
        nowRow.addView(nowBar, lp(0, a.dp(4), 1f).apply { marginEnd = a.dp(10) })
        nowRow.addView(nowLeft)
        nowBox.addView(nowRow, lp(MATCH, WRAP).apply { topMargin = a.dp(10) })
        chanHead.addView(nowBox, lp(MATCH, WRAP).apply { setMargins(pad, a.dp(16), pad, 0) })
        noGuide.apply {
            orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL
            background = rounded(C.SURFACE, a.dpf(16f)); setPadding(a.dp(14), a.dp(6), a.dp(6), a.dp(6))
            addView(a.text("لا يتوفر دليل برامج لهذه القناة", 14f, C.MUTED, lines = 2), lp(0, WRAP, 1f))
            addView(a.text("ربط", 14f, C.TEXT, bold = true).apply {
                setPadding(a.dp(12), a.dp(10), a.dp(12), a.dp(10)); isClickable = true; background = a.focusBg(radius = 10)
                setOnClickListener { current?.let { ch -> remapDialog(a, ch) { chAdapter.notifyDataSetChanged(); showEpg(ch) } } }
            })
        }
        chanHead.addView(noGuide, lp(MATCH, WRAP).apply { setMargins(pad, a.dp(16), pad, 0) })

        // التبويب: الدليل / قنوات التصنيف
        seg.apply { orientation = LinearLayout.HORIZONTAL; background = rounded(C.SURFACE, a.dpf(22f)); setPadding(a.dp(3), a.dp(3), a.dp(3), a.dp(3)) }
        for ((t, g) in listOf(segGuide to true, segChans to false)) {
            t.gravity = Gravity.CENTER; t.isClickable = true
            t.setOnClickListener { if (guideTab != g) { guideTab = g; refreshHead(); if (!g) scrollToCurrent() } }
            seg.addView(t, lp(0, a.dp(38), 1f))
        }
        chanHead.addView(seg, lp(MATCH, WRAP).apply { setMargins(pad, a.dp(18), pad, a.dp(6)) })
        chanHead.addView(guideBox, lp(MATCH, WRAP).apply { setMargins(pad, 0, pad, a.dp(24)) })
    }

    /** الرأس حسب الحالة: صفحة القناة أو التصفح — والقنوات تحته (بالتصفح دايما، وبصفحة القناة بتبويب القنوات) */
    private fun refreshHead() {
        if (a.tv || !portrait() || chList.adapter !== concat) return
        val chan = chanMode()
        val want = if (chan) chanHead else browseHead
        if (want.parent !== headHolder) {
            headHolder.removeAllViews(); (want.parent as? ViewGroup)?.removeView(want)
            headHolder.addView(want, FrameLayout.LayoutParams(MATCH, WRAP))
        }
        if (chan) refreshChannelHead() else refreshBrowse()
        val list = !chan || !guideTab
        if (list != concatHasList) {
            if (list) concat.addAdapter(chAdapter) else concat.removeAdapter(chAdapter)
            concatHasList = list
        }
        chList.post { updatePin() }
    }

    private fun refreshBrowse() {
        val searching = !searchBox.text.isNullOrEmpty()
        val w = current?.takeIf { MiniDock.live || player != null } ?: recent().firstOrNull()
        nowCardBox.removeAllViews()
        nowCardBox.visibility = if (w != null && !searching) View.VISIBLE else View.GONE
        if (w != null && !searching) nowCardBox.addView(nowCard(w, playing = MiniDock.live && current?.id == w.id))
        val favs = favChannels()
        favAdapter.items = favs
        // المفضلة صارت دوائر فوق (أسلوب Apple Music)
        favHeader.visibility = View.GONE
        favRv.visibility = View.GONE
        val home = browseHome && !searching
        circlesBox.visibility = if (home) View.VISIBLE else View.GONE
        gridBox.visibility = if (home) View.VISIBLE else View.GONE
        catSlot.visibility = if (home) View.GONE else View.VISIBLE
        listHead?.visibility = if (home) View.GONE else View.VISIBLE
        backToCats.visibility = if (searching) View.GONE else View.VISIBLE
        if (home) buildHome(favs)
        listTitle.text = if (searching) "نتائج البحث" else catAdapter.items.firstOrNull { it.id == catId }?.name ?: "على الهواء الآن"
        listCount.text = "${visible.size} قناة"
    }

    private val tileColors = intArrayOf(0xFF1F704A.toInt(), 0xFF7A2E2E.toInt(), 0xFF3A408F.toInt(), 0xFF8A5A1F.toInt(),
        0xFF5A2E70.toInt(), 0xFF2E5F7A.toInt(), 0xFF73385C.toInt(), 0xFF40662E.toInt())

    /** الصفحة الأولى: الأخيرة والمفضلة دوائر بشعاراتها، والتصنيفات مربعات ملونة (أولها «كل القنوات») */
    private fun buildHome(favs: List<Channel>) {
        circlesBox.removeAllViews()
        fun row(title: String, list: List<Channel>, allId: String?) {
            if (list.isEmpty()) return
            val head = LinearLayout(a).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL; setPadding(a.dp(16), a.dp(20), a.dp(16), a.dp(10)) }
            head.addView(a.text(title, 20f, C.TEXT, bold = true), lp(0, WRAP, 1f))
            if (allId != null) head.addView(a.text("الكل", 15f, C.MUTED).apply {
                setPadding(a.dp(8), a.dp(6), a.dp(8), a.dp(6)); isClickable = true; background = a.focusBg(radius = 8)
                setOnClickListener { browseHome = false; selectCategory(allId) }
            })
            circlesBox.addView(head)
            val inner = LinearLayout(a).apply { orientation = LinearLayout.HORIZONTAL; setPadding(a.dp(16), 0, a.dp(16), 0) }
            list.take(20).forEach { ch ->
                inner.addView(LinearLayout(a).apply {
                    orientation = LinearLayout.VERTICAL; gravity = Gravity.CENTER_HORIZONTAL
                    isClickable = true; isFocusable = true; contentDescription = ch.name; pressScale(0.94f)
                    setOnClickListener { preview(ch) }
                    addView(FrameLayout(a).apply {
                        background = android.graphics.drawable.GradientDrawable().apply {
                            shape = android.graphics.drawable.GradientDrawable.OVAL; setColor(C.SURFACE2)
                            if (this@LiveScreen.current?.id == ch.id) setStroke(a.dp(2), C.TEXT)
                        }
                        val img = android.widget.ImageView(a).apply { scaleType = android.widget.ImageView.ScaleType.FIT_CENTER }
                        logoInto(img, ch)
                        addView(img, FrameLayout.LayoutParams(MATCH, MATCH).apply { setMargins(a.dp(16), a.dp(16), a.dp(16), a.dp(16)) })
                    }, lp(a.dp(76), a.dp(76)))
                    addView(a.text(ch.name, 12f, C.TEXT2).apply {
                        gravity = Gravity.CENTER; maxLines = 1; ellipsize = android.text.TextUtils.TruncateAt.END
                    }, lp(a.dp(80), WRAP).apply { topMargin = a.dp(6) })
                }, lp(a.dp(80), WRAP).apply { marginEnd = a.dp(14) })
            }
            circlesBox.addView(android.widget.HorizontalScrollView(a).apply { isHorizontalScrollBarEnabled = false; clipToPadding = false; addView(inner) })
        }
        row("الأخيرة", recent(), null)
        row("مفضلتك", favs, Live.FAV)

        gridBox.removeAllViews()
        gridBox.addView(a.text("التصنيفات", 20f, C.TEXT, bold = true).apply { setPadding(a.dp(16), a.dp(24), a.dp(16), a.dp(10)) })
        val cats = listOf(Live.ALL to "كل القنوات") + catAdapter.items.filter { it.id != Live.ALL && it.id != Live.FAV && it.id != Live.RECENT }.map { it.id to it.name }
        // أول ٣ شعارات بكل تصنيف (للمربعات)
        val logos = HashMap<String, MutableList<String>>()
        val allLogos = mutableListOf<String>()
        for (ch in all) {
            if (ch.icon.isEmpty()) continue
            val l = logos.getOrPut(ch.categoryId) { mutableListOf() }
            if (l.size < 3 && ch.icon !in l) l.add(ch.icon)
            if (allLogos.size < 3 && ch.icon !in allLogos) allLogos.add(ch.icon)
        }
        logos[Live.ALL] = allLogos
        cats.chunked(2).forEachIndexed { r, pair ->
            val line = LinearLayout(a).apply { orientation = LinearLayout.HORIZONTAL; setPadding(a.dp(16), 0, a.dp(16), a.dp(10)) }
            pair.forEachIndexed { c, (id, name) ->
                val i = r * 2 + c
                val n = if (id == Live.ALL) all.size else catAdapter.counts[id] ?: all.count { it.categoryId == id }
                line.addView(FrameLayout(a).apply {
                    background = android.graphics.drawable.GradientDrawable(android.graphics.drawable.GradientDrawable.Orientation.TL_BR,
                        intArrayOf(tileColors[i % tileColors.size], (tileColors[i % tileColors.size] and 0x00FFFFFF) or 0xB3000000.toInt()))
                        .apply { cornerRadius = a.dpf(12f) }
                    isClickable = true; isFocusable = true; contentDescription = name; pressScale(0.96f)
                    setOnClickListener { browseHome = false; selectCategory(id) }
                    clipToOutline = true
                    // فوق بالطرف: شعارات قنوات التصنيف مكدّسة بزاوية — وإذا ما فيه شعارات: أيقونة نوعه كبيرة وباهتة
                    val lg = logos[id].orEmpty()
                    if (lg.isEmpty()) {
                        addView(a.text(catEmoji(name, id), 54f, 0xFFFFFFFF.toInt()).apply { alpha = 0.32f; rotation = -12f; includeFontPadding = false },
                            FrameLayout.LayoutParams(WRAP, WRAP, Gravity.TOP or Gravity.END).apply { topMargin = -a.dp(6); marginEnd = -a.dp(4) })
                    } else {
                        val stack = LinearLayout(a).apply { orientation = LinearLayout.HORIZONTAL; layoutDirection = View.LAYOUT_DIRECTION_LTR }
                        lg.forEachIndexed { k, u ->
                            stack.addView(FrameLayout(a).apply {
                                background = rounded(0xFFFFFFFF.toInt(), a.dpf(10f), 0x59FFFFFF, a.dp(1))
                                rotation = floatArrayOf(-8f, 4f, -3f)[k % 3]; elevation = a.dpf((3 - k).toFloat())
                                addView(android.widget.ImageView(a).apply { scaleType = android.widget.ImageView.ScaleType.FIT_CENTER
                                    load(u) { size(120, 120); placeholder(null) } },
                                    FrameLayout.LayoutParams(MATCH, MATCH).apply { setMargins(a.dp(5), a.dp(5), a.dp(5), a.dp(5)) })
                            }, lp(a.dp(40), a.dp(40)).apply { if (k > 0) marginStart = -a.dp(12) })
                        }
                        addView(stack, FrameLayout.LayoutParams(WRAP, WRAP, Gravity.TOP or Gravity.END).apply { topMargin = a.dp(10); marginEnd = a.dp(10) })
                    }
                    addView(LinearLayout(a).apply {
                        orientation = LinearLayout.VERTICAL; setPadding(a.dp(12), 0, a.dp(12), a.dp(10))
                        addView(a.text(name, 15f, 0xFFFFFFFF.toInt(), bold = true, lines = 2).apply { textDirection = View.TEXT_DIRECTION_FIRST_STRONG })
                        addView(a.text("$n قناة", 12f, 0xBFFFFFFF.toInt()))
                    }, FrameLayout.LayoutParams(MATCH, WRAP, Gravity.BOTTOM))
                }, lp(0, a.dp(112), 1f).apply { if (c == 0) marginEnd = a.dp(10) })
            }
            if (pair.size == 1) line.addView(View(a), lp(0, 1, 1f))
            gridBox.addView(line)
        }
    }

    /** أيقونة نوع التصنيف من اسمه (رياضة، أخبار، أطفال…) — نفس الآيفون */
    private fun catEmoji(name: String, id: String): String {
        if (id == Live.ALL) return "📺"
        val n = name.lowercase()
        fun has(vararg k: String) = k.any { n.contains(it) }
        return when {
            has("sport", "رياض", "كور", "football", "soccer", "bein", "ssc", "الدوري", "league", "dazn", "espn") -> "⚽"
            has("news", "أخبار", "اخبار", "خبر") -> "📰"
            has("kid", "طفل", "أطفال", "اطفال", "cartoon", "كرتون", "انمي", "anime", "junior", "spacetoon") -> "🧸"
            has("movie", "cinema", "film", "أفلام", "افلام", "سينما", "box office") -> "🎬"
            has("series", "مسلسل", "drama", "دراما") -> "📺"
            has("music", "موسيق", "اغاني", "أغاني", "song", "radio", "راديو") -> "🎵"
            has("quran", "قرآن", "قران", "islam", "اسلام", "إسلام", "دين", "religio", "مكة", "makkah") -> "🌙"
            has("doc", "وثائق", "natgeo", "geographic", "discovery", "nature", "طبيعة") -> "🌍"
            has("4k", "uhd", "8k") -> "🖥️"
            has("entertain", "منوع", "ترفيه", "variety", "mbc", "osn", "shahid", "شاهد") -> "✨"
            else -> "📡"
        }
    }

    /** «تشاهد الآن»: بطاقة كبيرة غامقة — القناة اللي بالمشغل الصغير أو آخر قناة شفتها */
    private fun nowCard(ch: Channel, playing: Boolean): View = FrameLayout(a).apply {
        background = android.graphics.drawable.GradientDrawable(android.graphics.drawable.GradientDrawable.Orientation.TL_BR,
            intArrayOf(0xFF22324A.toInt(), 0xFF0B0E13.toInt())).apply { cornerRadius = a.dpf(18f) }
        clipToOutline = true
        val big = android.widget.ImageView(a).apply { alpha = 0.16f; scaleType = android.widget.ImageView.ScaleType.CENTER_CROP }
        logoInto(big, ch)
        addView(big, FrameLayout.LayoutParams(MATCH, MATCH))
        addView(View(a).apply {
            background = android.graphics.drawable.GradientDrawable(android.graphics.drawable.GradientDrawable.Orientation.TOP_BOTTOM, intArrayOf(0x00000000, 0xD9000000.toInt()))
        }, FrameLayout.LayoutParams(MATCH, a.dp(140), Gravity.BOTTOM))
        val tile = FrameLayout(a).apply { background = rounded(0xF0FFFFFF.toInt(), a.dpf(9f)) }
        val logo = android.widget.ImageView(a).apply { scaleType = android.widget.ImageView.ScaleType.FIT_CENTER }
        logoInto(logo, ch)
        tile.addView(logo, FrameLayout.LayoutParams(MATCH, MATCH).apply { setMargins(a.dp(6), a.dp(5), a.dp(6), a.dp(5)) })
        addView(tile, FrameLayout.LayoutParams(a.dp(72), a.dp(42), Gravity.TOP or Gravity.END).apply { setMargins(a.dp(12), a.dp(12), a.dp(12), 0) })
        addView(liveBadge(), FrameLayout.LayoutParams(WRAP, WRAP, Gravity.TOP or Gravity.START).apply { setMargins(a.dp(12), a.dp(12), a.dp(12), 0) })
        val now = Epg.nowFor(ch) ?: Live.nowCache[ch.id]?.takeIf { it.isNow }
        val col = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL; setPadding(a.dp(16), a.dp(66), a.dp(16), a.dp(14)); gravity = Gravity.BOTTOM }
        col.addView(a.text((if (playing) "تشاهد الآن · " else "آخر قناة شاهدتها · ") + ch.name, 12f, 0xCCFFFFFF.toInt(), bold = true))
        col.addView(a.text(now?.title ?: ch.name, 19f, 0xFFFFFFFF.toInt(), bold = true, lines = 2).apply {
            setPadding(0, a.dp(3), 0, 0); textDirection = View.TEXT_DIRECTION_FIRST_STRONG
        })
        val row = LinearLayout(a).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL; setPadding(0, a.dp(10), 0, 0) }
        val btn = LinearLayout(a).apply {
            orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER
            background = rounded(0xFFFFFFFF.toInt(), a.dpf(19f)); setPadding(a.dp(16), 0, a.dp(16), 0)
            addView(a.icon(R.drawable.ic_play, 0xFF000000.toInt(), 13).apply { layoutParams = lp(a.dp(13), a.dp(13)).apply { marginEnd = a.dp(6) } })
            addView(a.text(if (playing) "متابعة" else "تشغيل", 14.5f, 0xFF000000.toInt(), bold = true))
        }
        row.addView(btn, lp(WRAP, a.dp(38)))
        if (now != null) {
            row.addView(ProgressBar(a, null, android.R.attr.progressBarStyleHorizontal).apply {
                max = 1000; progress = (now.progress * 1000).toInt(); layoutDirection = View.LAYOUT_DIRECTION_LTR
                progressTintList = ColorStateList.valueOf(C.LIVE); progressBackgroundTintList = ColorStateList.valueOf(0x4DFFFFFF)
            }, lp(0, a.dp(4), 1f).apply { setMargins(a.dp(12), 0, a.dp(10), 0) })
            row.addView(a.text(remaining(now.end), 12f, 0xD9FFFFFF.toInt()))
        }
        col.addView(row)
        // الطول على المحتوى (أقله ٢٠٦): الكتابة الكبيرة ما تطلع فوق الشعار
        addView(col, FrameLayout.LayoutParams(MATCH, WRAP, Gravity.BOTTOM).apply { height = WRAP })
        minimumHeight = a.dp(206)
        col.minimumHeight = a.dp(206)
        layoutParams = FrameLayout.LayoutParams(MATCH, WRAP)
        isClickable = true; isFocusable = true
        contentDescription = ch.name
        pressScale(0.98f)
        setOnClickListener { preview(ch) }
    }

    private fun liveBadge() = a.text("مباشر", 11f, 0xFFFFFFFF.toInt(), bold = true).apply {
        background = rounded(C.LIVE, a.dpf(5f)); setPadding(a.dp(6), a.dp(2), a.dp(6), a.dp(2))
    }

    private fun refreshChannelHead() {
        val ch = current ?: return
        logoInto(hLogo, ch)
        hName.text = ch.name
        val cat = all.firstOrNull { it.id == ch.id }?.categoryId?.let { id -> catAdapter.items.firstOrNull { it.id == id }?.name }
        hSub.text = listOfNotNull(cat, ch.num.takeIf { it > 0 }?.let { "القناة $it" }).joinToString(" · ")
        hSub.visibility = if (hSub.text.isNullOrEmpty()) View.GONE else View.VISIBLE
        val fav = Store.isFav("live", ch.id)
        hFav.setImageResource(if (fav) R.drawable.ic_heart_fill else R.drawable.ic_heart)
        hFav.imageTintList = ColorStateList.valueOf(if (fav) C.HEART else C.TEXT)
        (hFav.parent as? View)?.contentDescription = if (fav) "إزالة من المفضلة" else "أضف للمفضلة"
        val progs = Epg.programsFor(ch) ?: emptyList()
        val now = progs.firstOrNull { it.isNow } ?: Live.nowCache[ch.id]?.takeIf { it.isNow }
        nowBox.visibility = if (now != null) View.VISIBLE else View.GONE
        noGuide.visibility = if (now == null) View.VISIBLE else View.GONE
        if (now != null) {
            nowTime.text = "${hhmm(now.start)} – ${hhmm(now.end)}"
            nowTitle.text = now.title
            nowBar.progress = (now.progress * 1000).toInt()
            nowLeft.text = remaining(now.end)
        }
        // التبويب
        segChans.text = cat?.let { "قنوات $it" } ?: "القنوات"
        for ((t, g) in listOf(segGuide to true, segChans to false)) {
            val on = guideTab == g
            t.background = if (on) rounded(0x24FFFFFF, a.dpf(19f)) else null
            t.setTextColor(if (on) C.TEXT else C.MUTED)
            t.typeface = if (on) Fonts.bold else Fonts.regular
            t.isSelected = on
        }
        guideBox.visibility = if (guideTab) View.VISIBLE else View.GONE
        if (!guideTab) return
        // الدليل: البرامج الجاية بأوقاتها — الجرس = تذكير قبله بدقيقتين
        guideBox.removeAllViews()
        val nowSec = System.currentTimeMillis() / 1000
        val up = progs.filter { it.start > nowSec }.take(14)
        if (up.isEmpty()) {
            guideBox.addView(a.text(if (progs.isEmpty()) "لا توجد برامج لهذه القناة في الدليل" else "لا توجد برامج جاية في الدليل", 14f, C.MUTED, lines = 2).apply { setPadding(0, a.dp(10), 0, 0) })
            return
        }
        up.forEach { p ->
            val row = LinearLayout(a).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL; setPadding(0, a.dp(8), 0, a.dp(8)) }
            row.addView(a.text(hhmm(p.start), 13f, C.MUTED, bold = true), lp(a.dp(66), WRAP))
            val c = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL }
            c.addView(a.text(p.title, 14.5f, C.TEXT, bold = true, lines = 2).apply { textDirection = View.TEXT_DIRECTION_FIRST_STRONG })
            val mins = (p.end - p.start) / 60
            if (mins > 0) c.addView(a.text("$mins د", 12f, C.MUTED).apply { setPadding(0, a.dp(2), 0, 0) })
            row.addView(c, lp(0, WRAP, 1f))
            val bell = android.widget.ImageView(a).apply {
                scaleType = android.widget.ImageView.ScaleType.CENTER_INSIDE
                setPadding(a.dp(10), a.dp(10), a.dp(10), a.dp(10))
                background = a.focusBg(radius = 20); isClickable = true; isFocusable = true
            }
            fun mark() {
                val on = Store.hasReminder(ch.id, p.start)
                bell.setImageResource(if (on) R.drawable.ic_bell_fill else R.drawable.ic_bell)
                bell.imageTintList = ColorStateList.valueOf(if (on) C.TEXT else C.MUTED)
                bell.contentDescription = if (on) "إلغاء التذكير" else "ذكّرني"
            }
            mark()
            bell.setOnClickListener {
                val on = Store.toggleReminder(Store.Reminder(ch.id, ch.name, p.title, p.start))
                mark(); it.performHapticFeedback(android.view.HapticFeedbackConstants.CONTEXT_CLICK)
                a.toast(if (on) "بنذكّرك قبل «${p.title}» بدقيقتين" else "انلغى التذكير")
            }
            row.addView(bell, lp(a.dp(42), a.dp(42)))
            guideBox.addView(row)
            guideBox.addView(View(a).apply { setBackgroundColor(0x1AFFFFFF) }, lp(MATCH, maxOf(1, a.dp(1) / 2)))
        }
    }

    /** تبويب القنوات: القائمة تنزل للقناة الشغالة */
    private fun scrollToCurrent() {
        val i = visible.indexOfFirst { it.id == current?.id }
        if (i >= 0) chList.post { (chList.layoutManager as? LinearLayoutManager)?.scrollToPositionWithOffset(chPos(i), a.dp(120)) }
    }

    // ---------- البيانات ----------
    private fun load() {
        val api = Session.api ?: return
        a.scope.launch {
            try {
                val (cats, chans) = withContext(Bg.io) { api.liveCategories() to api.liveStreams() }
                all = chans
                catAdapter.items = listOf(Category(Live.RECENT, "آخر المشاهدات"), Category(Live.FAV, "المفضلة"), Category(Live.ALL, "كل القنوات")) + cats
                catSideAdapter.items = catAdapter.items
                allCats = catAdapter.items
                updateCounts()
                val last = Store.lastCategory("live")
                selectCategory(if (last.isNotEmpty() && catAdapter.items.any { it.id == last }) last else cats.firstOrNull()?.id ?: Live.ALL)
                if (current == null) showIdle(visible.firstOrNull())
            } catch (e: Exception) {
                showStatus(e.message ?: "تعذر تحميل القنوات")
            }
        }
    }

    /** عدد القنوات بكل تصنيف (يطلع جنب اسمه) */
    private fun updateCounts() {
        val m = HashMap<String, Int>()
        for (c in all) m[c.categoryId] = (m[c.categoryId] ?: 0) + 1
        val ids = all.mapTo(HashSet()) { it.id }
        m[Live.FAV] = Store.favs("live").count { it in ids }
        m[Live.ALL] = all.size
        m[Live.RECENT] = recent().size
        catAdapter.counts = m
        catSideAdapter.counts = m
        refreshHead()
    }

    /** آخر القنوات اللي شفتها (الأحدث أول) */
    private fun recent(): List<Channel> {
        val m = all.associateBy { it.id }
        return Store.history().asSequence().filter { it.type == "live" }
            .mapNotNull { m[it.key.removePrefix("live:")] }.distinctBy { it.id }.take(30).toList()
    }

    private fun selectCategory(id: String) {
        val fromChip = a.tv && (catList.hasFocus() || catSide.hasFocus())
        catId = id
        catAdapter.selectedId = id
        catSideAdapter.selectedId = id
        Store.setLastCategory("live", id)
        inCat = when (id) {
            Live.ALL -> all
            Live.FAV -> { val m = all.associateBy { it.id }; Store.favs("live").mapNotNull { m[it] } }
            Live.RECENT -> recent()
            else -> all.filter { it.categoryId == id }
        }
        val name = catAdapter.items.firstOrNull { it.id == id }?.name ?: ""
        catBtn.text = "$name · ${inCat.size}  ⌄"
        applyFilter()
        chList.scrollToPosition(0)
        val i = catAdapter.items.indexOfFirst { it.id == id }
        if (i >= 0) { catList.scrollToPosition(i); catSide.scrollToPosition(i) }
        // اخترت التصنيف بالريموت: التحديد يبقى على الكبسولة (لو ضاع وهي تتحدث نرجعه)
        if (fromChip) catList.post { if (!catList.hasFocus() && !chList.hasFocus()) focusCategories() }
    }

    private fun applyFilter() {
        val t = SearchIndex.tokens(searchBox.text?.toString() ?: "")
        // التلفزيون: البحث بكل القنوات (مو بس التصنيف الحالي)
        val pool = if (a.tv) all else inCat
        visible = if (t.isEmpty()) inCat else pool.filter { SearchIndex.matches(SearchIndex.norm(it.name), t) }
        // الجوال: الصفحة الأولى تصنيفات (القنوات تطلع لما تختار تصنيف أو تبحث)
        if (!a.tv && portrait() && browseHome && t.isEmpty()) visible = emptyList()
        chAdapter.items = visible
        refreshHead()
    }

    private fun toggleSearch() {
        if (searchBox.visibility == View.VISIBLE) { searchBox.setText(""); searchBox.visibility = View.GONE }
        else { searchBox.visibility = View.VISIBLE; searchBox.requestFocus() }
    }

    private fun pickCategory() {
        pickDialog(a, "التصنيفات", catAdapter.items.map { it.id to (catAdapter.counts[it.id]?.let { n -> "${it.name}  ·  $n" } ?: it.name) }, catId) { selectCategory(it) }
    }

    override fun onEpgLoaded() {
        // بدون notifyDataSetChanged (يعيد بناء القائمة ويضيع تحديد الريموت): نحدث النص بمكانه
        chAdapter.notifyItemRangeChanged(0, chAdapter.itemCount, "epg"); current?.let { showEpg(it) }
    }

    // ---------- التشغيل ----------
    private fun clicked(ch: Channel, index: Int) {
        if (current?.id == ch.id && player != null) openFull(ch)
        else preview(ch)
    }

    private fun preview(ch: Channel) {
        // اخترت قناة وأنت تبحث: الكيبورد ينزل
        (a.getSystemService(android.content.Context.INPUT_METHOD_SERVICE) as android.view.inputmethod.InputMethodManager)
            .hideSoftInputFromWindow(searchBox.windowToken, 0)
        searchBox.clearFocus()
        if (MiniDock.live) MiniDock.undockLive()          // اخترت قناة: ترجع لشاشة المعاينة هنا
        else if (MiniDock.active) MiniDock.stop()         // فيلم بالمشغل الصغير؟ نقفله (اتصال واحد بالسيرفر)
        showPreview(true)
        current = ch
        chAdapter.playingId = ch.id
        title.text = ch.name
        nowText.text = ""
        triedTs = false
        showConnecting(ch)
        playUrl((Session.api ?: return).liveUrl(ch.id))
        showEpg(ch)
        Store.addHistory(HistoryItem("live:${ch.id}", "live", ch.name, "", ch.icon, ""))
        // صفحة القناة (الجوال): الدليل لو موجود، وإلا قنوات التصنيف
        guideTab = Epg.programsFor(ch)?.isNotEmpty() == true
        if (catAdapter.items.isNotEmpty()) updateCounts()          // "آخر المشاهدات" زاد
        refreshHead()
        if (a.tv) {
            capName.text = ch.name
            if (ch.icon.isNotEmpty()) capLogo.load(ch.icon) { size(96, 64); placeholder(null); error(R.drawable.ic_live) } else capLogo.setImageResource(R.drawable.ic_live)
            capL.visibility = View.VISIBLE; capR.visibility = View.VISIBLE
            idleBox.visibility = View.GONE
            minuteTick.run()
        }
    }

    private val listener = object : Player.Listener {
        override fun onPlaybackStateChanged(state: Int) {
            loading.visibility = if (state == Player.STATE_BUFFERING) View.VISIBLE else View.GONE
            if (state == Player.STATE_READY) {
                if (connecting) showConnecting(null)
                status.visibility = View.GONE
                LivePlayer.recovered()
                if (triedTs) Session.preferTs = true      // TS اشتغلت بعد فشل HLS: القنوات الجاية TS على طول
            }
            syncPause()
        }

        override fun onIsPlayingChanged(isPlaying: Boolean) = syncPause()

        override fun onPlayerError(error: PlaybackException) {
            val ch = current ?: return
            if (!triedTs && Store.liveFormat == "m3u8" && !Session.preferTs) {     // HLS ما اشتغل؟ نجرب TS مرة وحدة
                triedTs = true
                Session.api?.let { playUrl(it.liveUrl(ch.id, "ts"), force = true) }
            } else if (LivePlayer.recover(a, error)) {
                showStatus("انقطع البث — جار إعادة الاتصال…")            // انقطاع مؤقت: يرجع لحاله
            } else showStatus("تعذر تشغيل القناة (${error.errorCodeName}). حاول مرة أخرى أو جرب قناة أخرى.")
        }
    }

    /** نربط الشاشة الصغيرة بالمشغل المشترك. */
    private fun ensurePlayer(): ExoPlayer {
        val p = LivePlayer.get(a)
        if (player !== p) {
            player?.removeListener(listener)
            player = p
            p.addListener(listener)
            playerView.attachSmooth(p)       // أول ما تجهز الشاشة الصغيرة (بدون ومضة سودا)
            LivePlayer.watch(playerView)     // الصوت شغال والصورة واقفة؟ يصلحها تلقائيا
            bar.player = p
        }
        return p
    }

    private fun playUrl(url: String, force: Boolean = false) {
        ensurePlayer()
        status.visibility = View.GONE
        loading.visibility = View.VISIBLE
        LivePlayer.play(a, url, force)
        syncPause()
    }

    /** زر مباشر: يرجع للحظة الحالية (لو البث متوقف أو متأخر). */
    private fun goLive() {
        val p = player ?: return
        if (p.isCurrentMediaItemLive && p.isCurrentMediaItemSeekable) p.seekToDefaultPosition()
        else current?.let { c -> Session.api?.let { playUrl(it.liveUrl(c.id), force = true) } }
        p.playWhenReady = true
        syncPause()
    }

    private fun togglePause() {
        val p = player ?: return
        p.playWhenReady = !p.playWhenReady
        syncPause()
    }

    private fun seek(forward: Boolean) { if (player != null) bar.seek(forward) }

    private fun syncPause() = bar.refresh()

    /** ملء الشاشة بدون انقطاع: نفس المشغل ينتقل للشاشة الكبيرة (ما يعيد الاتصال). */
    // ---------- السحب لفوق: تكبير ولف مع الإصبع ثم ملء الشاشة ----------

    private fun liveFsDrag(up: Float, ended: Boolean) {
        val sc = screenBox
        // زي يوتيوب: الشاشة تكبر شوي مع إصبعك، وتتركها بعد سحبة واضحة = ملء الشاشة
        if (!ended) {
            sc.animate().cancel()
            sc.pivotX = sc.width / 2f; sc.pivotY = sc.height / 2f
            val s = 1f + 0.12f * (up / (up + a.dp(160)))
            sc.scaleX = s; sc.scaleY = s
            return
        }
        sc.animate().scaleX(1f).scaleY(1f).setDuration(if (up > a.dp(60)) 160 else 320)
            .setInterpolator(if (up > a.dp(60)) android.view.animation.DecelerateInterpolator() else android.view.animation.OvershootInterpolator(1.6f)).start()
        if (up > a.dp(60)) current?.let { openFull(it) }
    }

    private fun openFull(ch: Channel) {
        LivePlayer.keepForPreview = true
        LivePlayer.unwatch(playerView)
        player?.removeListener(listener)      // الصورة تبقى هنا لين الشاشة الكبيرة تاخذها (بدون فراغ = بدون بافرينج)
        player = null
        bar.player = null
        val i = visible.indexOfFirst { it.id == ch.id }.coerceAtLeast(0)
        PlayerActivity.playLive(a, visible.ifEmpty { listOf(ch) }, i, catAdapter.items.firstOrNull { it.id == catId }?.name ?: "")
    }

    private fun detach() {
        LivePlayer.unwatch(playerView)
        player?.removeListener(listener)
        player = null
        playerView.detachPlayer()
        bar.player = null
    }

    private fun showStatus(t: String) {
        loading.visibility = View.GONE
        if (connecting) showConnecting(null)
        status.text = t
        status.visibility = View.VISIBLE
    }

    // ---------- سحب شاشة المباشر لتحت = تصغر لين تصير النافذة العائمة (الجوال) ----------
    private var dragT = 0f
    private var dragAnim: android.animation.ValueAnimator? = null
    /** الآباء اللي فكينا قصهم وقت السحب (ترجع بعده — كانت تبقى مفكوكة والقوائم تطلع فوق بعض) */
    private val unclipped = ArrayList<Triple<ViewGroup, Boolean, Boolean>>()
    private fun restoreClip() {
        for ((g, c, p) in unclipped) { g.clipChildren = c; g.clipToPadding = p }
        unclipped.clear()
    }
    private var restX = 0f; private var restY = 0f

    private fun targetRect(): Triple<Float, Float, Float> {
        val w = screenBox.rootView.width.toFloat()
        val fw = if (MiniDock.floatW > 0f) MiniDock.floatW else w / 2f
        val x = if (MiniDock.floatX >= 0f) MiniDock.floatX else w - fw - a.dp(10)
        val y = if (MiniDock.floatY >= 0f) MiniDock.floatY else screenBox.rootView.height - a.dp(80) - fw * 9f / 16f
        return Triple(x, y, fw)
    }

    private fun setLiveMorph(t: Float) {
        dragT = t
        val b = screenBox
        val (tx, ty, fw) = targetRect()
        val s = 1f + (fw / b.width.coerceAtLeast(1) - 1f) * t
        b.pivotX = 0f; b.pivotY = 0f; b.scaleX = s; b.scaleY = s
        b.translationX = (tx - restX) * t
        b.translationY = (ty - restY) * t
        b.translationZ = if (t > 0f) a.dp(12).toFloat() else 0f
        bar.alpha = (1f - t * 4f).coerceAtLeast(0f)
        // صفحة القناة تحت تبهت وأنت تسحب (زي الآيفون) — وترجع لما تفلت
        if (portrait()) chList.alpha = 1f - 0.7f * t
    }

    private fun liveDrag(dy: Float, ended: Boolean) {
        val b = screenBox
        if (dragT == 0f && dragAnim == null) {
            // أول السحب: مكانها الحالي، ونخلي الأب ما يقصها وهي طالعة برا حدوده
            val loc = IntArray(2); b.getLocationOnScreen(loc); restX = loc[0].toFloat(); restY = loc[1].toFloat()
            restoreClip()
            var p = b.parent
            while (p is ViewGroup) { unclipped += Triple(p, p.clipChildren, p.clipToPadding); p.clipChildren = false; p.clipToPadding = false; p = p.parent }
        }
        val range = (targetRect().second - restY).coerceAtLeast(a.dp(150).toFloat())
        val t = (dy / range).coerceIn(0f, 1f)
        if (!ended) { dragAnim?.cancel(); dragAnim = null; setLiveMorph(t); return }
        val to = if (t > 0.3f) 1f else 0f
        dragAnim = android.animation.ValueAnimator.ofFloat(t, to).apply {
            duration = (300 + 180 * kotlin.math.abs(to - t)).toLong()
            interpolator = android.view.animation.PathInterpolator(0.2f, 0f, 0f, 1f)
            addUpdateListener { setLiveMorph(it.animatedValue as Float) }
            addListener(object : android.animation.AnimatorListenerAdapter() {
                override fun onAnimationEnd(an: android.animation.Animator) {
                    dragAnim = null
                    if (to == 1f) {
                        // الشاشة تنخفي قبل ما ترجع مكانها (كانت ترجع فوق لحظة وتذوب = شبح)، والنافذة العائمة تطلع بنفس المكان بالضبط
                        MiniDock.instant = true
                        b.visibility = View.INVISIBLE
                        setLiveMorph(0f)
                        dockIfPlaying(fromDrag = true)
                        if (b.visibility == View.INVISIBLE) b.visibility = View.VISIBLE        // ما انتقلت (البث واقف): ترجع
                    } else setLiveMorph(0f)
                    chList.alpha = 1f
                    restoreClip()
                }
            })
            start()
        }
    }

    /** القناة تنتقل للمشغل الصغير تحت (الجوال): نفس البث يكمل بدون انقطاع. */
    fun dockIfPlaying(fromDrag: Boolean = false) {
        val ch = current ?: return
        val p = player ?: return
        if (a.tv || LivePlayer.keepForPreview || p.playbackState == Player.STATE_IDLE) return
        detach()
        MiniDock.dockLive(ch.name, nowText.text?.toString()?.lineSequence()?.firstOrNull() ?: "")
        showPreview(false, animate = !fromDrag)
    }

    /** شاشة المعاينة فوق القنوات: تختفي لما القناة بالمشغل الصغير (القنوات تاخذ المكان). */
    private fun showPreview(on: Boolean, animate: Boolean = true) {
        if (a.tv || a.landscape) return
        val v = if (on) View.VISIBLE else View.GONE
        // الصفحة تتبدل (صفحة القناة ↔ التصفح): تطلع بتلاشي خفيف بدل ما تقفز
        // (كانت حركة تغيير مقاسات على الصفحة كلها — الشاشة تذوب مكانها والرأس يتبدل فوقها = تدخل على بعض)
        if (screenBox.visibility != v && root.isLaidOut && animate) {
            chList.animate().cancel(); chList.alpha = 0f
            chList.animate().alpha(1f).setDuration(240).setInterpolator(android.view.animation.DecelerateInterpolator()).start()
        }
        screenBox.visibility = v; title.visibility = v; nowText.visibility = v
        refreshHead()
        chList.scrollToPosition(0)          // رأس الصفحة (القناة أو التصفح) يبان
    }

    private fun stopPlayer() {
        if (MiniDock.live) { detach(); return }        // القناة بالمشغل الصغير: تكمل (ما نطفيها)
        if (LivePlayer.keepForPreview) { player?.removeListener(listener); player = null; bar.player = null; return }   // انتقل لملء الشاشة: لا نفك الصورة
        detach()
        LivePlayer.release()
    }

    // ---------- الدليل ----------
    private fun showEpg(ch: Channel) {
        epgJob?.cancel()
        epgJob = a.scope.launch {
            // بالخلفية: على الواجهة المطابقة تتأجل وترجع null (= "لا يتوفر دليل" بالغلط)
            val progs = withContext(Bg.io) { Epg.programsFor(ch) } ?: emptyList()        // الدليل الجديد بس (بدون دليل السيرفر)
            if (current?.id != ch.id) return@launch
            val now = progs.firstOrNull { it.isNow }
            now?.let { Live.nowCache[ch.id] = it; chAdapter.notifyItemChanged(visible.indexOfFirst { c -> c.id == ch.id }) }
            nowText.text = now?.let { "الآن: ${it.title}   ${hhmm(it.start)} – ${hhmm(it.end)}" } ?: "لا يتوفر دليل برامج"
            // التحديد على برنامج؟ يرجع لنفس المكان بعد التحديث
            val keep = (0 until epgBox.childCount).indexOfFirst { epgBox.getChildAt(it).hasFocus() }
            epgBox.removeAllViews()
            if (!a.tv) {
                // الجوال: صفحة القناة (الآن + الدليل) تتحدث، وكل دقيقة من جديد
                refreshHead()
                while (isActive) { delay(60_000); if (current?.id == ch.id) { showEpg(ch); break } }
                return@launch
            }
            val upcoming = progs.filter { it.end > System.currentTimeMillis() / 1000 }.take(14)
            if (upcoming.isEmpty()) epgBox.addView(a.text("لا توجد برامج لهذه القناة في الدليل", 13f, C.MUTED).apply { setPadding(a.dp(4), a.dp(6), 0, 0) })
            upcoming.forEach { p ->
                val row = LinearLayout(a).apply {
                    orientation = LinearLayout.HORIZONTAL
                    setPadding(a.dp(10), a.dp(8), a.dp(10), a.dp(8))
                    // ليكود جلاس: بدون خلفية لكل برنامج (بس "الآن" بلون خفيف) — أنظف
                    background = rounded(if (p.isNow) (if (Glass.on) 0x1F4A86FF else C.ACCENT_SOFT) else if (Glass.on) 0 else C.SURFACE, a.dpf(8f))
                    layoutParams = lp(MATCH, WRAP).apply { bottomMargin = a.dp(4) }
                }
                row.addView(a.text("${hhmm(p.start)}", 12f, if (p.isNow) C.ACCENT else C.MUTED).apply { layoutParams = lp(a.dp(52), WRAP) })
                row.addView(a.text(p.title, 13f, C.TEXT).apply { layoutParams = lp(0, WRAP, 1f); textDirection = View.TEXT_DIRECTION_FIRST_STRONG })
                if (p.isNow) row.addView(a.text("● الآن", 11f, C.LIVE, bold = true))
                else {
                    // برنامج جاي: OK = تذكير قبله بدقيقتين
                    val bell = a.text("", 11f, C.ACCENT, bold = true)
                    fun mark() { bell.text = if (Store.hasReminder(ch.id, p.start)) "● تذكير" else "" }
                    mark()
                    row.addView(bell)
                    row.background = a.focusBg(normal = if (Glass.on) 0 else C.SURFACE, radius = 8)
                    row.isFocusable = true; row.isClickable = true
                    row.setOnClickListener {
                        val on = Store.toggleReminder(Store.Reminder(ch.id, ch.name, p.title, p.start))
                        mark()
                        a.toast(if (on) "بنذكّرك قبل «${p.title}» بدقيقتين" else "انلغى التذكير")
                    }
                }
                epgBox.addView(row)
            }
            if (keep >= 0 && epgBox.childCount > 0) epgBox.getChildAt(minOf(keep, epgBox.childCount - 1)).let { if (it.isFocusable) it.requestFocus() else focusEpg() }
            // تحديث كل دقيقة
            while (isActive) { delay(60_000); if (current?.id == ch.id) { showEpg(ch); break } }
        }
    }

    // ---------- قائمة القناة (ضغط مطول) ----------
    private fun channelMenu(ch: Channel, from: View? = null) {
        val fav = Store.isFav("live", ch.id)
        val i = visible.indexOfFirst { it.id == ch.id }
        val anchor = from ?: chList.findViewHolderForAdapterPosition(chPos(i))?.itemView ?: chList
        // قائمة زجاج تطلع من القناة نفسها (بدل النافذة البيضاء)
        a.longPressMenu(anchor, listOf(
            Triple(R.drawable.ic_fullscreen, "ملء الشاشة", false to { openFull(ch) }),
            Triple(R.drawable.ic_heart, if (fav) "إزالة من المفضلة" else "إضافة للمفضلة", false to {
                Store.toggleFav("live", ch.id); chList.performHapticFeedback(android.view.HapticFeedbackConstants.CONTEXT_CLICK)
                chAdapter.notifyDataSetChanged(); favChanged()
            }),
            Triple(R.drawable.ic_link, "ربط دليل البرامج", false to { remapDialog(a, ch) { chAdapter.notifyDataSetChanged(); if (current?.id == ch.id) showEpg(ch) } }),
        ))
    }

    // ---------- الشاشة الصغيرة بدون بث (التلفزيون) ----------
    private fun logoInto(img: android.widget.ImageView, ch: Channel) {
        if (ch.icon.isNotEmpty()) img.load(ch.icon) { size(160, 110); placeholder(null); error(R.drawable.ic_live) }
        else img.setImageResource(R.drawable.ic_live)
    }

    /** ما فيه بث: نعرض معلومات [ch] (القناة اللي واقف عليها) — null = نخفيها */
    private fun showIdle(ch: Channel?) {
        if (!a.tv) return
        if (ch == null || player != null) { idleBox.visibility = View.GONE; return }
        logoInto(idleLogo, ch)
        idleName.text = ch.name
        val now = Epg.nowFor(ch) ?: Live.nowCache[ch.id]?.takeIf { it.isNow }
        idleNow.text = now?.let { "الآن: ${it.title}  ·  ${remaining(it.end)}" } ?: "لا يتوفر دليل برامج"
        idleBar.visibility = if (now != null) View.VISIBLE else View.INVISIBLE
        idleBar.progress = ((now?.progress ?: 0f) * 1000).toInt()
        idleBox.visibility = View.VISIBLE
        capL.visibility = View.GONE; capR.visibility = View.GONE
    }

    /** تتصل بقناة: شاشة "جار الاتصال…" بشعارها لين يبدأ البث */
    private fun showConnecting(ch: Channel?) {
        if (!a.tv) return
        connecting = ch != null
        if (ch == null) { connBox.visibility = View.GONE; return }
        logoInto(connLogo, ch); connName.text = ch.name
        idleBox.visibility = View.GONE
        connBox.visibility = View.VISIBLE
    }

    // ---------- بحث التصنيفات (التلفزيون) ----------
    private fun filterCats() {
        val t = SearchIndex.tokens(catSearch.text?.toString() ?: "")
        catAdapter.items = if (t.isEmpty()) allCats else allCats.filter { SearchIndex.matches(SearchIndex.norm(it.name), t) }
        catAdapter.selectedId = catId
    }

    /** البحث "معطل" شفاف لين توصله بالريموت (أو فيه كتابة) */
    private fun dimSearch(f: android.widget.EditText) {
        fun upd() { f.animate().alpha(if (f.isFocused || !f.text.isNullOrEmpty()) 1f else 0.4f).setDuration(160).start() }
        f.alpha = 0.4f
        f.setOnFocusChangeListener { _, _ -> upd() }
        f.addTextChangedListener(object : android.text.TextWatcher {
            override fun afterTextChanged(s: android.text.Editable?) = upd()
            override fun beforeTextChanged(s: CharSequence?, st: Int, c: Int, af: Int) {}
            override fun onTextChanged(s: CharSequence?, st: Int, b: Int, c: Int) {}
        })
    }

    // ---------- البحث بالصوت ----------
    private fun voice() {
        a.voiceSearch("قل اسم القناة") { t ->
            searchBox.setText(t)
            searchBox.setSelection(searchBox.text?.length ?: 0)
            chList.post { if (visible.isNotEmpty()) focusAt(chList, 0) else searchBox.requestFocus() }
        }
    }

    /** أول برنامج جاي بالدليل (يقبل التحديد) */
    private fun focusEpg(): Boolean {
        for (i in 0 until epgBox.childCount) { val v = epgBox.getChildAt(i); if (v.isFocusable) { v.requestFocus(); return true } }
        return false
    }

    // ---------- الأرقام ----------
    override fun onKey(keyCode: Int, event: KeyEvent): Boolean {
        // التصنيفات مطوية: السهم باتجاهها (من القنوات) يرجعها ويحدد التصنيف الحالي — مو يروح للقائمة الجانبية
        val towardCats = if (root.layoutDirection == View.LAYOUT_DIRECTION_RTL) KeyEvent.KEYCODE_DPAD_RIGHT else KeyEvent.KEYCODE_DPAD_LEFT
        if (a.tv && catsFolded && keyCode == towardCats && chList.hasFocus()) {
            foldCats(false); catList.post { focusCategories() }; return true
        }
        if (keyCode in KeyEvent.KEYCODE_0..KeyEvent.KEYCODE_9) {
            digits = (digits + (keyCode - KeyEvent.KEYCODE_0)).takeLast(4)
            numBadge.text = digits; numBadge.visibility = View.VISIBLE
            digitJob?.cancel()
            digitJob = a.scope.launch {
                delay(1300)
                val n = digits.toIntOrNull(); digits = ""; numBadge.visibility = View.GONE
                if (n != null && n in 1..visible.size) {
                    val ch = visible[n - 1]
                    chList.scrollToPosition(chPos(n - 1))
                    preview(ch)
                } else a.toast("لا توجد قناة برقم $n")
            }
            return true
        }
        if (keyCode == KeyEvent.KEYCODE_MENU) { current?.let { channelMenu(it) }; return true }
        // التلفزيون: التحديد ضاع (بعد اختيار تصنيف طويل مثل "كل القنوات") = أي سهم يرجعه للقنوات بدل ما الريموت يوقف
        if (a.tv && keyCode in listOf(KeyEvent.KEYCODE_DPAD_UP, KeyEvent.KEYCODE_DPAD_DOWN,
                KeyEvent.KEYCODE_DPAD_LEFT, KeyEvent.KEYCODE_DPAD_RIGHT)) {
            val f = a.currentFocus
            if (f == null || f === root || (f.parent == null && !f.isAttachedToWindow)) { focusChannels(); return true }
        }
        // زر البحث/المايك بالريموت = بحث بالصوت
        if (a.tv && keyCode == KeyEvent.KEYCODE_SEARCH) { voice(); return true }
        // التلفزيون: التنقل بين اللوحات (من اليمين: التصنيفات ← البحث والقنوات ← المشغل والدليل)
        val inEpg = isIn(epgBox, a.currentFocus ?: root)
        if (a.tv && catSearch.isFocused) when (keyCode) {
            KeyEvent.KEYCODE_DPAD_DOWN -> { if (catAdapter.items.isNotEmpty()) focusAt(catList, 0); return true }
            KeyEvent.KEYCODE_DPAD_UP -> return true
            KeyEvent.KEYCODE_DPAD_LEFT -> { searchBox.requestFocus(); return true }       // للبحث اللي فوق القنوات
        }
        if (a.tv && catList.hasFocus() && keyCode == KeyEvent.KEYCODE_DPAD_UP) {
            val pos = catList.focusedChild?.let { catList.getChildAdapterPosition(it) } ?: RecyclerView.NO_POSITION
            if (pos == 0) { catSearch.requestFocus(); return true }
        }
        if (a.tv) when (keyCode) {
            KeyEvent.KEYCODE_DPAD_LEFT -> when {
                searchBox.isFocused -> { micBtn.requestFocus(); return true }
                chList.hasFocus() || micBtn.isFocused -> { if (current != null) screenBox.requestFocus(); return true }
                catList.hasFocus() -> { focusChannels(); return true }
                inEpg -> return true
            }
            KeyEvent.KEYCODE_DPAD_RIGHT -> when {
                screenBox.isFocused || inEpg -> { focusChannels(); return true }
                micBtn.isFocused -> { searchBox.requestFocus(); return true }
                chList.hasFocus() || searchBox.isFocused -> { foldCats(false); catList.post { focusCategories() }; return true }
            }
            KeyEvent.KEYCODE_DPAD_UP -> when {
                screenBox.isFocused -> return true      // يبقى على المشغل
                searchBox.isFocused || micBtn.isFocused -> return true
                inEpg -> {
                    val f = (0 until epgBox.childCount).firstOrNull { epgBox.getChildAt(it).hasFocus() } ?: 0
                    val prev = (f - 1 downTo 0).firstOrNull { epgBox.getChildAt(it).isFocusable }
                    if (prev != null) epgBox.getChildAt(prev).requestFocus() else screenBox.requestFocus()
                    return true
                }
                // فوق داخل القنوات: القناة اللي فوقها مباشرة، ومن أول قناة = البحث (القوائم الطويلة كانت تعلق)
                chList.hasFocus() -> {
                    val pos = chList.focusedChild?.let { chList.getChildAdapterPosition(it) } ?: RecyclerView.NO_POSITION
                    if (pos == 0) { searchBox.requestFocus(); return true }
                    if (pos > 0) { focusAt(chList, pos - 1); return true }
                }
            }
            KeyEvent.KEYCODE_DPAD_DOWN -> when {
                screenBox.isFocused -> { focusEpg(); return true }        // تحت المشغل: برامج اليوم (للتذكير)
                searchBox.isFocused || micBtn.isFocused -> { if (visible.isNotEmpty()) focusAt(chList, 0); return true }
                inEpg -> {
                    val f = (0 until epgBox.childCount).firstOrNull { epgBox.getChildAt(it).hasFocus() } ?: 0
                    (f + 1 until epgBox.childCount).firstOrNull { epgBox.getChildAt(it).isFocusable }?.let {
                        val v = epgBox.getChildAt(it); v.requestFocus()
                        epgScroll.let { sc -> sc.post { sc.smoothScrollTo(0, (v.top - a.dp(20)).coerceAtLeast(0)) } }
                    }
                    return true
                }
            }
        }
        // أزرار الميديا بالريموت
        when (keyCode) {
            KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE, KeyEvent.KEYCODE_MEDIA_PLAY, KeyEvent.KEYCODE_MEDIA_PAUSE -> { if (player != null) { togglePause(); return true } }
            KeyEvent.KEYCODE_MEDIA_REWIND -> { if (player != null) { seek(false); return true } }
            KeyEvent.KEYCODE_MEDIA_FAST_FORWARD -> { if (player != null) { seek(true); return true } }
        }
        return false
    }

    override fun onShow() {
        if (a.tv) minuteTick.run()
        if (LivePlayer.keepForPreview && LivePlayer.player != null) {
            // رجعنا من ملء الشاشة: نكمل نفس البث بدون إعادة اتصال (والقناة ممكن تغيرت هناك)
            LivePlayer.keepForPreview = false
            Session.playlist.getOrNull(Session.playIndex)?.let { ch ->
                current = ch; chAdapter.playingId = ch.id; title.text = ch.name; showEpg(ch)
            }
            player?.removeListener(listener); player = null
            playerView.detachPlayer()          // (ما يمسح شي: الصورة حاليا على الشاشة الكبيرة)
            ensurePlayer()                    // نرجع الصورة للشاشة الصغيرة بنفس المشغل
            player?.playWhenReady = true
            loading.visibility = if (player?.playbackState == Player.STATE_BUFFERING) View.VISIBLE else View.GONE
            syncPause()
            LivePlayer.healAfterSwitch(a, a.scope)      // لو الصورة علقت بعد التصغير نعيد الاتصال
        } else if (current != null && player == null) preview(current!!)
    }

    /** التلفزيون: رجوع للقائمة الجانبية = البث يوقف (القناة تبقى محددة — OK عليها تشغلها من جديد) */
    override fun stopPlayback() {
        stopPlayer()
        epgJob?.cancel()
        loading.visibility = View.GONE
        showConnecting(null)
        if (player == null) showIdle(current)          // البث وقف: معلومات القناة بدل آخر صورة واقفة
    }

    override fun onHide() {
        root.removeCallbacks(minuteTick)
        autoRun?.let { root.removeCallbacks(it) }; autoRun = null
        stopPlayer()
        epgJob?.cancel()
    }

    /** القنوات: لو فيه قناة شغالة بالقائمة يبدأ منها، وإلا من أول قناة. */
    private fun focusChannels() {
        val i = visible.indexOfFirst { it.id == current?.id }.coerceAtLeast(0)
        focusAt(chList, i)
    }

    /** التصنيفات: لو اخترت تصنيف يبدأ منه، وإلا من أول تصنيف. */
    private fun focusCategories() {
        val i = catAdapter.items.indexOfFirst { it.id == catId }.coerceAtLeast(0)
        focusAt(catList, i)
    }

    private fun focusAt(list: RecyclerView, i: Int) {
        val vh = list.findViewHolderForAdapterPosition(i)
        if (vh != null) { vh.itemView.requestFocus(); return }
        list.scrollToPosition(i)
        list.post { (list.findViewHolderForAdapterPosition(i)?.itemView ?: list.getChildAt(0) ?: list).requestFocus() }
    }

    override fun focusDefault() {
        chList.post {
            val i = visible.indexOfFirst { it.id == current?.id }.coerceAtLeast(0)
            (chList.findViewHolderForAdapterPosition(i)?.itemView ?: chList.getChildAt(0) ?: chList).requestFocus()
        }
    }
}

/** ربط قناة بدليل البرامج يدويا: بحث + قائمة، أو رجوع للتلقائي، أو بدون دليل. */
fun remapDialog(a: MainActivity, ch: Channel, done: () -> Unit) {
    val all = Epg.channels()
    if (all.isEmpty()) { a.toast("لا يوجد دليل برامج محمل. أضف رابطا من الإعدادات"); return }
    val (_, core) = Epg.keys(ch.name)
    val sorted = all.sortedBy { (_, n) -> if (Epg.keys(n).second.startsWith(core.take(5))) 0 else 1 }
    var shown = sorted
    val col = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL; setPadding(a.dp(16), a.dp(8), a.dp(16), 0) }
    val q = EditText(a).apply { hint = "ابحث في قنوات الدليل…"; setTextColor(C.TEXT); setHintTextColor(C.FAINT); isSingleLine = true }
    val mode = Epg.mode(ch)
    col.addView(TextView(a).apply {
        typeface = Fonts.regular
        text = when (mode) { "manual" -> "مربوطة يدويا"; "none" -> "بدون دليل"; else -> "تلقائي" }
        setTextColor(C.MUTED)
    })
    col.addView(q)
    fun label(p: Pair<String, String>): String {
        val now = Epg.programsOf(p.first).firstOrNull { it.isNow }
        return "${p.second}\nالآن: ${now?.title ?: "—"}"
    }
    val ad = ArrayAdapter(a, android.R.layout.simple_list_item_1, shown.map { label(it) }.toMutableList())
    val list = ListView(a).apply { adapter = ad }
    col.addView(list, lp(MATCH, a.dp(320)))
    val dlg = AlertDialog.Builder(a, dialogTheme)
        .setTitle("ربط دليل البرامج: ${ch.name}")
        .setView(col)
        .setPositiveButton("رجوع للتلقائي") { _, _ -> Store.setEpgMap(ch.id, null); done() }
        .setNeutralButton("بدون دليل") { _, _ -> Store.setEpgMap(ch.id, ""); done() }
        .setNegativeButton("إلغاء", null)
        .create()
    list.setOnItemClickListener { _, _, pos, _ ->
        Store.setEpgMap(ch.id, shown[pos].first)
        a.toast("تم ربط ${ch.name} بـ ${shown[pos].second}")
        dlg.dismiss(); done()
    }
    q.addTextChangedListener(object : android.text.TextWatcher {
        override fun afterTextChanged(s: android.text.Editable?) {
            val k = Epg.keys(s?.toString() ?: "").first
            shown = if (k.isEmpty()) sorted else sorted.filter { Epg.keys(it.second).first.contains(k) || it.first.lowercase().contains(k) }
            ad.clear(); ad.addAll(shown.map { label(it) }); ad.notifyDataSetChanged()
        }
        override fun beforeTextChanged(s: CharSequence?, st: Int, c: Int, af: Int) {}
        override fun onTextChanged(s: CharSequence?, st: Int, b: Int, c: Int) {}
    })
    dlg.show()
}


/** الجوال (أسلوب Apple TV): بطاقات المفضلة العريضة — الشعار بالنص، وتحتها الاسم والبرنامج الحالي وتقدمه */
class LiveFavAdapter(private val a: MainActivity, private val onClick: (Channel) -> Unit) : RecyclerView.Adapter<LiveFavAdapter.VH>() {
    var items: List<Channel> = emptyList()
        set(v) { if (v != field) { field = v; notifyDataSetChanged() } }

    class VH(val root: LinearLayout, val logo: android.widget.ImageView, val name: TextView, val now: TextView, val bar: ProgressBar) : RecyclerView.ViewHolder(root)

    override fun getItemCount() = items.size

    override fun onCreateViewHolder(parent: ViewGroup, viewType: Int): VH {
        val root = LinearLayout(a).apply {
            orientation = LinearLayout.VERTICAL
            layoutParams = RecyclerView.LayoutParams(a.dp(216), WRAP).apply { marginEnd = a.dp(12) }
            isClickable = true; isFocusable = true
            pressScale(0.97f)
        }
        val box = FrameLayout(a).apply { background = rounded(C.SURFACE2, a.dpf(14f)) }
        val logo = android.widget.ImageView(a).apply { scaleType = android.widget.ImageView.ScaleType.FIT_CENTER }
        box.addView(logo, FrameLayout.LayoutParams(MATCH, MATCH).apply { setMargins(a.dp(40), a.dp(26), a.dp(40), a.dp(26)) })
        box.addView(a.text("مباشر", 11f, 0xFFFFFFFF.toInt(), bold = true).apply {
            background = rounded(C.LIVE, a.dpf(5f)); setPadding(a.dp(6), a.dp(1), a.dp(6), a.dp(1))
        }, FrameLayout.LayoutParams(WRAP, WRAP, Gravity.TOP or Gravity.START).apply { setMargins(a.dp(8), a.dp(8), a.dp(8), 0) })
        root.addView(box, lp(MATCH, a.dp(122)))
        val name = a.text("", 15f, C.TEXT, bold = true).apply { setPadding(0, a.dp(7), 0, 0); textDirection = View.TEXT_DIRECTION_FIRST_STRONG }
        val now = a.text("", 13f, C.MUTED).apply { setPadding(0, a.dp(2), 0, 0); textDirection = View.TEXT_DIRECTION_FIRST_STRONG }
        val bar = ProgressBar(a, null, android.R.attr.progressBarStyleHorizontal).apply {
            max = 1000; layoutDirection = View.LAYOUT_DIRECTION_LTR
            progressTintList = ColorStateList.valueOf(C.LIVE); progressBackgroundTintList = ColorStateList.valueOf(C.SURFACE3)
        }
        root.addView(name); root.addView(now)
        root.addView(bar, lp(MATCH, a.dp(3)).apply { topMargin = a.dp(6) })
        return VH(root, logo, name, now, bar)
    }

    override fun onBindViewHolder(h: VH, pos: Int) {
        val ch = items[pos]
        if (ch.icon.isNotEmpty()) { h.logo.imageTintList = null; h.logo.load(ch.icon) { size(200, 120); placeholder(null); error(R.drawable.ic_live) } }
        else { h.logo.setImageResource(R.drawable.ic_live); h.logo.imageTintList = ColorStateList.valueOf(C.FAINT) }
        h.name.text = ch.name
        val now = Epg.nowFor(ch) ?: Live.nowCache[ch.id]?.takeIf { it.isNow }
        h.now.text = now?.title ?: ""
        h.now.visibility = if (now != null) View.VISIBLE else View.INVISIBLE
        h.bar.visibility = if (now != null) View.VISIBLE else View.INVISIBLE
        h.bar.progress = ((now?.progress ?: 0f) * 1000).toInt()
        h.root.contentDescription = ch.name
        h.root.setOnClickListener { onClick(ch) }
    }
}
