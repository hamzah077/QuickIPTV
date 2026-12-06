package com.urrox.player

import android.content.Context
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder

/**
 * بوسترات بجودة عالية من TMDB (قاعدة بيانات الأفلام) للأماكن الكبيرة: الإعلان بالرئيسية وصورة صفحة الفيلم/المسلسل.
 * رقم TMDB من تفاصيل السيرفر لو موجود، غير كذا بحث بالاسم (منظف) والسنة. النتيجة تنحفظ بالجهاز (طلب واحد لكل فيلم).
 * (نفس الآيفون) — تنادى من خيط خلفي.
 */
object TMDB {
    private const val KEY = "599a510a95f29db82d61797ac9b73b16"
    private const val BASE = "https://api.themoviedb.org/3"
    private val mem = HashMap<String, String>()
    private var prefs: android.content.SharedPreferences? = null

    fun init(ctx: Context) { if (prefs == null) prefs = ctx.applicationContext.getSharedPreferences("tmdb", Context.MODE_PRIVATE) }

    /** رابط البوستر بأعلى جودة، أو null لو ما لقينا */
    @Synchronized
    fun poster(id: String, series: Boolean, name: String, info: JSONObject?): String? {
        val k = (if (series) "series:" else "movie:") + id
        val kind = if (series) "tv" else "movie"
        val tid = info?.optString("tmdb_id")?.takeIf { it.isNotBlank() && it != "null" } ?: info?.optString("tmdb").orEmpty()
        (mem[k] ?: prefs?.getString(k, null))?.let { c ->
            mem[k] = c
            if (c.isNotEmpty()) return c
            // البحث بالاسم ما لقى — بس فيه رقم TMDB من السيرفر: نجرب فيه
            if ((tid.toIntOrNull() ?: 0) <= 0) return null
            val p = get("/$kind/$tid", emptyMap())?.optString("poster_path")?.takeIf { it.startsWith("/") } ?: return null
            val url = "https://image.tmdb.org/t/p/original$p"
            mem[k] = url; prefs?.edit()?.putString(k, url)?.apply()
            return url
        }
        var path: String? = null
        if ((tid.toIntOrNull() ?: 0) > 0) path = get("/$kind/$tid", emptyMap())?.optString("poster_path")?.takeIf { it.startsWith("/") }
        if (path == null) {
            val (n, nameYear) = clean(name)
            if (n.isNotEmpty()) {
                val rel = info?.optString(if (series) "releaseDate" else "releasedate").orEmpty()
                val year = nameYear ?: rel.take(4).takeIf { it.length == 4 && it.all(Char::isDigit) }
                val q = HashMap<String, String>().apply { put("query", n); if (year != null) put(if (series) "first_air_date_year" else "year", year) }
                var res = get("/search/$kind", q)?.optJSONArray("results")
                if ((res == null || res.length() == 0) && year != null) res = get("/search/$kind", mapOf("query" to n))?.optJSONArray("results")
                if (res != null) for (i in 0 until res.length()) {
                    val p = res.optJSONObject(i)?.optString("poster_path").orEmpty()
                    if (p.startsWith("/")) { path = p; break }
                }
            }
        }
        val url = path?.let { "https://image.tmdb.org/t/p/original$it" }.orEmpty()
        mem[k] = url
        prefs?.edit()?.putString(k, url)?.apply()
        return url.ifEmpty { null }
    }

    private fun get(p: String, q: Map<String, String>): JSONObject? = runCatching {
        val qs = (mapOf("api_key" to KEY, "language" to "en-US") + q).entries.joinToString("&") { "${it.key}=${URLEncoder.encode(it.value, "UTF-8")}" }
        val c = URL("$BASE$p?$qs").openConnection() as HttpURLConnection
        c.connectTimeout = 8000; c.readTimeout = 8000
        try {
            if (c.responseCode != 200) null else JSONObject(c.inputStream.bufferedReader().readText())
        } finally { c.disconnect() }
    }.getOrNull()

    /** "The Runner - مترجم (2026) 4K" → ("The Runner", "2026") */
    fun clean(raw: String): Pair<String, String?> {
        var s = raw
        val year = Regex("(19|20)\\d{2}").find(s)?.value
        val ar = Regex("[\\u0600-\\u06FF]")
        for (sep in listOf(" - ", " | ", " – ", " — ")) {
            val i = s.indexOf(sep)
            if (i > 0) {
                val left = s.substring(0, i); val right = s.substring(i + sep.length)
                if (ar.containsMatchIn(right)) s = left else if (ar.containsMatchIn(left)) s = right
            }
        }
        s = s.replace(Regex("[(\\[{][^)\\]}]*[)\\]}]"), " ")
        s = s.replace(Regex("(?i)\\b(4k|uhd|fhd|hd|sd|hdr|1080p?|720p?|2160p?|hevc|x26[45]|web-?dl|bluray|multi|vip)\\b"), " ")
        s = s.replace(Regex("\\b(19|20)\\d{2}\\b"), " ")
        s = s.replace(Regex("(مترجم|مدبلج|مترجمة|مدبلجة|كامل|حصري)"), " ")
        s = s.replace(Regex("^[A-Z]{2,3}\\s*[:|-]\\s*"), "")
        s = s.replace(Regex("\\s+"), " ").trim(' ', '-', '|', ':', '•', '·')
        return s to year
    }
}
