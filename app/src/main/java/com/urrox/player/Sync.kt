package com.urrox.player

import org.json.JSONArray
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest

/**
 * مزامنة سجل المشاهدة والمفضلة بين كل الأجهزة (أندرويد/آيفون/آيباد) عن طريق Cloudflare Worker.
 * الأجهزة اللي فيها نفس الاشتراك (نفس السيرفر واسم المستخدم وكلمة المرور) تشترك بسجل واحد.
 * للخادم يوصل رمز مشفر بس (syncId) — ما يوصل اسم المستخدم ولا كلمة المرور ولا السيرفر.
 * كلمة المرور داخلة بالرمز: الكود عام، فبدونها أي أحد يعرف السيرفر واسم المستخدم يقدر يحسب الرمز ويقرا السجل.
 * نفس القواعد بالآيفون (Sync.swift) وبالخادم (cloudflare/worker.js): الأحدث يفوز لكل عنصر.
 */
object Sync {
    private const val APP_KEY = "urrox-sync-v1"
    /** خادم المزامنة الافتراضي (يتغير من الإعدادات ← المزامنة ← رابط المزامنة) */
    const val DEFAULT_URL = "https://urrox-sync.lf2nx3.workers.dev"
    private const val SECRET = "URROX·sync·2026"
    private val running = java.util.concurrent.atomic.AtomicBoolean(false)
    val busy get() = running.get()

    fun syncId(acc: Account): String {
        // v3: اسم المستخدم + كلمة المرور فقط (بدون الخادم) — نفس الحساب على أي عنوان/رمز يتزامن
        val raw = "v3|${acc.username.trim().lowercase()}|${acc.password}|$SECRET"
        return MessageDigest.getInstance("SHA-256").digest(raw.toByteArray()).joinToString("") { "%02x".format(it) }
    }

    val ready get() = Store.syncOn && Store.syncUrl.isNotBlank() && Store.current != null

    /** بعد مزامنة ناجحة (على الواجهة): الصفحة الحالية تتحدث */
    var onSynced: (() -> Unit)? = null
    private val main = android.os.Handler(android.os.Looper.getMainLooper())
    private val job = Runnable {
        Thread {
            val before = snapshot()
            if (run() && snapshot() != before) main.post { onSynced?.invoke() }      // تغير شي = نحدث الصفحة بس
        }.start()
    }
    private fun snapshot() = Store.history().joinToString { "${it.key}:${it.pos}:${it.ts}" } +
        listOf("live", "movie", "series").joinToString { Store.favs(it).joinToString(",") }

    /** مزامنة بالخلفية بعد مهلة قصيرة (التغييرات المتتالية = مزامنة وحدة) */
    fun kick(delayMs: Long = 400) {
        if (!ready) return
        main.removeCallbacks(job)
        queued = true
        main.postDelayed(job, delayMs)
    }
    /** أثناء المشاهدة: يرفع التقدم كل فترة (ما يتأجل للأبد زي kick) */
    fun kickThrottled(delayMs: Long = 8000) { if (!queued) kick(delayMs) }
    @Volatile private var queued = false

    // ── المزامنة المباشرة ──
    /** آخر نسخة للخادم عرفناها (وقتها بالميلي ثانية) — الاستعلام الخفيف يقارن فيها */
    @Volatile private var serverUpdated = 0L
    private var polling = false
    private val pollTick = object : Runnable {
        override fun run() {
            if (!polling) return
            if (ready && !busy && !queued) Thread { pollOnce() }.start()
            main.postDelayed(this, 6000)
        }
    }
    /** والتطبيق مفتوح: كل كم ثانية نسأل الخادم "تغير شي؟" (طلب خفيف). تغير = نسحب وندمج على طول. */
    fun startPolling() { if (polling) return; polling = true; main.postDelayed(pollTick, 3000) }
    fun stopPolling() { polling = false; main.removeCallbacks(pollTick) }
    private fun pollOnce() {
        val acc = Store.current ?: return
        val base = Store.syncUrl.trim().trimEnd('/')
        try {
            val c = URL("$base/v1/sync/${syncId(acc)}?since=$serverUpdated").openConnection() as HttpURLConnection
            c.connectTimeout = 8000; c.readTimeout = 8000
            c.setRequestProperty("X-URROX-Key", APP_KEY)
            if (c.responseCode !in 200..299) return
            val o = JSONObject(c.inputStream.bufferedReader().readText())
            if (o.optBoolean("unchanged")) return
        } catch (e: Exception) { return }
        job.run()          // تغير شي بجهاز ثاني: ندمج ونحدث الصفحة
    }

    /** يرفع اللي عندنا ويسحب المدموج (بالخلفية فقط). يرجع true لو نجح. */
    fun run(): Boolean {
        val acc = Store.current ?: return false
        val base = Store.syncUrl.trim().trimEnd('/')
        if (!Store.syncOn || base.isEmpty()) return false
        if (!running.compareAndSet(false, true)) return false      // مزامنة وحدة بنفس الوقت (التلقائية + "المزامنة الآن")
        queued = false
        return try {
            val body = local().toString().toByteArray()
            val c = URL("$base/v1/sync/${syncId(acc)}").openConnection() as HttpURLConnection
            c.requestMethod = "PUT"
            c.connectTimeout = 10000; c.readTimeout = 15000
            c.doOutput = true
            c.setRequestProperty("Content-Type", "application/json")
            c.setRequestProperty("X-URROX-Key", APP_KEY)
            c.outputStream.use { it.write(body) }
            if (c.responseCode !in 200..299) return false
            val out = JSONObject(c.inputStream.bufferedReader().readText())
            if (Store.current?.id != acc.id) return false        // غيرت الحساب بالنص
            apply(out)
            serverUpdated = out.optLong("updated", serverUpdated)
            Store.lastSync = System.currentTimeMillis()
            true
        } catch (e: Exception) { false } finally { running.set(false) }
    }

    /** اللي عندنا بصيغة الخادم */
    private fun local(): JSONObject {
        val hist = JSONArray(); Store.history().forEach { hist.put(it.toJson()) }
        val favs = JSONObject()
        val ts = Store.favTimes()
        for (kind in listOf("live", "movie", "series")) Store.favs(kind).forEach { id ->
            val k = "$kind:$id"; favs.put(k, JSONObject().put("on", true).put("ts", ts[k] ?: 0L))
        }
        ts.forEach { (k, t) -> if (!favs.has(k)) favs.put(k, JSONObject().put("on", false).put("ts", t)) }
        val removed = JSONObject(); Store.syncRemoved().forEach { (k, t) -> removed.put(k, t) }
        // روابط انضافت قبل المزامنة (بدون وقت) = 1: تفوز على جهاز ما فيه روابط
        val eu = Store.epgUrls
        val epg = JSONObject().put("urls", JSONArray(eu)).put("ts", Store.epgUrlsTs.takeIf { it > 0 } ?: if (eu.isEmpty()) 0L else 1L)
        return JSONObject().put("history", hist).put("favs", favs).put("removed", removed).put("epg", epg)
    }

    /**
     * ندمج اللي رجع من الخادم مع اللي عندنا الحين (مو استبدال): أي تغيير صار محليا
     * وقت الطلب (تقدم مشاهدة، مفضلة) أحدث من نسخة الخادم = يبقى.
     */
    private fun apply(o: JSONObject) {
        val rem = o.optJSONObject("removed") ?: JSONObject()
        val removed = HashMap(Store.syncRemoved())
        rem.keys().forEach { k -> val t = rem.optLong(k); if ((removed[k] ?: 0L) < t) removed[k] = t }

        val arr = o.optJSONArray("history") ?: JSONArray()
        val server = (0 until arr.length()).mapNotNull { runCatching { HistoryItem.from(arr.getJSONObject(it)) }.getOrNull() }
        Store.mergeHistory(server, removed)

        val favs = o.optJSONObject("favs") ?: JSONObject()
        Store.mergeFavs { localTimes, localOn ->
            val times = HashMap<String, Long>(); val on = HashMap<String, Boolean>()
            favs.keys().forEach { k ->
                val v = favs.optJSONObject(k) ?: return@forEach
                times[k] = v.optLong("ts"); on[k] = v.optBoolean("on")
            }
            // المحلي أحدث (أو مو موجود بالخادم) = يبقى زي ما هو
            for ((k, isOn) in localOn) {
                val lt = localTimes[k] ?: 0L
                if (k !in times || lt > (times[k] ?: 0L)) { times[k] = lt; on[k] = isOn }
            }
            times to on
        }
        Store.setSyncRemoved(removed)

        // روابط الدليل: لو اللي بالخادم أحدث (تعدلت بجهاز ثاني) تصير هي اللي عندنا والدليل ينعاد تحميله
        o.optJSONObject("epg")?.let { e ->
            val ts = e.optLong("ts")
            val arr = e.optJSONArray("urls") ?: JSONArray()
            val urls = (0 until arr.length()).map { arr.optString(it) }.filter { it.startsWith("http") }
            if (ts > Store.epgUrlsTs && urls != Store.epgUrls) {
                Store.setEpgUrlsSynced(urls, ts)
                main.post { onEpgChanged?.invoke() }
            }
        }
    }

    /** روابط الدليل تغيرت من جهاز ثاني (على الواجهة): الدليل ينعاد تحميله */
    var onEpgChanged: (() -> Unit)? = null
}
