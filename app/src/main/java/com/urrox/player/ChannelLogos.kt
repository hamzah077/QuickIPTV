package com.urrox.player

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.net.HttpURLConnection
import java.net.URL

/**
 * شعارات القنوات من iptv-org (قاعدة بيانات مفتوحة للقنوات وشعاراتها) — بدل شعار السيرفر لما تنطابق القناة.
 * نحمل logos.json مرة كل أسبوعين، ونحفظ منه فهرس صغير (الاسم ← الرابط) بالجهاز.
 * المطابقة بالاسم: رقم القناة بـ iptv-org مثل «MBC1.ae» ← «mbc1»، واسم السيرفر «AR | MBC 1 HD» ← «mbc1».
 */
object ChannelLogos {
    private const val SRC = "https://iptv-org.github.io/api/logos.json"
    @Volatile private var map: Map<String, String> = emptyMap()
    private var file: File? = null
    private var started = false
    /** دول عربية: لو الاسم مكرر بأكثر من دولة نفضل شعارها */
    private val arab = setOf("sa", "ae", "qa", "kw", "bh", "om", "eg", "jo", "lb", "iq", "sy", "ps", "ye", "ma", "dz", "tn", "ly", "sd")

    /** يقرأ الفهرس المحفوظ على طول (صغير)، ويحدثه من النت بالخلفية لو قديم */
    @Synchronized
    fun init(ctx: Context) {
        if (started) return
        started = true
        val f = File(ctx.filesDir, "chlogos.json").also { file = it }
        runCatching {
            if (f.exists()) {
                val o = JSONObject(f.readText())
                map = o.keys().asSequence().associateWith { o.optString(it) }
            }
        }
        if (!f.exists() || System.currentTimeMillis() - f.lastModified() > 14L * 86400000) Thread { refresh() }.apply { priority = Thread.MIN_PRIORITY }.start()
    }

    private fun refresh() {
        val f = file ?: return
        // ننتظر شوي: أول دخول يكون يحمل القوائم الكبيرة، وما نبي الاثنين يزاحمون الذاكرة
        runCatching { Thread.sleep(60_000) }
        while (ListsUpdate.running) runCatching { Thread.sleep(5_000) }
        runCatching {
            val c = URL(SRC).openConnection() as HttpURLConnection
            c.connectTimeout = 10000; c.readTimeout = 60000
            if (c.responseCode != 200) return
            val best = HashMap<String, Pair<Int, String>>()
            // قراءة تدفقية (الملف كبير جداً: قبل كان ينقرأ كله بالذاكرة ويكرش الأجهزة الضعيفة)
            android.util.JsonReader(java.io.InputStreamReader(c.inputStream.buffered(64 * 1024), Charsets.UTF_8)).use { r ->
                r.beginArray()
                while (r.hasNext()) {
                    var ch = ""; var url = ""; var fmt = ""; var hasFeed = false; var inUse = false; var width = 0
                    var colored = true
                    r.beginObject()
                    while (r.hasNext()) {
                        when (r.nextName()) {
                            "channel" -> ch = if (r.peek() == android.util.JsonToken.NULL) { r.nextNull(); "" } else r.nextString()
                            "url" -> url = if (r.peek() == android.util.JsonToken.NULL) { r.nextNull(); "" } else r.nextString()
                            "format" -> fmt = if (r.peek() == android.util.JsonToken.NULL) { r.nextNull(); "" } else r.nextString().uppercase()
                            "feed" -> if (r.peek() == android.util.JsonToken.NULL) { r.nextNull() } else { hasFeed = true; r.skipValue() }
                            "in_use" -> if (r.peek() == android.util.JsonToken.BOOLEAN) inUse = r.nextBoolean() else r.skipValue()
                            "width" -> if (r.peek() == android.util.JsonToken.NUMBER) width = r.nextInt() else r.skipValue()
                            "tags" -> if (r.peek() == android.util.JsonToken.BEGIN_ARRAY) {
                                r.beginArray()
                                while (r.hasNext()) { val t = if (r.peek() == android.util.JsonToken.STRING) r.nextString() else { r.skipValue(); "" }; if (t == "white" || t == "black") colored = false }
                                r.endArray()
                            } else r.skipValue()
                            else -> r.skipValue()
                        }
                    }
                    r.endObject()
                    if (ch.isEmpty() || url.isEmpty()) continue
                    if (fmt == "SVG" || fmt == "AVIF" || url.lowercase().endsWith(".svg")) continue        // ما تنعرض بالصور العادية
                    val parts = ch.split('.')
                    val k = norm(parts[0]); if (k.isEmpty()) continue
                    val country = parts.getOrNull(1)?.lowercase().orEmpty()
                    var score = 0
                    if (country in arab) score += 8
                    if (!hasFeed) score += 4
                    if (inUse) score += 2
                    if (colored) score += 1          // ملون: يبان على الفاتح والغامق
                    if (width >= 200) score += 1
                    if ((best[k]?.first ?: -1) < score) best[k] = score to url
                }
            }
            if (best.isEmpty()) return
            val m = best.mapValues { it.value.second }
            f.writeText(JSONObject(m).toString())
            map = m
        }
    }

    fun logo(name: String): String? = listOf(norm(name), norm(name, false)).firstNotNullOfOrNull { k -> if (k.isEmpty()) null else map[k] }

    /** القنوات بشعارات iptv-org (اللي انطابقت) — الباقي شعار السيرفر */
    fun apply(list: List<Channel>): List<Channel> {
        if (map.isEmpty()) return list
        return list.map { c -> logo(c.name)?.takeIf { it != c.icon }?.let { c.copy(icon = it) } ?: c }
    }

    /** «AR | MBC 1 HD» ← «mbc1»: نشيل بادئة الدولة والجودة والرموز، ونخلي الحروف والأرقام اللاتينية بس */
    fun norm(raw: String, stripPrefix: Boolean = true): String {
        var s = raw.lowercase()
        if (stripPrefix) s = s.replace(Regex("^\\s*[\\[(|]?\\s*[a-z]{2,3}\\s*([\\])|:]+|\\s+-+|-+\\s+)\\s*"), "")
        s = s.replace(Regex("[\\[(].*?[\\])]"), " ")
        s = s.replace(Regex("(?<![a-z0-9])(hd|fhd|uhd|sd|hq|4k|8k|hevc|h265|h264|1080p?|720p?|480p?|backup|bk|vip|raw|50fps|60fps)(?![a-z0-9])"), " ")
        return s.filter { it in 'a'..'z' || it in '0'..'9' }
    }
}
