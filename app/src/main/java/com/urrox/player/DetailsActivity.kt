package com.urrox.player

import android.app.Activity
import android.app.AlertDialog
import android.content.Intent
import android.content.res.ColorStateList
import android.content.res.Configuration
import android.os.Bundle
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout
import android.widget.HorizontalScrollView
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.ScrollView
import android.widget.TextView
import android.widget.Toast
import androidx.media3.common.MediaItem
import androidx.media3.common.Player
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.ui.PlayerView
import androidx.recyclerview.widget.LinearLayoutManager
import androidx.recyclerview.widget.RecyclerView
import coil.load
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.async
import kotlinx.coroutines.withTimeoutOrNull

/**
 * صفحة الفيلم / المسلسل.
 * - عمودي: صورة كبيرة فوق (تمتد خلف شريط الساعة) ثم المعلومات والأزرار والحلقات.
 * - أفقي (والتلفزيون): عمودين — المعلومات والأزرار بجنب، والحلقات بجنب تتسحب لحالها.
 * الحلقات في RecyclerView: ما ينرسم إلا اللي ظاهر (سحب ناعم حتى مع مواسم طويلة).
 */
class DetailsActivity : Activity() {
    private val scope = MainScope()
    private var id = ""
    private var series = false
    private var name = ""
    private var icon = ""
    private var ext = "mp4"

    // الحالة (تبقى لما تقلب الجوال)
    private var kicker = ""
    /** الجوال (أسلوب Apple TV): المعلومات منفصلة — التصنيفات تحت الاسم، والسنة والمدة والتقييم تحت القصة */
    private var genres = ""
    private var yearTxt = ""
    private var durTxt = ""
    private var rateTxt = ""
    private fun setInfo(year: String, genre: String, rating: String, dur: String = "") {
        genres = genre.split(',', '/').map { it.trim() }.filter { it.isNotEmpty() }.take(2).joinToString(" · ")
        yearTxt = year.take(4)
        rateTxt = rating.toDoubleOrNull()?.takeIf { it > 0 }?.let { "%.1f".format(java.util.Locale.US, it) } ?: ""
        val p = dur.split(':').mapNotNull { it.trim().toIntOrNull() }
        durTxt = when {
            p.size >= 3 && p[0] > 0 -> "${p[0]}س ${p[1]}د"
            p.size >= 3 && p[1] > 0 -> "${p[1]}د"
            p.size == 2 && p[0] > 0 -> "${p[0]}د"
            else -> ""
        }
    }
    private var plot = ""
    /** بيانات إضافية (طاقم العمل، البلد، الجودة، الصوت…) — أقسام أسفل صفحة الجوال (زي Apple TV) */
    private var extra = DetailsExtra()
    /** بوستر بجودة عالية (TMDB) للصور الكبيرة بالصفحة — فاضي = صورة القائمة */
    private var bigPoster = ""
    private val bigImgs = mutableListOf<ImageView>()
    private val blurImgs = mutableListOf<ImageView>()
    private var rawInfo: org.json.JSONObject? = null
    /** بوستر TMDB وصل: يتبدل بمكانه بتلاشي خفيف وسريع (بدون إعادة بناء الصفحة) */
    private fun setBigPoster(u: String) {
        if (u == bigPoster) return
        bigPoster = u
        bigImgs.forEach { v -> v.loadBig(u, 1080, 1620) }
        blurImgs.forEach { v -> v.load(TMDB.preview(u)) { size(540, 810) } }
    }
    /** TMDB: نسخة أصغر تطلع بسرعة، والأصلية (نفس الصورة بجودة أعلى) تركب فوقها بدون رمشة */
    private fun ImageView.loadBig(u: String, w: Int, h: Int) {
        val small = TMDB.preview(u)
        if (small == u) { load(u) { size(w, h); crossfade(250) }; return }
        load(small) {
            size(w, h); crossfade(250)
            listener(onSuccess = { _, r ->
                if (bigPoster == u) load(u) { size(w, h); placeholderMemoryCacheKey(r.memoryCacheKey); crossfade(false) }
            })
        }
    }
    private var backdrop = ""
    private var plotOpen = false
    private var seasons: Map<Int, List<Episode>> = emptyMap()
    private var season = 1
    private var loaded = false
    private var hist: Map<String, HistoryItem> = emptyMap()

    // مسافات أشرطة النظام
    private var inL = 0; private var inT = 0; private var inR = 0; private var inB = 0

    private lateinit var root: FrameLayout
    private var dlBtn: LinearLayout? = null
    private var epList: RecyclerView? = null
    private val episodes = EpisodeAdapter()
    private val dlListener: (Dl?) -> Unit = { refreshDl() }

    /** التلفزيون: يمين/يسار ما يطلع فوق/تحت، والعكس */
    override fun dispatchKeyEvent(event: android.view.KeyEvent): Boolean {
        if (axisLocked(event)) return true
        return super.dispatchKeyEvent(event)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        C.resolve(this)
        // صفحة جديدة: ما ننقل «ارجع عمودي» قديم من مشغل سابق (كان يقلب الصفحة عمودي لحاله)
        VodHandoff.toPortrait = false
        requestedOrientation = android.content.pm.ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
        Glass.tv = isTv()
        window.decorView.layoutDirection = View.LAYOUT_DIRECTION_RTL
        edgeToEdge()
        installFocusMotion()
        id = intent.getStringExtra("id") ?: ""
        series = intent.getBooleanExtra("series", false)
        name = intent.getStringExtra("name") ?: ""
        icon = intent.getStringExtra("icon") ?: ""
        ext = intent.getStringExtra("ext") ?: "mp4"
        kicker = if (series) "مسلسل" else "فيلم"

        root = FrameLayout(this).apply { setBackgroundColor(C.BG) }
        // الجوال: ورا الصفحة صورة الصفحة اللي قبل — تبان وأنت تسحب الصفحة لتحت (زي يوتيوب)
        if (!isTv()) {
            // الصفحة شفافة من ورا (DetailsTheme): الصفحة الحقيقية اللي تحت تبان وأنت تسحب — إلا أندرويد 8.0 (صورة لها)
            stage = FrameLayout(this).apply { if (!seeThrough) setBackgroundColor(C.BG) }
            snapView = ImageView(this).apply { scaleType = ImageView.ScaleType.FIT_XY; visibility = View.GONE }
            shade = View(this).apply { setBackgroundColor(0xFF000000.toInt()); alpha = 0f; visibility = View.GONE }
            stage!!.addView(snapView, FrameLayout.LayoutParams(MATCH, MATCH))
            stage!!.addView(shade, FrameLayout.LayoutParams(MATCH, MATCH))
            stage!!.addView(root, FrameLayout.LayoutParams(MATCH, MATCH))
            // تفتح غامقة لين يتحمل المهم (البوستر وشعار الاسم) وبعدها تطلع كلها مرة وحدة (زي Apple TV)
            if (intent.getStringExtra("autoKey") == null && VodHandoff.player == null) {
                val cover = View(this).apply { setBackgroundColor(C.BG); isClickable = false }
                stage!!.addView(cover, FrameLayout.LayoutParams(MATCH, MATCH))
                prepareOpen(cover)
            }
            morphTitle = text("", 13.5f, C.TEXT, bold = true).apply { maxLines = 1; ellipsize = android.text.TextUtils.TruncateAt.END; textDirection = View.TEXT_DIRECTION_FIRST_STRONG }
            morphSub = text("", 11.5f, C.MUTED).apply { maxLines = 1; ellipsize = android.text.TextUtils.TruncateAt.END; textDirection = View.TEXT_DIRECTION_FIRST_STRONG }
            morphInfo = LinearLayout(this).apply {
                orientation = LinearLayout.VERTICAL; gravity = Gravity.CENTER_VERTICAL; alpha = 0f; visibility = View.GONE
                addView(morphTitle); addView(morphSub)
            }
            stage!!.addView(morphInfo, FrameLayout.LayoutParams(MATCH, dp(68)))
            setContentView(stage)
        } else if (Glass.on) {
            // ليكود جلاس: نفس قطرة التحديد اللي بالرئيسية فوق الصفحة (البطاقات: حلقات، مشابهة…)
            val shell = FrameLayout(this)
            shell.addView(root, FrameLayout.LayoutParams(MATCH, MATCH))
            Glass.FocusDroplet(shell, root)
            setContentView(shell)
        } else setContentView(root)
        root.onSystemInsets { l, t, r, b ->
            if (l != inL || t != inT || r != inR || b != inB) { inL = l; inT = t; inR = r; inB = b; renderSoon() }
        }
        hist = Store.history().associateBy { it.key }
        render()
        // جاي من المشغل الصغير (كبرته): نفس المشغل يرجع هنا ويكمل بدون إعادة تحميل
        if (intent.getBooleanExtra("fromDock", false)) {
            adoptDock()
            // تبدأ من مكان المشغل الصغير وتكبر لصفحة كاملة (نفس الحركة بالعكس)
            if (stage != null && mini != null) {
                // تكمل من النقطة اللي وصل لها إصبعك وأنت تسحب المربع لفوق (أو من المربع نفسه لو ضغطته)
                val from = intent.getFloatExtra("fromT", 1f).coerceIn(0f, 1f)
                val dragging = intent.getBooleanExtra("dragging", false)
                // أول رسمة للصفحة تكون بنفس شكل المربع وهو مكبر (بدون شاشة سودا ولا قفزة)، وبعدها تكمل
                root.viewTreeObserver.addOnPreDrawListener(object : android.view.ViewTreeObserver.OnPreDrawListener {
                    var tries = 0
                    override fun onPreDraw(): Boolean {
                        if ((root.width <= 0 || (miniBox?.width ?: 0) <= 0) && ++tries < 30) return false      // لسه ما انرسمت: ننتظر (ما نرسم الصفحة كاملة لحظة)
                        root.viewTreeObserver.removeOnPreDrawListener(this)
                        morphInfoText()
                        if (!dragging) { setMorph(from); root.post { animateMorph(0f) }; return true }
                        // إصبعك لسه على الشاشة: الصفحة تتبعه خطوة بخطوة، ولما تتركه تكمل
                        setMorph(MiniDock.dragT)
                        MiniDock.onDragMove = { t -> morphAnim?.cancel(); setMorph(t) }
                        MiniDock.onDragEnd = { t, v -> releaseDockDrag(t, v) }
                        MiniDock.pendingEnd?.let { (t, v) -> MiniDock.pendingEnd = null; releaseDockDrag(t, v) }
                        return true
                    }
                })
            }
        }

        // البوستر الكبير من TMDB على طول (ما ينتظر تفاصيل السيرفر)
        TMDB.init(this)
        // محفوظ من قبل: يبدأ يتحمل على طول (قبل: يستنى البحث = البوستر يطلع فجأة متأخر)
        TMDB.cachedPoster(id, series)?.let { setBigPoster(it) }
        logoUrl = TMDB.cachedLogo(id, series)
        loadTmdbExtras()
        // خلفية عريضة بدون كتابة من TMDB على طول (العرض بالجوال/التابلت، والتلفزيون)
        if (isTv()) TMDB.cachedBackdrop(id, series)?.let { c -> tvBdDone = true; if (c.isNotEmpty()) backdrop = c }
        scope.launch {
            val b = withContext(Bg.io) { runCatching { TMDB.backdrop(id, series, name, null) }.getOrNull() }
            if (b != null) backdrop = b
            if (isTv()) { tvBdDone = true; tvBg?.let { loadTvBg(it) }; return@launch }
            b ?: return@launch
            wideBgs.forEach { v -> v.load(b) { size(1280, 720); crossfade(250) } }
        }
        // التلفزيون: الموقع تأخر = صورة السيرفر (ما تبقى الشاشة فاضية)
        if (isTv()) scope.launch { delay(1500); if (!tvBdDone) { tvBdDone = true; tvBg?.let { loadTvBg(it) } } }
        scope.launch {
            if (logoUrl == null) {
                logoUrl = withContext(Bg.io) { runCatching { TMDB.logo(id, series, name, null) }.getOrNull() } ?: ""
                if (loaded) renderSoon()
            }
            // التيزر ورا البوستر الكبير: بعد ما تستقر الصفحة
            delay(800)
            teaserIds = withContext(Bg.io) { runCatching { TMDB.trailerList(id, series, name, null, teaserFirst = true, vertical = true) }.getOrNull() }.orEmpty()
            startTeaser()
        }
        scope.launch {
            val tm = withContext(Bg.io) { runCatching { TMDB.poster(id, series, name, null) }.getOrNull() }
            setBigPoster(tm ?: tmdbHiRes(icon))          // ما لقى: صورة السيرفر
        }
        if (Session.api == null) Store.current?.let { Session.open(this, it) }
        val api = Session.api ?: return finish()
        // "متابعة المشاهدة" من الرئيسية: يشتغل على طول من نفس المكان (عمودي = المشغل الصغير)
        val autoKey = intent.getStringExtra("autoKey")
        intent.getStringExtra("autoUrl")?.let { u ->
            if (autoKey != null) play(u, autoKey, name, intent.getStringExtra("autoSub") ?: "", Store.resumePoint(autoKey), intent.getStringExtra("autoType") ?: "movie")
        }
        scope.launch {
            try {
                if (series) {
                    val (info, s) = withContext(Dispatchers.IO) { api.seriesInfo(id) }
                    plot = info.optString("plot")
                    tmPlot?.let { plot = it }      // القصة بالعربي (TMDB) لها الأولوية
                    trailer = info.optString("youtube_trailer")
                    // خلفية TMDB اللي بدون كتابة (لو وصلت قبل) لها الأولوية
                    if (!backdrop.contains("/t/p/w1280/")) backdrop = info.optJSONArray("backdrop_path")?.optString(0).orEmpty()
                    if (isTv()) withContext(Bg.io) { runCatching { TMDB.backdrop(id, series, name, info) }.getOrNull() }?.let { backdrop = it }
                    kicker = meta(info.optString("releaseDate").take(4), info.optString("genre"), info.optString("rating"))
                    setInfo(info.optString("releaseDate"), info.optString("genre"), info.optString("rating"))
                    extra = DetailsExtra(info); rawInfo = info
                    seasons = s
                    season = seriesResume()?.first?.season ?: s.keys.firstOrNull() ?: 1
                    // شغال من "متابعة المشاهدة": نجهز الحلقة السابقة/التالية وتعلم المقدمة والتتر
                    if (autoKey != null) s.values.flatten().firstOrNull { "ep:${it.id}" == autoKey }?.let { e ->
                        SeriesQueue.set(id, name, s, e); season = e.season; updateMiniNav()
                    }
                    // "متابعة المشاهدة" وخلصت الحلقة: نشغل التالية على طول
                    if (intent.getBooleanExtra("autoResume", false) && mini == null) seriesResume()?.first?.let { e -> season = e.season; pendingPlay = e }
                } else {
                    val info = withContext(Dispatchers.IO) { api.vodInfo(id) }
                    plot = info.optString("plot").ifEmpty { info.optString("description") }
                    tmPlot?.let { plot = it }      // القصة بالعربي (TMDB) لها الأولوية
                    trailer = info.optString("youtube_trailer").ifEmpty { info.optString("trailer") }
                    kicker = meta(info.optString("releasedate").take(4), info.optString("genre"), info.optString("rating"), info.optString("duration"))
                    setInfo(info.optString("releasedate"), info.optString("genre"), info.optString("rating"), info.optString("duration"))
                    extra = DetailsExtra(info); rawInfo = info
                    if (isTv()) withContext(Bg.io) { runCatching { TMDB.backdrop(id, series, name, info) }.getOrNull() }?.let { backdrop = it }
                }
            } catch (e: Exception) {
                plot = e.message ?: "تعذر تحميل التفاصيل"
            }
            // التريلرات الرسمية من TMDB (أول)، وتريلر السيرفر بعدها — محفوظة من قبل = على طول
            withTimeoutOrNull(1500) {
                withContext(Bg.io) { runCatching { TMDB.trailerList(id, series, name, rawInfo) }.getOrNull() }
            }?.takeIf { it.isNotEmpty() }?.let { trailer = it }
            loaded = true
            renderSoon()
            pendingPlay?.let { pendingPlay = null; playEpisode(it) }
            // ما لقى بالاسم: برقم TMDB من السيرفر
            if (bigPoster.isEmpty() || bigPoster == tmdbHiRes(icon)) {
                val tm = withContext(Bg.io) { runCatching { TMDB.poster(id, series, name, rawInfo) }.getOrNull() }
                if (tm != null) setBigPoster(tm)
            }
        }
    }

    /** التيزر ورا البوستر الكبير (زي الرئيسية): مكانه ثابت (ما ينبني من جديد مع الصفحة) */
    private val teaserSlot by lazy { FrameLayout(this) }
    /** ظل جهة الكتابة بالعرض: أسود (صورة) ↔ رمادي (التيزر شغال) */
    private var sideBlack: View? = null
    private var sideGray: View? = null
    private var sideBlur: View? = null
    private fun teaserShade(on: Boolean) {
        sideGray?.animate()?.alpha(if (on) 1f else 0f)?.setDuration(900)?.start()
        sideBlack?.animate()?.alpha(if (on) 0.35f else 1f)?.setDuration(900)?.start()
    }
    private var teaserWeb: android.webkit.WebView? = null
    /** أكواد يوتيوب (التيزر أول وبعده التريلر) — "" = ما فيه */
    private var teaserIds = ""
    /** شعار اسم الفيلم: null = ينتظر، "" = ما فيه */
    private var logoUrl: String? = null
    private fun startTeaser() {
        if (!Store.heroTrailer || teaserIds.isEmpty() || teaserWeb != null || paused || mini != null || teaserSlot.parent == null) return
        teaserWeb = HeroTeaser.start(this, teaserSlot, teaserIds, onVisible = { on -> teaserShown = on; HeroTeaser.showButton(teaserMute, on); teaserShade(on); if (on && teaserCovered) HeroTeaser.cover(teaserWeb, true) }) { stopTeaser(); teaserIds = "" }
    }
    /** تمرير الصفحة: لما المحتوى يغطي أكثر من نص الإعلان، التيزر يكتم (ويرجع صوته لما ترجع فوق) */
    private var teaserCovered = false
    private fun bindCover(sc: ScrollView) {
        sc.setOnScrollChangeListener { _, _, y, _, _ ->
            val cov = y > resources.displayMetrics.widthPixels * 0.6f
            if (cov != teaserCovered) { teaserCovered = cov; HeroTeaser.cover(teaserWeb, cov) }
        }
    }
    private fun stopTeaser() { HeroTeaser.stop(teaserWeb); teaserWeb = null; teaserShown = false; HeroTeaser.showButton(teaserMute, false) }
    /** زر الصوت الحالي (ينبني مع الصفحة) — يطلع على طول لو التيزر شغال */
    private var teaserMute: View? = null
    private var teaserShown = false
    private fun muteBtn(b: View) { teaserMute = b; if (teaserShown) HeroTeaser.showButton(b, true) }

    /** يجهز البوستر الكبير (النسخة السريعة) وشعار الاسم بالذاكرة — بحد أقصى ١٫٥ ث — وبعدها تطلع الصفحة */
    private fun prepareOpen(cover: View) {
        TMDB.init(this)
        val loader = coil.Coil.imageLoader(this)
        suspend fun pre(u: String, w: Int, h: Int) = loader.execute(coil.request.ImageRequest.Builder(this).data(u).size(w, h).build())
        scope.launch {
            withTimeoutOrNull(1500) {
                val p = async(Bg.io) { TMDB.poster(id, series, name, null)?.let { pre(TMDB.preview(it), 1080, 1620) } }
                val l = async(Bg.io) { TMDB.logo(id, series, name, null)?.takeIf { it.isNotEmpty() }?.let { pre(it, 1000, 400) } }
                p.await(); l.await()
            }
            // الشعار وصل: الصفحة تنبني فيه (بدل الاسم المخفي)
            TMDB.cachedLogo(id, series)?.let { if (logoUrl == null) { logoUrl = it; renderSoon() } }
            cover.animate().alpha(0f).setDuration(350).withEndAction { (cover.parent as? ViewGroup)?.removeView(cover) }.start()
        }
    }

    // ---------- من TMDB (زي Apple TV): الطاقم بصورهم، الحلقات بصورها ووصفها، كل الإعلانات، والسلسلة ----------
    private var tmCast: List<TMDB.Person> = emptyList()
    /** القصة بالعربي من TMDB (لها الأولوية على قصة السيرفر) */
    private var tmPlot: String? = null
    private var tmVideos: List<TMDB.Video> = emptyList()
    private var tmCollection: TMDB.Collection? = null
    private val tmSeasons = HashMap<Int, Map<Int, TMDB.Ep>>()
    private val tmLoading = HashSet<Int>()
    private var pickedTrailer: String? = null
    private fun loadTmdbExtras() {
        TMDB.init(this)
        scope.launch {
            launch {
                val o = withContext(Bg.io) { runCatching { TMDB.overview(id, series, name) }.getOrNull() } ?: return@launch
                tmPlot = o; plot = o; if (loaded) renderSoon()
            }
            val r = withContext(Bg.io) {
                Triple(runCatching { TMDB.credits(id, series, name) }.getOrDefault(emptyList()),
                    runCatching { TMDB.videos(id, series, name) }.getOrDefault(emptyList()),
                    if (series) null else runCatching { TMDB.collection(id, name) }.getOrNull())
            }
            tmCast = r.first; tmVideos = r.second; tmCollection = r.third
            if (r.first.isNotEmpty() || r.second.isNotEmpty() || r.third != null) renderSoon()
        }
    }
    /** حلقات الموسم المعروض من TMDB (مرة وحدة لكل موسم) — توصل = البطاقات تتحدث */
    private fun ensureSeason() {
        if (!series || tmSeasons.containsKey(season) || !tmLoading.add(season)) return
        val n = season
        scope.launch {
            val m = withContext(Bg.io) { runCatching { TMDB.season(id, name, n) }.getOrDefault(emptyMap()) }
            tmLoading.remove(n)
            if (m.isEmpty()) return@launch
            tmSeasons[n] = m
            if (n == season) episodes.refreshRows()
        }
    }

    /** أجزاء السلسلة: كل جزء بصورته وسنته — اللي موجود بالسيرفر ينفتح، والباقي باهت «غير متوفر» */
    private fun showCollection(c: TMDB.Collection) {
        scope.launch {
            val movies = withContext(Bg.io) { runCatching { Session.api?.vods(false) }.getOrNull().orEmpty() }
            val d = android.app.Dialog(this@DetailsActivity)
            val list = LinearLayout(this@DetailsActivity).apply { orientation = LinearLayout.VERTICAL; setPadding(dp(18), dp(18), dp(18), dp(18)) }
            list.addView(text(c.name, 18f, C.TEXT, bold = true, lines = 2).apply { textDirection = View.TEXT_DIRECTION_FIRST_STRONG }, lp(MATCH, WRAP).apply { bottomMargin = dp(10) })
            c.parts.forEach { p ->
                val v = TMDB.match(p.title, p.year, movies)
                val mine = v?.id == id
                list.addView(LinearLayout(this@DetailsActivity).apply {
                    orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL; setPadding(0, dp(6), 0, dp(6))
                    alpha = if (v == null) 0.45f else 1f
                    addView(ImageView(this@DetailsActivity).apply {
                        scaleType = ImageView.ScaleType.CENTER_CROP; background = rounded(C.SURFACE3, dpf(8f)); clipToOutline = true
                        load(p.poster.ifEmpty { null }) { size(160, 240) }
                    }, lp(dp(54), dp(81)))
                    addView(LinearLayout(this@DetailsActivity).apply {
                        orientation = LinearLayout.VERTICAL; setPadding(dp(12), 0, 0, 0)
                        addView(text(p.title, 15f, C.TEXT, bold = true, lines = 2).apply { textDirection = View.TEXT_DIRECTION_FIRST_STRONG })
                        addView(text(p.year, 13f, C.MUTED))
                        if (mine) addView(text("تشاهد هذا الجزء", 12f, C.TEXT2, bold = true)) else if (v == null) addView(text("غير متوفر", 12f, C.MUTED))
                    }, lp(0, WRAP, 1f))
                    if (v != null && !mine) {
                        isClickable = true; isFocusable = true; background = focusBg(radius = 10)
                        setOnClickListener {
                            d.dismiss()
                            startActivity(Intent(this@DetailsActivity, DetailsActivity::class.java)
                                .putExtra("id", v.id).putExtra("series", false).putExtra("name", v.name)
                                .putExtra("icon", v.icon).putExtra("ext", v.ext))
                        }
                    }
                }, lp(MATCH, WRAP))
            }
            val sc = ScrollView(this@DetailsActivity).apply { addView(list); background = rounded(0xFF1C1F25.toInt(), dpf(20f)); layoutDirection = View.LAYOUT_DIRECTION_RTL }
            d.requestWindowFeature(android.view.Window.FEATURE_NO_TITLE)
            d.setContentView(sc)
            d.window?.setBackgroundDrawable(android.graphics.drawable.ColorDrawable(0))
            d.window?.setLayout(minOf(dp(420), resources.displayMetrics.widthPixels - dp(32)), (resources.displayMetrics.heightPixels * 0.7f).toInt())
            d.installFocusInk()
            d.show()
        }
    }

    private var pendingPlay: Episode? = null
    /** التريلر (يوتيوب) من بيانات السيرفر — فاضي = ما فيه */
    private var trailer = ""
    /** التريلر الأول (الرسمي) — هو اللي يشتغل؛ ولو يوتيوب يمنع تضمينه يفتح بيوتيوب نفسه */
    private val trailerFirst get() = trailer.split(',').first().trim()

    /** يفتح التريلر داخل التطبيق (ولو يوتيوب رفض = تطبيق يوتيوب/المتصفح) */
    private fun openTrailer() {
        val t = pickedTrailer?.also { pickedTrailer = null } ?: trailerFirst
        if (t.isNotEmpty()) TrailerActivity.open(this, t)
    }

    /** تبديل حلقة: نحدث القائمة بس (التحديد والتقدم) بدل ما نبني الصفحة كلها من جديد. */
    private fun refreshEpisodes(oldSeason: Int) {
        if (wide || epList == null || season != oldSeason) { render(); return }
        episodes.refreshRows()
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        // ملء الشاشة بنفس الصفحة (زر التكبير/التصغير)
        if (fsPending == 1 && landscape) { fsEntered(); return }
        if (fsPending == -1 && !landscape) { fsExited(); return }
        // لفيت الجوال بيدك وهو يشتغل: يدخل/يطلع من ملء الشاشة بدون حركتنا (أندرويد يلف)
        if (!isTv() && mini != null && landscape && !fs && !portraitLocked) {
            setWindowOpaque(true)
            fs = true; immersive(true); miniBar?.fullscreenMode = true; render(); slotBack?.visibility = View.GONE; return
        }
        if (fs && !landscape) { fs = false; immersive(false); miniBar?.fullscreenMode = false; render(); root.postDelayed({ if (!fs && !landscape) setWindowOpaque(false) }, 400); return }
        if (mini != null && wide && System.currentTimeMillis() - resumedAt > 3000) goFull()      // (احتياط)
        else if (!wide && backToMini != null && System.currentTimeMillis() - resumedAt < 3000) { render(); resumeMini() }
        else render()
    }

    private fun meta(year: String, genre: String, rating: String, dur: String = ""): String =
        listOf(if (series) "مسلسل" else "فيلم", year, genre.split(",").firstOrNull()?.trim() ?: "",
            rating.toDoubleOrNull()?.takeIf { it > 0 }?.let { "★ %.1f".format(java.util.Locale.US, it) } ?: "", dur.take(5))
            .filter { it.isNotEmpty() }.joinToString(" · ")

    // =====================================================================
    // البناء
    private val wide get() = isTv() || (landscape && !fs)

    // ---------- ملء الشاشة بنفس الصفحة (زي يوتيوب): نفس المشغل ونفس الصورة، بدون صفحة جديدة ----------
    private var fs = false
    private var fsPending = 0            // 1 = داخل لملء الشاشة، -1 = طالع منه (ننتظر لف الشاشة)
    private var exitSign = 1f            // اتجاه اللفة بالرجوع (حسب اتجاه الجوال الأفقي)

    private fun immersive(on: Boolean) {
        @Suppress("DEPRECATION")
        window.decorView.systemUiVisibility = if (on) (View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY or View.SYSTEM_UI_FLAG_FULLSCREEN
            or View.SYSTEM_UI_FLAG_HIDE_NAVIGATION or View.SYSTEM_UI_FLAG_LAYOUT_STABLE
            or View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION or View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN)
        else (View.SYSTEM_UI_FLAG_LAYOUT_STABLE or View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN or View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION)
    }

    /** يكبر ويلف (الحركة أ) ثم الشاشة تلف فورا — والصورة أصلا بمكانها النهائي = بدون قفزة. */
    private fun enterFs() {
        if (fs || animating || mini == null || isTv()) return
        val g = fsBegin()
        if (g == null) {
            fsPending = 1; setWindowOpaque(true); setRotationAnim(rotationJumpcut)
            requestedOrientation = android.content.pm.ActivityInfo.SCREEN_ORIENTATION_LANDSCAPE; return
        }
        fsCommit(g, 0f)
    }

    // ---------- التكبير مع الإصبع: تسحب المشغل لفوق = يكبر ويلف شوي شوي، وتتركه = يكمل أو يرجع ----------
    private class FsDrag(val box: View, val dim: View, val ty: Float, val scale: Float, val s0: Float)
    private var fsAnim: android.animation.ValueAnimator? = null

    /** نجهز الحركة: الفيديو فوق كل شي وخلفية سودا وراه (بشفافية صفر) */
    private fun fsBegin(): FsDrag? {
        if (fs || animating || mini == null || isTv()) return null
        val box = miniBox ?: return null; val slot = topSlot ?: return null
        if (root.width == 0 || box.width == 0) return null
        setWindowOpaque(true)
        setRotationAnim(rotationJumpcut)
        val W = root.width.toFloat(); val H = root.height.toFloat()
        val bw = box.width.toFloat(); val bh = box.height.toFloat()
        val bl = IntArray(2); val rl = IntArray(2)
        box.getLocationInWindow(bl); root.getLocationInWindow(rl)
        val cy = bl[1] - rl[1] + bh / 2f
        val scale = minOf(H / bw, W / bh)        // بعد اللف: عرض الفيديو = عرض الشاشة الأفقي بالضبط
        root.clipChildren = false; slot.clipChildren = false
        val d = View(this).apply { setBackgroundColor(0xFF000000.toInt()); alpha = 0f }
        root.addView(d, FrameLayout.LayoutParams(MATCH, MATCH)); dim = d
        slot.bringToFront()
        miniBar?.visibility = View.INVISIBLE; slotBack?.visibility = View.INVISIBLE
        return FsDrag(box, d, H / 2f - cy, scale, box.scaleX)
    }

    /** 0 = مكانه عمودي، 1 = يملى الشاشة بالعرض */
    private fun fsApply(g: FsDrag, p: Float) {
        g.box.translationY = g.ty * p
        g.box.rotation = 90f * p
        val sc = g.s0 + (g.scale - g.s0) * p          // يبدأ من حجمه الحالي (لو كبر شوي وأنت تسحب)
        g.box.scaleX = sc; g.box.scaleY = sc
        g.dim.alpha = minOf(1f, p * 1.3f)
    }

    /** يكمل لملء الشاشة ثم تلف الشاشة أفقي */
    private fun fsCommit(g: FsDrag, from: Float) {
        fsPending = 1
        animating = true
        fsAnim?.cancel()
        fsAnim = android.animation.ValueAnimator.ofFloat(from, 1f).apply {
            duration = (420 * (1f - from) + 120).toLong()
            interpolator = android.view.animation.PathInterpolator(0.2f, 0.8f, 0.2f, 1f)
            addUpdateListener { fsApply(g, it.animatedValue as Float) }
            addListener(object : android.animation.AnimatorListenerAdapter() {
                override fun onAnimationEnd(a: android.animation.Animator) {
                    animating = false
                    requestedOrientation = android.content.pm.ActivityInfo.SCREEN_ORIENTATION_LANDSCAPE
                    fsTimeout()
                }
            })
            start()
        }
    }

    /** زي يوتيوب: تسحب لفوق = الفيديو يكبر شوي مع إصبعك (بمقاومة)، تتركه بعد سحبة واضحة = ملء الشاشة بنفس حركة زر التكبير */
    private fun onFsDrag(up: Float, ended: Boolean) {
        val box = miniBox ?: return
        if (!ended) {
            box.animate().cancel()
            box.pivotX = box.width / 2f; box.pivotY = box.height / 2f
            val s = 1f + 0.12f * (up / (up + dp(160)))
            box.scaleX = s; box.scaleY = s
            return
        }
        if (up > dp(60)) { enterFs(); return }
        box.animate().scaleX(1f).scaleY(1f).setDuration(320)
            .setInterpolator(android.view.animation.OvershootInterpolator(1.6f)).start()
    }

    /** يرجع عمودي: الشاشة تلف فورا والفيديو يبدأ بنفس شكله الأفقي ثم يلف ويصغر لمكانه. */
    private fun exitFs() {
        if (!fs || animating) return
        // الأفقي: ما نرجع لصفحة عمودية فيها المشغل — نوقف المشغل ونبقى بصفحة الفلم الأفقية
        saveMini(); stopMini()
        fsPending = 0
        setWindowOpaque(false)
        render()
    }

    /** لو لف الشاشة ما وصل (نادر): نكمل على كل حال. */
    private fun fsTimeout() {
        val want = fsPending
        root.postDelayed({ if (fsPending == want && want != 0) onConfigurationChanged(resources.configuration) }, 1500)
    }

    /** بعد ما الشاشة لفت أفقي: الفيديو يملى الشاشة بدون حركة (هو أصلا بنفس الشكل). */
    private fun fsEntered() {
        fsPending = 0
        fs = true
        immersive(true)
        miniBar?.fullscreenMode = true
        render()
        val box = miniBox ?: return
        root.viewTreeObserver.addOnPreDrawListener(object : android.view.ViewTreeObserver.OnPreDrawListener {
            override fun onPreDraw(): Boolean {
                root.viewTreeObserver.removeOnPreDrawListener(this)
                resetBox(box); slotBack?.visibility = View.GONE
                setRotationAnim(rotationJumpcut)
                return true
            }
        })
        // بعد شوي: نسمح يقلب للأفقي الثاني حسب مسكة الجوال
        root.postDelayed({ if (fs) requestedOrientation = android.content.pm.ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE }, 1500)
    }

    /** بعد ما الشاشة لفت عمودي: نبدأ الفيديو بشكله الأفقي ثم يلف ويصغر لمكانه (عكس الحركة). */
    private fun fsExited() {
        fsPending = 0
        fs = false
        immersive(false)
        miniBar?.fullscreenMode = false
        render()
        val box = miniBox ?: return
        root.viewTreeObserver.addOnPreDrawListener(object : android.view.ViewTreeObserver.OnPreDrawListener {
            override fun onPreDraw(): Boolean {
                root.viewTreeObserver.removeOnPreDrawListener(this)
                val slot = topSlot ?: return true
                val W = root.width.toFloat(); val H = root.height.toFloat()
                val bw = box.width.toFloat(); val bh = box.height.toFloat()
                if (W == 0f || bw == 0f) return true
                val bl = IntArray(2); val rl = IntArray(2)
                box.getLocationInWindow(bl); root.getLocationInWindow(rl)
                val cy = bl[1] - rl[1] - box.translationY + bh / 2f
                val scale = minOf(H / bw, W / bh)
                root.clipChildren = false; slot.clipChildren = false
                val d = dim?.takeIf { it.parent === root } ?: View(this@DetailsActivity).apply { setBackgroundColor(0xFF000000.toInt()) }.also {
                    root.addView(it, FrameLayout.LayoutParams(MATCH, MATCH)); dim = it
                }
                d.alpha = 1f
                slot.bringToFront()
                box.translationY = H / 2f - cy; box.rotation = 90f * exitSign; box.scaleX = scale; box.scaleY = scale
                miniBar?.visibility = View.INVISIBLE
                box.post { animateBack(box) }
                return true
            }
        })
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus && fs) immersive(true)
    }

    @Deprecated("Deprecated in Java")
    override fun onBackPressed() {
        if (fs) { exitFs(); return }           // رجوع بملء الشاشة = تصغير (زي يوتيوب)
        if (!isTv() && !wide && mini != null) { if (morphAnim == null) collapseToDock(); return }     // رجوع وهو شغال (الجوال) = الصفحة تنزل وتصير المشغل الصغير
        if (shrinkToPoster()) return
        @Suppress("DEPRECATION")
        super.onBackPressed()
    }

    /**
     * الجوال (أسلوب Apple TV): الرجوع = الصفحة تتصغر وترجع لمكان البوستر اللي فتحتها منه، وتنقص بمقاسه وزواياه.
     * (النافذة شفافة من ورا = الصفحة اللي تحت تبان وقت الحركة) — غير كذا الرجوع العادي.
     */
    private var shrinking = false
    private var pullRad = 0f
    private val pullClip = android.graphics.Rect()

    /** الصفحة كبطاقة: نقصها بزوايا دائرية (تتغير مع السحب والرجوع) */
    private fun cardOutline(v: View) {
        if (v.getTag(R.id.ios_row) == "card") return
        v.setTag(R.id.ios_row, "card")
        v.outlineProvider = object : android.view.ViewOutlineProvider() {
            override fun getOutline(view: View, o: android.graphics.Outline) {
                if (pullClip.isEmpty) o.setRoundRect(0, 0, view.width, view.height, pullRad) else o.setRoundRect(pullClip, pullRad)
            }
        }
        v.clipToOutline = true
    }

    private fun shrinkToPoster(): Boolean {
        val r = intent.getIntArrayExtra("src")
        if (shrinking) return true
        if (isTv() || wide || !seeThrough || opaqueNow) return false
        val v = root
        if (v.width <= 0 || v.height <= 0) return false
        val hasSrc = r != null && r.size >= 4 && r[2] > 0
        if (!hasSrc && v.scaleX == 1f) return false             // ما انفتحت من بوستر وما سحبتها: الرجوع العادي
        // مكان الصفحة بدون الحركة (مكان الأب + مكانها فيه)
        val pl = IntArray(2); (v.parent as View).getLocationOnScreen(pl)
        val lx = pl[0] + v.left; val ly = pl[1] + v.top
        // الحالة الحالية (لو كانت تنسحب كبطاقة) بنقطة ارتكاز (0،0) — بدون أي قفزة
        val s0 = v.scaleX
        val tx0 = v.pivotX * (1 - s0) + v.translationX
        val ty0 = v.pivotY * (1 - s0) + v.translationY
        v.pivotX = 0f; v.pivotY = 0f; v.translationX = tx0; v.translationY = ty0
        val s1: Float; val tx1: Float; val ty1: Float; val clipH1: Int; val rad1: Float
        if (hasSrc) {
            s1 = r!![2].toFloat() / v.width
            tx1 = (r[0] - lx).toFloat(); ty1 = (r[1] - ly).toFloat()
            clipH1 = (r[3] / s1).toInt().coerceAtMost(v.height)
            rad1 = dpf(10f) / s1
        } else {
            // بدون بوستر: تصغر بالنص وتختفي
            s1 = 0.6f; tx1 = v.width * 0.2f; ty1 = v.height * 0.2f; clipH1 = v.height; rad1 = dpf(40f) / s1
        }
        val rad0 = pullRad
        shrinking = true
        cardOutline(v)
        val a0 = v.alpha
        android.animation.ValueAnimator.ofFloat(0f, 1f).apply {
            duration = 360
            interpolator = android.view.animation.PathInterpolator(0.3f, 0f, 0f, 1f)
            addUpdateListener { an ->
                val t = an.animatedValue as Float
                val sc = s0 + (s1 - s0) * t
                v.scaleX = sc; v.scaleY = sc
                v.translationX = tx0 + (tx1 - tx0) * t; v.translationY = ty0 + (ty1 - ty0) * t
                pullClip.set(0, 0, v.width, (v.height + (clipH1 - v.height) * t).toInt())
                pullRad = rad0 + (rad1 - rad0) * t
                v.invalidateOutline()
                v.alpha = if (hasSrc) (if (t < 0.6f) a0 else a0 * (1f - (t - 0.6f) / 0.4f * 0.7f)) else a0 * (1f - t)
            }
            addListener(object : android.animation.AnimatorListenerAdapter() {
                override fun onAnimationEnd(an: android.animation.Animator) {
                    v.visibility = View.INVISIBLE
                    finish()
                    @Suppress("DEPRECATION") overridePendingTransition(0, 0)
                }
            })
            start()
        }
        return true
    }

    // ---------- سحب الصفحة لتحت (أسلوب Apple TV): تصغر وتصير بطاقة تتبع إصبعك، وتفلتها = ترجع للبوستر ----------
    private var pullDownY = 0f; private var pullDownX = 0f
    private var pulling = false; private var pullCandidate = false
    private var pullAmt = 0f
    private var pullVel: android.view.VelocityTracker? = null

    private fun pullAllowed() = !isTv() && !wide && mini == null && !shrinking && seeThrough && !opaqueNow && morphAnim == null

    private fun applyPull(p: Float) {
        val v = root
        pullAmt = p
        val frac = (p / v.height.coerceAtLeast(1)).coerceIn(0f, 1f)
        val sc = 1f - frac * 0.5f
        v.pivotX = v.width / 2f; v.pivotY = v.height / 2f
        v.scaleX = sc; v.scaleY = sc
        v.translationX = 0f; v.translationY = p * 0.45f
        cardOutline(v)
        pullClip.setEmpty()
        pullRad = (dpf(44f) * minOf(1f, p / dp(40))) / sc
        v.invalidateOutline()
    }

    override fun dispatchTouchEvent(ev: android.view.MotionEvent): Boolean {
        stretchTouch(ev)
        if (!pullAllowed()) return super.dispatchTouchEvent(ev)
        when (ev.actionMasked) {
            android.view.MotionEvent.ACTION_DOWN -> {
                pullDownY = ev.rawY; pullDownX = ev.rawX; pulling = false
                // من البوستر فوق بس، والصفحة بأولها (نفس الآيفون)
                pullCandidate = (phoneScroll?.scrollY ?: 0) <= 0 && ev.rawY < resources.displayMetrics.widthPixels * 1.5f - dp(60)
                pullVel?.recycle(); pullVel = android.view.VelocityTracker.obtain()
            }
        }
        pullVel?.addMovement(ev)
        when (ev.actionMasked) {
            android.view.MotionEvent.ACTION_MOVE -> {
                val dy = ev.rawY - pullDownY; val dx = ev.rawX - pullDownX
                // أقل حساسية: سحبة واضحة لتحت (٣٠dp ومستقيمة) قبل ما تبدأ الصفحة تتحرك
                if (!pulling && pullCandidate && dy > dp(30) && dy > kotlin.math.abs(dx) * 2f) {
                    pulling = true; pullDownY = ev.rawY
                    val c = android.view.MotionEvent.obtain(ev).apply { action = android.view.MotionEvent.ACTION_CANCEL }
                    super.dispatchTouchEvent(c); c.recycle()
                }
                if (pulling) { applyPull(maxOf(0f, ev.rawY - pullDownY)); return true }
            }
            android.view.MotionEvent.ACTION_UP, android.view.MotionEvent.ACTION_CANCEL -> if (pulling) {
                pulling = false
                pullVel?.computeCurrentVelocity(1000)
                val vy = pullVel?.yVelocity ?: 0f
                // تقفل بس لو سحبت مسافة واضحة، أو سحبة سريعة بعد مسافة معقولة (قبل: ١١٠dp أو أي رمية)
                if (pullAmt > dp(170) || (pullAmt > dp(70) && vy > dp(1800))) { if (!shrinkToPoster()) finish() }
                else {
                    val from = pullAmt
                    android.animation.ValueAnimator.ofFloat(1f, 0f).apply {
                        duration = 260; interpolator = android.view.animation.DecelerateInterpolator()
                        addUpdateListener { applyPull(from * (it.animatedValue as Float)) }
                        addListener(object : android.animation.AnimatorListenerAdapter() {
                            override fun onAnimationEnd(a: android.animation.Animator) {
                                root.scaleX = 1f; root.scaleY = 1f; root.translationY = 0f; pullRad = 0f; root.invalidateOutline()
                            }
                        })
                        start()
                    }
                }
                return true
            }
        }
        return super.dispatchTouchEvent(ev)
    }

    // عمودي ووقت التشغيل: مكان ثابت فوق للمشغل. ما ينبني من جديد ولا ينتقل (= بدون ومضة سودا)،
    // والقائمة تحته بس اللي تتحرك.
    private var topSlot: FrameLayout? = null
    private var slotBack: View? = null

    /** إعادة بناء مؤجلة: بيانات الصفحة توصل متتابعة (الشعار، القصة، الممثلين…) وكل وحدة كانت تبني الصفحة من جديد = الأزرار ترمش.
     *  بالتلفزيون نجمعها كلها في بناء واحد */
    private val soonRender = Runnable { render() }
    private fun renderSoon() {
        if (!isTv()) { render(); return }
        root.removeCallbacks(soonRender)
        root.postDelayed(soonRender, 250)
    }

    private fun render() {
        root.removeCallbacks(soonRender)
        bigImgs.clear(); blurImgs.clear()
        val focusTag = root.findFocus()?.tag as? String
        if (phoneCards && episodes.items.isNotEmpty()) epList?.let { rv -> rv.layoutManager?.onSaveInstanceState()?.let { epScroll = it; epScrollSeason = season } }
        epList?.adapter = null          // القائمة القديمة تفك ارتباطها قبل ما نبني الجديدة
        val keep = if (!wide && (miniBox ?: handedBox) != null) topSlot else null
        for (i in root.childCount - 1 downTo 0) if (root.getChildAt(i) !== keep) root.removeViewAt(i)
        if (keep == null) { topSlot = null; slotBack = null }
        dlBtn = null; epList = null
        if (wide) renderWide() else renderTall()
        ensureSeason()
        if (!wide) (miniBox ?: handedBox)?.let { b -> if (miniBox != null && b.rotation != 0f && !animating) b.post { animateBack(b) } }
        refreshDl()
        // التلفزيون (المسلسل): أول ما تفتح الصفحة التحديد يكون على الحلقة اللي تكمل منها
        if (tvCards && loaded && !epFocusedOnce && (focusTag == null || focusTag == "primary") && focusResumeEp()) return
        val target: View? = focusTag?.let { root.findViewWithTag<View?>(it) } ?: root.findViewWithTag<View?>("primary")
        target?.post { target.requestFocus() }
    }

    /** عمودي: صورة كبيرة فوق ثم كل شي تحت بعض. */
    private fun renderTall() {
        heroView = null; heroArt.clear(); heroTop.clear(); stretchAmt = 0f
        val heroH = resources.displayMetrics.widthPixels * 9 / 16 + inT
        val head = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
        val mv = miniBox ?: handedBox
        val fixed = mv != null
        if (mv != null) {
            // المشغل ثابت فوق (خارج القائمة): نفس المكان، ما نفكه ولا ننقله
            val slot = topSlot ?: FrameLayout(this).also { s ->
                s.setBackgroundColor(0xFF000000.toInt())
                topSlot = s
                root.addView(s, 0, FrameLayout.LayoutParams(MATCH, heroH))
            }
            // ملء الشاشة: نفس المكان يكبر لكل الشاشة (بدون ما ننقل الصورة)
            val slotH = if (fs) MATCH else heroH
            val top = if (fs) 0 else inT
            (slot.layoutParams as FrameLayout.LayoutParams).let { if (it.height != slotH) { it.height = slotH; slot.layoutParams = it } }
            if (mv.parent !== slot) {
                (mv.parent as? ViewGroup)?.removeView(mv)
                slot.addView(mv, 0, FrameLayout.LayoutParams(MATCH, MATCH).apply { topMargin = top })
            } else (mv.layoutParams as FrameLayout.LayoutParams).let { if (it.topMargin != top) { it.topMargin = top; mv.layoutParams = it } }
            if (fs) slot.bringToFront()
            if (fs) slotBack?.visibility = View.GONE
            if (slotBack?.parent !== slot && !fs) {
                slotBack = backButton()
                slot.addView(slotBack, FrameLayout.LayoutParams(dp(44), dp(44), Gravity.TOP or Gravity.START).apply { topMargin = inT + dp(6); marginStart = dp(10) + maxOf(inL, inR) })
            }
        } else if (!isTv()) {
            // أسلوب Apple TV: صورة طويلة بعرض الشاشة (ورا الساعة) وفوقها من تحت الاسم والأزرار
            head.addView(appleHero(), lp(MATCH, WRAP))
        } else {
            val hero = FrameLayout(this)
            hero.addView(ImageView(this).apply {
                scaleType = ImageView.ScaleType.CENTER_CROP; alpha = 0.85f
                load(icon.ifEmpty { null }) { size(900, 520) }
            }, FrameLayout.LayoutParams(MATCH, MATCH))
            // الصورة تذوب بلون الصفحة من تحت (أسلوب Apple TV)
            hero.addView(View(this).apply {
                background = android.graphics.drawable.GradientDrawable(android.graphics.drawable.GradientDrawable.Orientation.TOP_BOTTOM, intArrayOf(0x33000000, 0, C.BG))
            }, FrameLayout.LayoutParams(MATCH, MATCH))
            hero.addView(backButton(), FrameLayout.LayoutParams(dp(44), dp(44), Gravity.TOP or Gravity.START).apply { topMargin = inT + dp(6); marginStart = dp(10) + maxOf(inL, inR) })
            head.addView(hero, lp(MATCH, heroH))
        }
        val body = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; setPadding(dp(16) + inL, dp(if (fixed) 14 else 2), dp(16) + inR, dp(6)) }
        val apple = !fixed && !isTv()           // الجوال (أسلوب Apple TV): كل شي فوق على الصورة
        if (!apple) { info(body, big = true, center = !isTv()); head.addView(body) }        // وهو شغال (المشغل فوق): الاسم والأزرار هنا

        if (series && phoneCards) {
            // الجوال (أسلوب Apple TV): «الموسم N ⌄» وتحته الحلقات بطاقات بصف يتمرر بالعرض
            // تغيير الموسم يعيد البناء: الصفحة تبقى بنفس مكانها (ما ترجع لفوق)
            val keepY = phoneScroll?.scrollY ?: 0
            val sc = ScrollView(this).apply { isFillViewport = true; isVerticalScrollBarEnabled = false; if (apple) overScrollMode = View.OVER_SCROLL_NEVER }
            phoneScroll = sc; bindCover(sc)
            if (keepY > 0) sc.post { sc.scrollTo(0, keepY) }
            head.setPadding(0, 0, 0, inB + dp(40))
            head.addView(seasonPicker(), lp(MATCH, WRAP).apply { setMargins(dp(16) + inL, dp(14), dp(16) + inR, dp(8)) })
            if (!loaded) head.addView(loadingView())
            episodes.header = null
            head.addView(episodeList().apply {
                setPadding(dp(10) + inL, 0, dp(10) + inR, 0); isNestedScrollingEnabled = false; overScrollMode = View.OVER_SCROLL_NEVER
            }, lp(MATCH, WRAP))
            if (apple) head.addView(LinearLayout(this).apply {
                orientation = LinearLayout.VERTICAL; setPadding(dp(16) + inL, dp(4), dp(16) + inR, 0)
                appleSections(this)
            }, lp(MATCH, WRAP))
            sc.addView(head)
            root.addView(sc, FrameLayout.LayoutParams(MATCH, MATCH).apply { if (fixed) topMargin = heroH })
        } else if (series) {
            // المسلسل: الرأس + المواسم + الحلقات كلها في قائمة وحدة (ينرسم الظاهر بس)
            val chips = seasonChips()
            if (chips != null) head.addView(chips, lp(MATCH, WRAP).apply { setMargins(dp(16), dp(10), dp(16), dp(4)) })
            if (!loaded) head.addView(loadingView())
            episodes.header = head
            root.addView(episodeList().apply { setPadding(inL, 0, inR, inB + dp(20)) },
                FrameLayout.LayoutParams(MATCH, MATCH).apply { if (fixed) topMargin = heroH })
        } else {
            val sc = ScrollView(this).apply { isFillViewport = true; isVerticalScrollBarEnabled = false; if (apple) overScrollMode = View.OVER_SCROLL_NEVER }
            phoneScroll = sc; bindCover(sc)
            head.setPadding(0, 0, 0, inB + dp(40))
            // أسلوب Apple TV: الإعلانات، ذات صلة، طاقم العمل، حول، معلومات، اللغات
            if (apple) head.addView(LinearLayout(this).apply {
                orientation = LinearLayout.VERTICAL; setPadding(dp(16) + inL, 0, dp(16) + inR, 0)
                appleSections(this)
            }, lp(MATCH, WRAP))
            else if (!isTv()) head.addView(LinearLayout(this).apply {
                orientation = LinearLayout.VERTICAL; setPadding(dp(16) + inL, dp(18), inR, 0)
                similarRow(this)
            }, lp(MATCH, WRAP))
            sc.addView(head)
            root.addView(sc, FrameLayout.LayoutParams(MATCH, MATCH).apply { if (fixed) topMargin = heroH })
        }
    }

    /** أفقي/تلفزيون: عمودين بدون ما تحتاج تسحب عشان توصل للأزرار. */
    private fun renderWide() {
        if (isTv()) { renderTvSeries(); return }
        renderLandscape()
    }

    /** خلفيات صفحة الأفقي (تتبدل لما توصل خلفية TMDB اللي بدون كتابة) */
    private val wideBgs = mutableListOf<ImageView>()

    /**
     * الجوال والتابلت بالعرض (Material 3 — صفحة وحدة تتمرر): خلفية عريضة بدون كتابة بعرض الشاشة والتيزر فيها،
     * وعلى اليمين اسم الفيلم بتصميمه والتصنيفات والأزرار والقصة فوق تظليل ذايب. تحتها: الحلقات (المسلسل) والأقسام.
     */
    private fun renderLandscape() {
        heroView = null; heroArt.clear(); heroTop.clear(); stretchAmt = 0f; wideBgs.clear(); sideBlack = null; sideGray = null; sideBlur = null
        val W = resources.displayMetrics.widthPixels
        val H = resources.displayMetrics.heightPixels
        // أقصر من قبل: الرفوف/الحلقات تبدأ تحت القصة على طول (قبل: فراغ كبير تحتها)
        // التابلت (أسلوب الآيباد): الإعلان بنسبة العرض، والكتابة تحت يسار/يمين الصفحة بدون بوستر جنبها
        val tablet = !isTv() && resources.configuration.smallestScreenWidthDp >= 600
        val heroH = if (tablet) minOf((W * 0.5f).toInt(), (H * 0.72f).toInt())
            else (H * (if (series) 0.5f else 0.52f)).toInt().coerceAtLeast(dp(if (series) 270 else 290) + inT).coerceAtMost((H * 0.9f).toInt())
        val keepY = phoneScroll?.scrollY ?: 0
        val sc = ScrollView(this).apply { isFillViewport = true; isVerticalScrollBarEnabled = false; overScrollMode = View.OVER_SCROLL_NEVER }
        phoneScroll = sc; bindCover(sc)
        if (keepY > 0) sc.post { sc.scrollTo(0, keepY) }
        val col = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; setPadding(0, 0, 0, inB + dp(32)); layoutDirection = View.LAYOUT_DIRECTION_LTR }   // أفقي: كل شي من اليسار

        val hero = FrameLayout(this)
        // الخلفية + التيزر بطبقة وحدة: عليها بلر حقيقي شفاف يذوب تحت العنوان والأزرار (يغبّش اللي وراه مباشرة)
        val base = FrameLayout(this)
        base.addView(ImageView(this).apply {
            scaleType = ImageView.ScaleType.CENTER_CROP
            load(backdrop.ifEmpty { tmdbHiRes(icon) }.ifEmpty { null }) { size(1280, 720); crossfade(250) }
        }.also { wideBgs += it }, FrameLayout.LayoutParams(MATCH, MATCH))
        // التيزر فوق الصورة (يطلع بتلاشي أول ما يبدأ يعرض)
        (teaserSlot.parent as? ViewGroup)?.removeView(teaserSlot)
        base.addView(teaserSlot, FrameLayout.LayoutParams(MATCH, MATCH))
        hero.addView(base, FrameLayout.LayoutParams(MATCH, MATCH))
        landBlur(base)
        hero.post { startTeaser() }
        // تظليل جهة الكتابة (يمين): الصورة = أسود يذوب — التيزر شغال = رمادي ذايب (زي الآيفون)، وتحت تذوب بلون الصفحة
        val bg = C.BG and 0x00FFFFFF
        hero.addView(View(this).apply {
            background = android.graphics.drawable.GradientDrawable(android.graphics.drawable.GradientDrawable.Orientation.LEFT_RIGHT,
                intArrayOf(0xF2000000.toInt(), 0xB3000000.toInt(), 0x4D000000, 0x00000000))
        }.also { sideBlack = it }, FrameLayout.LayoutParams(MATCH, MATCH))
        // رمادي ذايب (يطلع والتيزر شغال): خفيف من جهة الكتابة، وتحت الفلم والبوستر يذوب بلون الصفحة
        hero.addView(FrameLayout(this).apply {
            alpha = 0f
            addView(View(this@DetailsActivity).apply {
                background = android.graphics.drawable.GradientDrawable(android.graphics.drawable.GradientDrawable.Orientation.BOTTOM_TOP,
                    intArrayOf(0xE62C2C30.toInt(), 0x802C2C30.toInt(), 0x002C2C30))
            }, FrameLayout.LayoutParams(MATCH, (heroH * 0.36f).toInt(), Gravity.BOTTOM))
        }.also { sideGray = it }, FrameLayout.LayoutParams(MATCH, MATCH))
        hero.addView(View(this).apply {
            background = android.graphics.drawable.GradientDrawable(android.graphics.drawable.GradientDrawable.Orientation.BOTTOM_TOP,
                intArrayOf(C.BG, bg or 0x00000000))
        }, FrameLayout.LayoutParams(MATCH, heroH / 3, Gravity.BOTTOM))
        hero.addView(View(this).apply {
            background = android.graphics.drawable.GradientDrawable(android.graphics.drawable.GradientDrawable.Orientation.TOP_BOTTOM,
                intArrayOf(0x59000000, 0x00000000))
        }, FrameLayout.LayoutParams(MATCH, dp(90), Gravity.TOP))

        if (tablet) {
            // الآيباد: الاسم بتصميمه (360×110) ← التصنيفات ← الأزرار ← القصة (٣ أسطر)، كلها بأسفل الإعلان وعرضها ٥٠٠
            val cw = dp(460).coerceAtMost((W * 0.5f).toInt())
            val tinfo = LinearLayout(this).apply {
                orientation = LinearLayout.VERTICAL; gravity = Gravity.LEFT or Gravity.BOTTOM
                layoutDirection = View.LAYOUT_DIRECTION_LTR
                setPadding(dp(44) + maxOf(inL, inR), inT + dp(16), dp(24), dp(6))
            }
            // الأزرار بنص العنوان (الشعار والتصنيف) بالضبط
            val tHead = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; gravity = Gravity.CENTER_HORIZONTAL; layoutDirection = View.LAYOUT_DIRECTION_LTR }
            tHead.addView(landTitle(logoUrl, dp(360), dp(110), 40f, 15f), lp(WRAP, WRAP).apply { gravity = Gravity.CENTER_HORIZONTAL })
            tHead.addView(playFavRow(52), lp(WRAP, WRAP).apply { topMargin = dp(12); gravity = Gravity.CENTER_HORIZONTAL })
            tinfo.addView(tHead, lp(WRAP, WRAP))
            tinfo.addView(plotView().also { (it as? android.widget.TextView)?.let { t -> if (!plotOpen) t.maxLines = 3; t.gravity = Gravity.LEFT; t.textAlignment = View.TEXT_ALIGNMENT_VIEW_START } }, lp(cw, WRAP).apply { topMargin = dp(4) })
            hero.addView(tinfo, FrameLayout.LayoutParams(MATCH, MATCH, Gravity.BOTTOM or Gravity.LEFT))
        } else {
        // الكتابة (يمين): البوستر جنب [الاسم بتصميمه ← التصنيفات ← الأزرار]، وتحتهم القصة
        val info = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL; gravity = Gravity.LEFT or Gravity.BOTTOM
            layoutDirection = View.LAYOUT_DIRECTION_LTR
            setPadding(dp(24) + maxOf(inL, inR), inT + dp(16), 0, dp(6))
        }
        val tw = (W * 0.36f).toInt()
        val head = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.BOTTOM }
        head.addView(poster().apply {
            elevation = dpf(6f)
            background = rounded(0x33FFFFFF, dpf(10f)); clipToOutline = true
        }, lp(dp(if (series) 84 else 96), dp(if (series) 126 else 144)).apply { marginEnd = dp(16) })
        val tcol = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; gravity = Gravity.LEFT }
        tcol.addView(landTitle(logoUrl, dp(240), dp(64), 32f, 13f), lp(WRAP, WRAP).apply { gravity = Gravity.CENTER_HORIZONTAL })
        tcol.addView(playFavRow(44), lp(WRAP, WRAP).apply { topMargin = dp(10); gravity = Gravity.CENTER_HORIZONTAL })
        head.addView(tcol, lp(WRAP, WRAP))
        info.addView(head, lp(WRAP, WRAP))
        info.addView(plotView().also { (it as? android.widget.TextView)?.let { t -> if (!plotOpen) t.maxLines = 3; t.gravity = Gravity.LEFT; t.textAlignment = View.TEXT_ALIGNMENT_VIEW_START } }, lp((W * 0.48f).toInt(), WRAP))
        hero.addView(info, FrameLayout.LayoutParams(MATCH, MATCH, Gravity.BOTTOM or Gravity.LEFT))
        }
        hero.addView(backButton().apply { background = focusBg(normal = 0x992D3448.toInt(), radius = 24) },
            FrameLayout.LayoutParams(dp(48), dp(48), Gravity.TOP or Gravity.RIGHT).apply { topMargin = inT + dp(8); rightMargin = dp(12) + maxOf(inL, inR) })
        // أزرار الأعلى (مثل الآيفون): زجاج داكن فيه التحميل والمشاركة وصوت/ترجمة التيزر
        hero.addView(topTools(),
            FrameLayout.LayoutParams(WRAP, dp(48), Gravity.TOP or Gravity.LEFT).apply { topMargin = inT + dp(8); leftMargin = dp(16) + maxOf(inL, inR) })
        // ترجمة التيزر: بالأعلى تحت صف الأزرار
        hero.addView(HeroTeaser.captionView(this),
            FrameLayout.LayoutParams(MATCH, WRAP, Gravity.TOP).apply { topMargin = inT + dp(64); marginStart = dp(28) + maxOf(inL, inR); marginEnd = dp(28) + maxOf(inL, inR) })
        col.addView(hero, lp(MATCH, heroH))

        val side = dp(24) + maxOf(inL, inR)
        if (series) {
            col.addView(seasonPicker(), lp(MATCH, WRAP).apply { setMargins(side, dp(4), side, dp(8)) })
            if (!loaded) col.addView(loadingView())
            episodes.header = null
            col.addView(episodeList().apply {
                setPadding(side - dp(6), 0, side - dp(6), 0); isNestedScrollingEnabled = false; overScrollMode = View.OVER_SCROLL_NEVER
            }, lp(MATCH, WRAP))
        }
        col.addView(LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL; setPadding(side, 0, side, 0)
            appleSections(this)
        }, lp(MATCH, WRAP))
        sc.addView(col)
        root.addView(sc, FrameLayout.LayoutParams(MATCH, MATCH))
    }

    /**
     * بلر حقيقي (أندرويد 12+) على اللي وراه مباشرة (الصورة أو التيزر الشغال): كامل تحت العنوان والأزرار (يسار تحت)
     * ويذوب لفوق ولليمين بدون حافة. الأقدم من 12: بدون بلر (التظليل يكفي).
     */
    private fun landBlur(v: View) {
        if (android.os.Build.VERSION.SDK_INT < 31) return
        v.addOnLayoutChangeListener { _, l, t, r, b, ol, ot, orr, ob ->
            val w = r - l; val h = b - t
            if (w <= 0 || h <= 0 || (w == orr - ol && h == ob - ot)) return@addOnLayoutChangeListener
            runCatching {
                // قناع الشفافية: أفقي (كامل لين 30% ثم يذوب لين 65%) × عمودي (يبدأ من 8% ويكمل لتحت)
                val mw = 64; val mh = 36
                val bm = android.graphics.Bitmap.createBitmap(mw, mh, android.graphics.Bitmap.Config.ARGB_8888)
                for (y in 0 until mh) for (x in 0 until mw) {
                    val fx = x / (mw - 1f); val fy = y / (mh - 1f)
                    val ax = if (fx <= 0.3f) 1f else if (fx >= 0.65f) 0f else 1f - (fx - 0.3f) / 0.35f
                    val ay = if (fy <= 0.08f) 0f else ((fy - 0.08f) / 0.37f).coerceAtMost(1f)
                    bm.setPixel(x, y, ((ax * ay * 255).toInt() shl 24) or 0xFFFFFF)
                }
                val sh = android.graphics.BitmapShader(bm, android.graphics.Shader.TileMode.CLAMP, android.graphics.Shader.TileMode.CLAMP)
                sh.setLocalMatrix(android.graphics.Matrix().apply { setScale(w / mw.toFloat(), h / mh.toFloat()) })
                val rad = dpf(26f)
                val blurred = android.graphics.RenderEffect.createBlurEffect(rad, rad, android.graphics.Shader.TileMode.CLAMP)
                val masked = android.graphics.RenderEffect.createBlendModeEffect(blurred, android.graphics.RenderEffect.createShaderEffect(sh), android.graphics.BlendMode.DST_IN)
                val same = android.graphics.RenderEffect.createOffsetEffect(0f, 0f)
                v.setRenderEffect(android.graphics.RenderEffect.createBlendModeEffect(same, masked, android.graphics.BlendMode.SRC_OVER))
            }
        }
    }

    /** الأفقي: الاسم (شعار أو كتابة) وتحته التصنيف بكبسولة بحدود شفافة (زي Apple TV) — بمنتصف الاسم */
    private fun landTitle(logo: String?, w: Int, h: Int, nameSize: Float, pillSize: Float): View {
        val box = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; gravity = Gravity.CENTER_HORIZONTAL; layoutDirection = View.LAYOUT_DIRECTION_LTR }
        if (!logo.isNullOrEmpty()) {
            box.addView(ImageView(this).apply {
                scaleType = ImageView.ScaleType.FIT_CENTER; adjustViewBounds = true; contentDescription = name
                load(logo) { size(1000, 400); crossfade(250) }
            }, lp(w, h))
        } else box.addView(text(name, nameSize, 0xFFFFFFFF.toInt(), bold = true, lines = 2).apply {
            textDirection = View.TEXT_DIRECTION_FIRST_STRONG; gravity = Gravity.CENTER; textAlignment = View.TEXT_ALIGNMENT_CENTER
            setShadowLayer(dpf(10f), 0f, dpf(2f), 0x66000000)
            maxWidth = w
            if (logo == null) alpha = 0f          // ينتظر الشعار (أول مرة بس)
        }, lp(WRAP, WRAP))
        val top = listOf(if (series) "مسلسل" else "فيلم", genres).filter { it.isNotEmpty() }.joinToString(" · ")
        box.addView(text(top, pillSize, 0xFFFFFFFF.toInt()).apply {
            gravity = Gravity.CENTER; textAlignment = View.TEXT_ALIGNMENT_CENTER
            setPadding(dp(14), dp(4), dp(14), dp(4))
            background = rounded(0x14FFFFFF, dpf(20f), 0x73FFFFFF, dp(1))
        }, lp(WRAP, WRAP).apply { topMargin = dp(4) })
        return box
    }

    @Suppress("DEPRECATION")
    private fun backButton() = iconButton(R.drawable.ic_chev_right, "رجوع") { onBackPressed() }.apply {
        background = focusBg(normal = 0x66000000, radius = 22)
        // التلفزيون: بدون زر رجوع على الشاشة — زر الرجوع بالريموت يكفي (دليل Google للتلفزيون)
        if (isTv()) { visibility = View.GONE; isFocusable = false }
    }

    private fun poster() = ImageView(this).apply {
        scaleType = ImageView.ScaleType.CENTER_CROP
        background = rounded(C.SURFACE2, dpf(10f)); clipToOutline = true
        if (bigPoster.isNotEmpty()) loadBig(bigPoster, 540, 810)
        bigImgs += this
    }

    private fun loadingView() = ProgressBar(this).apply { indeterminateTintList = ColorStateList.valueOf(C.ACCENT) }
        .also { it.layoutParams = lp(dp(30), dp(30)).apply { gravity = Gravity.CENTER_HORIZONTAL; topMargin = dp(20) } }

    /** العنوان + المعلومات + الأزرار + القصة. */
    private fun info(col: LinearLayout, big: Boolean, center: Boolean = false) {
        col.addView(text(kicker, 12.5f, C.MUTED, lines = 2).apply { if (center) gravity = Gravity.CENTER }, lp(MATCH, WRAP))
        col.addView(text(name, if (center) 25f else if (big) 22f else 19f, C.TEXT, bold = true, lines = 3).apply {
            textDirection = View.TEXT_DIRECTION_FIRST_STRONG; setPadding(0, dp(4), 0, dp(12))
            if (center) { gravity = Gravity.CENTER; textAlignment = View.TEXT_ALIGNMENT_CENTER }
        }, lp(MATCH, WRAP))
        col.addView(actions(compact = false), lp(MATCH, WRAP))
        col.addView(plotView())
    }

    // ---------- الجوال: صفحة الفيلم/المسلسل بأسلوب Apple TV ----------

    private fun glassCircle(res: Int, desc: String, size: Int = 44, onClick: () -> Unit) = iconButton(res, desc, size, onClick).apply {
        background = focusBg(normal = 0x992D3448.toInt(), radius = size / 2)
        (getChildAt(0) as? ImageView)?.imageTintList = ColorStateList.valueOf(0xFFFFFFFF.toInt())
    }


    private val tabletUi get() = !isTv() && resources.configuration.smallestScreenWidthDp >= 600

    /** كبسولة تشغيل بيضاء (مثل الآيفون): ▶ + (خط تقدم صغير + الوقت المتبقي) أو الاسم */
    private fun playPill(hDp: Int): View {
        val r = if (series) seriesResume() else null
        val key = if (series) r?.first?.let { "ep:${it.id}" } else "movie:$id"
        val hi = key?.let { k -> Store.history().firstOrNull { it.key == k } }
        val partial = hi != null && hi.dur > 0 && hi.pos > 30 && hi.pos < hi.dur - 60
        val mres = if (!series) Store.resumePoint("movie:$id") else 0L
        val label = if (!series) (if (mres > 0) "متابعة" else "تشغيل") else (r?.second ?: (if (loaded) "لا توجد حلقات" else "تشغيل"))
        val black = 0xFF000000.toInt()
        val pill = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER; layoutDirection = View.LAYOUT_DIRECTION_LTR
            setPadding(dp(18), 0, dp(20), 0); minimumHeight = dp(hDp); minimumWidth = dp(if (hDp >= 52) 150 else 128)
            background = focusBg(normal = 0xFFFFFFFF.toInt(), radius = hDp / 2, selected = 0xFFE6E6E6.toInt(), pressed = 0xFFD0D0D0.toInt())
            isClickable = true; isFocusable = true; tag = "primary"; contentDescription = label
        }
        pill.addView(icon(R.drawable.ic_play, black, 20), lp(dp(20), dp(20)))
        var txt = label
        if (partial) {
            val left = (hi!!.dur - hi.pos) / 60
            val lt = if (left >= 60) "${left / 60}س ${left % 60}د" else "${maxOf(1, left)}د"
            val bar = FrameLayout(this).apply { background = rounded(0x33000000, dpf(2f)) }
            bar.addView(View(this).apply { background = rounded(black, dpf(2f)) },
                FrameLayout.LayoutParams((dp(46) * (hi.pos.toFloat() / hi.dur)).toInt().coerceAtLeast(dp(4)), MATCH))
            pill.addView(bar, lp(dp(46), dp(4)).apply { marginStart = dp(8) })
            txt = if (series && r != null) "م${r.first.season} ح${r.first.num} · $lt" else lt
        }
        pill.addView(text(txt, if (hDp >= 52) 17f else 16f, black, bold = true).apply { includeFontPadding = false }, lp(WRAP, WRAP).apply { marginStart = dp(8) })
        pill.setOnClickListener {
            if (!series) Session.api?.let { api -> play(api.vodUrl(id, ext), "movie:$id", name, "", mres, "movie") }
            else r?.first?.let { playEpisode(it) }
        }
        if (!series && mres > 0) pill.setOnLongClickListener { Session.api?.let { api -> play(api.vodUrl(id, ext), "movie:$id", name, "", 0, "movie") }; true }
        pill.pressScale(0.97f)
        return pill
    }

    /** زر المفضلة: دائرة زجاج، + يتبدل ✓ بنعومة (بدون إعادة بناء الصفحة) */
    private fun favGlass(hDp: Int): View {
        val kind = if (series) "series" else "movie"
        var fav = Store.isFav(kind, id)
        val box = FrameLayout(this).apply {
            tag = "fav"; isClickable = true; isFocusable = true
            background = focusBg(normal = 0x992D3448.toInt(), radius = hDp / 2)
            contentDescription = if (fav) "إزالة من المفضلة" else "إضافة للمفضلة"
        }
        val img = ImageView(this).apply {
            setImageResource(if (fav) R.drawable.ic_check else R.drawable.ic_plus)
            imageTintList = ColorStateList.valueOf(0xFFFFFFFF.toInt())
        }
        box.addView(img, FrameLayout.LayoutParams(dp(22), dp(22), Gravity.CENTER))
        box.setOnClickListener {
            Store.toggleFav(kind, id); fav = !fav
            window.decorView.performHapticFeedback(android.view.HapticFeedbackConstants.CONTEXT_CLICK)
            box.contentDescription = if (fav) "إزالة من المفضلة" else "إضافة للمفضلة"
            img.animate().cancel()
            img.animate().alpha(0f).scaleX(0.5f).scaleY(0.5f).setDuration(100).withEndAction {
                img.setImageResource(if (fav) R.drawable.ic_check else R.drawable.ic_plus)
                img.animate().alpha(1f).scaleX(1f).scaleY(1f).setDuration(170).start()
            }.start()
        }
        box.pressScale(0.94f)
        return box
    }

    /** [▶ تشغيل/متابعة] [+] — ارتفاع ٤٤ للجوال و٥٢ للتابلت */
    private fun playFavRow(hDp: Int): View = LinearLayout(this).apply {
        orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL
        addView(playPill(hDp), lp(WRAP, dp(hDp)))
        addView(favGlass(hDp), lp(dp(hDp), dp(hDp)).apply { marginStart = dp(12) })
    }

    /** أزرار الأعلى (زجاج داكن): تحميل الفيلم + مشاركة + ترجمة وصوت التيزر. تحميل الموسم صار بعنوان الحلقات. */
    private fun topTools(): LinearLayout {
        val tools = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL
            background = rounded(0x992D3448.toInt(), dpf(24f)); setPadding(dp(3), 0, dp(3), 0)
        }
        if (!series) {
            val dl = LinearLayout(this).apply {
                orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER; isClickable = true; isFocusable = true
                setPadding(dp(11), 0, dp(11), 0); minimumHeight = dp(48)
                background = focusBg(normal = 0, radius = 24); tag = "dl"
                addView(icon(R.drawable.ic_download, 0xFFFFFFFF.toInt(), 22))
                addView(text("", 12f, 0xFFFFFFFF.toInt(), bold = true).apply { setPadding(dp(4), 0, 0, 0) })
                setOnClickListener { movieDlClick() }
                contentDescription = "تحميل"
            }
            dlBtn = dl
            tools.addView(dl, lp(WRAP, dp(48)))
        }
        tools.addView(glassCircle(R.drawable.ic_share, "مشاركة", 48) { share() }.apply { background = focusBg(normal = 0, radius = 24); tag = "share" })
        tools.addView(HeroTeaser.ccButton(this).apply { background = focusBg(normal = 0, radius = 24) }, lp(dp(48), dp(48)))
        tools.addView(HeroTeaser.muteButton(this).apply { background = focusBg(normal = 0, radius = 24) }.also { muteBtn(it) }, lp(dp(48), dp(48)))
        if (!series) tools.post { refreshDl() }
        return tools
    }

    /**
     * نسخة من صفحة الفيلم في تطبيق Apple TV (نفس الآيفون):
     * الصورة بعرض الشاشة فوق (ورا الساعة) وتذوب في نسخة مغبشة غامقة منها تكمل لين آخر سطر المعلومات، بعدها حد مستقيم.
     * عليها: الاسم والتصنيفات وزر تشغيل أبيض و✓، والقصة بسطرين و«المزيد»، والسنة والمدة والشارات.
     */
    private fun appleHero(): View {
        val W = resources.displayMetrics.widthPixels
        // الفيلم: بوستر عمودي (٢:٣)، المسلسل: نفس ارتفاع إعلان الرئيسية (٧٤٪ من النافذة وأقله ٤٦٠dp)
        val imgH = if (series) maxOf(dp(460), (window.decorView.height.takeIf { it > 0 } ?: resources.displayMetrics.heightPixels).let { (it * 0.74f).toInt() })
            else (W * 1.5f).toInt()
        val hero = FrameLayout(this)
        heroView = hero; heroArt.clear(); heroTop.clear()
        // تحت: نفس الصورة مغبشة وغامقة (صورة صغيرة مكبرة = تغبيش، وأندرويد 12+ تغبيش حقيقي)
        hero.addView(ImageView(this).apply {
            scaleType = ImageView.ScaleType.CENTER_CROP
            load(icon.ifEmpty { null }) { size(40, 60) }
            if (android.os.Build.VERSION.SDK_INT >= 31) setRenderEffect(android.graphics.RenderEffect.createBlurEffect(dpf(30f), dpf(30f), android.graphics.Shader.TileMode.CLAMP))
        }.also { heroArt += it }, FrameLayout.LayoutParams(MATCH, MATCH))
        hero.addView(View(this).apply { setBackgroundColor(0x99000000.toInt()) }.also { heroArt += it }, FrameLayout.LayoutParams(MATCH, MATCH))
        // فوق: الصورة واضحة وتذوب من تحت
        hero.addView(FadeImage(this).apply {
            scaleType = ImageView.ScaleType.CENTER_CROP
            // بوستر الموقع (TMDB) مباشرة — صورة السيرفر بس لو ما لقى
            if (bigPoster.isNotEmpty()) loadBig(bigPoster, 1080, 1620)
        }.also { heroArt += it; bigImgs += it }, FrameLayout.LayoutParams(MATCH, imgH))
        // بلر ذايب ورا الاسم (زي Apple TV): الاسم المكتوب بالبوستر نفسه يغبش وما يتلخبط مع الشعار
        hero.addView(BlurFadeImage(this, 0.55f, 0.85f).apply {
            if (bigPoster.isNotEmpty()) load(TMDB.preview(bigPoster)) { size(540, 810) }
        }.also { heroArt += it; blurImgs += it }, FrameLayout.LayoutParams(MATCH, imgH))
        // التيزر فوق الصورة (يطلع بتلاشي أول ما يبدأ يعرض)، وأسفله يذوب بالغامق
        (teaserSlot.parent as? ViewGroup)?.removeView(teaserSlot)
        hero.addView(teaserSlot.also { heroArt += it }, FrameLayout.LayoutParams(MATCH, imgH))
        hero.post { startTeaser() }
        hero.addView(View(this).apply {
            background = android.graphics.drawable.GradientDrawable(android.graphics.drawable.GradientDrawable.Orientation.TOP_BOTTOM,
                intArrayOf(0x4D000000, 0, 0, 0x80000000.toInt(), 0xB8000000.toInt()))      // منطقة الكتابة أغمق
        }.also { heroArt += it }, FrameLayout.LayoutParams(MATCH, MATCH))

        // تحت: الاسم ← النوع والتصنيفات ← تشغيل + ✓ ← القصة ← السنة والمدة والشارات
        val bottom = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL; gravity = Gravity.CENTER_HORIZONTAL
            setPadding(inL, 0, inR, dp(18))
        }
        // الاسم: شعاره من TMDB (نفس تصميمه بالفيلم) — وإذا ما فيه = كتابة
        val logo = logoUrl
        if (!logo.isNullOrEmpty()) {
            bottom.addView(ImageView(this).apply {
                scaleType = ImageView.ScaleType.FIT_CENTER
                adjustViewBounds = true
                contentDescription = name
                load(logo) { size(1000, 400); crossfade(250) }
            }, lp(if (tabletUi) dp(360) else dp(240), if (tabletUi) dp(110) else dp(64)))
        } else bottom.addView(text(name, 34f, 0xFFFFFFFF.toInt(), bold = true, lines = 2).apply {
            gravity = Gravity.CENTER; textAlignment = View.TEXT_ALIGNMENT_CENTER
            textDirection = View.TEXT_DIRECTION_FIRST_STRONG
            setShadowLayer(dpf(12f), 0f, dpf(2f), 0x59000000)
            ellipsize = android.text.TextUtils.TruncateAt.END
            setPadding(dp(12), 0, dp(12), 0)
            if (logo == null) alpha = 0f          // ينتظر الشعار (أول مرة بس) — ما يطلع كتابة وبعدين يتبدل
        }, lp(MATCH, WRAP))
        val top = listOf(if (series) "مسلسل" else "فيلم", genres).filter { it.isNotEmpty() }.joinToString(" · ")
        bottom.addView(text(top, 15f, 0xE6FFFFFF.toInt()).apply { gravity = Gravity.CENTER }, lp(MATCH, WRAP).apply { topMargin = dp(8) })
        bottom.addView(playFavRow(if (tabletUi) 52 else 44), lp(WRAP, WRAP).apply { topMargin = dp(16) })
        val infoCol = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; setPadding(dp(16), dp(14), dp(16), 0) }
        appleInfo(infoCol)
        bottom.addView(infoCol, lp(MATCH, WRAP))
        hero.addView(bottom, FrameLayout.LayoutParams(MATCH, WRAP).apply { topMargin = imgH - dp(250) })

        // فوق: رجوع (البداية) — وكبسولة زجاج فيها التحميل والمشاركة (النهاية)
        hero.addView(backButton().apply { background = focusBg(normal = 0x992D3448.toInt(), radius = 24) }.also { heroTop += it },
            FrameLayout.LayoutParams(dp(48), dp(48), Gravity.TOP or Gravity.START).apply { topMargin = inT + dp(6); marginStart = dp(16) + maxOf(inL, inR) })
        val tools = topTools()
        heroTop += tools
        hero.addView(tools, FrameLayout.LayoutParams(WRAP, dp(48), Gravity.TOP or Gravity.END).apply {
            topMargin = inT + dp(6); marginEnd = dp(16) + maxOf(inL, inR)
        })
        // ترجمة التيزر: بالأعلى تحت صف الأزرار
        hero.addView(HeroTeaser.captionView(this),
            FrameLayout.LayoutParams(MATCH, WRAP, Gravity.TOP).apply { topMargin = inT + dp(60); marginStart = dp(28) + maxOf(inL, inR); marginEnd = dp(28) + maxOf(inL, inR) })
        if (!series) hero.post { refreshDl() }
        return hero
    }

    // ---------- السحب لتحت وأنت بأول الصفحة: الصفحة تنزل والصورة تكبر من تحت لفوق (ما يبان آخرها فوق) ----------
    private var heroView: View? = null
    private val heroArt = mutableListOf<View>()
    private val heroTop = mutableListOf<View>()
    private var stretchCand = false
    private var stretching = false
    private var stretchDownY = 0f
    private var stretchAmt = 0f
    private var stretchAnim: android.animation.ValueAnimator? = null

    private fun applyStretch(d: Float) {
        stretchAmt = d
        val h = heroView ?: return
        (h.parent as? View)?.translationY = d               // الصفحة كلها تنزل
        heroTop.forEach { it.translationY = -d }               // الأزرار فوق تبقى مكانها
        heroArt.forEach { v ->
            val hh = v.height.coerceAtLeast(1).toFloat()
            v.pivotX = v.width / 2f; v.pivotY = hh
            val sc = (hh + d) / hh
            v.scaleX = sc; v.scaleY = sc
        }
    }

    /** يتابع اللمس بس (ما ياخذه من التمرير) — من البوستر نفسه السحبة للإغلاق، من تحته تكبير الصورة */
    private fun stretchTouch(ev: android.view.MotionEvent) {
        if (isTv() || wide || heroView?.isAttachedToWindow != true) return
        when (ev.actionMasked) {
            android.view.MotionEvent.ACTION_DOWN -> {
                stretchAnim?.cancel(); if (stretchAmt != 0f) applyStretch(0f)
                stretchCand = (phoneScroll?.scrollY ?: 0) <= 0 && !pulling &&
                    (!pullAllowed() || ev.rawY >= resources.displayMetrics.widthPixels * 1.5f - dp(60))
                stretching = false; stretchDownY = ev.rawY
            }
            android.view.MotionEvent.ACTION_MOVE -> {
                if (pulling) { if (stretchAmt != 0f) applyStretch(0f); stretching = false; return }
                val dy = ev.rawY - stretchDownY
                if (!stretching && stretchCand && (phoneScroll?.scrollY ?: 0) <= 0 && dy > dp(6)) { stretching = true; stretchDownY = ev.rawY }
                if (stretching) applyStretch(maxOf(0f, ev.rawY - stretchDownY) * 0.5f)
            }
            android.view.MotionEvent.ACTION_UP, android.view.MotionEvent.ACTION_CANCEL -> if (stretching || stretchAmt != 0f) {
                stretching = false
                val from = stretchAmt
                stretchAnim = android.animation.ValueAnimator.ofFloat(from, 0f).apply {
                    duration = 320; interpolator = android.view.animation.DecelerateInterpolator(1.6f)
                    addUpdateListener { applyStretch(it.animatedValue as Float) }
                    start()
                }
            }
        }
    }

    private fun share() {
        runCatching {
            startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, name), "مشاركة"))
        }
    }

    /** على الصورة: القصة بسطرين و«المزيد» بآخرها، وسطر السنة والمدة والشارات */
    private fun appleInfo(col: LinearLayout) {
        if (loaded && plot.isNotBlank()) {
            val box = FrameLayout(this)
            val pv = text(plot, 16f, 0xE0FFFFFF.toInt(), lines = if (plotOpen) 40 else 2).apply {
                setLineSpacing(0f, 1.2f); textDirection = View.TEXT_DIRECTION_FIRST_STRONG
                ellipsize = android.text.TextUtils.TruncateAt.END
            }
            box.addView(pv, FrameLayout.LayoutParams(MATCH, WRAP))
            if (plot.length > 90) {
                val more = text(if (plotOpen) "أقل" else "المزيد", 14f, 0xE6FFFFFF.toInt(), bold = true).apply {
                    setPadding(dp(10), dp(3), dp(10), dp(3)); background = rounded(0x29FFFFFF, dpf(14f))
                }
                if (!plotOpen) (pv.layoutParams as FrameLayout.LayoutParams).marginEnd = dp(70)
                box.addView(more, FrameLayout.LayoutParams(WRAP, WRAP, Gravity.BOTTOM or Gravity.END))
                box.isClickable = true
                box.setOnClickListener { plotOpen = !plotOpen; render() }
            }
            col.addView(box, lp(MATCH, WRAP))
        } else if (!loaded) col.addView(loadingView())
        val bits = listOf(yearTxt, durTxt).filter { it.isNotEmpty() }
        fun badge(t: String, filled: Boolean = false) = text(t, 10.5f, if (filled) 0xFF000000.toInt() else 0xD9FFFFFF.toInt(), bold = true).apply {
            setPadding(dp(5), dp(1), dp(5), dp(1))
            background = if (filled) rounded(0xD9FFFFFF.toInt(), dpf(3f)) else rounded(0, dpf(3f), 0xB3FFFFFF.toInt(), dp(1))
        }
        val badges = listOf(extra.age to false, extra.quality to true, extra.channels to false, (if (rateTxt.isEmpty()) "" else "★ $rateTxt") to false)
            .filter { it.first.isNotEmpty() }
        if (bits.isNotEmpty() || badges.isNotEmpty()) {
            val r = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL }
            if (bits.isNotEmpty()) r.addView(text(bits.joinToString(" · "), 15f, 0xCCFFFFFF.toInt()))
            badges.forEach { (t, f) -> r.addView(badge(t, f), lp(WRAP, WRAP).apply { marginStart = dp(8) }) }
            col.addView(r, lp(MATCH, WRAP).apply { topMargin = dp(10) })
        }
    }

    // ---------- أقسام تحت الواجهة (زي Apple TV): الإعلانات، ذات صلة، طاقم العمل، حول، معلومات، اللغات ----------

    private var aboutOpen = false

    private fun appleSections(col: LinearLayout) {
        val W = resources.displayMetrics.widthPixels
        fun header(t: String, chevron: Boolean = true): View = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL
            addView(text(t, 22f, C.TEXT, bold = true))
            if (chevron) addView(icon(R.drawable.ic_chev_left, C.MUTED, 18), lp(dp(18), dp(18)).apply { marginStart = dp(4) })
        }
        fun add(h: View, body: View) {
            col.addView(h, lp(WRAP, WRAP).apply { topMargin = dp(32) })
            col.addView(body, lp(MATCH, WRAP).apply { topMargin = dp(12) })
        }
        fun hRow(): Pair<HorizontalScrollView, LinearLayout> {
            val inner = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL }
            val sc = HorizontalScrollView(this).apply { isHorizontalScrollBarEnabled = false; clipToPadding = false; addView(inner) }
            return sc to inner
        }

        // الإعلانات: كل الفيديوهات الرسمية (TMDB) صف يتمرر — الصورة والاسم والنوع، والضغط يشغله بملء الشاشة
        val yt = DetailsExtra.youtubeId(trailerFirst)
        if (tmVideos.isNotEmpty()) {
            val w = if (W > dp(700)) dp(300) else (W * 0.6f).toInt()
            val (sc, row) = hRow()
            tmVideos.forEach { v ->
                row.addView(LinearLayout(this).apply {
                    orientation = LinearLayout.VERTICAL; isClickable = true; isFocusable = true; contentDescription = v.name
                    setOnClickListener { pickedTrailer = v.key; openTrailer() }
                    pressScale(0.97f)
                    addView(FrameLayout(this@DetailsActivity).apply {
                        background = rounded(C.SURFACE2, dpf(12f)); clipToOutline = true
                        addView(ImageView(this@DetailsActivity).apply {
                            scaleType = ImageView.ScaleType.CENTER_CROP
                            load("https://img.youtube.com/vi/${v.key}/hqdefault.jpg") { size(480, 270) }
                        }, FrameLayout.LayoutParams(MATCH, MATCH))
                        addView(FrameLayout(this@DetailsActivity).apply {
                            background = android.graphics.drawable.GradientDrawable().apply { shape = android.graphics.drawable.GradientDrawable.OVAL; setColor(0xE6FFFFFF.toInt()) }
                            addView(icon(R.drawable.ic_play, 0xFF000000.toInt(), 20), FrameLayout.LayoutParams(dp(20), dp(20), Gravity.CENTER))
                        }, FrameLayout.LayoutParams(dp(44), dp(44), Gravity.CENTER))
                    }, lp(w, w * 9 / 16))
                    addView(text(v.name, 14f, C.TEXT, bold = true).apply {
                        textDirection = View.TEXT_DIRECTION_FIRST_STRONG; ellipsize = android.text.TextUtils.TruncateAt.END
                    }, lp(w, WRAP).apply { topMargin = dp(6) })
                    addView(text(v.type, 12f, C.MUTED), lp(w, WRAP).apply { topMargin = dp(2) })
                }, lp(w, WRAP).apply { marginEnd = dp(12) })
            }
            add(header("الإعلانات"), sc)
        } else if (yt.isNotEmpty()) {
            val w = (W * 0.63f).toInt()
            val card = FrameLayout(this).apply {
                background = rounded(C.SURFACE2, dpf(14f)); clipToOutline = true
                isClickable = true; isFocusable = true; contentDescription = "الإعلان"
                setOnClickListener { openTrailer() }
                pressScale(0.97f)
            }
            card.addView(ImageView(this).apply {
                scaleType = ImageView.ScaleType.CENTER_CROP
                load("https://img.youtube.com/vi/$yt/hqdefault.jpg") { size(480, 340) }
            }, FrameLayout.LayoutParams(MATCH, MATCH))
            card.addView(View(this).apply {
                background = android.graphics.drawable.GradientDrawable(android.graphics.drawable.GradientDrawable.Orientation.TOP_BOTTOM, intArrayOf(0, 0, 0xBF000000.toInt()))
            }, FrameLayout.LayoutParams(MATCH, MATCH))
            card.addView(LinearLayout(this).apply {
                orientation = LinearLayout.VERTICAL; setPadding(dp(14), 0, dp(14), dp(14))
                addView(text("إعلان $name", 16f, 0xFFFFFFFF.toInt(), bold = true, lines = 2).apply { textDirection = View.TEXT_DIRECTION_FIRST_STRONG })
                addView(text("▶ إعلان", 14f, 0xCCFFFFFF.toInt()), lp(WRAP, WRAP).apply { topMargin = dp(4) })
            }, FrameLayout.LayoutParams(MATCH, WRAP, Gravity.BOTTOM))
            val wrap = FrameLayout(this)
            wrap.addView(card, FrameLayout.LayoutParams(w, (w * 0.7f).toInt(), Gravity.START))
            add(header("الإعلانات"), wrap)
        }

        // ذات صلة: بوسترات كبيرة بدون أسماء
        val (relSc, relRow) = hRow()
        val relHead = header("ذات صلة")
        relHead.visibility = View.GONE; relSc.visibility = View.GONE
        add(relHead, relSc)
        val myId = id; val isSeries = series
        scope.launch {
            val sim = withContext(Bg.io) {
                runCatching {
                    val all = Session.api?.vods(isSeries) ?: emptyList()
                    val cat = all.firstOrNull { it.id == myId }?.categoryId ?: return@runCatching emptyList()
                    all.asSequence().filter { it.categoryId == cat && it.id != myId }.take(20).toList()
                }.getOrDefault(emptyList())
            }
            if (sim.isEmpty()) return@launch
            val pw = (W * 0.265f).toInt()
            sim.forEach { v ->
                relRow.addView(ImageView(this@DetailsActivity).apply {
                    scaleType = ImageView.ScaleType.CENTER_CROP
                    background = rounded(C.SURFACE2, dpf(10f)); clipToOutline = true
                    load(v.icon.ifEmpty { null }) { size(300, 450) }
                    contentDescription = v.name; isClickable = true; isFocusable = true
                    pressScale(0.96f)
                    setOnClickListener {
                        startActivity(Intent(this@DetailsActivity, DetailsActivity::class.java)
                            .putExtra("id", v.id).putExtra("series", v.isSeries).putExtra("name", v.name)
                            .putExtra("icon", v.icon).putExtra("ext", v.ext))
                    }
                }, lp(pw, (pw * 1.5f).toInt()).apply { marginEnd = dp(12) })
            }
            relHead.visibility = View.VISIBLE; relSc.visibility = View.VISIBLE
        }

        // طاقم العمل: دوائر (أول حرفين) والاسم والدور تحت
        // من TMDB بصورهم واسم الشخصية — وإذا ما فيه: أسماء السيرفر بأول حرفين
        val people: List<Triple<String, String, String>> = if (tmCast.isNotEmpty()) tmCast.map { Triple(it.name, it.role, it.photo) }
            else extra.directors.map { Triple(it, "مخرج", "") } + extra.cast.map { Triple(it, "تمثيل", "") }
        if (people.isNotEmpty()) {
            val d = if (W > dp(700)) dp(110) else (W * 0.265f).toInt()
            val (sc, row) = hRow()
            people.forEach { (n, role, ph) ->
                row.addView(LinearLayout(this).apply {
                    orientation = LinearLayout.VERTICAL; gravity = Gravity.CENTER_HORIZONTAL
                    addView(FrameLayout(this@DetailsActivity).apply {
                        addView(text(DetailsExtra.initials(n), 26f, C.MUTED, bold = true).apply {
                            gravity = Gravity.CENTER; background = android.graphics.drawable.GradientDrawable().apply {
                                shape = android.graphics.drawable.GradientDrawable.OVAL; setColor(C.SURFACE2)
                            }
                        }, FrameLayout.LayoutParams(MATCH, MATCH))
                        if (ph.isNotEmpty()) addView(ImageView(this@DetailsActivity).apply {
                            scaleType = ImageView.ScaleType.CENTER_CROP
                            outlineProvider = object : android.view.ViewOutlineProvider() {
                                override fun getOutline(v: View, o: android.graphics.Outline) { o.setOval(0, 0, v.width, v.height) }
                            }
                            clipToOutline = true
                            load(ph) { size(240, 240); crossfade(200) }
                        }, FrameLayout.LayoutParams(MATCH, MATCH))
                    }, lp(d, d))
                    addView(text(n, 14f, C.TEXT).apply { gravity = Gravity.CENTER; textDirection = View.TEXT_DIRECTION_FIRST_STRONG }, lp(d, WRAP).apply { topMargin = dp(6) })
                    addView(text(role, 13f, C.MUTED).apply { gravity = Gravity.CENTER }, lp(d, WRAP).apply { topMargin = dp(2) })
                }, lp(d, WRAP).apply { marginEnd = dp(12) })
            }
            add(header("طاقم العمل", chevron = false), sc)
        }

        // السلسلة (TMDB): كرت فيه بوسترات الأجزاء وجزءك محدد — الضغط يفتح الأجزاء (الموجود بالسيرفر ينفتح)
        tmCollection?.let { c ->
            val mine = c.parts.indexOfFirst { TMDB.match(it.title, it.year, listOf(Vod(id, name, icon, "", ext, "", 0, series))) != null }
            val card = LinearLayout(this).apply {
                orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL
                setPadding(dp(12), dp(12), dp(12), dp(12)); background = rounded(C.SURFACE2, dpf(14f))
                isClickable = true; isFocusable = true; pressScale(0.98f)
                setOnClickListener { showCollection(c) }
            }
            val stack = FrameLayout(this).apply { layoutDirection = View.LAYOUT_DIRECTION_LTR }
            c.parts.take(3).forEachIndexed { i, p ->
                stack.addView(ImageView(this).apply {
                    scaleType = ImageView.ScaleType.CENTER_CROP
                    background = rounded(if (i == mine) 0xFFFFFFFF.toInt() else C.SURFACE3, dpf(8f)); clipToOutline = true
                    if (i == mine) setPadding(dp(2), dp(2), dp(2), dp(2))
                    load(p.poster.ifEmpty { null }) { size(200, 300) }
                    elevation = dpf((3 - i).toFloat())
                }, FrameLayout.LayoutParams(dp(58), dp(87)).apply { leftMargin = dp(40) * i })
            }
            card.addView(stack, lp(dp(58) + dp(40) * (minOf(3, c.parts.size) - 1), dp(87)))
            card.addView(LinearLayout(this).apply {
                orientation = LinearLayout.VERTICAL; setPadding(dp(14), 0, dp(8), 0)
                addView(text(c.name, 16f, C.TEXT, bold = true, lines = 2).apply { textDirection = View.TEXT_DIRECTION_FIRST_STRONG })
                addView(text(if (mine >= 0) "${c.parts.size} أفلام · هذا الجزء ${mine + 1}" else "${c.parts.size} أفلام", 13f, C.MUTED), lp(WRAP, WRAP).apply { topMargin = dp(3) })
            }, lp(0, WRAP, 1f))
            card.addView(icon(R.drawable.ic_chev_left, C.MUTED, 18), lp(dp(18), dp(18)))
            add(header("المجموعة"), card)
        }

        // حول: بطاقة رمادية فيها الاسم والتصنيفات والقصة
        if (loaded && plot.isNotBlank()) {
            val card = LinearLayout(this).apply {
                orientation = LinearLayout.VERTICAL; setPadding(dp(18), dp(18), dp(18), dp(18))
                background = rounded(C.SURFACE2, dpf(14f)); isClickable = true
                setOnClickListener { aboutOpen = !aboutOpen; render() }
            }
            card.addView(text(name, 19f, C.TEXT, bold = true, lines = 2).apply { textDirection = View.TEXT_DIRECTION_FIRST_STRONG })
            if (extra.allGenres.isNotEmpty()) card.addView(text(extra.allGenres.uppercase(), 13f, C.MUTED, bold = true, lines = 2), lp(MATCH, WRAP).apply { topMargin = dp(4) })
            card.addView(text(plot, 16f, C.MUTED, lines = if (aboutOpen) 60 else 4).apply {
                setLineSpacing(0f, 1.2f); textDirection = View.TEXT_DIRECTION_FIRST_STRONG
            }, lp(MATCH, WRAP).apply { topMargin = dp(14) })
            if (!aboutOpen && plot.length > 160) card.addView(text("المزيد", 15f, C.TEXT, bold = true), lp(WRAP, WRAP).apply { gravity = Gravity.END; topMargin = dp(4) })
            add(header("حول", chevron = false), card)
        }

        // معلومات / اللغات: عنوان وقيمة تحته
        fun rows(title: String, list: List<Pair<String, String>>) {
            val l = list.filter { it.second.isNotEmpty() }
            if (l.isEmpty()) return
            val box = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
            l.forEachIndexed { i, (k, v) ->
                box.addView(text(k, 15f, C.TEXT), lp(MATCH, WRAP).apply { if (i > 0) topMargin = dp(18) })
                box.addView(text(v, 15f, C.MUTED, lines = 6).apply { textDirection = View.TEXT_DIRECTION_FIRST_STRONG }, lp(MATCH, WRAP).apply { topMargin = dp(3) })
            }
            add(header(title, chevron = false), box)
        }
        rows("معلومات", listOf(
            "تاريخ الإصدار" to extra.released.ifEmpty { yearTxt },
            "المدة" to durTxt,
            "التصنيف العمري" to extra.age,
            "بلد الإنتاج" to extra.country,
            "المخرج" to extra.directors.joinToString("، "),
            "التقييم" to (if (rateTxt.isEmpty()) "" else "★ $rateTxt / 10"),
            "الجودة" to extra.video,
        ))
        rows("اللغات", listOf("الصوت الأصلي" to extra.language, "الصوت" to extra.audio))
    }

    private fun plotView(): View = text(if (loaded) plot else "", 13.5f, C.TEXT2, lines = if (plotOpen) 40 else 4).apply {
        setPadding(0, dp(12), 0, dp(4)); setLineSpacing(0f, 1.3f); textDirection = View.TEXT_DIRECTION_FIRST_STRONG
        if (plot.length > 160) { isClickable = true; setOnClickListener { plotOpen = !plotOpen; maxLines = if (plotOpen) 40 else 4 } }
    }

    /**
     * الأزرار: الأساسي (تشغيل/متابعة) بعرض كامل، وتحته صف صغير (من البداية، تحميل، المفضلة).
     * كذا ما تتزاحم على الجوالات الصغيرة.
     */
    private fun actions(compact: Boolean): View {
        val box = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
        val sec = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL }
        fun addSec(v: View, weight: Float = 1f) {
            if (sec.childCount > 0) sec.addView(View(this), lp(dp(8), 1))
            sec.addView(v, lp(0, WRAP, weight))
        }
        if (!series) {
            val key = "movie:$id"
            val resume = Store.resumePoint(key)
            val local = Downloads.localFile(key) != null
            box.addView(button(if (resume > 0) "متابعة · ${fmtTime(resume)}" else if (local) "تشغيل (محمل)" else "تشغيل", R.drawable.ic_play, primary = true) {
                Session.api?.let { api -> play(api.vodUrl(id, ext), key, name, "", resume, "movie") }
            }.apply { tag = "primary" }, lp(MATCH, WRAP))
            if (resume > 0) addSec(button("من البداية", R.drawable.ic_refresh) { Session.api?.let { api -> play(api.vodUrl(id, ext), key, name, "", 0, "movie") } }.apply { tag = "restart" })
            addSec(button("تحميل", R.drawable.ic_download) { movieDlClick() }.apply { tag = "dl" }.also { dlBtn = it }, 1.3f)
        } else {
            val r = seriesResume()
            box.addView(button(r?.second ?: (if (loaded) "لا توجد حلقات" else "تشغيل"), R.drawable.ic_play, primary = true) {
                r?.first?.let { playEpisode(it) }
            }.apply { tag = "primary" }, lp(MATCH, WRAP))
            if (seasons.isNotEmpty()) addSec(button(if (compact) "الموسم" else "تحميل الموسم", R.drawable.ic_download) { downloadSeason() }.apply { tag = "dlseason" }, 1.4f)
        }
        if (trailer.isNotBlank()) addSec(button("الإعلان", R.drawable.ic_play) { openTrailer() }.apply { tag = "trailer" })
        val kind = if (series) "series" else "movie"
        val fav = Store.isFav(kind, id)
        addSec(button(if (fav) "مفضل" else "المفضلة", R.drawable.ic_heart) { Store.toggleFav(kind, id); window.decorView.performHapticFeedback(android.view.HapticFeedbackConstants.CONTEXT_CLICK); render() }.apply {
            tag = "fav"
            if (fav) (getChildAt(0) as? ImageView)?.imageTintList = ColorStateList.valueOf(C.HEART)
        })
        box.addView(sec, lp(MATCH, WRAP).apply { topMargin = dp(8) })
        return box
    }

    private var phoneScroll: ScrollView? = null

    private var seasonLabel: TextView? = null
    private fun seasonText() = if (seasons.size > 1) "الموسم $season" else "الحلقات"
    private var epScroll: android.os.Parcelable? = null
    private var epScrollSeason = -1

    /** عنوان الحلقات (مثل الآيفون): الجوال «الموسم N ⌄» — التابلت «الحلقات» + قائمة مواسم زجاج؛ وتحميل الموسم بالجهة المقابلة */
    private fun seasonPicker(): View {
        val tab = tabletUi
        val multi = seasons.size > 1
        val row = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL
            layoutDirection = resources.configuration.layoutDirection
        }
        fun dropdown(v: TextView) {
            if (!multi) return
            v.isClickable = true; v.isFocusable = true; v.tag = "seasonPicker"
            v.setOnClickListener {
                val pm = android.widget.PopupMenu(this, v)
                seasons.keys.forEach { n -> pm.menu.add(0, n, 0, "الموسم $n") }
                pm.setOnMenuItemClickListener { selectSeason(it.itemId); true }
                pm.show()
            }
        }
        if (tab) {
            row.addView(text("الحلقات", 24f, C.TEXT, bold = true))
            if (multi) {
                val dd = text("${seasonText()}  ⌄", 14f, 0xFFFFFFFF.toInt(), bold = true).apply {
                    setPadding(dp(14), dp(8), dp(14), dp(8)); background = focusBg(normal = 0x992D3448.toInt(), radius = 18)
                }
                seasonLabel = dd; dropdown(dd)
                row.addView(dd, lp(WRAP, WRAP).apply { marginStart = dp(14); marginEnd = dp(14) })
            } else seasonLabel = null
        } else {
            val t = text(if (multi) "${seasonText()}  ⌄" else seasonText(), 22f, C.TEXT, bold = true).apply {
                setPadding(dp(4), dp(6), dp(4), dp(6)); if (multi) background = focusBg(radius = 10)
            }
            seasonLabel = t; dropdown(t)
            row.addView(t)
        }
        row.addView(View(this), lp(0, 1, 1f))
        if (seasons.isNotEmpty()) row.addView(glassCircle(R.drawable.ic_download, "تحميل الموسم", if (tab) 44 else 40) { downloadSeason() }.apply { tag = "dlseason" })
        return row
    }

    /** يبدل الموسم بمكانه: الصفحة ما تنبني من جديد، الحلقات بس تتغير وتنزل للحلقة الحالية */
    private fun selectSeason(n: Int) {
        if (season == n) return
        season = n; epScroll = null; epScrollSeason = -1
        seasonLabel?.text = if (tabletUi) "${seasonText()}  ⌄" else "${seasonText()}  ⌄"
        episodes.items = seasons[n] ?: emptyList()
        (epList?.layoutManager as? LinearLayoutManager)?.scrollToPositionWithOffset(currentEpIndex(), 0)
        ensureSeason(); refreshDl()
    }

    private fun currentEpIndex(): Int {
        val items = episodes.items
        val k = lastEpKey
        val i = items.indexOfFirst { "ep:${it.id}" == k }
        if (i >= 0) return i
        return items.indexOfFirst { e -> hist["ep:${e.id}"].let { h -> h == null || h.dur == 0L || h.pos < h.dur - 60 } }.coerceAtLeast(0)
    }

    private fun seasonChips(): View? {
        if (seasons.size <= 1) return null
        val row = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL; setPadding(0, dp(6), 0, dp(6)) }
        seasons.keys.forEach { s ->
            val on = s == season
            val tv = isTv()
            row.addView(text("الموسم $s", 13f, if (on) (if (tv) C.TEXT else C.PRIMARY_TEXT) else C.TEXT2, lines = 0, bold = on && tv).apply {
                gravity = Gravity.CENTER
                setPadding(dp(14), dp(7), dp(14), dp(7))
                // التلفزيون: كبسولات بنفس نظام القائمة الجانبية (المختار رمادي أوضح، التحديد رمادي فاتح بكتابة داكنة)
                background = if (tv) focusBg(normal = if (on) 0x29FFFFFF else 0x0FFFFFFF, radius = 18)
                else focusBg(normal = if (on) C.PRIMARY else C.SURFACE2, radius = 16, selected = if (on) C.PRIMARY else C.ACCENT_SOFT)
                isFocusable = true; isClickable = true; tag = "season:$s"
                setOnClickListener { if (season != s) { season = s; render() } }
            }, lp(WRAP, WRAP).apply { marginEnd = dp(8) })
        }
        return HorizontalScrollView(this).apply { isHorizontalScrollBarEnabled = false; overScrollMode = View.OVER_SCROLL_NEVER; addView(row) }
    }

    private fun episodeList(): RecyclerView = RecyclerView(this).apply {
        layoutManager = SmoothLM(this@DetailsActivity, if (cards) LinearLayoutManager.HORIZONTAL else LinearLayoutManager.VERTICAL)
        if (phoneCards) layoutDirection = resources.configuration.layoutDirection
        itemAnimator = null
        setHasFixedSize(!phoneCards)
        clipToPadding = false
        isVerticalScrollBarEnabled = false
        setItemViewCacheSize(6)
        episodes.items = seasons[season] ?: emptyList()
        adapter = episodes
        epList = this
        // نوصل لأول حلقة ما خلصتها
        val i = episodes.items.indexOfFirst { e -> hist["ep:${e.id}"].let { h -> h == null || h.dur == 0L || h.pos < h.dur - 60 } }
        if (phoneCards) {
            // صف أفقي واحد: نرجع لمكانك (بعد التشغيل) أو ننزل للحلقة الحالية/آخر وحدة شفتها
            val lm = layoutManager as LinearLayoutManager
            val saved = epScroll
            if (saved != null && epScrollSeason == season && episodes.items.isNotEmpty()) lm.onRestoreInstanceState(saved)
            else if (episodes.items.isNotEmpty()) { val ci = currentEpIndex(); if (ci > 0) lm.scrollToPositionWithOffset(ci, 0) }
        }
        else if (cards) { if (i > 0) scrollToPosition(i) }
        else if (i > 2) scrollToPosition(i + (if (episodes.header != null) 1 else 0) - 1)
    }

    // =====================================================================
    // التلفزيون (المسلسل): خلفية المسلسل تملى الشاشة، العنوان والأزرار فوق، وتحت المواسم وصف حلقات أفقي
    private val tvCards get() = series && isTv()
    /** الجوال عمودي (أسلوب Apple TV): الحلقات بطاقات بصف يتمرر بالعرض */
    private val phoneCards get() = series && !isTv()
    private val cards get() = tvCards || phoneCards
    private var epFocusedOnce = false
    private var heroEpT: TextView? = null
    private var heroPlotT: TextView? = null

    /**
     * التلفزيون (زي نتفليكس) للفيلم والمسلسل: خلفية العمل تملى الشاشة، فوق العنوان والقصة والأزرار،
     * وتحت مثبت بأسفل الشاشة: المسلسل = المواسم وصف الحلقات، الفيلم = أفلام مشابهة.
     * (الجزء اللي تحت مثبت بأسفل الشاشة عشان يبان دايما مهما طال الكلام فوق)
     */
    /** التلفزيون: الصورة الكبيرة ورا الصفحة — من الموقع (TMDB) أول، وما نعرض صورة السيرفر وبعدين نبدلها */
    private var tvBdDone = false
    private var tvBg: ImageView? = null
    private var tvBgUrl: String? = null
    private fun loadTvBg(iv: ImageView) {
        val u = (if (backdrop.contains("image.tmdb.org")) backdrop else if (tvBdDone) backdrop.ifEmpty { icon } else "").ifEmpty { null } ?: return
        if (u == tvBgUrl && iv.drawable != null) return
        tvBgUrl = u
        iv.load(u) {
            size(1280, 720); crossfade(250)
            if (Glass.on) listener(onSuccess = { _, r ->
                Glass.setBackdrop(r.drawable)                       // زجاج البطاقة يعرض اللي وراه
                // الأجهزة الأقدم (بدون بلر حي): نحط النسخة المموهة نفسها
                if (android.os.Build.VERSION.SDK_INT < 31) Glass.blurred?.let { b -> iv.post { iv.setImageBitmap(b) } }
            })
        }
    }

    private fun renderTvSeries() {
        val sw = resources.displayMetrics.widthPixels
        tvBgUrl = null
        root.addView(ImageView(this).apply {
            scaleType = ImageView.ScaleType.CENTER_CROP; alpha = 0.6f
            if (Glass.on) {
                // ليكود جلاس: الخلفية اللي ورا الفيلم بلر (أفتح — تظليل خفيف بس)
                alpha = 1f
                setColorFilter(0x12000000, android.graphics.PorterDuff.Mode.SRC_ATOP)      // إضاءة 5
                if (android.os.Build.VERSION.SDK_INT >= 31)
                    setRenderEffect(android.graphics.RenderEffect.createBlurEffect(dpf(MainActivity.BACK_BLUR), dpf(MainActivity.BACK_BLUR), android.graphics.Shader.TileMode.CLAMP))
            }
            tvBg = this
            loadTvBg(this)
        }, FrameLayout.LayoutParams(MATCH, MATCH))
        if (Glass.on) {
            // ليكود جلاس: التيزر يشتغل ورا الصفحة مكان الصورة المموهة (تحت التظليل والكلام)
            (teaserSlot.parent as? ViewGroup)?.removeView(teaserSlot)
            root.addView(teaserSlot, FrameLayout.LayoutParams(MATCH, MATCH))
            root.post { startTeaser() }
        }
        val bg = C.BG and 0x00FFFFFF
        // تظليل: غامق من جهة الكلام (يمين) ومن تحت عشان الكتابة تنقرى فوق أي صورة
        root.addView(View(this).apply {
            background = android.graphics.drawable.GradientDrawable(android.graphics.drawable.GradientDrawable.Orientation.LEFT_RIGHT,
                if (Glass.on) intArrayOf(bg or 0x45000000, bg or 0x1F000000, bg or 0x08000000)      // جلاس: جهة القائمة/الكلام أفتح
                else intArrayOf(bg or 0xFA000000.toInt(), bg or 0xD9000000.toInt(), bg or 0x40000000))
        }, FrameLayout.LayoutParams(MATCH, MATCH))
        root.addView(View(this).apply {
            background = android.graphics.drawable.GradientDrawable(android.graphics.drawable.GradientDrawable.Orientation.BOTTOM_TOP,
                if (Glass.on) intArrayOf(bg or 0xA3000000.toInt(), bg or 0x60000000, bg)
                else intArrayOf(bg or 0xFF000000.toInt(), bg or 0xE6000000.toInt(), bg))
        }, FrameLayout.LayoutParams(MATCH, (resources.displayMetrics.heightPixels * 0.6f).toInt(), Gravity.BOTTOM))

        // فوق: البوستر (يمين) + معلومات العمل والأزرار جنبه (حواف آمنة 48/27)
        val head = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            layoutDirection = View.LAYOUT_DIRECTION_LTR
            setPadding(inL + dp(48), inT + dp(27), 0, 0)
        }
        val posterV = FrameLayout(this).apply {
            background = rounded(C.SURFACE2, dpf(12f)); clipToOutline = true
            elevation = dpf(14f)
            foreground = rounded(android.graphics.Color.TRANSPARENT, dpf(12f), 0x2EFFFFFF, dp(1))      // خط رفيع يفصله عن الخلفية
            // بوستر الموقع (TMDB) مباشرة — يوصل بعدين = يتعبى بمكانه (setBigPoster)؛ ما لقى = صورة السيرفر
            addView(ImageView(this@DetailsActivity).apply {
                scaleType = ImageView.ScaleType.CENTER_CROP
                if (bigPoster.isNotEmpty()) load(TMDB.preview(bigPoster)) { size(360, 540); crossfade(200) }
            }.also { blurImgs += it }, FrameLayout.LayoutParams(MATCH, MATCH))
        }
        head.addView(posterV, lp(dp(127), dp(190)).apply { marginEnd = dp(24) })
        val hero = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            layoutDirection = View.LAYOUT_DIRECTION_LTR
        }
        hero.addView(text(kicker, 13f, C.MUTED, lines = 1))
        // الاسم: شعاره من الموقع (TMDB) — ما فيه = كتابة، ما ندري بعد = ننتظر (ما يطلع مكتوب وبعدين يتبدل)
        val lg = logoUrl
        if (!lg.isNullOrEmpty()) hero.addView(ImageView(this).apply {
            scaleType = ImageView.ScaleType.FIT_START; layoutDirection = View.LAYOUT_DIRECTION_LTR
            contentDescription = name
            load(lg) { size(900, 300); crossfade(160) }
        }, lp(MATCH, dp(72)).apply { topMargin = dp(4); bottomMargin = dp(8) })
        else hero.addView(text(name, 28f, C.TEXT, bold = true, lines = 1).apply {
            textDirection = View.TEXT_DIRECTION_FIRST_STRONG; setPadding(0, dp(4), 0, dp(6))
            if (lg == null) alpha = 0f
        })
        heroEpT = text("", 15f, C.TEXT, bold = true, lines = 1).apply { textDirection = View.TEXT_DIRECTION_FIRST_STRONG }
        hero.addView(heroEpT)
        heroPlotT = text(if (loaded) plot else "", 14f, C.TEXT2, lines = if (series) 2 else 3).apply {
            textDirection = View.TEXT_DIRECTION_FIRST_STRONG; setLineSpacing(0f, 1.3f); setPadding(0, dp(6), 0, 0)
        }
        hero.addView(heroPlotT)
        hero.addView(tvActions(), lp(WRAP, WRAP).apply { topMargin = dp(16) })
        head.addView(hero, lp(0, WRAP, 1f))
        root.addView(head, FrameLayout.LayoutParams((sw * 0.74f).toInt(), WRAP, Gravity.TOP or Gravity.LEFT))      // البوستر والكلام يسار

        // تحت: مثبت بأسفل الشاشة
        val bottom = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            layoutDirection = View.LAYOUT_DIRECTION_LTR
            setPadding(inL + dp(48), 0, 0, inB + dp(27))
        }
        if (series) {
            seasonChips()?.let { bottom.addView(it, lp(MATCH, WRAP).apply { bottomMargin = dp(4) }) }
            if (!loaded) bottom.addView(loadingView())
            episodes.header = null
            bottom.addView(episodeList().apply { setPadding(0, dp(4), dp(48), dp(4)) }, lp(MATCH, WRAP))
            (seriesResume()?.first)?.let { showHeroEp(it) } ?: run { heroEpT?.visibility = View.GONE }
        } else {
            heroEpT?.visibility = View.GONE
            similarRow(bottom)
        }
        root.addView(bottom, FrameLayout.LayoutParams(MATCH, WRAP, Gravity.BOTTOM))
        // ما نخلي الكلام فوق يركب على الصف اللي تحت (مثل "أفلام مشابهة" فوق زر التشغيل):
        // لو تداخلوا نقلل سطور القصة، بعدها نخفيها، بعدها نخفي السطر الصغير اللي فوق الاسم
        val kickerV = hero.getChildAt(0)
        val fit = View.OnLayoutChangeListener { _, _, _, _, _, _, _, _, _ ->
            if (head.height == 0 || bottom.height == 0) return@OnLayoutChangeListener
            val gap = dp(12)
            if (head.bottom + gap <= bottom.top) return@OnLayoutChangeListener
            val plotV = heroPlotT
            when {
                plotV != null && plotV.visibility == View.VISIBLE && plotV.maxLines > 1 -> plotV.maxLines = plotV.maxLines - 1
                plotV != null && plotV.visibility == View.VISIBLE -> plotV.visibility = View.GONE
                kickerV.visibility == View.VISIBLE -> kickerV.visibility = View.GONE
                // شاشة قصيرة جدا: البوستر يصغر (ما يركب على الحلقات)
                posterV.visibility == View.VISIBLE && posterV.layoutParams.height > dp(120) -> posterV.layoutParams = (posterV.layoutParams as LinearLayout.LayoutParams).apply {
                    height = (height - dp(24)).coerceAtLeast(dp(120)); width = height * 2 / 3
                }
                else -> return@OnLayoutChangeListener
            }
            head.post { head.requestLayout() }
        }
        head.addOnLayoutChangeListener(fit); bottom.addOnLayoutChangeListener(fit)
    }

    /** الفيلم: أفلام من نفس التصنيف (زي "مشابهة" بنتفليكس) */
    private fun similarRow(into: LinearLayout) {
        val title = text("أفلام مشابهة", 16f, C.TEXT, bold = true).apply { setPadding(0, 0, 0, dp(6)); visibility = View.GONE }
        val pw = dp(100)
        val ad = PosterAdapter(this, pw) { v ->
            startActivity(android.content.Intent(this, DetailsActivity::class.java)
                .putExtra("id", v.id).putExtra("series", v.isSeries).putExtra("name", v.name)
                .putExtra("icon", v.icon).putExtra("ext", v.ext))
        }
        val list = RecyclerView(this).apply {
            layoutManager = SmoothLM(this@DetailsActivity, LinearLayoutManager.HORIZONTAL)
            adapter = ad
            clipToPadding = false
            setPaddingRelative(0, dp(6), dp(48), dp(6))
            visibility = View.GONE
        }
        into.addView(title)
        into.addView(list, lp(MATCH, WRAP))
        val myId = id
        scope.launch {
            val sim = withContext(Bg.io) {
                runCatching {
                    val all = Session.api?.vods(false) ?: emptyList()
                    val cat = all.firstOrNull { it.id == myId }?.categoryId ?: return@runCatching emptyList()
                    all.asSequence().filter { it.categoryId == cat && it.id != myId }.take(24).toList()
                }.getOrDefault(emptyList())
            }
            if (sim.isEmpty()) return@launch
            ad.items = sim
            title.visibility = View.VISIBLE; list.visibility = View.VISIBLE
        }
    }

    /** الأزرار بصف واحد: كمل/شغل + المفضلة + تحميل الموسم */
    private fun tvActions(): View {
        val row = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL }
        if (series) {
            val r = seriesResume()
            row.addView(button(r?.second ?: (if (loaded) "لا توجد حلقات" else "تشغيل"), R.drawable.ic_play, primary = true) {
                r?.first?.let { playEpisode(it) }
            }.apply { tag = "primary" }, lp(WRAP, WRAP))
        } else {
            // الفيلم: تشغيل/متابعة + من البداية + تحميل
            val key = "movie:$id"
            val resume = Store.resumePoint(key)
            val local = Downloads.localFile(key) != null
            row.addView(button(if (resume > 0) "متابعة · ${fmtTime(resume)}" else if (local) "تشغيل (محمل)" else "تشغيل", R.drawable.ic_play, primary = true) {
                Session.api?.let { api -> play(api.vodUrl(id, ext), key, name, "", resume, "movie") }
            }.apply { tag = "primary" }, lp(WRAP, WRAP))
            if (resume > 0) row.addView(button("من البداية", R.drawable.ic_refresh) { Session.api?.let { api -> play(api.vodUrl(id, ext), key, name, "", 0, "movie") } }.apply { tag = "restart" },
                lp(WRAP, WRAP).apply { marginStart = dp(10) })
            row.addView(button("تحميل", R.drawable.ic_download) { movieDlClick() }.apply { tag = "dl" }.also { dlBtn = it },
                lp(WRAP, WRAP).apply { marginStart = dp(10) })
        }
        if (trailer.isNotBlank()) row.addView(button("الإعلان", R.drawable.ic_play) { openTrailer() }.apply { tag = "trailer" },
            lp(WRAP, WRAP).apply { marginStart = dp(10) })
        val kind = if (series) "series" else "movie"
        val fav = Store.isFav(kind, id)
        row.addView(button(if (fav) "مفضل" else "المفضلة", R.drawable.ic_heart) { Store.toggleFav(kind, id); window.decorView.performHapticFeedback(android.view.HapticFeedbackConstants.CONTEXT_CLICK); render() }.apply {
            tag = "fav"
            if (fav) (getChildAt(0) as? ImageView)?.imageTintList = ColorStateList.valueOf(C.HEART)
        }, lp(WRAP, WRAP).apply { marginStart = dp(10) })
        if (series && seasons.isNotEmpty()) row.addView(button("تحميل الموسم", R.drawable.ic_download) { downloadSeason() }.apply { tag = "dlseason" },
            lp(WRAP, WRAP).apply { marginStart = dp(10) })
        return row
    }

    /** الحلقة المحددة: عنوانها وقصتها فوق (تتغير مع تحريك التحديد) */
    private fun showHeroEp(e: Episode) {
        heroEpT?.apply {
            visibility = View.VISIBLE
            text = "الموسم ${e.season} · الحلقة ${e.num}" + (e.title.takeIf { it.isNotEmpty() && !it.contains(name) }?.let { ": $it" } ?: "")
        }
        heroPlotT?.text = e.plot.ifEmpty { if (loaded) plot else "" }
    }

    private fun focusResumeEp(): Boolean {
        val list = epList ?: return false
        val e = seriesResume()?.first ?: return false
        val i = episodes.items.indexOfFirst { it.id == e.id }
        if (i < 0) return false
        epFocusedOnce = true
        list.scrollToPosition(i)
        list.post { (list.findViewHolderForAdapterPosition(i)?.itemView ?: root.findViewWithTag<View?>("primary"))?.requestFocus() }
        return true
    }

    // =====================================================================
    // الحلقات
    private inner class EpisodeAdapter : RecyclerView.Adapter<RecyclerView.ViewHolder>() {
        var header: View? = null
        var items: List<Episode> = emptyList()
            set(v) { field = v; notifyDataSetChanged() }
        private val off get() = if (header != null) 1 else 0

        inner class VH(val row: LinearLayout, val thumb: ImageView, val title: TextView, val sub: TextView, val bar: ProgressBar, val dl: FrameLayout) : RecyclerView.ViewHolder(row)
        inner class HeadVH(v: View) : RecyclerView.ViewHolder(v)

        override fun getItemCount() = items.size + off
        override fun getItemViewType(position: Int) = if (position < off) 0 else 1
        fun epAt(position: Int) = items.getOrNull(position - off)

        override fun onCreateViewHolder(parent: ViewGroup, viewType: Int): RecyclerView.ViewHolder {
            if (viewType == 0) {
                val h = header!!
                (h.parent as? ViewGroup)?.removeView(h)
                h.layoutParams = RecyclerView.LayoutParams(MATCH, WRAP)
                return HeadVH(h)
            }
            val c = this@DetailsActivity
            if (phoneCards) return if (tabletUi) tabletCard() else phoneCard()
            if (cards) return tvCard()
            val row = LinearLayout(c).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                setPadding(dp(10), dp(8), dp(6), dp(8))
                isFocusable = true; isClickable = true
                layoutParams = RecyclerView.LayoutParams(MATCH, WRAP).apply { setMargins(dp(if (wide) 0 else 8), 0, dp(if (wide) 0 else 8), dp(2)) }
                pressScale(0.985f)
            }
            val tw = dp(if (isTv()) 128 else 104)
            val thumb = ImageView(c).apply { scaleType = ImageView.ScaleType.CENTER_CROP; background = rounded(C.SURFACE2, dpf(7f)); clipToOutline = true }
            row.addView(thumb, lp(tw, tw * 9 / 16).apply { marginEnd = dp(12) })
            val col = LinearLayout(c).apply { orientation = LinearLayout.VERTICAL }
            val title = text("", 14f, C.TEXT, lines = 2).apply { textDirection = View.TEXT_DIRECTION_FIRST_STRONG }
            val sub = text("", 12f, C.MUTED).apply { setPadding(0, dp(4), 0, 0) }
            val bar = ProgressBar(c, null, android.R.attr.progressBarStyleHorizontal).apply {
                max = 1000
                progressTintList = ColorStateList.valueOf(C.ACCENT)
                progressBackgroundTintList = ColorStateList.valueOf(C.SURFACE3)
            }
            col.addView(title); col.addView(sub); col.addView(bar, lp(MATCH, dp(3)).apply { topMargin = dp(6) })
            row.addView(col, lp(0, WRAP, 1f))
            val dl = FrameLayout(c).apply { background = focusBg(radius = 22); isFocusable = true; isClickable = true; contentDescription = "تحميل الحلقة" }
            row.addView(dl, lp(dp(46), dp(46)).apply { marginStart = dp(4) })
            return VH(row, thumb, title, sub, bar, dl)
        }

        private val epScale get() = if (resources.configuration.orientation == Configuration.ORIENTATION_LANDSCAPE) 0.88f else 1f
        private fun newBadge(c: DetailsActivity) = c.text("جديد", 10.5f, 0xFF000000.toInt(), bold = true).apply {
            tag = "new"; setPadding(c.dp(7), c.dp(2), c.dp(7), c.dp(2)); background = rounded(0xE6FFFFFF.toInt(), c.dpf(8f)); visibility = View.GONE
        }

        /**
         * بطاقة حلقة (الجوال، مثل episodeCard بالآيفون): عرض ٢٩٠ وارتفاع ٢٧٠، لقطة ١٥٠ تذوب لتحت على خلفية مغبشة،
         * «الحلقة N» والعنوان والوصف، وصف فيه ▶ والمدة وقائمة «⋯».
         */
        private fun phoneCard(): VH {
            val c = this@DetailsActivity
            val k = epScale
            fun d(x: Int) = c.dp((x * k).toInt())
            val row = LinearLayout(c).apply {
                orientation = LinearLayout.VERTICAL
                isFocusable = true; isClickable = true
                clipToOutline = true
                layoutParams = RecyclerView.LayoutParams(d(290), d(270)).apply { setMargins(dp(8), 0, dp(8), 0) }
                pressScale(0.985f)
            }
            val stack = FrameLayout(c)
            val blur = ImageView(c).apply { tag = "blur"; scaleType = ImageView.ScaleType.CENTER_CROP; alpha = 0.55f }
            if (android.os.Build.VERSION.SDK_INT >= 31) blur.setRenderEffect(android.graphics.RenderEffect.createBlurEffect(46f, 46f, android.graphics.Shader.TileMode.CLAMP))
            else blur.visibility = View.GONE
            stack.addView(blur, FrameLayout.LayoutParams(MATCH, MATCH))
            stack.addView(View(c).apply { setBackgroundColor(0x99161A22.toInt()) }, FrameLayout.LayoutParams(MATCH, MATCH))
            val col = LinearLayout(c).apply { orientation = LinearLayout.VERTICAL }
            val frame = FrameLayout(c)
            val thumb = ImageView(c).apply { scaleType = ImageView.ScaleType.CENTER_CROP }
            frame.addView(thumb, FrameLayout.LayoutParams(MATCH, MATCH))
            frame.addView(View(c).apply {
                background = android.graphics.drawable.GradientDrawable(android.graphics.drawable.GradientDrawable.Orientation.TOP_BOTTOM,
                    intArrayOf(0x00161A22, 0x00161A22, 0xCC161A22.toInt()))
            }, FrameLayout.LayoutParams(MATCH, MATCH))
            val bar = ProgressBar(c, null, android.R.attr.progressBarStyleHorizontal).apply {
                max = 1000
                progressTintList = ColorStateList.valueOf(M3.PRIMARY)
                progressBackgroundTintList = ColorStateList.valueOf(0x66000000)
            }
            frame.addView(bar, FrameLayout.LayoutParams(MATCH, dp(3), Gravity.BOTTOM))
            val dl = FrameLayout(c).apply { background = rounded(0x99000000.toInt(), dpf(14f)); isFocusable = false }
            frame.addView(dl, FrameLayout.LayoutParams(dp(28), dp(28), Gravity.TOP or Gravity.START).apply { setMargins(dp(10), dp(10), dp(10), 0) })
            frame.addView(newBadge(c), FrameLayout.LayoutParams(WRAP, WRAP, Gravity.TOP or Gravity.END).apply { setMargins(dp(10), dp(10), dp(10), 0) })
            col.addView(frame, lp(MATCH, d(150)))
            val info = LinearLayout(c).apply { orientation = LinearLayout.VERTICAL; setPadding(dp(14), d(4), dp(10), d(6)) }
            info.addView(text("", 11.5f * k, M3.PRIMARY, bold = true).apply { tag = "kicker"; textDirection = View.TEXT_DIRECTION_FIRST_STRONG })
            val title = text("", 15f * k, C.TEXT, bold = true, lines = 1).apply {
                textDirection = View.TEXT_DIRECTION_FIRST_STRONG; ellipsize = android.text.TextUtils.TruncateAt.END; setPadding(0, d(1), 0, 0)
            }
            info.addView(title, lp(MATCH, WRAP))
            info.addView(text("", 12f * k, 0xFFB4BAC6.toInt(), lines = 2).apply {
                tag = "plot"; textDirection = View.TEXT_DIRECTION_FIRST_STRONG
                ellipsize = android.text.TextUtils.TruncateAt.END; setPadding(0, d(2), 0, 0)
            }, lp(MATCH, WRAP))
            val sub = text("", 12f * k, C.MUTED, lines = 1).apply { setPadding(dp(8), 0, dp(6), 0); ellipsize = android.text.TextUtils.TruncateAt.END }
            val acts = LinearLayout(c).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL }
            val play = FrameLayout(c).apply {
                tag = "playbtn"; contentDescription = "تشغيل"
                addView(icon(R.drawable.ic_play, M3.ON_PRIMARY, 18), FrameLayout.LayoutParams(dp(18), dp(18), Gravity.CENTER))
                M3Shape(this, M3.PRIMARY, 14f)
            }
            acts.addView(play, lp(d(34), d(34)))
            acts.addView(sub, lp(0, WRAP, 1f))
            val menu = FrameLayout(c).apply {
                tag = "menu"; contentDescription = "خيارات الحلقة"
                addView(icon(R.drawable.ic_more, M3.ON_TONAL, 18), FrameLayout.LayoutParams(dp(18), dp(18), Gravity.CENTER))
                M3Shape(this, M3.TONAL_GLASS, 14f)
            }
            acts.addView(menu, lp(d(34), d(34)))
            info.addView(acts, lp(MATCH, WRAP).apply { topMargin = d(4) })
            col.addView(info, lp(MATCH, MATCH))
            stack.addView(col, FrameLayout.LayoutParams(MATCH, MATCH))
            row.addView(stack, lp(MATCH, MATCH))
            return VH(row, thumb, title, sub, bar, dl)
        }

        /** بطاقة حلقة (التابلت، مثل episodeTilePad بالآيباد): عرض ٣٠٠، لقطة ١٦:٩ بحواف ١٢، رقم بالزاوية، وتحتها المدة والعنوان والوصف */
        private fun tabletCard(): VH {
            val c = this@DetailsActivity
            val tw = dp(300)
            val card = LinearLayout(c).apply {
                orientation = LinearLayout.VERTICAL
                isFocusable = true; isClickable = true
                layoutParams = RecyclerView.LayoutParams(tw, WRAP).apply { setMargins(dp(8), 0, dp(8), 0) }
                pressScale(0.985f)
            }
            val frame = FrameLayout(c).apply { background = rounded(C.SURFACE2, dpf(12f)); clipToOutline = true }
            val thumb = ImageView(c).apply { scaleType = ImageView.ScaleType.CENTER_CROP }
            frame.addView(thumb, FrameLayout.LayoutParams(MATCH, MATCH))
            val bar = ProgressBar(c, null, android.R.attr.progressBarStyleHorizontal).apply {
                max = 1000
                progressTintList = ColorStateList.valueOf(0xFFFFFFFF.toInt())
                progressBackgroundTintList = ColorStateList.valueOf(0x66000000)
            }
            frame.addView(bar, FrameLayout.LayoutParams(MATCH, dp(3), Gravity.BOTTOM))
            frame.addView(c.text("", 12f, 0xFFFFFFFF.toInt(), bold = true).apply {
                tag = "num"; gravity = Gravity.CENTER; setPadding(dp(9), dp(3), dp(9), dp(3)); background = rounded(0x99000000.toInt(), dpf(10f))
            }, FrameLayout.LayoutParams(WRAP, WRAP, Gravity.TOP or Gravity.START).apply { setMargins(dp(8), dp(8), dp(8), 0) })
            val dl = FrameLayout(c).apply { background = rounded(0x99000000.toInt(), dpf(14f)); isFocusable = false }
            frame.addView(dl, FrameLayout.LayoutParams(dp(28), dp(28), Gravity.TOP or Gravity.END).apply { setMargins(dp(8), dp(8), dp(8), 0) })
            frame.addView(newBadge(c), FrameLayout.LayoutParams(WRAP, WRAP, Gravity.BOTTOM or Gravity.START).apply { setMargins(dp(8), 0, dp(8), dp(10)) })
            card.addView(frame, lp(tw, tw * 9 / 16))
            val sub = text("", 12f, C.MUTED, lines = 1).apply { setPadding(dp(2), dp(7), dp(2), 0); ellipsize = android.text.TextUtils.TruncateAt.END }
            val title = text("", 14.5f, C.TEXT, bold = true, lines = 1).apply {
                textDirection = View.TEXT_DIRECTION_FIRST_STRONG; ellipsize = android.text.TextUtils.TruncateAt.END; setPadding(dp(2), dp(2), dp(2), 0)
            }
            card.addView(sub, lp(MATCH, WRAP)); card.addView(title, lp(MATCH, WRAP))
            card.addView(text("", 12.5f, 0xFF9A9AA2.toInt(), lines = 2).apply {
                tag = "plot"; textDirection = View.TEXT_DIRECTION_FIRST_STRONG
                ellipsize = android.text.TextUtils.TruncateAt.END; setPadding(dp(2), dp(3), dp(2), 0)
            }, lp(MATCH, WRAP))
            return VH(card, thumb, title, sub, bar, dl)
        }

        /** قائمة الحلقة: تشغيل / تحميل / مشاهدة أو لا (لو للحلقة سجل) */
        private fun epMenu(v: View, e: Episode) {
            val c = this@DetailsActivity
            val pm = android.widget.PopupMenu(c, v)
            pm.menu.add(0, 1, 0, "تشغيل")
            val dd = Downloads.find("ep:${e.id}")
            pm.menu.add(0, 2, 1, if (dd == null) "تحميل" else if (dd.status == "completed") "حذف التحميل" else "إيقاف/استئناف التحميل")
            val h = hist["ep:${e.id}"]
            if (h != null && h.dur > 0) {
                val done = h.pos >= h.dur - 60
                pm.menu.add(0, 3, 2, if (done) "وضع علامة: غير مشاهدة" else "وضع علامة: مشاهدة")
            }
            pm.setOnMenuItemClickListener { m ->
                when (m.itemId) {
                    1 -> playEpisode(e)
                    2 -> episodeDlClick(e)
                    3 -> h?.let {
                        val done = it.pos >= it.dur - 60
                        Store.saveProgress(it.key, if (done) 0 else it.dur, it.dur)
                        hist = Store.history().associateBy { x -> x.key }
                        refreshRows()
                    }
                }
                true
            }
            pm.show()
        }

        /** بطاقة حلقة (التلفزيون): صورة ١٦:٩ عريضة، تحتها العنوان والمدة، والتقدم خط أحمر على الصورة */
        private fun tvCard(): VH {
            val c = this@DetailsActivity
            val tw = dp(if (isTv()) 190 else 250)
            val card = LinearLayout(c).apply {
                orientation = LinearLayout.VERTICAL
                setPadding(dp(6), dp(6), dp(6), dp(8))
                isFocusable = true; isClickable = true
                layoutParams = RecyclerView.LayoutParams(tw + dp(12), WRAP).apply { marginEnd = dp(8) }
            }
            val frame = FrameLayout(c).apply { background = rounded(C.SURFACE2, dpf(8f)); clipToOutline = true }
            val thumb = ImageView(c).apply { scaleType = ImageView.ScaleType.CENTER_CROP }
            frame.addView(thumb, FrameLayout.LayoutParams(MATCH, MATCH))
            val bar = ProgressBar(c, null, android.R.attr.progressBarStyleHorizontal).apply {
                max = 1000
                progressTintList = ColorStateList.valueOf(C.LIVE)
                progressBackgroundTintList = ColorStateList.valueOf(0x66000000)
            }
            frame.addView(bar, FrameLayout.LayoutParams(MATCH, dp(4), Gravity.BOTTOM))
            val dl = FrameLayout(c).apply { background = rounded(0x99000000.toInt(), dpf(14f)); isFocusable = false }
            frame.addView(dl, FrameLayout.LayoutParams(dp(28), dp(28), Gravity.TOP or Gravity.START).apply { setMargins(dp(6), dp(6), dp(6), 0) })
            card.addView(frame, lp(tw, tw * 9 / 16))
            val title = text("", 13.5f, C.TEXT, bold = true, lines = 1).apply {
                textDirection = View.TEXT_DIRECTION_FIRST_STRONG; ellipsize = android.text.TextUtils.TruncateAt.END; setPadding(dp(2), dp(7), dp(2), 0)
            }
            val sub = text("", 11.5f, C.MUTED, lines = 1).apply { setPadding(dp(2), dp(2), dp(2), 0) }
            card.addView(title, lp(MATCH, WRAP)); card.addView(sub, lp(MATCH, WRAP))
            // الجوال: وصف الحلقة بسطرين تحت (أسلوب Apple TV)
            if (!isTv()) card.addView(text("", 11.5f, 0xFF9A9AA2.toInt(), lines = 2).apply {
                tag = "plot"; textDirection = View.TEXT_DIRECTION_FIRST_STRONG
                ellipsize = android.text.TextUtils.TruncateAt.END; setPadding(dp(2), dp(3), dp(2), 0)
            }, lp(MATCH, WRAP))
            // ليكود جلاس: التحديد إطار أبيض على الصورة (والبطاقة تكبر) — والاسم تحت على زجاج
            // الفقاعة الزجاجية تتبع الحلقة المحددة (الخلفية لازم تبقى فاضية عشان الفقاعة تشتغل عليها)
            if (Glass.on) Glass.focusCard(card, frame, dpf(8f), scale = 1.06f) { v, has ->
                if (has) items.firstOrNull { "ep:${it.id}" == v.tag }?.let { showHeroEp(it) }
            }
            else if (isAppleTv()) appleCard(card, frame, 1.08f, 8f)      // الكلاسيكي: كان التحديد ما يبان أبد على الحلقات
            return VH(card, thumb, title, sub, bar, dl)
        }

        override fun onBindViewHolder(holder: RecyclerView.ViewHolder, position: Int, payloads: MutableList<Any>) {
            if (holder is VH && payloads.isNotEmpty()) epAt(position)?.let { bindDl(holder.dl, it); if (cards) tvDlVis(holder.dl, it) } ?: Unit
            else onBindViewHolder(holder, position)
        }

        override fun onBindViewHolder(holder: RecyclerView.ViewHolder, position: Int) {
            if (holder !is VH) return
            val e = epAt(position) ?: return
            val key = "ep:${e.id}"
            val h = hist[key]
            val watched = h != null && h.dur > 0 && h.pos >= h.dur - 60
            val partial = h != null && h.dur > 0 && h.pos > 30 && !watched
            val playing = miniReq?.key == key
            val current = playing || (miniReq == null && key == lastEpKey)
            holder.row.tag = "ep:${e.id}"
            // الحلقة الحالية (شغالة الحين أو آخر وحدة شفتها): خلفية مميزة وإطار
            // الحلقة الحالية: رمادي خفيف بنفس ستايل التطبيق (والتحديد بالريموت يبقى تحديد التطبيق العادي)
            // ليكود جلاس: بدون خلفية (الفقاعة هي التحديد)، والحلقة الحالية حد خفيف على صورتها
            if (isTv() && Glass.on && tvCards) (holder.thumb.parent as? FrameLayout)?.foreground =
                if (current) rounded(0, dpf(8f), 0x8CFFFFFF.toInt(), dp(2)) else null
            if (phoneCards) (holder.thumb.parent as? FrameLayout)?.foreground = if (tabletUi && current) rounded(0, dpf(12f), 0xCCFFFFFF.toInt(), dp(2)) else null
            holder.row.background = if (isTv() && Glass.on && tvCards) null
            else if (phoneCards && tabletUi) null
            else if (phoneCards) rounded(0xFF161A22.toInt(), dpf(22f), if (current) 0x99B9C8FF.toInt() else 0, dp(if (current) 2 else 0))
            else if (isTv()) focusBg(radius = 12, normal = if (current) 0x1FFFFFFF else 0)      // التلفزيون: نفس تحديد القائمة الجانبية
            else if (current) android.graphics.drawable.LayerDrawable(arrayOf(
                focusBg(radius = 10, normal = 0x1FFFFFFF),
                rounded(0x00000000, dpf(10f), 0x38FFFFFF, dp(1))))
            else focusBg(radius = 10, normal = if (partial) C.ACCENT_SOFT else 0)
            holder.row.setOnClickListener { playEpisode(e) }
            // من TMDB: صورة اللقطة والوصف (لو السيرفر ما أرسلها) والاسم والمدة، و«جديد» لو نزلت آخر أسبوعين
            val tm = tmSeasons[e.season]?.get(e.num)
            val epTitle = if (e.title.isBlank() || e.title.contains("episode", true)) tm?.name?.takeIf { it.isNotBlank() } ?: e.title else e.title
            val epPlot = e.plot.ifBlank { tm?.overview.orEmpty() }
            val epDur = e.duration.ifBlank { tm?.runtime?.takeIf { it > 0 }?.let { "$it د" }.orEmpty() }
            val isNew = tm?.air?.let { a -> runCatching { java.text.SimpleDateFormat("yyyy-MM-dd", java.util.Locale.US).parse(a)?.time }.getOrNull() }
                ?.let { t -> val d = System.currentTimeMillis() - t; d in 0..(14L * 86400000) } ?: false
            holder.thumb.load((tm?.still?.ifEmpty { null } ?: e.image.ifEmpty { icon }).ifEmpty { null }) { size(480, 270) }
            holder.title.text = "${e.num}. ${epTitle.ifEmpty { "الحلقة ${e.num}" }}"
            holder.title.setTextColor(C.TEXT)
            holder.sub.text = when {
                playing -> "▶ تعرض الآن"
                current && partial -> "آخر حلقة شاهدتها · متبقي ${fmtTime(h!!.dur - h.pos)}"
                current -> "آخر حلقة شاهدتها"
                watched -> "✓ شاهدتها"
                partial -> "متبقي ${fmtTime(h!!.dur - h.pos)}"
                else -> listOf(if (phoneCards && tabletUi) "${e.num}" else "", epDur, if (isNew && !phoneCards) "جديد" else "").filter { it.isNotEmpty() }.joinToString(" · ")
            }
            holder.sub.visibility = if (holder.sub.text.isEmpty()) View.GONE else View.VISIBLE
            holder.sub.setTextColor(if (current) 0xFFC9CDD3.toInt() else if (watched) 0xFF6FCF97.toInt() else C.MUTED)
            holder.bar.visibility = if (partial) View.VISIBLE else View.GONE
            if (partial) holder.bar.progress = (h!!.pos * 1000 / h.dur).toInt()
            holder.dl.tag = "epdl:${e.id}"
            holder.dl.setOnClickListener { episodeDlClick(e) }
            bindDl(holder.dl, e)
            holder.row.findViewWithTag<TextView>("plot")?.let { pv ->
                pv.text = epPlot; pv.visibility = if (epPlot.isBlank()) View.GONE else View.VISIBLE
            }
            holder.row.findViewWithTag<View>("new")?.visibility = if (isNew && !watched) View.VISIBLE else View.GONE
            holder.row.findViewWithTag<TextView>("num")?.text = "${e.num}"
            if (phoneCards) holder.row.setOnLongClickListener { epMenu(holder.row, e); true }
            if (phoneCards) {
                val still = (tm?.still?.ifEmpty { null } ?: e.image.ifEmpty { icon }).ifEmpty { null }
                holder.row.findViewWithTag<ImageView>("blur")?.load(still) { size(96, 54) }
                holder.row.findViewWithTag<TextView>("kicker")?.text = "الحلقة ${e.num}"
                holder.row.findViewWithTag<View>("playbtn")?.setOnClickListener { playEpisode(e) }
                holder.row.findViewWithTag<View>("menu")?.setOnClickListener { v -> epMenu(v, e) }
            }
            if (cards) {
                // التلفزيون والجوال (بطاقات): التحميل بضغطة طويلة على الحلقة، والأيقونة تطلع بس لو فيه تحميل
                tvDlVis(holder.dl, e)
                if (!phoneCards) holder.row.setOnLongClickListener { episodeDlClick(e); true }
                if (tvCards && !Glass.on) holder.row.setOnFocusChangeListener { v, has ->
                    if (isAppleTv()) (holder.thumb.parent as? View)?.let { appleFocusAnim(v, it, has, 1.08f, 8f) }
                    if (has) showHeroEp(e)
                }      // ليكود جلاس: نفس الشي من مستمع البطاقة (عشان ما يمسح التكبير)
                holder.title.text = if (phoneCards) epTitle.ifEmpty { "الحلقة ${e.num}" } else "${e.num}. ${epTitle.ifEmpty { "الحلقة ${e.num}" }}"
            }
        }

        private fun tvDlVis(box: FrameLayout, e: Episode) {
            box.visibility = if (Downloads.find("ep:${e.id}") == null) View.GONE else View.VISIBLE
        }

        fun refreshDl() { if (items.isNotEmpty()) notifyItemRangeChanged(off, items.size, "dl") }
        fun refreshRows() { if (items.isNotEmpty()) notifyItemRangeChanged(off, items.size) }
    }

    private fun bindDl(box: FrameLayout, e: Episode) {
        val d = Downloads.find("ep:${e.id}")
        val state = when {
            d == null -> "none"
            d.status == "completed" -> "done"
            d.status == "paused" -> "paused"
            else -> "run:" + (if (d.total > 0) (d.frac * 100).toInt() else -1)
        }
        if (box.getTag(R.id.dl_state) == state) return       // ما تغير شي = ما نلمس الواجهة
        box.setTag(R.id.dl_state, state)
        box.removeAllViews()
        when {
            d == null -> box.addView(icon(R.drawable.ic_download, C.TEXT2, 22), FrameLayout.LayoutParams(dp(22), dp(22), Gravity.CENTER))
            d.status == "completed" -> box.addView(icon(R.drawable.ic_check, 0xFF6FCF97.toInt(), 22), FrameLayout.LayoutParams(dp(22), dp(22), Gravity.CENTER))
            d.status == "paused" -> box.addView(icon(R.drawable.ic_pause, C.MUTED, 20), FrameLayout.LayoutParams(dp(20), dp(20), Gravity.CENTER))
            else -> box.addView(text(if (d.total > 0) "${(d.frac * 100).toInt()}%" else "…", 11.5f, C.ACCENT, bold = true).apply { gravity = Gravity.CENTER },
                FrameLayout.LayoutParams(MATCH, MATCH))
        }
    }

    /** الحلقة اللي نكمل منها: آخر حلقة شغلتها (أو اللي بعدها لو خلصتها). */
    private fun seriesResume(): Pair<Episode, String>? {
        if (seasons.isEmpty()) return null
        val all = seasons.values.flatten()
        // وين وصلت (أبعد حلقة شاهدتها فعلا) — مو آخر حلقة فتحتها بالغلط
        val last = Store.seriesFrontier(id) ?: return all.firstOrNull()?.let { it to "تشغيل · م${it.season} ح${it.num}" }
        val i = all.indexOfFirst { "ep:${it.id}" == last.key }
        if (i < 0) return all.firstOrNull()?.let { it to "تشغيل · م${it.season} ح${it.num}" }
        val done = last.dur > 0 && last.pos >= last.dur - 60
        val e = if (done) all.getOrNull(i + 1) ?: return null else all[i]
        return e to (if (done) "الحلقة التالية · م${e.season} ح${e.num}" else "متابعة · م${e.season} ح${e.num}")
    }

    private fun playEpisode(e: Episode) {
        SeriesQueue.set(id, name, seasons, e)          // للحلقة السابقة/التالية
        val key = "ep:${e.id}"
        val api = Session.api ?: return          // الجلسة راحت (التطبيق انقفل بالخلفية): ما نطيح
        play(api.episodeUrl(e.id, e.ext), key, name, "الموسم ${e.season} · الحلقة ${e.num}", Store.resumePoint(key), "episode")
    }

    // =====================================================================
    // التحميل
    private fun askNotify() {
        if (android.os.Build.VERSION.SDK_INT >= 33 && checkSelfPermission("android.permission.POST_NOTIFICATIONS") != android.content.pm.PackageManager.PERMISSION_GRANTED)
            requestPermissions(arrayOf("android.permission.POST_NOTIFICATIONS"), 7)
    }

    private fun movieDlClick() {
        val d = Downloads.find("movie:$id")
        if (d == null) {
            val api = Session.api ?: return
            Downloads.add("movie:$id", "movie", name, api.vodUrl(id, ext), ext, icon)?.let { toast(it) } ?: run {
                toast("أضيف إلى التحميلات"); askNotify()
            }
            refreshDl()
        } else openDownloads()
    }

    private fun episodeDlClick(e: Episode) {
        val d = Downloads.find("ep:${e.id}")
        when {
            d == null -> { addEpisode(e); askNotify() }
            d.status == "downloading" || d.status == "queued" -> Downloads.pause(d.id)
            d.status == "paused" -> Downloads.resume(d.id)
            d.status == "completed" -> AlertDialog.Builder(this, dialogTheme)
                .setMessage("الحلقة محملة وتعمل دون إنترنت.\nهل تريد حذفها من الجهاز؟")
                .setPositiveButton("حذف") { _, _ -> Downloads.remove(d.id) }
                .setNegativeButton("إلغاء", null).show()
        }
        refreshDl()
    }

    private fun addEpisode(e: Episode): Boolean {
        val api = Session.api ?: return false
        return Downloads.add("ep:${e.id}", "episode", e.title.ifEmpty { "الحلقة ${e.num}" }, api.episodeUrl(e.id, e.ext), e.ext,
            icon, group = name, seriesId = id, season = e.season, epNum = e.num) == null
    }

    private fun downloadSeason() {
        val list = seasons[season] ?: return
        val n = list.count { Downloads.find("ep:${it.id}") == null && addEpisode(it) }
        toast(if (n > 0) "أضيفت $n حلقة إلى التحميلات" else "كل حلقات الموسم في التحميلات")
        if (n > 0) askNotify()
        refreshDl()
    }

    private fun openDownloads() {
        MainActivity.pendingOpen = "downloads"
        startActivity(Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP))
        finish()
    }

    private fun toast(m: String) = Toast.makeText(this, m, Toast.LENGTH_SHORT).show()

    /** يحدث حالة أزرار التحميل بمكانها (بدون إعادة بناء الصفحة). */
    private fun refreshDl() {
        dlBtn?.let { b ->
            val d = Downloads.find("movie:$id")
            val (ic, label) = when {
                d == null -> R.drawable.ic_download to "تحميل"
                d.status == "completed" -> R.drawable.ic_check to "محمل"
                d.status == "paused" -> R.drawable.ic_pause to "متوقف ${(d.frac * 100).toInt()}%"
                d.waiting -> R.drawable.ic_download to "بانتظار"
                else -> R.drawable.ic_download to (if (d.total > 0) "${(d.frac * 100).toInt()}%" else "جار…")
            }
            (b.getChildAt(0) as? ImageView)?.setImageResource(ic)
            (b.getChildAt(b.childCount - 1) as? TextView)?.text = label
        }
        episodes.refreshDl()
    }

    /** مثل الآيفون: زر التشغيل يفتح المشغل ملء الشاشة مباشرة (بدون مشغل صغير داخل الصفحة) والرجوع يرجع لصفحة العمل. */
    private fun play(url: String, key: String, title: String, sub: String, start: Long, type: String) {
        stopTeaser()
        val r = VodReq(url, key, title, sub, type)
        clearBackJob?.cancel()
        if (MiniDock.active) MiniDock.stop()        // شي ثاني شغال بالمشغل الصغير؟ نقفله (السيرفر يسمح باتصال واحد غالبا)
        stopMini(); backToMini = null; openFull(r, start)
    }

    private fun openFull(r: VodReq, start: Long, handoff: Boolean = false) {
        startActivity(Intent(this, PlayerActivity::class.java)
            .putExtra("url", r.url).putExtra("key", r.key).putExtra("title", r.title).putExtra("sub", r.sub)
            .putExtra("image", icon).putExtra("type", r.type).putExtra("seriesId", if (series) id else "")
            .putExtra("start", start).putExtra("handoff", handoff).putExtra("plot", plot))
    }

    // ---------- المشغل المصغر (الجوال عمودي) ----------
    private var mini: ExoPlayer? = null
    private var miniBox: FrameLayout? = null        // الصورة + شريط الأزرار
    private var miniPv: PlayerView? = null
    private var miniBar: PlayerBar? = null
    private var miniReq: VodReq? = null
    private var miniJob: Job? = null
    private var miniWatching = false
    private var backToMini: VodReq? = null      // رجعنا من ملء الشاشة: نكمل في المصغر

    private fun startMini(r: VodReq, start: Long) {
        // المشغل الصغير شغال: نفس المشغل يبدل الحلقة على طول (بدون ما نقفله ونبني واحد جديد)
        mini?.let { p ->
            saveMini()
            Store.addHistory(HistoryItem(r.key, r.type, r.title, r.sub, icon, r.url, if (series) id else ""))
            val local = Downloads.localFile(r.key)
            if (local == null && !miniWatching) { Downloads.setWatching("vod", true); miniWatching = true }
            p.setMediaItem(MediaItem.fromUri(local?.let { android.net.Uri.fromFile(it).toString() } ?: r.url), start * 1000)
            p.prepare(); p.playWhenReady = true
            miniReq = r
            updateMiniNav()
            hist = Store.history().associateBy { it.key }
            val old = season
            SeriesQueue.list.getOrNull(SeriesQueue.indexOfKey(r.key))?.let { season = it.season }
            if (series) refreshEpisodes(old)
            return
        }
        stopMini()
        Store.addHistory(HistoryItem(r.key, r.type, r.title, r.sub, icon, r.url, if (series) id else ""))
        val local = Downloads.localFile(r.key)
        val src = if (local != null) android.net.Uri.fromFile(local).toString() else {
            Downloads.setWatching("vod", true); miniWatching = true; r.url
        }
        val p = buildPlayer(applicationContext, false)
        p.addListener(miniListener)
        p.setMediaItem(MediaItem.fromUri(src), start * 1000)
        p.playWhenReady = true
        mini = p; miniReq = r
        window.addFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        makeMini(p)
        miniJob = scope.launch {
            // المشاهدة تاخذ اتصال من حد الاشتراك؛ لو فيه تحميل ماسكه ننتظر لحظة لين يتنازل
            if (local == null && Downloads.mustYieldFor()) delay(1200)
            p.prepare()
            saveLoop()
        }
        hist = Store.history().associateBy { it.key }
        render()
    }

    private val miniListener = object : Player.Listener {
        override fun onPlaybackStateChanged(state: Int) {
            if (state != Player.STATE_ENDED) return
            root.post {
                saveMini()
                // مسلسل: الحلقة التالية تشتغل لحالها
                val i = miniReq?.let { SeriesQueue.indexOfKey(it.key) } ?: -1
                if (i >= 0 && i < SeriesQueue.list.size - 1) { switchMini(i + 1); return@post }
                stopMini(); unlockPortrait(); hist = Store.history().associateBy { it.key }; render()
            }
        }
    }

    private suspend fun saveLoop() { while (true) { delay(10_000); saveMini() } }

    /** يبني الشاشة الصغيرة: الصورة + شريط الأزرار الموحد. */
    private fun makeMini(p: ExoPlayer) {
        // TextureView: الصورة نفسها تكبر وتلف مع الحركة (SurfaceView ما يلف = تقطيع)
        val pv = (layoutInflater.inflate(R.layout.mini_player, root, false) as PlayerView).apply {
            useController = false                         // أزرارنا (PlayerBar) بدل أزرار المكتبة
            player = p
        }
        val bar = PlayerBar(this, live = false, autoHide = true).apply {
            player = p
            fullscreenMode = false
            onFullscreen = { if (fs) exitFs() else enterFs() }   // تكبير/تصغير بنفس الصفحة ونفس المشغل (زي يوتيوب)
        }
        miniBox = DragDownFrame(this).apply {
            background = android.graphics.drawable.GradientDrawable().apply { setColor(0xFF000000.toInt()) }   // (زواياه تتقعر وأنت تسحب)
            // الجوال عمودي: اسحب المشغل لتحت = يكمل في المشغل الصغير تحت وترجع للصفحة اللي قبل (زي يوتيوب)
            // وبملء الشاشة: اسحب لتحت = يرجع عمودي
            canDrag = { !isTv() && (fs || !wide) && !animating && fsPending == 0 }
            onDrag = { dy, ended -> if (fs) { if (ended && dy > dp(90)) exitFs() } else onPageDrag(dy, ended) }
            // اسحب لفوق = يكبر ويلف مع إصبعك لين يملى الشاشة (زي زر التكبير)
            canDragUp = { !isTv() && !fs && !wide && !animating && fsPending == 0 && mini != null }
            onDragUp = { up, ended -> onFsDrag(up, ended) }
            addView(pv, FrameLayout.LayoutParams(MATCH, MATCH))
            addView(bar, FrameLayout.LayoutParams(MATCH, MATCH))
        }
        miniPv = pv; miniBar = bar
        updateMiniNav()
    }

    private fun updateMiniNav() {
        miniBar?.nav = miniReq?.let { r -> SeriesQueue.nav(r.key) { i -> switchMini(i) } }
    }

    /** الحلقة السابقة/التالية بنفس المشغل الصغير. */
    private fun switchMini(i: Int) {
        val r = SeriesQueue.req(i) ?: return
        val p = mini ?: return
        saveMini()
        SeriesQueue.index = i
        Store.addHistory(HistoryItem(r.key, r.type, r.title, r.sub, icon, r.url, if (series) id else ""))
        val local = Downloads.localFile(r.key)
        if (local == null && !miniWatching) { Downloads.setWatching("vod", true); miniWatching = true }
        p.setMediaItem(MediaItem.fromUri(local?.let { android.net.Uri.fromFile(it).toString() } ?: r.url), Store.resumePoint(r.key) * 1000)
        p.prepare()
        p.playWhenReady = true
        miniReq = r
        updateMiniNav()
        val old = season
        SeriesQueue.list.getOrNull(i)?.let { season = it.season }
        hist = Store.history().associateBy { it.key }
        refreshEpisodes(old)
    }

    /** آخر حلقة شفتها من هالمسلسل (للتحديد لما ما فيه شي شغال). */
    private val lastEpKey: String?
        get() = Store.seriesFrontier(id)?.key

    private var handedBox: FrameLayout? = null      // الشاشة الصغيرة وقت ما المشغل بملء الشاشة
    private var handedPv: PlayerView? = null
    private var handedBar: PlayerBar? = null

    /** تكبير بدون انقطاع: نفس المشغل (وهو شغال) ينتقل لملء الشاشة — بدون إيقاف ولا إعادة تحميل. */
    // ---------- حركة التكبير/التصغير (أ): الفيديو يطلع من مكانه، يكبر ويلف ربع لفة لين يملى الشاشة ----------
    private var animating = false
    private var dim: View? = null
    private val rotationJumpcut get() = android.view.WindowManager.LayoutParams.ROTATION_ANIMATION_JUMPCUT

    private fun setRotationAnim(v: Int) {
        window.attributes = window.attributes.also { it.rotationAnimation = v }
    }

    /** النافذة الشفافة (عشان الصفحة اللي تحت تبان وقت السحب) تخلي أندرويد يتجاهل اللفة الفورية ويلف لفته
     *  الافتراضية فوق حركتنا = لخبطة. فقبل اللف نخليها عادية (معتمة)، ونرجعها شفافة بعد ما ترجع عمودي. */
    private var opaqueNow = false
    private fun setWindowOpaque(opaque: Boolean) {
        if (!seeThrough || opaqueNow == opaque) return
        opaqueNow = opaque
        if (opaque) root.background = android.graphics.drawable.ColorDrawable(C.BG)
        runCatching {
            if (android.os.Build.VERSION.SDK_INT >= 30) setTranslucent(!opaque)
            else if (opaque) Activity::class.java.getDeclaredMethod("convertFromTranslucent")
                .apply { isAccessible = true }.invoke(this)
            else {
                val l = Class.forName("android.app.Activity\$TranslucentConversionListener")
                Activity::class.java.getDeclaredMethod("convertToTranslucent", l, android.app.ActivityOptions::class.java)
                    .apply { isAccessible = true }.invoke(this, null, null)
            }
        }
        if (!opaque) { rootBg.alpha = 255; root.background = rootBg }
    }

    private fun goFull(animate: Boolean = false) {
        if (animating) return
        val box = miniBox; val slot = topSlot
        if (!animate || wide || box == null || slot == null || root.width == 0 || box.width == 0) { doGoFull(); return }
        animating = true
        val W = root.width.toFloat(); val H = root.height.toFloat()
        val bw = box.width.toFloat(); val bh = box.height.toFloat()
        val bl = IntArray(2); val rl = IntArray(2)
        box.getLocationInWindow(bl); root.getLocationInWindow(rl)
        val cy = bl[1] - rl[1] + bh / 2f
        // بعد اللف: عرض الفيديو = عرض الشاشة الأفقي بالضبط (نفس شكله بملء الشاشة = بدون قفزة)
        val scale = minOf(H / bw, W / bh)
        root.clipChildren = false; slot.clipChildren = false
        val d = View(this).apply { setBackgroundColor(0xFF000000.toInt()); alpha = 0f }
        root.addView(d, FrameLayout.LayoutParams(MATCH, MATCH)); dim = d
        slot.bringToFront()
        miniBar?.visibility = View.INVISIBLE; slotBack?.visibility = View.INVISIBLE
        d.animate().alpha(1f).setDuration(380).start()
        box.animate().translationY(H / 2f - cy).rotation(90f).scaleX(scale).scaleY(scale)
            .setDuration(480).setInterpolator(android.view.animation.PathInterpolator(0.2f, 0.8f, 0.2f, 1f))
            .withEndAction { animating = false; doGoFull(); overridePendingTransition(0, 0) }
            .start()
        setRotationAnim(rotationJumpcut)       // لفة أندرويد الافتراضية ما تطلع فوق حركتنا
    }

    /** رجعنا من ملء الشاشة: نفس الحركة بالعكس (يلف ويصغر لمكانه). */
    private fun animateBack(box: View) {
        if (animating) return
        val slot = topSlot ?: run { resetBox(box); return }
        animating = true
        root.clipChildren = false; slot.clipChildren = false
        val d = dim?.takeIf { it.parent === root } ?: View(this).apply { setBackgroundColor(0xFF000000.toInt()); alpha = 1f }.also {
            root.addView(it, FrameLayout.LayoutParams(MATCH, MATCH)); dim = it
        }
        slot.bringToFront()
        miniBar?.visibility = View.INVISIBLE; slotBack?.visibility = View.INVISIBLE
        d.animate().alpha(0f).setDuration(380).start()
        box.animate().translationY(0f).rotation(0f).scaleX(1f).scaleY(1f)
            .setDuration(440).setInterpolator(android.view.animation.PathInterpolator(0.2f, 0.8f, 0.2f, 1f))
            .withEndAction {
                animating = false
                resetBox(box)
                if (!fs && !landscape) setWindowOpaque(false)
            }.start()
    }

    private fun resetBox(box: View) {
        box.animate().cancel()
        box.translationY = 0f; box.rotation = 0f; box.scaleX = 1f; box.scaleY = 1f
        dim?.let { (it.parent as? ViewGroup)?.removeView(it) }; dim = null
        miniBar?.visibility = View.VISIBLE; slotBack?.visibility = View.VISIBLE
        root.clipChildren = true; topSlot?.clipChildren = true
        setRotationAnim(android.view.WindowManager.LayoutParams.ROTATION_ANIMATION_ROTATE)
    }

    private fun doGoFull() {
        val r = miniReq ?: return
        val p = mini ?: return
        clearBackJob?.cancel()
        unlockPortrait()
        saveMini()
        miniJob?.cancel(); miniJob = null
        p.removeListener(miniListener)
        VodHandoff.drop()                   // (أي بقايا قديمة)
        VodHandoff.player = p; VodHandoff.key = r.key; VodHandoff.req = r
        VodHandoff.watching = miniWatching; miniWatching = false
        VodHandoff.ownerAlive = true
        // الصورة تبقى هنا لين ملء الشاشة ياخذها (بدون فراغ)
        handedBox = miniBox; handedPv = miniPv; handedBar = miniBar
        miniBar?.player = null
        mini = null; miniReq = null; miniBox = null; miniPv = null; miniBar = null
        backToMini = r
        openFull(r, p.currentPosition / 1000, handoff = true)
    }

    /** رجعنا من ملء الشاشة: ناخذ نفس المشغل ونكمل في الصغير بدون أي توقف (حتى لو تغيرت الحلقة هناك). */
    private fun adoptBack(r: VodReq): Boolean {
        val req = VodHandoff.req ?: r
        val p = VodHandoff.take() ?: return false
        mini = p; miniReq = req
        miniWatching = VodHandoff.watching; VodHandoff.watching = false; VodHandoff.key = ""; VodHandoff.req = null
        p.addListener(miniListener)
        val box = handedBox; val pv = handedPv; val bar = handedBar
        handedBox = null; handedPv = null; handedBar = null
        if (box != null && pv != null && bar != null) {
            pv.detachPlayer(); pv.attachSmooth(p)  // نرجع الصورة للشاشة الصغيرة (أول ما تجهز = بدون ومضة)
            bar.player = p
            miniBox = box; miniPv = pv; miniBar = bar
            updateMiniNav()
        } else makeMini(p)
        SeriesQueue.indexOfKey(req.key).takeIf { it >= 0 }?.let { SeriesQueue.index = it; season = SeriesQueue.list[it].season }
        p.playWhenReady = true
        miniJob = scope.launch { saveLoop() }
        return true
    }

    // ---------- سحب الصفحة كاملة لتحت ← تصير المشغل الصغير (الجوال) ----------
    private var stage: FrameLayout? = null
    private var snapView: ImageView? = null
    private var shade: View? = null
    private var morphInfo: LinearLayout? = null
    private var morphTitle: android.widget.TextView? = null
    private var morphSub: android.widget.TextView? = null
    private var morphT = 0f
    /** النافذة شفافة (الصفحة اللي تحت تبان حقيقية) — كل الأجهزة إلا أندرويد 8.0 */
    private val seeThrough = android.os.Build.VERSION.SDK_INT != 26
    private var morphAnim: android.animation.ValueAnimator? = null

    private fun lerp(a: Float, b: Float, t: Float) = a + (b - a) * t

    private fun boxH(): Float = (if (MiniDock.dockH > 0) MiniDock.dockH else dp(68)).toFloat()

    /** مكان النافذة العائمة بإحداثيات الصفحة: (x, y, العرض) */
    private fun floatTarget(): Triple<Float, Float, Float> {
        val w = root.width.toFloat()
        val loc = IntArray(2); stage?.getLocationOnScreen(loc)
        val fw = if (MiniDock.floatW > 0f) MiniDock.floatW else w / 2f
        val fh = fw * 9f / 16f
        val x = if (MiniDock.floatX >= 0f) MiniDock.floatX - loc[0] else w - fw - dp(10)
        val navTop = if (MiniDock.navTop > 0) MiniDock.navTop.toFloat() - loc[1] else root.height - dp(58f.toInt()) - inB.toFloat()
        val y = if (MiniDock.floatY >= 0f) MiniDock.floatY - loc[1] else navTop - dp(10) - fh
        return Triple(x, y, fw)
    }

    /** t = 0 صفحة كاملة … 1 النافذة العائمة (زي يوتيوب): الفيديو يصغر لمكان النافذة، والصفحة تنزل وتتلاشى. */
    private fun setMorph(t0: Float) {
        val t = t0.coerceIn(0f, 1f)
        morphT = t
        val w = root.width.toFloat()
        if (w <= 0f) return
        val (tx, ty, fw) = floatTarget()
        miniBox?.let { b ->
            val vw = b.width.toFloat()
            if (vw > 0f) {
                val s = lerp(1f, fw / vw, t)
                b.pivotX = 0f; b.pivotY = 0f; b.scaleX = s; b.scaleY = s
                b.translationX = lerp(0f, tx, t)
                b.translationY = lerp(0f, ty - inT, t)
                // الزوايا تتقعر من أول ما تسحب (مقسومة على التصغير عشان تطلع بنفس المقاس على الشاشة)
                val r = minOf(dp(14).toFloat(), t * dp(120)) / s
                (b.background as? android.graphics.drawable.GradientDrawable)?.cornerRadius = r
                b.clipToOutline = r > 0f
                b.invalidateOutline()
                b.elevation = if (t >= 0.999f) dp(10).toFloat() else 0f        // الظل بس آخر الحركة (المتحرك يثقل)
            }
        }
        miniBar?.alpha = (1f - t * 4f).coerceAtLeast(0f)
        slotBack?.alpha = (1f - t * 4f).coerceAtLeast(0f)
        topSlot?.setBackgroundColor(if (t > 0f) 0 else 0xFF000000.toInt())
        topSlot?.clipChildren = t == 0f
        root.clipChildren = t == 0f
        // باقي الصفحة (التفاصيل والحلقات): تنزل وتتلاشى — كطبقة جاهزة على كرت الشاشة (أخف وأنعم)
        val fade = (1f - t * 1.4f).coerceIn(0f, 1f)
        val layer = if (t > 0f && t < 1f) View.LAYER_TYPE_HARDWARE else View.LAYER_TYPE_NONE
        for (i in 0 until root.childCount) {
            val c = root.getChildAt(i)
            if (c === topSlot) continue
            if (c.layerType != layer) c.setLayerType(layer, null)
            c.alpha = fade; c.translationY = t * dp(220)
        }
        rootBg.alpha = (fade * 255).toInt()
        if (root.background !== rootBg) root.background = rootBg
        val on = t > 0f
        if (!seeThrough) snapView?.let { sv ->
            if (on && sv.visibility != View.VISIBLE) { sv.setImageBitmap(PageSnapshot.bitmap); sv.visibility = View.VISIBLE }
            if (!on) sv.visibility = View.GONE
        }
        shade?.let { it.visibility = if (on) View.VISIBLE else View.GONE; it.alpha = (1f - t) * 0.7f }
        morphInfo?.visibility = View.GONE
    }

    private val rootBg = android.graphics.drawable.ColorDrawable(C.BG)

    private fun animateMorph(to: Float, end: (() -> Unit)? = null) {
        morphAnim?.cancel()
        morphAnim = android.animation.ValueAnimator.ofFloat(morphT, to).apply {
            // منحنى ناعم (يبدأ بسرعة ويهدى بالتدريج) ومدة كافية عشان تبان سلسة
            duration = (300 + 180 * kotlin.math.abs(to - morphT)).toLong()
            interpolator = android.view.animation.PathInterpolator(0.2f, 0f, 0f, 1f)
            addUpdateListener { setMorph(it.animatedValue as Float) }
            addListener(object : android.animation.AnimatorListenerAdapter() {
                override fun onAnimationEnd(a: android.animation.Animator) { morphAnim = null; end?.invoke() }
            })
            start()
        }
    }

    /** تركت إصبعك وأنت تسحب المربع لفوق: كفاية (أو سحبة سريعة) = صفحة كاملة، وإلا يرجع مربع صغير. */
    private fun releaseDockDrag(t: Float, vel: Float) {
        stopTeaser()
        MiniDock.onDragMove = null; MiniDock.onDragEnd = null
        setMorph(t)
        if (t < 0.7f || vel < -dp(900)) animateMorph(0f) else collapseToDock()
    }

    /** سحب من المشغل: الصفحة تتبع إصبعك، ولما تترك: ثلث المسافة يكفي عشان تصير مشغل صغير. */
    private fun onPageDrag(dy: Float, ended: Boolean) {
        val range = (floatTarget().second - inT).coerceAtLeast(dp(200).toFloat())
        val t = (dy / range).coerceIn(0f, 1f)
        if (!ended) { setWindowOpaque(false); morphAnim?.cancel(); morphInfoText(); setMorph(t); return }
        if (t > 0.3f) collapseToDock() else animateMorph(0f)
    }

    private fun morphInfoText() {
        val r = miniReq ?: return
        morphTitle?.text = SeriesQueue.name.takeIf { r.type == "episode" && it.isNotEmpty() } ?: r.title
        morphSub?.text = r.sub
        morphSub?.visibility = if (r.sub.isBlank()) View.GONE else View.VISIBLE
    }

    /** الصفحة كلها تنزل وتصير المربع الصغير، وبعدها المشغل نفسه ينتقل له (بدون توقف). */
    private fun collapseToDock() {
        if (stage == null || mini == null) { dock(); return }
        setWindowOpaque(false)
        morphInfoText()
        animateMorph(1f) { dock(instant = true) }
    }

    /** يسلم المشغل للمشغل الصغير تحت (الجوال) ويرجع للصفحة اللي قبل — الفيديو يكمل بدون توقف. */
    private fun dock(instant: Boolean = false) {
        val p = mini ?: return
        val r = miniReq ?: return
        saveMini()
        miniJob?.cancel(); miniJob = null
        p.removeListener(miniListener)
        miniBar?.player = null
        miniPv?.detachPlayer()
        val back = Intent(intent).apply {
            listOf("autoUrl", "autoKey", "autoSub", "autoType", "autoResume", "fromDock", "fromT", "dragging").forEach { removeExtra(it) }
        }
        MiniDock.handVod(p, r, miniWatching, back)
        miniWatching = false
        mini = null; miniReq = null
        (miniBox?.parent as? ViewGroup)?.removeView(miniBox)
        miniBox = null; miniPv = null; miniBar = null
        window.clearFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        unlockPortrait()
        MiniDock.instant = instant
        finish()
        @Suppress("DEPRECATION")
        overridePendingTransition(0, if (instant) 0 else R.anim.slide_down_out)
    }

    /** كبرت المشغل الصغير: ناخذ نفس المشغل ونكمل هنا. */
    private fun adoptDock() {
        val (p, r, w) = MiniDock.takeVod() ?: return
        mini = p; miniReq = r; miniWatching = w
        p.addListener(miniListener)
        makeMini(p)
        SeriesQueue.indexOfKey(r.key).takeIf { it >= 0 }?.let { SeriesQueue.index = it; season = SeriesQueue.list[it].season }
        p.playWhenReady = true
        window.addFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        miniJob = scope.launch { saveLoop() }
        hist = Store.history().associateBy { it.key }
        render()
    }

    private fun saveMini() {
        val p = mini ?: return; val r = miniReq ?: return
        val d = p.duration
        if (d <= 0 || d == androidx.media3.common.C.TIME_UNSET) return
        Store.saveProgress(r.key, p.currentPosition / 1000, d / 1000)
    }

    private fun stopMini() {
        miniBox?.let { if (it.rotation != 0f || dim != null) resetBox(it) }
        window.clearFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        if (fs || fsPending != 0) {
            fs = false; fsPending = 0; immersive(false)
            requestedOrientation = android.content.pm.ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED   // خلص وهو بملء الشاشة: نرجع عادي
        }
        miniJob?.cancel(); miniJob = null
        miniBar?.player = null
        miniPv?.detachPlayer()
        miniBox?.let { (it.parent as? ViewGroup)?.removeView(it) }
        miniBox = null; miniPv = null; miniBar = null
        mini?.release(); mini = null; miniReq = null
        if (miniWatching) { Downloads.setWatching("vod", false); miniWatching = false }
    }

    private var paused = false

    /** طلعت من الصفحة (رجوع/زر الرجوع): التيزر وصوته يوقف على طول، قبل حركة الإغلاق */
    override fun finish() {
        stopTeaser()
        super.finish()
    }

    override fun onPause() {
        super.onPause()
        paused = true
        Downloads.removeListener(dlListener)
        saveMini(); mini?.playWhenReady = false
        stopTeaser()
    }

    override fun onResume() {
        super.onResume()
        Downloads.addListener(dlListener)
        val wasPaused = paused
        paused = false
        teaserSlot.post { startTeaser() }
        // رجعنا من ملء الشاشة والجوال عمودي: نكمل من نفس المكان في المصغر
        // (لو الشاشة لسا أفقي لحظة الرجوع، نكمل أول ما ترجع عمودي)
        resumedAt = System.currentTimeMillis()
        // زر التصغير: نثبت الصفحة عمودي (حتى لو الجوال أفقي) لين يخلص المشغل المصغر أو تطلع
        if (VodHandoff.toPortrait) {
            VodHandoff.toPortrait = false
            if (!isTv()) { requestedOrientation = android.content.pm.ActivityInfo.SCREEN_ORIENTATION_PORTRAIT; portraitLocked = true }
        }
        backToMini?.let { r ->
            if (adoptBack(r)) {
                backToMini = null
                hist = Store.history().associateBy { it.key }
                render()
                // رجعت والجوال أفقي فعلا (مو بس تأخير لف الشاشة): نوقف المصغر
                if (wide && !portraitLocked) scope.launch { delay(1500); if (wide && mini != null) { saveMini(); stopMini(); render() } }
                return
            }
        }
        // الشاشة الصغيرة اللي كانت تنتظر المشغل (ما رجع: خلص أو انقفل): نشيلها
        handedBox?.let {
            handedPv?.detachPlayer(); handedBar?.player = null; handedBox = null; handedPv = null; handedBar = null
            dim = null; root.clipChildren = true
            setRotationAnim(android.view.WindowManager.LayoutParams.ROTATION_ANIMATION_ROTATE)
        }
        if (wasPaused) {
            // رجعنا من المشغل: نحدث التقدم والزر الأساسي
            hist = Store.history().associateBy { it.key }
            render()
        }
        if (!wide) resumeMini()
        // ما قدرنا ناخذ المشغل (الصفحة ما تعرضه): لا نخليه شغال بالخلفية
        if (VodHandoff.player != null && mini == null && backToMini == null) VodHandoff.drop()
        // الرجوع ينتظر لف الشاشة 3 ثواني بس؛ بعدها ننساه (عشان ما يشتغل لحاله بعدين)
        clearBackJob?.cancel()
        if (backToMini != null) clearBackJob = scope.launch {
            delay(3000)
            backToMini = null
            if (mini == null && VodHandoff.player != null) VodHandoff.drop()
        }
    }

    private var clearBackJob: Job? = null

    private var resumedAt = 0L
    private var portraitLocked = false

    private fun unlockPortrait() {
        if (!portraitLocked) return
        portraitLocked = false
        requestedOrientation = android.content.pm.ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED   // يرجع يلف مع الجوال
    }

    private fun resumeMini() {
        val r = backToMini ?: return
        backToMini = null
        val h = Store.history().firstOrNull { it.key == r.key }
        if (mini == null && h != null && !(h.dur > 0 && h.pos >= h.dur - 10)) startMini(r, h.pos)
    }

    override fun onDestroy() {
        MiniDock.onDragMove = null; MiniDock.onDragEnd = null
        saveMini(); stopMini()
        VodHandoff.ownerAlive = false
        if (VodHandoff.player != null && backToMini != null) VodHandoff.drop()
        handedPv?.detachPlayer(); handedBar?.player = null
        handedBox = null; handedPv = null; handedBar = null
        scope.cancel()
        super.onDestroy()
    }
}
