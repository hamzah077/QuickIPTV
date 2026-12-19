package com.urrox.player

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.res.ColorStateList
import android.os.Bundle
import android.view.Gravity
import android.view.KeyEvent
import android.view.View
import android.view.WindowManager
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.ProgressBar
import androidx.annotation.OptIn
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.ui.AspectRatioFrameLayout
import androidx.media3.ui.PlayerView
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * المشغل بملء الشاشة.
 * المباشر: زر "مباشر" يرجعك للحظة الحالية، فوق/تحت (أو CH+/CH-) يبدل القناة، والأرقام تقفز لرقم القناة.
 * الأفلام والحلقات: يكمل من حيث وقفت، ويحفظ مكانك كل 10 ثواني.
 */
@OptIn(UnstableApi::class)
class PlayerActivity : Activity() {
    private val scope = MainScope()
    private var player: ExoPlayer? = null
    private lateinit var pv: PlayerView
    private lateinit var title: android.widget.TextView
    private lateinit var sub: android.widget.TextView
    private lateinit var status: android.widget.TextView
    private lateinit var loading: ProgressBar
    private lateinit var numBadge: android.widget.TextView
    private lateinit var topBar: LinearLayout
    private lateinit var bar: PlayerBar                 // شريط الأزرار الموحد (تحت)
    private var live = false
    private var returnsToPreview = false      // انفتح من الشاشة الصغيرة وبيرجع لها (لا نطفي المشغل)
    private var handedOff = false             // المشغل جاي من المصغر وبيرجع له لما نرجع
    private var key = ""
    private var type = ""
    private var triedTs = false
    private var digits = ""
    private var digitJob: Job? = null
    private var curUrl = ""                    // رابط الفيلم/الحلقة الحالي
    private var subBase = ""                   // سطر الموسم/الحلقة (بدون "من التحميلات")

    // قائمة القنوات الجانبية (المشغل التفاعلي للمباشر)
    private lateinit var panel: LinearLayout
    private lateinit var panelTitle: android.widget.TextView
    private lateinit var panelList: androidx.recyclerview.widget.RecyclerView
    private val panelAdapter by lazy {
        ChannelAdapter(this, { _, i -> playChannel(i); closePanel() }, { _, _ -> })
    }
    private val panelOpen get() = ::panel.isInitialized && panel.visibility == View.VISIBLE

    companion object {
        fun playLive(ctx: Context, list: List<Channel>, index: Int, category: String) {
            Session.playlist = list
            Session.playIndex = index
            Session.playCategory = category
            ctx.startActivity(Intent(ctx, PlayerActivity::class.java).putExtra("live", true))
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        Glass.tv = isTv()
        HeroTeaser.killAll()
        // الجوال (أسلوب Apple TV): المشغل يطلع من تحت، ولما تقفله ينزل لتحت (نفس الآيفون)
        if (!isTv() && !intent.getBooleanExtra("handoff", false)) {
            if (android.os.Build.VERSION.SDK_INT >= 34) {
                overrideActivityTransition(OVERRIDE_TRANSITION_OPEN, R.anim.player_up_in, R.anim.hold)
                overrideActivityTransition(OVERRIDE_TRANSITION_CLOSE, R.anim.hold, R.anim.player_down_out)
            } else {
                @Suppress("DEPRECATION") overridePendingTransition(R.anim.player_up_in, R.anim.hold)
            }
        }
        installFocusMotion()
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        // ملء الشاشة لشي جديد: المشغل الصغير يتقفل (اتصال واحد بالسيرفر)
        if (MiniDock.active && !intent.getBooleanExtra("handoff", false)) MiniDock.stop()
        window.decorView.layoutDirection = View.LAYOUT_DIRECTION_RTL
        immersive()
        if (Session.api == null) Store.current?.let { Session.open(this, it) }
        live = intent.getBooleanExtra("live", false)
        returnsToPreview = live && LivePlayer.keepForPreview

        val root = FrameLayout(this).apply { setBackgroundColor(0xFF000000.toInt()) }
        // ليكود جلاس (تلفزيون أندرويد 12+): الفيديو TextureView عشان ينرسم مموه ورا ألواح الزجاج (الأزرار/الحلقات)
        val blurVideo = Glass.on && isTv() && Glass.videoBlurSupported          // أندرويد 7+ (الأقدم: زجاج ملون)
        pv = (if (blurVideo) layoutInflater.inflate(R.layout.mini_player, null) as PlayerView else PlayerView(this)).apply {
            resizeMode = AspectRatioFrameLayout.RESIZE_MODE_FIT
            setShutterBackgroundColor(0xFF000000.toInt())
            setKeepContentOnPlayerReset(true)          // تغيير القناة: آخر صورة تبقى لين تجي الجديدة (بدل شاشة سودا)
            useController = false                                  // أزرارنا الموحدة (PlayerBar) بدل أزرار المكتبة
            // الصورة نفسها ما تاخذ التحديد أبدا (كانت تقدر تمسكه أول ما تفتح = الريموت ما يوصل للأزرار)
            isFocusable = false; descendantFocusability = android.view.ViewGroup.FOCUS_BLOCK_DESCENDANTS
        }
        root.addView(pv, FrameLayout.LayoutParams(MATCH, MATCH))
        if (isTv()) {
            root.addOnLayoutChangeListener { _, l, t, r, b, l0, t0, r0, b0 -> if (r - l != r0 - l0 || b - t != b0 - t0) applyAspect(Store.aspectMode) }
            aspectToast = text("", 15f, 0xFFFFFFFF.toInt(), bold = true).apply {
                setPadding(dp(16), dp(7), dp(16), dp(7)); alpha = 0f
                background = android.graphics.drawable.GradientDrawable().apply { cornerRadius = dpf(20f); setColor(0x99000000.toInt()) }
            }
            root.addView(aspectToast, FrameLayout.LayoutParams(WRAP, WRAP, android.view.Gravity.TOP or android.view.Gravity.CENTER_HORIZONTAL).apply { topMargin = dp(28) })
        }

        // شريط الأزرار تحت: يمين/يسار مقسم (نفس الشكل بالجوال والتلفزيون)
        bar = PlayerBar(this, live = live, autoHide = true).apply {
            fullscreenMode = true
            // التلفزيون: زر وضع الصورة (ملائم · تكبير · مط · الأصلي) — آخر اختيار ينحفظ لكل شي
            if (isTv()) onAspect = { cycleAspect() }
            if (!isTv()) onFullscreen = {
                // زر التصغير: يرجع للصفحة (أفقي) بدون صفحة عمودية قديمة فيها المشغل؛ المباشر للشاشة الصغيرة (بدون انقطاع)
                finish()
            }
            if (live) {
                onLive = { goLive() }
                onChannels = { openPanel() }
                onTap = { if (panelOpen) { closePanel(); true } else false }
            }
            // العنوان داخل شريط الأزرار (الجوال: جنب سهم التصغير، التلفزيون: كبير فوق الشريط)
            titleProvider = { title.text.toString() to sub.text.toString() }
            // التلفزيون: سهم تحت = صف حلقات الموسم / قنوات التصنيف
            rowProvider = { rowItems() }
            // نمط نتفلكس: قائمة "الحلقات" بكل المواسم، وقصة الحلقة/الفيلم لشاشة "أنت تشاهد"
            if (!live) {
                episodesProvider = { episodesData() }
                plotProvider = {
                    SeriesQueue.list.getOrNull(SeriesQueue.indexOfKey(key))?.plot?.takeIf { it.isNotBlank() }
                        ?: intent.getStringExtra("plot").orEmpty()
                }
            }
        }
        root.addView(bar, FrameLayout.LayoutParams(MATCH, MATCH))
        if (blurVideo) bar.post { bar.enableVideoBlur(pv) }        // بعد ما ينرتب الشريط (الكبسولة والنوافذ)

        // فوق: الاسم والبرنامج/الحلقة بس (بدون أزرار)
        topBar = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(18), dp(14), dp(18), dp(14))
            setBackgroundColor(0x99000000.toInt())
        }
        val tcol = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
        title = text("", 17f, 0xFFFFFFFF.toInt(), bold = true).apply { textDirection = View.TEXT_DIRECTION_FIRST_STRONG }
        sub = text("", 13f, 0xFFC9CDD3.toInt(), lines = 2)
        tcol.addView(title); tcol.addView(sub)
        topBar.addView(tcol, lp(0, WRAP, 1f))
        root.addView(topBar, FrameLayout.LayoutParams(MATCH, WRAP, Gravity.TOP))
        topBar.visibility = View.GONE              // العنوان صار داخل شريط الأزرار

        if (live) {
            // لوحة القنوات: تطلع من الجنب فوق البث (البث يكمل وراها)
            panel = LinearLayout(this).apply {
                orientation = LinearLayout.VERTICAL
                setBackgroundColor(0xF2111317.toInt())
                visibility = View.GONE
                isClickable = true          // اللمس داخل اللوحة ما يوصل للبث
            }
            val ph = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL; setPadding(dp(14), dp(12), dp(6), dp(8)) }
            panelTitle = text("", 15f, C.TEXT, bold = true)
            ph.addView(panelTitle, lp(0, WRAP, 1f))
            ph.addView(iconButton(R.drawable.ic_close, "إغلاق") { closePanel() })
            panel.addView(ph)
            panelList = androidx.recyclerview.widget.RecyclerView(this).apply {
                layoutManager = SmoothLM(this@PlayerActivity)
                adapter = panelAdapter
                setHasFixedSize(true)
                itemAnimator = null
                setItemViewCacheSize(12)
                setPadding(dp(6), 0, dp(6), dp(10)); clipToPadding = false
            }
            panel.addView(panelList, lp(MATCH, 0, 1f))
            val pw = minOf(dp(if (isTv()) 420 else 360), resources.displayMetrics.widthPixels * 55 / 100)
            if (Glass.on && isTv()) {
                // ليكود جلاس: لوح زجاج داكن عائم، والقناة المحددة = القطرة المنزلقة (تتمطط باتجاهك)
                panel.background = Glass.Pane(panel, dpf(30f), dark = true)
                panel.clipToOutline = true
                root.addView(panel, FrameLayout.LayoutParams(pw, MATCH, Gravity.START).apply { setMargins(dp(24), dp(24), dp(24), dp(24)) })
                Glass.FocusDroplet(root, panel, cards = false)
            } else
            root.addView(panel, FrameLayout.LayoutParams(pw, MATCH, Gravity.START))
        }

        loading = ProgressBar(this).apply { indeterminateTintList = ColorStateList.valueOf(C.ACCENT) }
        root.addView(loading, FrameLayout.LayoutParams(dp(48), dp(48), Gravity.CENTER))
        status = text("", 15f, 0xFFFFFFFF.toInt(), lines = 4).apply {
            gravity = Gravity.CENTER; visibility = View.GONE
            setPadding(dp(20), dp(14), dp(20), dp(14)); background = rounded(0xCC111317.toInt(), dpf(12f))
        }
        root.addView(status, FrameLayout.LayoutParams(WRAP, WRAP, Gravity.CENTER))
        numBadge = text("", 34f, C.PRIMARY_TEXT, bold = true).apply {
            background = rounded(C.ACCENT, dpf(12f)); setPadding(dp(20), dp(6), dp(20), dp(6)); visibility = View.GONE
        }
        root.addView(numBadge, FrameLayout.LayoutParams(WRAP, WRAP, Gravity.TOP or Gravity.CENTER_HORIZONTAL).apply { topMargin = dp(80) })
        setContentView(root)

        // المباشر: نفس مشغل الشاشة الصغيرة (ما ينقطع ولا يعيد التحميل). الأفلام: مشغل خاص.
        // فيلم/حلقة جاية من المشغل المصغر: ناخذ نفس المشغل (يكمل بدون توقف)
        handedOff = !live && intent.getBooleanExtra("handoff", false) && VodHandoff.player != null && VodHandoff.key == (intent.getStringExtra("key") ?: "")
        // جاي من المشغل الصغير بحركتنا (يكبر ويلف): لا نخلي أندرويد يضيف لفة/حركة فوقها
        if (handedOff) window.attributes = window.attributes.also { it.rotationAnimation = android.view.WindowManager.LayoutParams.ROTATION_ANIMATION_JUMPCUT }
        player = (if (live) LivePlayer.get(this) else if (handedOff) VodHandoff.take()!! else buildPlayer(this, false)).also { p ->
            pv.attachSmooth(p)        // الصورة تنتقل أول ما تجهز الشاشة الكبيرة (بدون ومضة سودا)
            if (live) LivePlayer.watch(pv)      // الصوت شغال والصورة واقفة؟ يصلحها تلقائيا
            p.addListener(listener)
            bar.player = p
        }
        if (live) playChannel(Session.playIndex, reuse = true) else playVod()
        scope.launch {           // حفظ المكان كل 10 ثواني
            while (isActive) {
                delay(1000)
                if (!live && (player?.currentPosition ?: 0) / 1000 % 10 == 0L) saveProgress()
            }
        }
    }

    private var hostSwitches = 0

    private val listener: Player.Listener by lazy {
            object : Player.Listener {
                override fun onVideoSizeChanged(videoSize: androidx.media3.common.VideoSize) { if (isTv() && Store.aspectMode == 3) applyAspect(3) }
                override fun onPlaybackStateChanged(state: Int) {
                    loading.visibility = if (state == Player.STATE_BUFFERING) View.VISIBLE else View.GONE
                    if (state == Player.STATE_READY) {
                        status.visibility = View.GONE
                        hostSwitches = 0
                        if (live) LivePlayer.recovered()
                        if (live && triedTs) Session.preferTs = true     // TS اشتغلت بعد فشل HLS
                    }
                    if (state == Player.STATE_ENDED && !live) {
                        saveProgress()
                        // مسلسل: الحلقة التالية تشتغل لحالها
                        val i = SeriesQueue.indexOfKey(key)
                        if (i >= 0 && i < SeriesQueue.list.size - 1) pv.post { switchEpisode(i + 1) } else finish()
                    }
                    syncPause()
                }

                override fun onIsPlayingChanged(isPlaying: Boolean) { syncPause() }

                override fun onPlayerError(error: PlaybackException) {
                    // الخادم خرب (اتصال/خطأ شبكة): نبدل لعنوان بديل لو الحساب عنده وحدة ونعيد التشغيل
                    val failedUrl = ((if (live) LivePlayer.player else player) ?: player)?.currentMediaItem?.localConfiguration?.uri?.toString()
                    if (error.errorCode in 2000..2999 && failedUrl != null && hostSwitches < 4) {
                        Session.api?.switchHost(failedUrl)?.let { nu ->
                            hostSwitches++
                            loading.visibility = View.VISIBLE
                            if (live) LivePlayer.play(this@PlayerActivity, nu, force = true) else start(nu, (player?.currentPosition ?: 0L) / 1000)
                            return
                        }
                    }
                    if (live && !triedTs && Store.liveFormat == "m3u8" && !Session.preferTs) {
                        triedTs = true
                        Session.playlist.getOrNull(Session.playIndex)?.let { c -> Session.api?.let { LivePlayer.play(this@PlayerActivity, it.liveUrl(c.id, "ts"), force = true) } }
                        return
                    }
                    if (live && LivePlayer.recover(this@PlayerActivity, error)) {
                        loading.visibility = View.VISIBLE       // انقطاع مؤقت: نعيد الاتصال تلقائيا
                        return
                    }
                    loading.visibility = View.GONE
                    status.text = "تعذر التشغيل (${error.errorCodeName}).\n${if (live) "جرب قناة ثانية بالأسهم فوق/تحت" else "تأكد من الاتصال وجرب مرة ثانية"}"
                    status.visibility = View.VISIBLE
                }
            }
    }

    private fun immersive() {
        @Suppress("DEPRECATION")
        window.decorView.systemUiVisibility = (View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY or View.SYSTEM_UI_FLAG_FULLSCREEN
                or View.SYSTEM_UI_FLAG_HIDE_NAVIGATION or View.SYSTEM_UI_FLAG_LAYOUT_STABLE
                or View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION or View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN)
    }

    // ---------- وضع الصورة (التلفزيون) ----------
    private var aspectToast: android.widget.TextView? = null
    private val aspectNames = arrayOf("ملائم", "تكبير", "مط", "الأصلي")

    private fun cycleAspect(): Int {
        val m = (Store.aspectMode + 1) % aspectNames.size
        Store.aspectMode = m
        applyAspect(m)
        aspectToast?.let { t ->
            t.text = "الصورة: ${aspectNames[m]}"
            t.animate().cancel(); t.alpha = 1f
            t.animate().alpha(0f).setStartDelay(1300).setDuration(300).start()
        }
        return m
    }

    /** ملائم/تكبير/مط = الصورة بكامل الشاشة بطريقة العرض؛ الأصلي = مقاس الفيديو الحقيقي من السيرفر بالنص (بدون تكبير ولا تصغير) */
    private fun applyAspect(mode: Int) {
        if (!::pv.isInitialized) return
        val m = mode.coerceIn(0, aspectNames.size - 1)
        if (::bar.isInitialized) bar.setAspectMode(m)
        val root = pv.parent as? View ?: return
        val lp = pv.layoutParams as? FrameLayout.LayoutParams ?: return
        var w = MATCH; var h = MATCH
        if (m == 3) {
            val vs = ((if (live) LivePlayer.player else player) ?: player)?.videoSize
            if (vs != null && vs.width > 0 && vs.height > 0 && root.width > 0 && root.height > 0) {
                val px = vs.width * vs.pixelWidthHeightRatio
                // أكبر من الشاشة: يتصغر ليناسبها (ما يتقص)
                val k = minOf(1f, root.width / px, root.height.toFloat() / vs.height)
                w = (px * k).toInt(); h = (vs.height * k).toInt()
            }
        }
        pv.resizeMode = when (m) {
            1 -> AspectRatioFrameLayout.RESIZE_MODE_ZOOM
            2, 3 -> AspectRatioFrameLayout.RESIZE_MODE_FILL
            else -> AspectRatioFrameLayout.RESIZE_MODE_FIT
        }
        if (lp.width != w || lp.height != h || lp.gravity != android.view.Gravity.CENTER) {
            lp.width = w; lp.height = h; lp.gravity = android.view.Gravity.CENTER
            pv.layoutParams = lp
        }
    }

    private fun start(url: String, startSec: Long) {
        val p = player ?: return
        status.visibility = View.GONE
        loading.visibility = View.VISIBLE
        p.setMediaItem(MediaItem.fromUri(url), startSec * 1000)
        p.prepare()
        p.playWhenReady = true
    }

    // ---------- المباشر ----------
    private var zapJob: Job? = null

    /** zap = تقليب سريع بالريموت (فوق/تحت): الاسم يتغير فورا والبث يبدأ لما توقف (بدون اتصالات ضايعة). */
    private fun playChannel(i: Int, reuse: Boolean = false, zap: Boolean = false) {
        val list = Session.playlist
        if (list.isEmpty()) { finish(); return }
        val idx = ((i % list.size) + list.size) % list.size
        Session.playIndex = idx
        val ch = list[idx]
        if (::panel.isInitialized) panelAdapter.playingId = ch.id
        triedTs = false
        title.text = "${idx + 1}. ${ch.name}"
        sub.text = Session.playCategory
        // نفس القناة الشغالة في الشاشة الصغيرة؟ نكمل عليها مباشرة بدون إعادة اتصال
        loading.visibility = View.VISIBLE
        val shared = LivePlayer.player
        val api = Session.api ?: run { finish(); return }
        zapJob?.cancel()
        if (reuse && shared != null && shared.playbackState != Player.STATE_IDLE) shared.playWhenReady = true   // نفس البث يكمل (حتى لو صيغته TS)
        else if (zap) {
            shared?.stop()                         // نقفل اتصال القناة السابقة فورا (السيرفرات تسمح باتصال واحد غالبا)
            zapJob = scope.launch { delay(300); LivePlayer.play(this@PlayerActivity, api.liveUrl(ch.id), force = true) }
        } else LivePlayer.play(this, api.liveUrl(ch.id), force = !reuse)
        if (reuse) LivePlayer.healAfterSwitch(this, scope)      // لو الصورة علقت بعد التكبير نعيد الاتصال
        if (player?.playbackState == Player.STATE_READY) loading.visibility = View.GONE
        Store.addHistory(HistoryItem("live:${ch.id}", "live", ch.name, Session.playCategory, ch.icon, ""))
        showBar()
        scope.launch {
            val progs = withContext(Bg.io) { Epg.programsFor(ch) } ?: return@launch        // بالخلفية (على الواجهة المطابقة تتأجل) — الدليل الجديد بس
            val now = progs.firstOrNull { it.isNow } ?: return@launch
            Live.nowCache[ch.id] = now
            if (Session.playIndex == idx) {
                val next = progs.firstOrNull { it.start >= now.end }
                sub.text = "الآن: ${now.title}  ${hhmm(now.start)}–${hhmm(now.end)}" + (next?.let { "\nالتالي: ${it.title}  ${hhmm(it.start)}" } ?: "")
            }
        }
    }

    /** يفتح قائمة القنوات فوق البث (نفس التصنيف اللي جيت منه) ويحدد القناة الحالية. */
    private fun openPanel() {
        if (!live || !::panel.isInitialized) return
        panelTitle.text = Session.playCategory.ifEmpty { "القنوات" } + "  ·  ${Session.playlist.size}"
        if (panelAdapter.items !== Session.playlist) panelAdapter.items = Session.playlist
        val cur = Session.playlist.getOrNull(Session.playIndex)
        panelAdapter.playingId = cur?.id ?: ""
        panel.visibility = View.VISIBLE
        panel.animate().cancel()
        panel.translationX = panel.layoutParams.width.toFloat()          // تطلع من الجنب
        panel.animate().translationX(0f).setDuration(200).setInterpolator(android.view.animation.DecelerateInterpolator()).withLayer().start()
        bar.hide()
        val i = Session.playIndex
        (panelList.layoutManager as androidx.recyclerview.widget.LinearLayoutManager).scrollToPositionWithOffset(i, dp(120))
        panelList.post { (panelList.findViewHolderForAdapterPosition(i)?.itemView ?: panelList).requestFocus() }
    }

    private fun closePanel() {
        if (!panelOpen) return
        panel.animate().cancel()
        panel.animate().translationX(panel.layoutParams.width.toFloat()).setDuration(160).withLayer()
            .withEndAction { panel.visibility = View.GONE; panel.translationX = 0f }.start()
        showBar()
    }

    @Deprecated("Deprecated in Java")
    override fun onBackPressed() {
        // رجوع: يقفل قائمة القنوات أول، وبعدها يرجعك لصفحة المباشر
        if (panelOpen) { closePanel(); return }
        if (bar.closeOptionsIfOpen()) return          // لوح الصوت والترجمة والسرعة
        if (!live && bar.isPauseShown()) { bar.hidePause(); bar.focusPlay(); return }
        if (!live && bar.overlayOpen()) { bar.closeEpisodes(); return }
        if (!live && bar.cancelAutoNext()) return        // وقت عداد الحلقة التالية: رجوع = أكمل التتر
        if (bar.barVisible) { bar.hide(); return }         // الشريط طالع: رجوع = يخفيه بس (المرة الثانية تطلع من المشغل)
        @Suppress("DEPRECATION")
        super.onBackPressed()
    }

    /** زر "مباشر": لو البث متوقف أو راجع لورا يرجعك للحظة الحالية. */
    private fun goLive() {
        val p = player ?: return
        if (p.isCurrentMediaItemLive && p.isCurrentMediaItemSeekable) p.seekToDefaultPosition()
        else playChannel(Session.playIndex)             // بث بدون إمكانية رجوع (TS): نعيد الاتصال على الحالي
        p.playWhenReady = true
        syncPause()
        showBar()
    }

    private fun togglePause() {
        val p = player ?: return
        p.playWhenReady = !p.playWhenReady
        syncPause()
    }

    private fun syncPause() { if (::bar.isInitialized) bar.refresh() }

    private fun showBar() { bar.show() }

    // ---------- الأفلام والحلقات ----------
    private fun playVod() {
        key = intent.getStringExtra("key") ?: ""
        type = intent.getStringExtra("type") ?: "movie"
        title.text = intent.getStringExtra("title") ?: ""
        subBase = intent.getStringExtra("sub") ?: ""
        sub.text = subBase
        val url = intent.getStringExtra("url") ?: return finish()
        curUrl = url
        bar.trackPrefKey = intent.getStringExtra("seriesId").orEmpty().ifEmpty { key }
        bar.restoreTrackPrefs()
        bar.nav = SeriesQueue.nav(key) { i -> switchEpisode(i) }
        loadSeriesQueue()
        Store.addHistory(HistoryItem(key, type, title.text.toString(), sub.text.toString(),
            intent.getStringExtra("image") ?: "", url, intent.getStringExtra("seriesId") ?: ""))
        val local = Downloads.localFile(key)
        val startAt = intent.getLongExtra("start", 0)
        if (handedOff) {
            // نفس المشغل شغال من المصغر: ما نعيد شي
            if (VodHandoff.watching) { watchingVod = true; VodHandoff.watching = false }
            if (local != null) sub.text = listOf(sub.text.toString(), "من التحميلات").filter { it.isNotEmpty() }.joinToString(" · ")
            loading.visibility = if (player?.playbackState == Player.STATE_BUFFERING) View.VISIBLE else View.GONE
            player?.playWhenReady = true
        } else if (local != null) {
            sub.text = listOf(sub.text.toString(), "من التحميلات").filter { it.isNotEmpty() }.joinToString(" · ")
            start(android.net.Uri.fromFile(local).toString(), startAt)
        } else {
            // المشاهدة تاخذ اتصال من حد الاشتراك؛ لو فيه تحميل ماسكه ننتظر لحظة لين يتنازل
            Downloads.setWatching("vod", true); watchingVod = true
            if (Downloads.mustYieldFor()) { loading.visibility = View.VISIBLE; scope.launch { delay(1200); start(url, startAt) } }
            else start(url, startAt)
        }
    }

    /**
     * حلقة مشغلة من برا صفحة المسلسل (الرئيسية/«أكمل المشاهدة»): قائمة الحلقات ما كانت محملة، فما يطلع
     * «الحلقات» ولا «التالي». نجيب حلقات المسلسل بالخلفية ونرتبها — نفس لو شغلتها من صفحة المسلسل.
     */
    private fun loadSeriesQueue() {
        if (type != "episode" || SeriesQueue.has(key)) return
        val sid = intent.getStringExtra("seriesId").orEmpty()
        val api = Session.api ?: return
        if (sid.isEmpty()) return
        val epId = key.removePrefix("ep:")
        scope.launch {
            val seasons = runCatching { withContext(Dispatchers.IO) { api.seriesInfo(sid).second } }.getOrNull() ?: return@launch
            val cur = seasons.values.flatten().firstOrNull { it.id == epId } ?: return@launch
            if (isFinishing || isDestroyed || key != "ep:$epId") return@launch
            SeriesQueue.set(sid, intent.getStringExtra("title").orEmpty(), seasons, cur)
            bar.nav = SeriesQueue.nav(key) { i -> switchEpisode(i) }
            bar.refresh()
        }
    }

    /** الحلقة السابقة/التالية بنفس المشغل (بدون ما نطلع من ملء الشاشة). */
    private fun switchEpisode(i: Int) {
        val r = SeriesQueue.req(i) ?: return
        val p = player ?: return
        saveProgress()
        SeriesQueue.index = i
        key = r.key; type = r.type; curUrl = r.url; subBase = r.sub
        title.text = r.title; sub.text = r.sub
        Store.addHistory(HistoryItem(r.key, r.type, r.title, r.sub, intent.getStringExtra("image") ?: "", r.url, intent.getStringExtra("seriesId") ?: ""))
        val local = Downloads.localFile(r.key)
        if (local != null) sub.text = listOf(r.sub, "من التحميلات").joinToString(" · ")
        else if (!watchingVod) { Downloads.setWatching("vod", true); watchingVod = true }
        status.visibility = View.GONE
        loading.visibility = View.VISIBLE
        p.setMediaItem(MediaItem.fromUri(local?.let { android.net.Uri.fromFile(it).toString() } ?: r.url), Store.resumePoint(r.key) * 1000)
        p.prepare()
        p.playWhenReady = true
        bar.nav = SeriesQueue.nav(key) { j -> switchEpisode(j) }
        // التلفزيون: الحلقة الجديدة = التحديد على زر التشغيل على طول (تقدر تتحكم من أول ضغطة)
        if (isTv() && !live) bar.post { bar.focusPlay() } else bar.show()
    }

    private var watchingVod = false

    private fun saveProgress() {
        val p = player ?: return
        if (live || key.isEmpty()) return
        val d = p.duration
        if (d <= 0 || d == androidx.media3.common.C.TIME_UNSET) return
        Store.saveProgress(key, p.currentPosition / 1000, d / 1000)
    }

    // ---------- الريموت ----------
    /** زر تعاملنا مع ضغطته: نبلع رفعته بعد (وإلا الرفعة توصل للعنصر المحدد وتعتبر ضغطة عليه). */
    private var swallowUp = -1

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        if (event.action == KeyEvent.ACTION_UP && event.keyCode == swallowUp) { swallowUp = -1; return true }
        if (event.action != KeyEvent.ACTION_DOWN) return super.dispatchKeyEvent(event)
        val handled = handleKey(event)
        if (handled) swallowUp = event.keyCode
        if (!handled && axisLocked(event)) return true          // يمين/يسار ما يطلع فوق/تحت، والعكس
        return handled || super.dispatchKeyEvent(event)
    }

    /** صف تحت بالتلفزيون: حلقات نفس الموسم (مسلسل) أو قنوات حول القناة الحالية (مباشر). */
    private fun rowItems(): Pair<String, List<PlayerBar.RowItem>>? {
        if (live) {
            val list = Session.playlist
            if (list.isEmpty()) return null
            val cur = Session.playIndex
            val from = (cur - 25).coerceAtLeast(0); val to = (cur + 25).coerceAtMost(list.size - 1)
            return Session.playCategory.ifEmpty { "القنوات" } to (from..to).map { i ->
                val ch = list[i]
                PlayerBar.RowItem("${i + 1}. ${ch.name}", ch.icon, i == cur) { playChannel(i) }
            }
        }
        val i = SeriesQueue.indexOfKey(key)
        if (i < 0) return null
        val season = SeriesQueue.list[i].season
        val img = intent.getStringExtra("image") ?: ""
        return "حلقات الموسم $season" to SeriesQueue.list.withIndex().filter { it.value.season == season }.map { (j, e) ->
            PlayerBar.RowItem("الحلقة ${e.num}" + (e.title.takeIf { it.isNotBlank() && !it.contains("S0") }?.let { " · $it" } ?: ""),
                e.image.ifEmpty { img }, j == i) { switchEpisode(j) }
        }
    }

    /** كل مواسم المسلسل وحلقاتها (قائمة "الحلقات" بنمط نتفلكس). */
    private fun episodesData(): PlayerBar.EpData? {
        val i = SeriesQueue.indexOfKey(key)
        if (i < 0) return null
        val cur = SeriesQueue.list[i]
        val seasons = SeriesQueue.list.map { it.season }.distinct().sorted()
        val img = intent.getStringExtra("image") ?: ""
        return PlayerBar.EpData(seasons, cur.season) { sn ->
            val hist = Store.history()
            SeriesQueue.list.withIndex().filter { it.value.season == sn }.map { (j, e) ->
                val k = "ep:${e.id}"
                val isCur = k == key
                val h = hist.firstOrNull { it.key == k }
                val p = player
                val prog = if (isCur && p != null && p.duration > 0) p.currentPosition.toFloat() / p.duration
                    else if (h != null && h.dur > 0) h.pos.toFloat() / h.dur else 0f
                val name = e.title.takeIf { it.isNotBlank() && !it.contains("S0") && !it.contains(SeriesQueue.name) } ?: "الحلقة ${e.num}"
                val sub = when {
                    isCur -> "تعرض الآن"
                    h?.finished == true -> listOf(e.duration, "✓ شاهدتها").filter { it.isNotBlank() }.joinToString(" · ")
                    else -> e.duration
                }
                PlayerBar.EpCard("${e.num}. $name", sub, e.plot, e.image.ifEmpty { img }, prog, isCur) { if (!isCur) switchEpisode(j) }
            }
        }
    }

    private fun handleKey(event: KeyEvent): Boolean {
        val k = event.keyCode
        // شبكة أمان (التلفزيون): ما فيه شي محدد أبدا (اختفى اللي كان محدد) — أول ضغطة ترجع التحديد لزر التشغيل
        if (isTv() && !live && currentFocus == null && !bar.overlayOpen() && k in intArrayOf(KeyEvent.KEYCODE_DPAD_LEFT, KeyEvent.KEYCODE_DPAD_RIGHT,
                KeyEvent.KEYCODE_DPAD_UP, KeyEvent.KEYCODE_DPAD_DOWN, KeyEvent.KEYCODE_DPAD_CENTER, KeyEvent.KEYCODE_ENTER)) { bar.focusPlay(); return true }
        // نمط نتفلكس: شاشة "أنت تشاهد" — OK/تشغيل = يكمل، أي زر ثاني = يرجع الأزرار
        if (!live && bar.isPauseShown()) {
            bar.hidePause()
            if (k == KeyEvent.KEYCODE_DPAD_CENTER || k == KeyEvent.KEYCODE_ENTER || k == KeyEvent.KEYCODE_MEDIA_PLAY ||
                k == KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE || k == KeyEvent.KEYCODE_SPACE) { togglePause() }
            bar.focusPlay()
            return true
        }
        // قائمة "الحلقات" مفتوحة: الأسهم والاختيار لها (الرجوع يقفلها)
        if (!live && bar.overlayOpen()) return false
        if (live && panelOpen) {
            // القائمة مفتوحة: الأسهم والاختيار للقائمة نفسها (الرجوع يقفلها)
            if (k == KeyEvent.KEYCODE_DPAD_LEFT || k == KeyEvent.KEYCODE_DPAD_RIGHT) { closePanel(); return true }
            return false
        }
        // الأزرار ظاهرة والتحديد داخلها: تحت = صف الحلقات/القنوات، فوق من الصف = رجوع للأزرار
        if (isTv() && bar.barVisible && bar.hasFocusInside()) {
            if (k == KeyEvent.KEYCODE_DPAD_DOWN && bar.seekFocused()) { bar.poke(); return false }      // من الشريط ← للأزرار
            if (k == KeyEvent.KEYCODE_DPAD_DOWN && bar.downFromButtons()) return true          // المسلسل: تحت من الأزرار = الحلقات
            if (bar.isNetflix && (k == KeyEvent.KEYCODE_DPAD_DOWN || k == KeyEvent.KEYCODE_DPAD_UP)) { bar.poke(); return false }
            if (k == KeyEvent.KEYCODE_DPAD_DOWN) { if (!bar.rowHasFocus()) bar.showRow(); bar.poke(); return true }
            if (k == KeyEvent.KEYCODE_DPAD_UP && bar.rowHasFocus()) { bar.hideRow(); bar.focusPlay(); return true }
            if (k == KeyEvent.KEYCODE_DPAD_UP && live) { bar.poke(); return true }
        }
        when (k) {
            KeyEvent.KEYCODE_DPAD_CENTER, KeyEvent.KEYCODE_ENTER -> {
                if (bar.hasFocusInside() || bar.floatFocused()) { bar.poke(); return false }      // زر بالشريط (أو "الحلقة التالية"/"تخطي المقدمة"): ضغطته العادية
                if (live) openPanel() else bar.focusPlay()                   // المباشر: OK = قائمة القنوات (زي الرسيفر)
                return true
            }
            KeyEvent.KEYCODE_DPAD_LEFT, KeyEvent.KEYCODE_DPAD_RIGHT -> {
                if (bar.barVisible && bar.hasFocusInside()) { bar.poke(); return false }   // تنقل بين الأزرار
                if (live) { bar.focusPlay(); return true }
                // الأزرار ظاهرة (مثلا أول ما يبدأ الفيلم) بس التحديد مركون براها: أول ضغطة تدخل الأزرار بدل ما تقدم/تأخر
                if (isTv() && bar.barVisible && !bar.isPeeking()) { bar.focusPlay(); return true }
                // الأفلام والأزرار مخفية: يمين = تقديم 10 ثواني، يسار = تأخير 10 ثواني (مطول = أسرع)
                if (isTv()) bar.peekSeek(k == KeyEvent.KEYCODE_DPAD_RIGHT, event.repeatCount)
                else { bar.seek(k == KeyEvent.KEYCODE_DPAD_RIGHT); bar.show() }
                return true
            }
            KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE, KeyEvent.KEYCODE_SPACE, KeyEvent.KEYCODE_MEDIA_PAUSE, KeyEvent.KEYCODE_MEDIA_PLAY -> {
                togglePause(); showBar(); return true
            }
            KeyEvent.KEYCODE_MEDIA_REWIND -> { bar.seek(false); showBar(); return true }
            KeyEvent.KEYCODE_MEDIA_FAST_FORWARD -> { bar.seek(true); showBar(); return true }
            KeyEvent.KEYCODE_INFO, KeyEvent.KEYCODE_MENU -> { showBar(); return true }
        }
        if (live) {
            when (k) {
                KeyEvent.KEYCODE_DPAD_UP, KeyEvent.KEYCODE_CHANNEL_UP -> { playChannel(Session.playIndex - 1, zap = true); return true }
                KeyEvent.KEYCODE_DPAD_DOWN, KeyEvent.KEYCODE_CHANNEL_DOWN -> { playChannel(Session.playIndex + 1, zap = true); return true }
            }
            if (k in KeyEvent.KEYCODE_0..KeyEvent.KEYCODE_9) { digit(k - KeyEvent.KEYCODE_0); return true }
        } else if ((k == KeyEvent.KEYCODE_DPAD_UP || k == KeyEvent.KEYCODE_DPAD_DOWN) && (!bar.barVisible || !bar.hasFocusInside())) {
            bar.focusPlay(); return true
        }
        return false
    }

    private fun digit(d: Int) {
        digits = (digits + d).takeLast(4)
        numBadge.text = digits; numBadge.visibility = View.VISIBLE
        digitJob?.cancel()
        digitJob = scope.launch {
            delay(1300)
            val n = digits.toIntOrNull(); digits = ""; numBadge.visibility = View.GONE
            if (n != null && n in 1..Session.playlist.size) playChannel(n - 1)
        }
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) immersive()
        // أول ما تجهز نافذة المشغل: أندرويد يحط التحديد على أول عنصر يلقاه (مو بالضرورة الأزرار) — نرجعه لزر التشغيل
        if (hasFocus && !firstFocusDone && isTv() && ::bar.isInitialized) { firstFocusDone = true; bar.post { bar.startFocus() } }
    }
    private var firstFocusDone = false

    override fun finish() {
        super.finish()
        if (handedOff) overridePendingTransition(0, 0)     // الرجوع للمصغر بحركتنا (يلف ويصغر) بدل حركة أندرويد
        // الجوال (أسلوب Apple TV): ينزل لتحت (أندرويد ١٤+ محددة من البداية)
        else if (!isTv() && android.os.Build.VERSION.SDK_INT < 34) @Suppress("DEPRECATION") overridePendingTransition(R.anim.hold, R.anim.player_down_out)
    }

    override fun onPause() {
        super.onPause()
        saveProgress()
        Sync.kick()                    // وين وقفت يوصل للأجهزة الثانية
        // رجوع للمشغل المصغر: نسلمه نفس المشغل وهو شغال (قبل ما تكمل الصفحة اللي تحت)
        if (handedOff && isFinishing && VodHandoff.ownerAlive && player?.playbackState != Player.STATE_ENDED) {
            val p = player!!
            p.removeListener(listener)
            VodHandoff.player = p; VodHandoff.key = key
            VodHandoff.req = VodReq(curUrl, key, title.text.toString(), subBase, type)
            VodHandoff.watching = watchingVod; watchingVod = false
            player = null
            return
        }
        // الأفلام: وقف مؤقت. المباشر لو راجع للشاشة الصغيرة يكمل بدون انقطاع.
        if (!(live && returnsToPreview && isFinishing)) player?.playWhenReady = false
    }

    override fun onResume() {
        super.onResume()
        player?.playWhenReady = true
        syncPause()
    }

    override fun onDestroy() {
        saveProgress()
        if (watchingVod) Downloads.setWatching("vod", false)
        scope.cancel()
        player?.removeListener(listener)
        LivePlayer.unwatch(pv)
        pv.detachPlayer()
        if (live) { if (!returnsToPreview) LivePlayer.release() } else player?.release()
        player = null
        super.onDestroy()
    }
}
