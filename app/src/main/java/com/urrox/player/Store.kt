package com.urrox.player

import android.content.Context
import android.content.SharedPreferences
import org.json.JSONArray
import org.json.JSONObject

data class Account(
    val id: String,
    val name: String,
    val server: String,
    val username: String,
    val password: String,
    /** عناوين بديلة للخادم: لو الأساسي ما اشتغل أو خرب بعد الدخول يجرّب الباقي */
    val alts: List<String> = emptyList(),
) {
    /** كل العناوين بالترتيب (الأساسي أول) */
    val servers: List<String> get() = (listOf(server) + alts).map { it.trim().trimEnd('/') }.filter { it.isNotEmpty() }.distinct()

    fun toJson(): JSONObject = JSONObject()
        .put("id", id).put("name", name).put("server", server).put("username", username).put("password", password)
        .put("alts", org.json.JSONArray(alts))

    companion object {
        fun from(o: JSONObject) = Account(
            o.optString("id"), o.optString("name"), o.optString("server"),
            o.optString("username"), o.optString("password"),
            o.optJSONArray("alts")?.let { a -> (0 until a.length()).map { a.optString(it) } } ?: emptyList(),
        )
    }
}

/** عنصر في سجل المشاهدة / المتابعة. */
data class HistoryItem(
    val key: String,        // movie:123 | ep:456 | live:789
    val type: String,       // movie | episode | live
    val title: String,
    val sub: String,
    val image: String,
    val url: String,
    val seriesId: String = "",
    val pos: Long = 0,      // ثواني
    val dur: Long = 0,
    val ts: Long = System.currentTimeMillis(),
    val season: Int = seasonOf(sub),          // رقم الموسم والحلقة (للحلقات): لترتيب "أين وصلت" بالمسلسل
    val epNum: Int = epOf(sub),
) {
    fun toJson(): JSONObject = JSONObject().put("key", key).put("type", type).put("title", title).put("sub", sub)
        .put("image", image).put("url", url).put("seriesId", seriesId).put("pos", pos).put("dur", dur).put("ts", ts)
        .put("season", season).put("ep", epNum)

    /** خلصها (أو قريب من النهاية). */
    val finished get() = dur > 0 && pos >= dur - 60

    /** مشاهدة فعلية (مو تشغيل بالغلط): أكثر من دقيقتين أو خلصها. */
    val meaningful get() = pos >= 120 || finished

    companion object {
        fun from(o: JSONObject): HistoryItem {
            val sub = o.optString("sub")
            return HistoryItem(
                o.optString("key"), o.optString("type"), o.optString("title"), sub,
                o.optString("image"), o.optString("url"), o.optString("seriesId"),
                o.optLong("pos"), o.optLong("dur"), o.optLong("ts"),
                // السجل القديم ما فيه الأرقام: ناخذها من النص "الموسم 1 · الحلقة 10"
                o.optInt("season", 0).takeIf { it > 0 } ?: seasonOf(sub),
                o.optInt("ep", 0).takeIf { it > 0 } ?: epOf(sub),
            )
        }

        private val reSeason = Regex("(?:الموسم|م)\\s*(\\d+)")
        private val reEp = Regex("(?:الحلقة|ح)\\s*(\\d+)")
        fun seasonOf(sub: String) = reSeason.find(sub)?.groupValues?.get(1)?.toIntOrNull() ?: 0
        fun epOf(sub: String) = reEp.find(sub)?.groupValues?.get(1)?.toIntOrNull() ?: 0
    }
}

/** التخزين على الجهاز (SharedPreferences + JSON): الحسابات، المفضلة، الاستئناف، السجل، إعدادات الدليل. */
object Store {
    private lateinit var p: SharedPreferences

    fun init(ctx: Context) {
        p = ctx.getSharedPreferences("urrox", Context.MODE_PRIVATE)
    }

    // ---------- المقدمة والتتر: يتعلمها لكل مسلسل من طريقة مشاهدتك (آخر 3 مرات، ناخذ الوسط) ----------
    private val skipCache = java.util.concurrent.ConcurrentHashMap<String, List<Long>>()
    private fun skipList(k: String): List<Long> = skipCache.getOrPut(k) { (p.getString(k, "") ?: "").split(',').mapNotNull { it.toLongOrNull() } }
    private fun pushSkip(k: String, v: Long) {
        val l = (skipList(k) + v).takeLast(3)
        skipCache[k] = l
        p.edit().putString(k, l.joinToString(",")).apply()
    }
    private fun median(l: List<Long>): Long? = if (l.isEmpty()) null else l.sorted()[l.size / 2]

    /** تخطيت المقدمة: من [start] إلى [end] (ملي ثانية من بداية الحلقة). */
    fun learnIntro(series: String, start: Long, end: Long) {
        pushSkip("introS:$series", start); pushSkip("introE:$series", end)
    }

    /** بداية ونهاية المقدمة المتعلمة لهالمسلسل (أو null). */
    fun intro(series: String): Pair<Long, Long>? {
        val s = median(skipList("introS:$series")) ?: return null
        val e = median(skipList("introE:$series")) ?: return null
        return if (e > s) s to e else null
    }

    /** تخطيت التتر وكان باقي على نهاية الحلقة [leftMs]. */
    fun learnCredits(series: String, leftMs: Long) = pushSkip("credits:$series", leftMs)

    /** كم باقي على نهاية الحلقة لما يبدأ التتر (أو null لو ما تعلمناه). */
    fun credits(series: String): Long? = median(skipList("credits:$series"))

    // ---------- الحسابات ----------
    var accounts: List<Account>
        get() {
            val a = JSONArray(p.getString("accounts", "[]"))
            return (0 until a.length()).map { Account.from(a.getJSONObject(it)) }
        }
        set(v) {
            val a = JSONArray()
            v.forEach { a.put(it.toJson()) }
            p.edit().putString("accounts", a.toString()).apply()
        }

    var currentId: String
        get() = p.getString("current", "") ?: ""
        set(v) = p.edit().putString("current", v).apply()

    val current: Account? get() = accounts.firstOrNull { it.id == currentId }

    fun saveAccount(acc: Account) {
        accounts = accounts.filter { it.id != acc.id } + acc
        currentId = acc.id
    }

    fun removeAccount(id: String) {
        accounts = accounts.filter { it.id != id }
        if (currentId == id) currentId = accounts.firstOrNull()?.id ?: ""
    }

    // ---------- النسخة الاحتياطية ----------
    /** النسخة تشمل بيانات الحساب (اسم المستخدم وكلمة المرور والسيرفر) */
    var backupWithAccount: Boolean
        get() = p.getBoolean("backupWithAcc", true)
        set(v) = p.edit().putBoolean("backupWithAcc", v).apply()
    var lastBackup: Long
        get() = p.getLong("lastBackup", 0L)
        set(v) = p.edit().putLong("lastBackup", v).apply()

    // ---------- إعدادات عامة ----------
    /** شكل الواجهة: auto | phone | tv */
    var uiMode: String
        get() = p.getString("uiMode", "auto") ?: "auto"
        set(v) = p.edit().putString("uiMode", v).apply()

    /** سألناه مرة عن واجهة التلفزيون (لما استخدم الريموت على جهاز انكشف جوال)؟ */
    var tvAsked: Boolean
        get() = p.getString("tvAsked", "") == "1"
        set(v) = p.edit().putString("tvAsked", if (v) "1" else "").apply()

    /** المسرع: عدد الاتصالات لكل ملف. */
    var dlConnections: Int
        get() = p.getInt("dlConnections", 4)
        set(v) = p.edit().putInt("dlConnections", v).apply()

    /** عدد التحميلات بنفس الوقت. */
    var dlParallel: Int
        get() = p.getInt("dlParallel", 2)
        set(v) = p.edit().putInt("dlParallel", v).apply()

    /** التحديث التلقائي للقوائم: كل كم يوم (0 = إيقاف) — الافتراضي كل يوم */
    var autoUpdateDays: Int
        get() = p.getInt("autoUpdDays", 1)
        set(v) = p.edit().putInt("autoUpdDays", v).apply()

    /** آخر تحديث للقوائم (لكل حساب) */
    fun lastListsUpdate(acc: String) = p.getLong("lastUpd:$acc", 0L)
    fun markListsUpdated(acc: String) = p.edit().putLong("lastUpd:$acc", System.currentTimeMillis()).apply()

    /** موعد التحديث التلقائي جا؟ (أول مرة: نعتبر القوائم الموجودة جديدة) */
    fun autoUpdateDue(acc: String): Boolean {
        val days = autoUpdateDays
        if (days <= 0) return false
        val last = lastListsUpdate(acc)
        if (last == 0L) { markListsUpdated(acc); return false }
        return System.currentTimeMillis() - last >= days * 86_400_000L
    }

    /** شكل صفحة المباشر بالتلفزيون: a = البث يملى الشاشة (الافتراضي)، c = أعمدة، z = مشغل كبير + قائمة */
    /** ثيم واجهة التلفزيون: netflix (الافتراضي) | glass (ليكود جلاس). */
    var tvTheme: String
        // ثيم نتفلكس انشال: اللي كان عليه يرجع للكلاسيكي
        get() = (p.getString("tvTheme", "classic") ?: "classic").let { if (it == "glass") "glass" else "classic" }
        set(v) = p.edit().putString("tvTheme", v).apply()

    /** شفافية زجاج «ليكود جلاس»: 0 واضح جدا · 1 افتراضي · 2 ملون. */
    var glassLevel: Int
        get() = p.getInt("glassLevel", 1)
        set(v) = p.edit().putInt("glassLevel", v).apply()


    /** التلفزيون: القناة تشتغل بالمعاينة لما توقف عليها ثانية (بدون OK) — تاخذ اتصال من الاشتراك */
    var liveAutoPreview: Boolean
        get() = p.getBoolean("liveAutoPreview", false)
        set(v) = p.edit().putBoolean("liveAutoPreview", v).apply()

    /** الإعلان الكبير بالرئيسية (الجوال): يثبت ٤ ثواني = تريلره يشتغل مكانه بدون صوت */
    /** ترجمة التيزر (زر CC): شغالة افتراضياً من أول لحظة */
    var heroCC: Boolean
        get() = p.getBoolean("heroCC", true)
        set(v) = p.edit().putBoolean("heroCC", v).apply()
    var heroTrailer: Boolean
        get() = p.getBoolean("heroTrailer", true)        // شغال افتراضياً بكل الأجهزة (حتى الضعيفة) — يطفى من الإعدادات بس
        set(v) = p.edit().putBoolean("heroTrailer", v).apply()

    /** البحث (الجوال): آخر عمليات البحث */
    var recentSearches: List<String>
        get() = p.getString("recentSearches", "").orEmpty().split('\n').filter { it.isNotBlank() }
        set(v) = p.edit().putString("recentSearches", v.take(8).joinToString("\n")).apply()

    /** تحديث التطبيق: فحص يومي تلقائي (افتراضي شغال) ووقت آخر فحص */
    var appAutoCheck: Boolean
        get() = p.getBoolean("appAutoCheck", true)
        set(v) = p.edit().putBoolean("appAutoCheck", v).apply()
    var appLastCheck: Long
        get() = p.getLong("appLastCheck", 0L)
        set(v) = p.edit().putLong("appLastCheck", v).apply()

    // ---------- تذكير البرامج (لكل حساب) ----------
    data class Reminder(val chId: String, val chName: String, val title: String, val start: Long)   // start بالثواني

    fun reminders(): List<Reminder> {
        val a = runCatching { JSONArray(p.getString(accKey("reminders"), "[]")) }.getOrElse { JSONArray() }
        return (0 until a.length()).mapNotNull { i ->
            a.optJSONObject(i)?.let { Reminder(it.optString("ch"), it.optString("name"), it.optString("title"), it.optLong("start")) }
        }
    }

    private fun writeReminders(l: List<Reminder>) {
        val a = JSONArray()
        l.forEach { a.put(JSONObject().put("ch", it.chId).put("name", it.chName).put("title", it.title).put("start", it.start)) }
        p.edit().putString(accKey("reminders"), a.toString()).apply()
    }

    fun hasReminder(chId: String, start: Long) = reminders().any { it.chId == chId && it.start == start }

    /** يضيف التذكير أو يشيله. يرجع true لو انضاف */
    fun toggleReminder(r: Reminder): Boolean {
        val l = reminders().toMutableList()
        val had = l.removeAll { it.chId == r.chId && it.start == r.start }
        if (!had) l += r
        writeReminders(l)
        return !had
    }

    fun removeReminders(drop: (Reminder) -> Boolean) {
        val l = reminders(); val k = l.filterNot(drop)
        if (k.size != l.size) writeReminders(k)
    }

    /** وضع الصورة بالتلفزيون: 0 ملائم · 1 تكبير · 2 مط · 3 الأصلي (مقاس الفيديو) — ينحفظ لكل شي */
    var aspectMode: Int
        get() = p.getInt("aspectMode", 0).let { if (it in 0..3) it else 0 }
        set(v) = p.edit().putInt("aspectMode", v).apply()

    var liveFormat: String
        get() = p.getString("liveFormat", "m3u8") ?: "m3u8"
        set(v) = p.edit().putString("liveFormat", v).apply()

    fun getString(k: String, def: String = ""): String = p.getString(k, def) ?: def
    fun putString(k: String, v: String) = p.edit().putString(k, v).apply()

    private fun accKey(k: String) = "$k:${currentId}"

    /** بعد استرجاع نسخة احتياطية: ننسى اللي بالذاكرة ونقرا من جديد */
    fun reloadCaches() { histCache = null; epgMapCache = null; skipCache.clear() }

    // ---------- المفضلة ----------
    fun favs(kind: String): MutableList<String> {
        val a = JSONArray(p.getString(accKey("fav_$kind"), "[]"))
        return (0 until a.length()).map { a.getString(it) }.toMutableList()
    }

    fun isFav(kind: String, id: String) = id in favs(kind)

    fun toggleFav(kind: String, id: String): Boolean = synchronized(favLock) {
        val f = favs(kind)
        val now = if (id in f) { f.remove(id); false } else { f.add(0, id); true }
        p.edit().putString(accKey("fav_$kind"), JSONArray(f).toString()).apply()
        setFavTimes(favTimes() + ("$kind:$id" to System.currentTimeMillis()))      // للمزامنة: الأحدث يفوز
        Sync.kick()
        now
    }

    fun setFavs(kind: String, ids: List<String>) = p.edit().putString(accKey("fav_$kind"), JSONArray(ids).toString()).apply()

    // ---------- المزامنة ----------
    /** رابط خادم المزامنة (Cloudflare Worker) — واحد لكل الحسابات */
    var syncUrl: String
        get() = p.getString("syncUrl", null) ?: Sync.DEFAULT_URL
        set(v) = p.edit().putString("syncUrl", v).apply()
    /** نافذة تعريف المزامنة المباشرة: مرة وحدة بس بعد هذا التحديث */
    var syncIntroShown: Boolean
        get() = p.getBoolean("syncIntroShown2026", false)
        set(v) { p.edit().putBoolean("syncIntroShown2026", v).apply() }
    var syncOn: Boolean
        get() = p.getBoolean("syncOn", true)
        set(v) = p.edit().putBoolean("syncOn", v).apply()
    var lastSync: Long
        get() = p.getLong(accKey("lastSync"), 0)
        set(v) = p.edit().putLong(accKey("lastSync"), v).apply()
    private fun longMap(k: String): Map<String, Long> {
        val o = JSONObject(p.getString(accKey(k), "{}") ?: "{}")
        return o.keys().asSequence().associateWith { o.optLong(it) }
    }
    private fun putLongMap(k: String, m: Map<String, Long>) = p.edit().putString(accKey(k), JSONObject(m as Map<*, *>).toString()).apply()
    /** وقت آخر تغيير لكل مفضلة ("live:123" → ms) */
    fun favTimes() = longMap("favTs")
    fun setFavTimes(m: Map<String, Long>) = putLongMap("favTs", m)
    /** المحذوف من السجل (عشان ما يرجع من جهاز ثاني) */
    fun syncRemoved() = longMap("syncRemoved")
    fun setSyncRemoved(m: Map<String, Long>) = putLongMap("syncRemoved", m)
    /** المزامنة: لكل مدخل الأحدث (المحلي أو الخادم) يفوز، والمحذوف (أقدم من وقت الحذف) يطلع */
    fun mergeHistory(server: List<HistoryItem>, removed: Map<String, Long>) = synchronized(histLock) {
        val byKey = LinkedHashMap<String, HistoryItem>()
        for (h in server + history()) { val o = byKey[h.key]; if (o == null || h.ts > o.ts) byKey[h.key] = h }
        writeHistory(byKey.values.filter { (removed[it.key] ?: -1L) < it.ts }.sortedByDescending { it.ts }.take(200))
    }

    private val favLock = Any()
    /**
     * المزامنة: [merge] تاخذ (أوقات المفضلة المحلية، حالة كل مفتاح محليا) وترجع (الأوقات، الحالة) بعد الدمج.
     * نفس القفل مع toggleFav — ما يضيع ضغط مفضلة صار وقت المزامنة.
     */
    fun mergeFavs(merge: (Map<String, Long>, Map<String, Boolean>) -> Pair<Map<String, Long>, Map<String, Boolean>>) = synchronized(favLock) {
        val lt = favTimes()
        val localOn = HashMap<String, Boolean>()
        lt.keys.forEach { localOn[it] = false }
        for (kind in listOf("live", "movie", "series")) favs(kind).forEach { localOn["$kind:$it"] = true }
        val (times, on) = merge(lt, localOn)
        for (kind in listOf("live", "movie", "series")) {
            val idx = favs(kind).withIndex().associate { "$kind:${it.value}" to it.index }      // التعادل: نفس ترتيبنا
            setFavs(kind, on.filter { it.value && it.key.substringBefore(':') == kind }.keys
                .sortedWith(compareByDescending<String> { times[it] ?: 0L }.thenBy { idx[it] ?: Int.MAX_VALUE })
                .map { it.substringAfter(':') })
        }
        setFavTimes(times)
    }

    // ---------- السجل والاستئناف ----------
    // السجل في الذاكرة (ما نقرا ونحلل JSON كل مرة) + قفل واحد لكل التعديلات (ما تتضارب)
    private val histLock = Any()
    @Volatile private var histCache: Pair<String, List<HistoryItem>>? = null

    fun history(): List<HistoryItem> {
        val k = accKey("history")
        histCache?.let { (ck, l) -> if (ck == k) return l }
        synchronized(histLock) {
            histCache?.let { (ck, l) -> if (ck == k) return l }
            val a = JSONArray(p.getString(k, "[]"))
            val l = (0 until a.length()).map { HistoryItem.from(a.getJSONObject(it)) }
            histCache = k to l
            return l
        }
    }

    private fun writeHistory(list: List<HistoryItem>) {
        val k = accKey("history")
        val a = JSONArray()
        list.forEach { a.put(it.toJson()) }
        histCache = k to list
        p.edit().putString(k, a.toString()).apply()
    }

    fun addHistory(h: HistoryItem) = synchronized(histLock) {
        // نحافظ على التقدم المحفوظ للحلقة/الفيلم (التشغيل من جديد ما يصفره)
        val old = history().firstOrNull { it.key == h.key }
        val item = if (old != null && h.pos == 0L) h.copy(pos = old.pos, dur = old.dur) else h
        writeHistory((listOf(item) + history().filter { it.key != h.key }).take(200))
    }

    fun saveProgress(key: String, pos: Long, dur: Long) = synchronized(histLock) {
        val list = history().map { if (it.key == key) it.copy(pos = pos, dur = dur, ts = System.currentTimeMillis()) else it }
        writeHistory(list.sortedByDescending { it.ts })
        Sync.kickThrottled()          // وهو يشتغل: التقدم يوصل للأجهزة الثانية مباشرة
    }

    /**
     * وين وصلت في المسلسل: أبعد حلقة (بالموسم والحلقة) شاهدتها فعلا. تشغيل حلقة قديمة بالغلط ما يغيره.
     * لو ما فيه مشاهدة فعلية: آخر حلقة شغلتها.
     */
    fun seriesFrontier(seriesId: String, list: List<HistoryItem> = history()): HistoryItem? {
        val eps = list.filter { it.type == "episode" && it.seriesId == seriesId }
        if (eps.isEmpty()) return null
        val real = eps.filter { it.meaningful }
        if (real.isEmpty()) return eps.maxByOrNull { it.ts }
        return real.maxWithOrNull(compareBy<HistoryItem>({ it.season }, { it.epNum }, { it.ts }))
    }

    /**
     * السجل للعرض: مسلسل واحد = مدخل واحد (الحلقة اللي وصلت لها)، بمكان آخر مرة تفاعلت فيها مع المسلسل.
     * الأفلام والقنوات زي ما هي.
     */
    fun displayHistory(): List<HistoryItem> {
        val all = history()
        val out = ArrayList<HistoryItem>()
        val seen = HashSet<String>()
        for (h in all) {             // مرتبة من الأحدث
            if (h.type != "episode" || h.seriesId.isEmpty()) { out.add(h); continue }
            if (!seen.add(h.seriesId)) continue
            out.add(seriesFrontier(h.seriesId, all) ?: h)
        }
        return out
    }

    /** مدخل بالسجل للعرض: المسلسل كله مدخل واحد */
    private fun histGroup(h: HistoryItem) = if (h.type == "episode" && h.seriesId.isNotEmpty()) "s:${h.seriesId}" else h.key

    /** يحذف من السجل (المسلسل: كل حلقاته — عشان ما يطلع مكانها حلقة ثانية منه). */
    fun removeHistory(h: HistoryItem) = synchronized(histLock) {
        val g = histGroup(h)
        val now = System.currentTimeMillis()
        setSyncRemoved(syncRemoved() + history().filter { histGroup(it) == g }.map { it.key to now })     // للمزامنة
        writeHistory(history().filter { histGroup(it) != g })
        Sync.kick()
    }

    /** يحذف السجل كامل (ويروح للمزامنة عشان ينحذف من باقي الأجهزة والخادم). */
    fun clearHistory() = synchronized(histLock) {
        val now = System.currentTimeMillis()
        setSyncRemoved(syncRemoved() + history().map { it.key to now })
        writeHistory(emptyList())
        Sync.kick()
    }

    /** يبدل مكان مدخل مع مدخل ثاني بالسجل (نقل يمين/يسار) — الترتيب ينحفظ. */
    fun swapHistory(a: HistoryItem, b: HistoryItem) = synchronized(histLock) {
        val all = history()
        val ga = histGroup(a); val gb = histGroup(b)
        if (ga == gb) return@synchronized
        val order = ArrayList<String>()
        all.forEach { val g = histGroup(it); if (g !in order) order.add(g) }
        val ia = order.indexOf(ga); val ib = order.indexOf(gb)
        if (ia < 0 || ib < 0) return@synchronized
        order[ia] = gb; order[ib] = ga
        val byG = all.groupBy { histGroup(it) }
        val top = (all.maxOfOrNull { it.ts } ?: System.currentTimeMillis())
        val out = ArrayList<HistoryItem>()
        order.forEachIndexed { rank, g -> byG[g]?.forEachIndexed { j, it -> out.add(it.copy(ts = top - rank * 1000L - j)) } }
        writeHistory(out)
    }

    /** نقطة الاستئناف بالثواني (0 = من البداية أو خلص تقريبا). */
    fun resumePoint(key: String): Long {
        val h = history().firstOrNull { it.key == key } ?: return 0
        return if (h.dur > 0 && h.pos > 30 && h.pos < h.dur - 60) h.pos else 0
    }

    /** متابعة المشاهدة: الأفلام اللي ما خلصتها + مدخل واحد لكل مسلسل (لو خلصت الحلقة: الحلقة التالية). */
    fun continueWatching(): List<HistoryItem> =
        displayHistory().filter { it.type != "live" && it.dur > 0 && it.pos > 30 && (it.type == "episode" || it.pos < it.dur - 60) }

    // ---------- دليل البرامج ----------
    var epgUrls: List<String>
        get() {
            dropOldEpg()
            val raw = p.getString(accKey("epgUrls3"), null) ?: return Epg.DEFAULT_URLS
            val a = JSONArray(raw)
            return (0 until a.length()).map { a.getString(it) }
        }
        set(v) {
            p.edit().putString(accKey("epgUrls3"), JSONArray(v).toString()).putLong(accKey("epgUrlsTs"), System.currentTimeMillis()).apply()
            Sync.kick()          // روابط الدليل تتزامن مع باقي الأجهزة
        }

    /** وقت آخر تعديل على روابط الدليل (للمزامنة: الأحدث يفوز) — 0 = ما تعدلت بهالجهاز */
    val epgUrlsTs: Long get() = p.getLong(accKey("epgUrlsTs"), 0)

    /** المزامنة: روابط الدليل من جهاز ثاني (بوقتها — ما ترجع تنرسل كأنها تعديل جديد) */
    fun setEpgUrlsSynced(v: List<String>, ts: Long) =
        p.edit().putString(accKey("epgUrls3"), JSONArray(v).toString()).putLong(accKey("epgUrlsTs"), ts).apply()

    /** كل الأدلة القديمة وربطها اليدوي انمسحت (الروابط صارت تنضاف يدوي) — مرة وحدة لكل حساب */
    private fun dropOldEpg() {
        val old = listOf("epgUrls", "epgMap", "epgUrls2", "epgMap2").map { accKey(it) }.filter { p.contains(it) }
        if (old.isNotEmpty()) p.edit().apply { old.forEach { remove(it) } }.apply()
    }

    /** الربط اليدوي: stream_id → معرف قناة الدليل ("" = بدون دليل). */
    /** الربط اليدوي للدليل — محفوظ بالذاكرة (كان ينقرا من التخزين لكل سطر قناة = بطء بالسحب). */
    @Volatile private var epgMapCache: Pair<String, Map<String, String>>? = null

    fun epgMap(): Map<String, String> {
        val k = accKey("epgMap3")
        epgMapCache?.takeIf { it.first == k }?.let { return it.second }
        dropOldEpg()
        val o = JSONObject(p.getString(k, "{}") ?: "{}")
        val m = HashMap<String, String>()
        o.keys().forEach { m[it] = o.optString(it) }
        epgMapCache = k to m
        return m
    }

    fun setEpgMap(streamId: String, cid: String?) {
        val m = HashMap(epgMap())
        if (cid == null) m.remove(streamId) else m[streamId] = cid
        p.edit().putString(accKey("epgMap3"), JSONObject(m as Map<*, *>).toString()).apply()
        epgMapCache = accKey("epgMap3") to m
    }

    fun lastCategory(kind: String): String = p.getString(accKey("cat_$kind"), "") ?: ""
    fun setLastCategory(kind: String, id: String) = p.edit().putString(accKey("cat_$kind"), id).apply()
}
