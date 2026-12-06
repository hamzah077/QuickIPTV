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

    fun init(ctx: Context) { if (prefs == null) prefs = ctx.applicationContext.getSharedPreferences("tmdb3", Context.MODE_PRIVATE) }

    /** رابط البوستر المحفوظ من قبل (بدون نت) — الصفحة تبدأ تحمل الصورة على طول */
    fun cachedPoster(id: String, series: Boolean): String? {
        val k = (if (series) "series:" else "movie:") + id
        return (mem[k] ?: prefs?.getString(k, null))?.takeIf { it.isNotEmpty() }
    }

    /** نفس البوستر بمقاس أصغر (w780): يطلع بسرعة، والأصلي يركب فوقه */
    fun preview(url: String) = url.replace("/t/p/original/", "/t/p/w780/")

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
        // بحث بالاسم — نختار اللي اسمه مطابق (مو أول نتيجة: «The Runner» كانت تجيب «The Maze Runner»)
        var failed = false
        if (path == null) {
            val (n, nameYear) = clean(name)
            if (n.isNotEmpty()) {
                val rel = info?.optString(if (series) "releaseDate" else "releasedate").orEmpty()
                val year = nameYear ?: rel.take(4).takeIf { it.length == 4 && it.all(Char::isDigit) }
                val res = get("/search/$kind", mapOf("query" to n))
                if (res == null) failed = true
                val arr = res?.optJSONArray("results")
                val list = (0 until (arr?.length() ?: 0)).mapNotNull { arr?.optJSONObject(it) }.filter { it.optString("poster_path").startsWith("/") }
                path = best(list, n, year, series)?.optString("poster_path")
            }
        }
        if (path == null && failed) return null          // النت فشل: ما نحفظ شي (نعيد المرة الجاية)
        val url = path?.let { "https://image.tmdb.org/t/p/original$it" }.orEmpty()
        mem[k] = url
        prefs?.edit()?.putString(k, url)?.apply()
        return url.ifEmpty { null }
    }

    /** أحسن نتيجة: الاسم مطابق والسنة مطابقة ← الاسم مطابق (الأحدث) ← اسم قريب بنفس السنة — غير كذا ولا شي */
    private fun best(rs: List<JSONObject>, name: String, year: String?, series: Boolean): JSONObject? {
        fun norm(s: String) = s.lowercase().filter { it.isLetterOrDigit() }
        val q = norm(name)
        fun titles(r: JSONObject) = (if (series) listOf("name", "original_name") else listOf("title", "original_title")).map { norm(r.optString(it)) }
        fun yr(r: JSONObject) = r.optString(if (series) "first_air_date" else "release_date").take(4)
        val exact = rs.filter { q in titles(it) }
        if (year != null) exact.firstOrNull { yr(it) == year }?.let { return it }
        if (exact.isNotEmpty()) return exact.maxByOrNull { yr(it) }
        if (year != null) return rs.firstOrNull { r -> yr(r) == year && titles(r).any { t -> t.isNotEmpty() && (t.contains(q) || q.contains(t)) } }
        return null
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
    /** اسم الفيلم وسنته بس: "4K | The Runner - مترجم (2026) 3D" → ("The Runner", "2026") */
    fun clean(raw: String): Pair<String, String?> {
        var s = raw
        val year = Regex("[(\\[]\\s*((?:19|20)\\d{2})\\s*[)\\]]").find(s)?.groupValues?.get(1)
            ?: Regex("(?<![0-9])(19|20)\\d{2}(?![0-9])").findAll(s).lastOrNull()?.value
        if (year != null) s = s.replace(year, " ")
        s = s.replace(Regex("[(\\[{][^)\\]}]*[)\\]}]"), " ")
        if (Regex("[A-Za-z]{2,}").containsMatchIn(s)) s = s.replace(Regex("[\\u0600-\\u06FF]+"), " ")
        s = s.replace(Regex("(مترجم|مدبلج|مترجمة|مدبلجة|كامل|حصري|بجودة|عالية|فيلم|مسلسل)"), " ")
        s = s.replace(Regex("(?i)^\\s*[a-z]{2,3}\\s*[:|]\\s*"), "")
        s = s.replace(Regex("(?i)(?<![a-z0-9])(4k|8k|uhd|fhd|hd|sd|hq|hdr|hdr10|dv|sdr|3d|2d|imax|1080p?|720p?|480p?|2160p?|hevc|h\\.?26[45]|x26[45]|web-?dl|webrip|bluray|brrip|dvdrip|multi|vip|dolby|atmos|extended|remastered|uncut|directors?\\s*cut|s\\d{1,2}(e\\d{1,3})?)(?![a-z0-9])"), " ")
        s = s.replace(Regex("[|_•·~+*#/\\\\]+"), " ")
        s = s.replace(Regex("\\s[-–—:.]+\\s|\\s[-–—:.]+$|^[-–—:.]+\\s"), " ")
        s = s.replace(Regex("\\s+"), " ").trim(' ', '-', '–', '—', ':', '.', ',')
        return s to year
    }
}
