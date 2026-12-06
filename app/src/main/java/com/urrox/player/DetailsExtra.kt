package com.urrox.player

import android.content.Context
import android.graphics.Canvas
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.PorterDuff
import android.graphics.PorterDuffXfermode
import android.graphics.Shader
import android.widget.ImageView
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
