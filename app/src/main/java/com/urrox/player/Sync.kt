package com.urrox.player

import org.json.JSONArray
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest

/**
 * مزامنة سجل المشاهدة والمفضلة بين كل الأجهزة (أندرويد/آيفون/آيباد) عن طريق Cloudflare Worker.
 * الأجهزة اللي فيها نفس الاشتراك (نفس السيرفر واسم المستخدم) تشترك بسجل واحد.
 * للخادم يوصل رمز مشفّر بس (syncId) — ما يوصل اسم المستخدم ولا كلمة المرور ولا السيرفر.
 * نفس القواعد بالآيفون (Sync.swift) وبالخادم (cloudflare/worker.js): الأحدث يفوز لكل عنصر.
 */
object Sync {
    private const val APP_KEY = "urrox-sync-v1"
    /** خادم المزامنة الافتراضي (يتغيّر من الإعدادات ← المزامنة ← رابط المزامنة) */
    const val DEFAULT_URL = "https://urrox-sync.lf2nx3.workers.dev"
    private const val SECRET = "URROX·sync·2026"
    @Volatile var busy = false
        private set

    fun syncId(acc: Account): String {
        val server = acc.server.trim().lowercase().removePrefix("http://").removePrefix("https://").trimEnd('/')
        val raw = "$server|${acc.username.trim().lowercase()}|$SECRET"
        return MessageDigest.getInstance("SHA-256").digest(raw.toByteArray()).joinToString("") { "%02x".format(it) }
    }

    val ready get() = Store.syncOn && Store.syncUrl.isNotBlank() && Store.current != null

    /** بعد مزامنة ناجحة (على الواجهة): الصفحة الحالية تتحدّث */
    var onSynced: (() -> Unit)? = null
    private val main = android.os.Handler(android.os.Looper.getMainLooper())
    private val job = Runnable {
        Thread {
            val before = snapshot()
            if (run() && snapshot() != before) main.post { onSynced?.invoke() }      // تغيّر شي = نحدّث الصفحة بس
        }.start()
    }
    private fun snapshot() = Store.history().joinToString { "${it.key}:${it.pos}:${it.ts}" } +
        listOf("live", "movie", "series").joinToString { Store.favs(it).joinToString(",") }

    /** مزامنة بالخلفية بعد مهلة قصيرة (التغييرات المتتالية = مزامنة وحدة) */
    fun kick(delayMs: Long = 2000) {
        if (!ready) return
        main.removeCallbacks(job)
        main.postDelayed(job, delayMs)
    }

    /** يرفع اللي عندنا ويسحب المدموج (بالخلفية فقط). يرجّع true لو نجح. */
    fun run(): Boolean {
        val acc = Store.current ?: return false
        val base = Store.syncUrl.trim().trimEnd('/')
        if (!Store.syncOn || base.isEmpty() || busy) return false
        busy = true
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
            if (Store.current?.id != acc.id) return false        // غيّرت الحساب بالنص
            apply(out)
            Store.lastSync = System.currentTimeMillis()
            true
        } catch (e: Exception) { false } finally { busy = false }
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
        return JSONObject().put("history", hist).put("favs", favs).put("removed", removed)
    }

    /** المدموج من الخادم يصير هو اللي عندنا */
    private fun apply(o: JSONObject) {
        val arr = o.optJSONArray("history") ?: JSONArray()
        val list = (0 until arr.length()).mapNotNull { runCatching { HistoryItem.from(arr.getJSONObject(it)) }.getOrNull() }
        Store.replaceHistory(list.sortedByDescending { it.ts }.take(200))
        val favs = o.optJSONObject("favs") ?: JSONObject()
        val byKind = HashMap<String, MutableList<Pair<String, Long>>>()
        val times = HashMap<String, Long>()
        favs.keys().forEach { k ->
            val v = favs.optJSONObject(k) ?: return@forEach
            val t = v.optLong("ts"); times[k] = t
            if (v.optBoolean("on")) byKind.getOrPut(k.substringBefore(':')) { ArrayList() }.add(k.substringAfter(':') to t)
        }
        for (kind in listOf("live", "movie", "series"))
            Store.setFavs(kind, byKind[kind].orEmpty().sortedByDescending { it.second }.map { it.first })
        Store.setFavTimes(times)
        val rem = o.optJSONObject("removed") ?: JSONObject()
        Store.setSyncRemoved(rem.keys().asSequence().associateWith { rem.optLong(it) })
    }
}
