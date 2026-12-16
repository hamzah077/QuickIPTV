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

    fun init(ctx: Context) { if (prefs == null) prefs = ctx.applicationContext.getSharedPreferences("tmdb4", Context.MODE_PRIVATE) }

    /** رابط البوستر المحفوظ من قبل (بدون نت) — الصفحة تبدأ تحمل الصورة على طول */
    fun cachedPoster(id: String, series: Boolean): String? {
        val k = (if (series) "series:" else "movie:") + id
        return (mem[k] ?: prefs?.getString(k, null))?.takeIf { it.isNotEmpty() }
    }

    /** نفس البوستر بمقاس أصغر (w780): يطلع بسرعة، والأصلي يركب فوقه */
    fun preview(url: String) = url.replace("/t/p/original/", "/t/p/w780/")

    /** رابط البوستر بأعلى جودة، أو null لو ما لقينا */
    fun poster(id: String, series: Boolean, name: String, info: JSONObject?): String? {
        val k = (if (series) "series:" else "movie:") + id
        val kind = if (series) "tv" else "movie"
        val tid = info?.optString("tmdb_id")?.takeIf { it.isNotBlank() && it != "null" } ?: info?.optString("tmdb").orEmpty()
        synchronized(this) { mem[k] ?: prefs?.getString(k, null) }?.let { c ->
            mem[k] = c
            if (c.isNotEmpty()) return c
            // ما لقى قبل — بس الحين فيه رقم TMDB من السيرفر: نجرب فيه
            if ((tid.toIntOrNull() ?: 0) <= 0) return null
        }
        val tmId = tmdbId(id, series, name, info) ?: return null          // النت فشل: ما نحفظ شي
        if (tmId <= 0) { save(k, ""); return null }
        // ١) بوستر بدون كتابة (بدون لغة) — الأعلى تقييم. ما يتلخبط مع شعار الاسم
        var path: String? = get("/$kind/$tmId/images", mapOf("include_image_language" to "null,en"))?.optJSONArray("posters")?.let { arr ->
            (0 until arr.length()).mapNotNull { arr.optJSONObject(it) }
                .filter { it.isNull("iso_639_1") && it.optString("file_path").startsWith("/") }
                .maxByOrNull { it.optDouble("vote_average", 0.0) }?.optString("file_path")
        }
        // ٢) البوستر الرئيسي (فيه الاسم)
        if (path == null) path = get("/$kind/$tmId", emptyMap())?.optString("poster_path")?.takeIf { it.startsWith("/") }
        val url = path?.let { "https://image.tmdb.org/t/p/original$it" } ?: return null
        save(k, url)
        return url
    }

    /** رقم الفيلم/المسلسل بـ TMDB (من السيرفر، غير كذا بحث بالاسم والسنة) — 0 = ما لقى، null = النت فشل */
    private fun tmdbId(id: String, series: Boolean, name: String, info: JSONObject?): Int? {
        val k = "id:" + (if (series) "series:" else "movie:") + id
        val c = synchronized(this) { mem[k] ?: prefs?.getString(k, null) }
        c?.toIntOrNull()?.takeIf { it > 0 }?.let { return it }
        val tid = info?.optString("tmdb_id")?.takeIf { it.isNotBlank() && it != "null" } ?: info?.optString("tmdb").orEmpty()
        tid.toIntOrNull()?.takeIf { it > 0 }?.let { save(k, it.toString()); return it }
        if (c != null) return c.toIntOrNull() ?: 0
        val kind = if (series) "tv" else "movie"
        val (n, nameYear) = clean(name)
        if (n.isEmpty()) return 0
        val rel = info?.optString(if (series) "releaseDate" else "releasedate").orEmpty()
        val year = nameYear ?: rel.take(4).takeIf { it.length == 4 && it.all(Char::isDigit) }
        val res = get("/search/$kind", mapOf("query" to n)) ?: return null
        val arr = res.optJSONArray("results")
        val list = (0 until (arr?.length() ?: 0)).mapNotNull { arr?.optJSONObject(it) }
        val r = best(list, n, year, series)?.optInt("id") ?: 0
        save(k, r.toString())
        return r
    }

    /** خلفية TMDB المحفوظة من قبل (بدون نت): null = ما ندري بعد، "" = ما فيه */
    fun cachedBackdrop(id: String, series: Boolean): String? {
        val k = "bd:" + (if (series) "series:" else "movie:") + id
        return synchronized(this) { mem[k] ?: prefs?.getString(k, null) }
    }

    /** صورة خلفية عريضة بدون كتابة (للتلفزيون) — null = ما فيه (أو النت فشل). تنادى من خيط خلفي */
    fun backdrop(id: String, series: Boolean, name: String, info: JSONObject?): String? {
        val k = "bd:" + (if (series) "series:" else "movie:") + id
        synchronized(this) { mem[k] ?: prefs?.getString(k, null) }?.let { return it.ifEmpty { null } }
        val tmId = tmdbId(id, series, name, info) ?: return null
        if (tmId <= 0) { save(k, ""); return null }
        val kind = if (series) "tv" else "movie"
        val arr = get("/$kind/$tmId/images", mapOf("include_image_language" to "null"))?.optJSONArray("backdrops") ?: return null
        val path = (0 until arr.length()).mapNotNull { arr.optJSONObject(it) }
            .filter { it.isNull("iso_639_1") && it.optString("file_path").startsWith("/") }
            .maxByOrNull { it.optDouble("vote_average", 0.0) }?.optString("file_path")
        val url = path?.let { "https://image.tmdb.org/t/p/w1280$it" }.orEmpty()
        save(k, url)
        return url.ifEmpty { null }
    }

    // ---------- تفاصيل إضافية لصفحة الفيلم/المسلسل (زي Apple TV): الطاقم بصورهم، الحلقات، الإعلانات، والسلسلة ----------
    data class Person(val name: String, val role: String, val photo: String)
    data class Ep(val still: String, val overview: String, val name: String, val runtime: Int, val air: String)
    data class Video(val key: String, val name: String, val type: String)
    data class Part(val title: String, val year: String, val poster: String)
    data class Collection(val name: String, val parts: List<Part>)
    /** ذاكرة الجلسة بس */
    private val xMem = HashMap<String, Any>()
    private fun vk(id: String, series: Boolean) = (if (series) "series:" else "movie:") + id

    /** القصة بالعربي (لغة التطبيق) لو موجودة — null = ما فيه (تبقى قصة السيرفر). تنادى من خيط خلفي */
    fun overview(id: String, series: Boolean, name: String): String? {
        val k = "ov:ar:" + vk(id, series)
        synchronized(xMem) { (xMem[k] as? String) }?.let { return it.ifEmpty { null } }
        val tm = tmdbId(id, series, name, null) ?: return null
        if (tm <= 0) return null
        val o = get("/${if (series) "tv" else "movie"}/$tm", emptyMap(), lang = "ar") ?: return null
        val t = o.optString("overview").takeIf { it != "null" }.orEmpty().trim()
        synchronized(xMem) { xMem[k] = t }
        return t.ifEmpty { null }
    }

    /** الطاقم: المخرج أول، وبعده الممثلين — صورة كل واحد واسم الشخصية. تنادى من خيط خلفي */
    fun credits(id: String, series: Boolean, name: String): List<Person> {
        val k = "cr:" + vk(id, series)
        @Suppress("UNCHECKED_CAST") synchronized(xMem) { (xMem[k] as? List<Person>) }?.let { return it }
        val tm = tmdbId(id, series, name, null) ?: return emptyList()
        if (tm <= 0) return emptyList()
        val o = get(if (series) "/tv/$tm/aggregate_credits" else "/movie/$tm/credits", emptyMap()) ?: return emptyList()
        fun photo(p: JSONObject) = p.optString("profile_path").takeIf { it.startsWith("/") }?.let { "https://image.tmdb.org/t/p/w185$it" }.orEmpty()
        val out = mutableListOf<Person>()
        val crew = o.optJSONArray("crew")
        for (i in 0 until (crew?.length() ?: 0)) {
            val c = crew!!.optJSONObject(i) ?: continue
            val dir = c.optString("job") == "Director" || (c.optJSONArray("jobs")?.let { j -> (0 until j.length()).any { j.optJSONObject(it)?.optString("job") == "Director" } } ?: false)
            if (dir && out.none { it.name == c.optString("name") }) out += Person(c.optString("name"), "مخرج", photo(c))
            if (out.size >= 2) break
        }
        val cast = o.optJSONArray("cast")
        for (i in 0 until minOf(20, cast?.length() ?: 0)) {
            val c = cast!!.optJSONObject(i) ?: continue
            val role = c.optString("character").ifBlank { c.optJSONArray("roles")?.optJSONObject(0)?.optString("character").orEmpty() }
            out += Person(c.optString("name"), role.ifBlank { "تمثيل" }, photo(c))
        }
        synchronized(xMem) { xMem[k] = out }
        return out
    }

    /** حلقات موسم: صورة اللقطة والوصف (عربي لو موجود، غير كذا إنجليزي) والاسم والمدة وتاريخ العرض — بالرقم */
    fun season(id: String, name: String, n: Int): Map<Int, Ep> {
        val k = "se:$n:" + vk(id, true)
        @Suppress("UNCHECKED_CAST") synchronized(xMem) { (xMem[k] as? Map<Int, Ep>) }?.let { return it }
        val tm = tmdbId(id, true, name, null) ?: return emptyMap()
        if (tm <= 0) return emptyMap()
        val ar = get("/tv/$tm/season/$n", emptyMap(), lang = "ar")
        val en = get("/tv/$tm/season/$n", emptyMap())
        val arMap = HashMap<Int, JSONObject>()
        ar?.optJSONArray("episodes")?.let { a -> for (i in 0 until a.length()) a.optJSONObject(i)?.let { arMap[it.optInt("episode_number")] = it } }
        val src = (en ?: ar)?.optJSONArray("episodes") ?: return emptyMap()
        val out = HashMap<Int, Ep>()
        for (i in 0 until src.length()) {
            val x = src.optJSONObject(i) ?: continue
            val num = x.optInt("episode_number")
            val ov = arMap[num]?.optString("overview")?.takeIf { it.isNotBlank() && it != "null" } ?: x.optString("overview").takeIf { it != "null" }.orEmpty()
            out[num] = Ep(x.optString("still_path").takeIf { it.startsWith("/") }?.let { "https://image.tmdb.org/t/p/w500$it" }.orEmpty(),
                ov, x.optString("name").takeIf { it != "null" }.orEmpty(), x.optInt("runtime"), x.optString("air_date").takeIf { it != "null" }.orEmpty())
        }
        synchronized(xMem) { xMem[k] = out }
        return out
    }

    /** كل الفيديوهات الرسمية على يوتيوب: التريلرات، التيزرات، المقاطع والكواليس */
    fun videos(id: String, series: Boolean, name: String): List<Video> {
        val k = "vi:" + vk(id, series)
        @Suppress("UNCHECKED_CAST") synchronized(xMem) { (xMem[k] as? List<Video>) }?.let { return it }
        val tm = tmdbId(id, series, name, null) ?: return emptyList()
        if (tm <= 0) return emptyList()
        val arr = get("/${if (series) "tv" else "movie"}/$tm/videos", mapOf("include_video_language" to "en,ar,null"))?.optJSONArray("results") ?: return emptyList()
        val order = mapOf("Trailer" to 0, "Teaser" to 1, "Clip" to 2, "Featurette" to 3, "Behind the Scenes" to 4)
        val out = (0 until arr.length()).mapNotNull { arr.optJSONObject(it) }
            .filter { it.optString("site") == "YouTube" && it.optString("key").isNotBlank() && order.containsKey(it.optString("type")) }
            .sortedWith(compareBy<JSONObject> { order[it.optString("type")] ?: 9 }.thenBy { if (it.optBoolean("official")) 0 else 1 }.thenByDescending { it.optString("published_at") })
            .distinctBy { it.optString("key") }.take(12)
            .map { v ->
                val t = v.optString("type")
                Video(v.optString("key"), v.optString("name"), when (t) { "Trailer" -> "تريلر"; "Teaser" -> "تيزر"; "Clip" -> "مقطع"; else -> "كواليس" })
            }
        synchronized(xMem) { xMem[k] = out }
        return out
    }

    /** السلسلة اللي الفيلم جزء منها (لو فيه) وأجزاؤها بالترتيب */
    fun collection(id: String, name: String): Collection? {
        val k = "co:" + vk(id, false)
        synchronized(xMem) { if (xMem.containsKey(k)) return xMem[k] as? Collection }
        val tm = tmdbId(id, false, name, null) ?: return null
        if (tm <= 0) return null
        val m = get("/movie/$tm", emptyMap()) ?: return null
        val bc = m.optJSONObject("belongs_to_collection")
        val c = bc?.optInt("id")?.takeIf { it > 0 }?.let { get("/collection/$it", emptyMap()) }
        val parts = c?.optJSONArray("parts")?.let { a -> (0 until a.length()).mapNotNull { a.optJSONObject(it) } }.orEmpty()
            .sortedBy { it.optString("release_date").ifBlank { "9999" } }
            .map { Part(it.optString("title"), it.optString("release_date").take(4), it.optString("poster_path").takeIf { p -> p.startsWith("/") }?.let { p -> "https://image.tmdb.org/t/p/w342$p" }.orEmpty()) }
        val out = if (parts.size > 1) Collection(c?.optString("name").orEmpty().ifBlank { bc?.optString("name").orEmpty() }, parts) else null
        synchronized(xMem) { xMem[k] = out ?: Unit }
        return out
    }

    /** يطابق اسم (وسنة) من TMDB مع فيلم بالسيرفر */
    fun match(title: String, year: String, list: List<Vod>): Vod? {
        fun norm(s: String) = s.lowercase().filter { it.isLetterOrDigit() }
        val q = norm(title)
        if (q.isEmpty()) return null
        var fallback: Vod? = null
        for (v in list) {
            val (n, y) = clean(v.name)
            if (norm(n) != q) continue
            if (y == null || year.isEmpty() || y == year) return v
            if (fallback == null) fallback = v
        }
        return fallback
    }

    /** شعار اسم الفيلم (نفس تصميم الاسم بالفيلم، صورة شفافة): null = ما ندري (ما انحفظ)، "" = ما فيه */
    fun cachedLogo(id: String, series: Boolean): String? {
        val k = "logo:" + (if (series) "series:" else "movie:") + id
        return synchronized(this) { mem[k] ?: prefs?.getString(k, null) }
    }
    fun logo(id: String, series: Boolean, name: String, info: JSONObject?): String? {
        val k = "logo:" + (if (series) "series:" else "movie:") + id
        cachedLogo(id, series)?.let { return it }
        val tmId = tmdbId(id, series, name, info) ?: return null
        if (tmId <= 0) { save(k, ""); return "" }
        val kind = if (series) "tv" else "movie"
        val o = get("/$kind/$tmId/images", mapOf("include_image_language" to "en,ar,null")) ?: return null
        val arr = o.optJSONArray("logos")
        fun lang(l: JSONObject) = when (if (l.isNull("iso_639_1")) null else l.optString("iso_639_1")) { "en" -> 0; null -> 1; "ar" -> 2; else -> 3 }
        val pick = (0 until (arr?.length() ?: 0)).mapNotNull { arr?.optJSONObject(it) }
            .filter { it.optString("file_path").startsWith("/") }
            .sortedWith(compareBy<JSONObject> { lang(it) }.thenByDescending { it.optDouble("vote_average", 0.0) })
            .firstOrNull()
        // الشعارات SVG تنطلب PNG بنفس الاسم
        val url = pick?.let { "https://image.tmdb.org/t/p/w500" + it.optString("file_path").replace(".svg", ".png") }.orEmpty()
        save(k, url)
        return url
    }

    /**
     * تريلرات يوتيوب الرسمية من TMDB (أكواد يوتيوب، الأحسن أول): تريلر رسمي ← تريلر ← تيزر رسمي ← تيزر، والأحدث أول.
     * فاضية = ما فيه. تنحفظ بالجهاز (طلب واحد لكل فيلم) — تنادى من خيط خلفي
     */
    fun trailers(id: String, series: Boolean, name: String, info: JSONObject?, teaserFirst: Boolean = false): List<String> {
        // المحفوظ: "ترتيب:كود" (0 تريلر رسمي، 1 تريلر، 2 تيزر رسمي، 3 تيزر) — teaserFirst: التيزر أول (ورا البوستر الكبير)
        fun order(c: String): List<String> = c.split(',').mapNotNull { e ->
            val i = e.indexOf(':'); if (i <= 0) null else (e.substring(0, i).toIntOrNull() ?: 9) to e.substring(i + 1)
        }.sortedBy { (r, _) -> if (teaserFirst) (when (r) { 2 -> 0; 0 -> 1; 3 -> 2; 1 -> 3; else -> r }) else r }.map { it.second }
        val k = "yt2:" + (if (series) "series:" else "movie:") + id
        val kind = if (series) "tv" else "movie"
        synchronized(this) { (mem[k] ?: prefs?.getString(k, null)) }?.let { c -> mem[k] = c; return if (c.isEmpty()) emptyList() else order(c) }
        val tmId = tmdbId(id, series, name, info) ?: return emptyList()          // النت فشل: ما نحفظ
        if (tmId <= 0) { save(k, ""); return emptyList() }
        // كل اللغات (الإنجليزي والعربي وبدون لغة) — مو بس لغة الطلب
        val o = get("/$kind/$tmId/videos", mapOf("include_video_language" to "en,ar,null")) ?: return emptyList()
        val arr = o.optJSONArray("results")
        fun rank(v: JSONObject): Int {
            val off = v.optBoolean("official")
            return when (v.optString("type")) { "Trailer" -> if (off) 0 else 1; "Teaser" -> if (off) 2 else 3; else -> 9 }
        }
        val ids = (0 until (arr?.length() ?: 0)).mapNotNull { arr?.optJSONObject(it) }
            .filter { it.optString("site") == "YouTube" && it.optString("key").isNotBlank() && rank(it) < 9 }
            .sortedWith(compareBy<JSONObject> { rank(it) }.thenByDescending { it.optString("published_at") })
            .distinctBy { it.optString("key") }.take(8)
            .joinToString(",") { "${rank(it)}:${it.optString("key")}" }
        save(k, ids)
        return if (ids.isEmpty()) emptyList() else order(ids)
    }

    /** قائمة التريلرات: TMDB أول، وبعدها تريلر السيرفر (لو مو مكرر) — أكواد مفصولة بفاصلة */
    fun trailerList(id: String, series: Boolean, name: String, info: JSONObject?, teaserFirst: Boolean = false, vertical: Boolean = false): String {
        val ids = runCatching { trailers(id, series, name, info, teaserFirst) }.getOrDefault(emptyList())
        val s = DetailsExtra.youtubeId(info?.optString("youtube_trailer")?.ifEmpty { info.optString("trailer") }.orEmpty()).takeIf { it != "null" }.orEmpty()
        // ترتيب البحث: ١) طولي رسمي ٢) رسمي عادي (TMDB) ٣) طولي من يوتيوب ٤) أفقي من يوتيوب (غير الرسمي + تريلر السيرفر)
        val k = "yt2:" + (if (series) "series:" else "movie:") + id
        val off = (synchronized(this) { mem[k] ?: prefs?.getString(k, null) } ?: "").split(',').mapNotNull { e ->
            val i = e.indexOf(':'); if (i > 0 && (e.substring(0, i) == "0" || e.substring(0, i) == "2")) e.substring(i + 1) else null
        }.toSet()
        val out = LinkedHashSet<String>()
        fun add(x: String, vert: Boolean = false) { if (x.isNotEmpty() && out.none { it.removePrefix("v:") == x }) out += if (vert) "v:$x" else x }
        val vt = if (vertical) runCatching { verticalTeasers(id, series, name) }.getOrNull() else null
        vt?.first?.let { add(it, true) }
        ids.filter { it in off }.forEach { add(it) }
        vt?.second?.let { add(it, true) }
        ids.forEach { add(it) }
        add(s)
        return out.joinToString(",")
    }

    private fun httpText(u: String, ua: String): String? = runCatching {
        val c = URL(u).openConnection() as HttpURLConnection
        c.connectTimeout = 8000; c.readTimeout = 8000
        c.setRequestProperty("User-Agent", ua)
        c.setRequestProperty("Accept-Language", "en-US,en;q=0.9")
        c.setRequestProperty("Cookie", "CONSENT=YES+1; SOCS=CAI")
        try { if (c.responseCode != 200) null else c.inputStream.bufferedReader().readText() } finally { c.disconnect() }
    }.getOrNull()

    /**
     * تيزر/تريلر طولي رسمي من يوتيوب شورتس: بحث بالاسم والسنة، وكل نتيجة نتأكد من عنوانها (oEmbed: فيها اسم الفيلم
     * وكلمة تريلر/تيزر، ويوتيوب يسمح بتضمينها). null = ما لقينا (يتحفظ «-»)؛ فشل النت ما يتحفظ — من خيط خلفي
     */
    fun verticalTeaser(id: String, series: Boolean, name: String): String? = verticalTeasers(id, series, name).let { it.first ?: it.second }

    /** (الرسمي: العنوان فيه official/رسمي، أي طولي مطابق) */
    fun verticalTeasers(id: String, series: Boolean, name: String): Pair<String?, String?> {
        val k = "yv2:" + vk(id, series)
        synchronized(this) { (mem[k] ?: prefs?.getString(k, null)) }?.let { c ->
            mem[k] = c; val p = c.split('|')
            return (p.getOrNull(0)?.takeIf { it.isNotEmpty() && it != "-" }) to (p.getOrNull(1)?.takeIf { it.isNotEmpty() && it != "-" })
        }
        val (nm, year) = clean(name)
        fun norm(s: String) = s.lowercase().filter { it.isLetterOrDigit() }
        val nq = norm(nm)
        if (nq.length < 2) return null to null
        val q = listOf(nm, year.orEmpty(), "official trailer #shorts").filter { it.isNotEmpty() }.joinToString(" ")
        val ua = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0 Safari/537.36"
        val html = httpText("https://www.youtube.com/results?search_query=" + URLEncoder.encode(q, "UTF-8"), ua) ?: return null to null
        val cands = Regex("/shorts/([A-Za-z0-9_-]{11})").findAll(html).map { it.groupValues[1] }.distinct().take(8).toList()
        val good = listOf("trailer", "teaser", "تريلر", "تيزر", "إعلان", "اعلان", "official")
        val bad = listOf("reaction", "review", "explained", "ending", "ردة فعل", "تحليل", "مراجعة")
        var official: String? = null; var any: String? = null
        for (c in cands) {
            val o = httpText("https://www.youtube.com/oembed?format=json&url=" + URLEncoder.encode("https://www.youtube.com/shorts/$c", "UTF-8"), ua)
                ?.let { runCatching { JSONObject(it) }.getOrNull() } ?: continue
            val title = o.optString("title"); val t = title.lowercase()
            if (!(norm(title).contains(nq) && good.any { t.contains(it) } && bad.none { t.contains(it) })) continue
            if (any == null) any = c
            if (t.contains("official") || t.contains("رسمي")) { official = c; break }
        }
        save(k, (official ?: "-") + "|" + (any ?: "-"))
        return official to any
    }

    @Synchronized private fun save(k: String, v: String) { mem[k] = v; prefs?.edit()?.putString(k, v)?.apply() }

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

    private fun get(p: String, q: Map<String, String>, lang: String = "en-US"): JSONObject? = runCatching {
        val qs = (mapOf("api_key" to KEY, "language" to lang) + q).entries.joinToString("&") { "${it.key}=${URLEncoder.encode(it.value, "UTF-8")}" }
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
