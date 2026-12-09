package com.urrox.player

import android.content.Context
import android.graphics.Canvas
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.PorterDuff
import android.graphics.PorterDuffXfermode
import android.graphics.Shader
import android.view.View
import android.widget.ImageView
import coil.load
import org.json.JSONObject

/** بيانات إضافية من get_vod_info / get_series_info (بس اللي يرسله السيرفر — ما نخترع شي) — نفس الآيفون */
class DetailsExtra(info: JSONObject? = null) {
    var cast: List<String> = emptyList()
    var directors: List<String> = emptyList()
    var country = ""
    var released = ""
    var age = ""
    var allGenres = ""
    var quality = ""       // 4K / HD
    var video = ""         // "4K · 3840×1608 · HEVC"
    var channels = ""      // 5.1
    var language = ""
    var audio = ""

    init { if (info != null) parse(info) }

    private fun JSONObject.s(k: String) = optString(k).trim().takeIf { it != "null" }.orEmpty()

    private fun parse(i: JSONObject) {
        fun names(k: String) = i.s(k).split(',', '،', '/').map { it.trim() }.filter { it.isNotEmpty() }
        cast = names("cast").ifEmpty { names("actors") }.take(15)
        directors = names("director").take(3)
        country = i.s("country")
        released = i.s("releasedate").ifEmpty { i.s("releaseDate") }
        val a = i.s("mpaa_rating").ifEmpty { i.s("age") }
        age = if (a == "0" || a == "0+") "" else a
        allGenres = names("genre").joinToString("، ")
        i.optJSONObject("video")?.let { v ->
            val w = v.optInt("width"); val h = v.optInt("height")
            quality = when { w >= 3000 || h >= 2000 -> "4K"; w >= 1200 || h >= 700 -> "HD"; w > 0 -> "SD"; else -> "" }
            video = listOf(quality, if (w > 0) "$w×$h" else "", v.s("codec_name").uppercase()).filter { it.isNotEmpty() }.joinToString(" · ")
        }
        i.optJSONObject("audio")?.let { au ->
            val ch = au.optInt("channels")
            channels = if (ch >= 8) "7.1" else if (ch >= 6) "5.1" else ""
            val tag = au.optJSONObject("tags")?.s("language").orEmpty()
            if (tag.isNotEmpty() && tag != "und") {
                language = runCatching { java.util.Locale(tag).getDisplayLanguage(java.util.Locale("ar")) }.getOrNull()
                    ?.takeIf { it.isNotEmpty() && it != tag } ?: tag
            }
            val chText = if (ch >= 8) "7.1" else if (ch >= 6) "5.1" else if (ch == 2) "ستيريو" else ""
            val spec = listOf(au.s("codec_name").uppercase(), chText).filter { it.isNotEmpty() }.joinToString(" ")
            audio = listOf(language, if (spec.isEmpty()) "" else "($spec)").filter { it.isNotEmpty() }.joinToString(" ")
        }
    }

    companion object {
        /** كود يوتيوب من رابط أو كود مباشر */
        fun youtubeId(t: String): String {
            val s = t.trim()
            Regex("(?:v=|youtu\\.be/|embed/)([A-Za-z0-9_-]{6,})").find(s)?.let { return it.groupValues[1] }
            return if (s.contains('/') || s.contains('.')) "" else s
        }
        /** أول حرفين من الاسم (السيرفر ما يرسل صور الممثلين) */
        fun initials(n: String) = n.split(' ').filter { it.isNotEmpty() }.take(2).mapNotNull { it.firstOrNull()?.toString() }.joinToString("")
    }
}

/** صورة تذوب من تحت (شفافة) — فوق نسخة مغبشة منها (زي Apple TV) */
class FadeImage(ctx: Context) : ImageView(ctx) {
    private val p = Paint().apply { xfermode = PorterDuffXfermode(PorterDuff.Mode.DST_IN) }
    override fun onSizeChanged(w: Int, h: Int, ow: Int, oh: Int) {
        super.onSizeChanged(w, h, ow, oh)
        p.shader = LinearGradient(0f, 0f, 0f, h.toFloat(), intArrayOf(-0x1, -0x1, 0), floatArrayOf(0f, 0.62f, 0.97f), Shader.TileMode.CLAMP)
    }
    override fun onDraw(c: Canvas) {
        val s = c.saveLayer(0f, 0f, width.toFloat(), height.toFloat(), null)
        super.onDraw(c)
        c.drawRect(0f, 0f, width.toFloat(), height.toFloat(), p)
        c.restoreToCount(s)
    }
}


/**
 * بلر ذايب ورا اسم الفيلم (زي Apple TV): نفس الصورة مغبشة، تبدأ شفافة عند [from] وتكمل لين [to] (نسبة من فوق).
 * الاسم المكتوب بالبوستر نفسه يغبش وما يتلخبط مع الشعار. (البلر: أندرويد ١٢+)
 */
class BlurFadeImage(ctx: Context, private val from: Float, private val to: Float) : ImageView(ctx) {
    private val p = Paint().apply { xfermode = PorterDuffXfermode(PorterDuff.Mode.DST_IN) }
    init {
        scaleType = ScaleType.CENTER_CROP
        if (android.os.Build.VERSION.SDK_INT >= 31) {
            val r = 18f * ctx.resources.displayMetrics.density
            setRenderEffect(android.graphics.RenderEffect.createBlurEffect(r, r, Shader.TileMode.CLAMP))
        } else visibility = GONE
    }
    override fun onSizeChanged(w: Int, h: Int, ow: Int, oh: Int) {
        super.onSizeChanged(w, h, ow, oh)
        p.shader = LinearGradient(0f, 0f, 0f, h.toFloat(), intArrayOf(0, 0, -0x1, -0x1), floatArrayOf(0f, from, to, 1f), Shader.TileMode.CLAMP)
    }
    override fun onDraw(c: Canvas) {
        val s = c.saveLayer(0f, 0f, width.toFloat(), height.toFloat(), null)
        super.onDraw(c)
        c.drawRect(0f, 0f, width.toFloat(), height.toFloat(), p)
        c.restoreToCount(s)
    }
}

/** بلر لجهة الكتابة (يمين): الصورة مغبشة، تذوب لليسار ولفوق */
class BlurSideImage(ctx: Context, private val solidLeft: Boolean = false) : ImageView(ctx) {
    private val pv = Paint().apply { xfermode = PorterDuffXfermode(PorterDuff.Mode.DST_IN) }
    private val ph = Paint().apply { xfermode = PorterDuffXfermode(PorterDuff.Mode.DST_IN) }
    init {
        scaleType = ScaleType.CENTER_CROP
        if (android.os.Build.VERSION.SDK_INT >= 31) {
            val r = 22f * ctx.resources.displayMetrics.density
            setRenderEffect(android.graphics.RenderEffect.createBlurEffect(r, r, Shader.TileMode.CLAMP))
        } else visibility = GONE
    }
    override fun onSizeChanged(w: Int, h: Int, ow: Int, oh: Int) {
        super.onSizeChanged(w, h, ow, oh)
        pv.shader = LinearGradient(0f, 0f, 0f, h.toFloat(), intArrayOf(0, -0x1, -0x1), floatArrayOf(0f, 0.3f, 1f), Shader.TileMode.CLAMP)
        // يمين = كامل، يذوب لليسار (العرض من اليمين لليسار حسب لغة الواجهة)
        val rtl = layoutDirection == LAYOUT_DIRECTION_RTL
        // solidLeft: البلر كامل من اليسار ويذوب ناعم لين يختفي عند حافته اليمين (بدون خط حاد)
        ph.shader = if (solidLeft) LinearGradient(0f, 0f, w.toFloat(), 0f, intArrayOf(-0x1, -0x1, 0x66FFFFFF, 0), floatArrayOf(0f, 0.3f, 0.65f, 1f), Shader.TileMode.CLAMP)
        else if (rtl) LinearGradient(0f, 0f, w.toFloat(), 0f, intArrayOf(-0x1, -0x1, 0), floatArrayOf(0f, 0.45f, 1f), Shader.TileMode.CLAMP)
        else LinearGradient(0f, 0f, w.toFloat(), 0f, intArrayOf(0, -0x1, -0x1), floatArrayOf(0f, 0.55f, 1f), Shader.TileMode.CLAMP)
    }
    override fun onDraw(c: Canvas) {
        val s = c.saveLayer(0f, 0f, width.toFloat(), height.toFloat(), null)
        super.onDraw(c)
        c.drawRect(0f, 0f, width.toFloat(), height.toFloat(), pv)
        c.drawRect(0f, 0f, width.toFloat(), height.toFloat(), ph)
        c.restoreToCount(s)
    }
}

/** اسم الفيلم/المسلسل بتصميمه (شعار TMDB، صورة شفافة) — وإذا ما فيه = الكتابة [text] نفسها */
object TitleArt {
    fun view(ctx: Context, id: String, series: Boolean, name: String, text: android.widget.TextView, w: Int, h: Int, start: Boolean = false): View {
        val box = android.widget.FrameLayout(ctx)
        val gv = if (start) android.view.Gravity.START or android.view.Gravity.CENTER_VERTICAL else android.view.Gravity.CENTER
        box.addView(text, android.widget.FrameLayout.LayoutParams(-1, -2, gv))
        if (id.isEmpty()) return box
        fun show(l: String) {
            if (l.isEmpty()) { text.animate().alpha(1f).setDuration(200).start(); return }
            val iv = ImageView(ctx).apply {
                scaleType = if (start) ImageView.ScaleType.FIT_END else ImageView.ScaleType.FIT_CENTER; contentDescription = name
                load(l) {
                    size(w * 2, h * 2); crossfade(300)
                    listener(onError = { _, _ -> visibility = View.GONE; text.visibility = View.VISIBLE; text.alpha = 1f })
                }
            }
            text.visibility = View.GONE
            box.addView(iv, android.widget.FrameLayout.LayoutParams(w, h, gv))
        }
        TMDB.init(ctx)
        val c = TMDB.cachedLogo(id, series)
        if (c != null) show(c) else {
            text.alpha = 0f          // ينتظر الشعار (أول مرة بس) — ما تطلع كتابة وبعدين تتبدل
            Thread { val l = runCatching { TMDB.logo(id, series, name, null) }.getOrNull() ?: ""; box.post { show(l) } }.start()
        }
        return box
    }
}
