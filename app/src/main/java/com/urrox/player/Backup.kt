package com.urrox.player

import android.content.ContentValues
import android.content.Context
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import org.json.JSONArray
import org.json.JSONObject
import java.io.File

/**
 * النسخة الاحتياطية: كل إعدادات الحساب الحالي (الثيم، الواجهة، المباشر، الدليل، المفضلة، سجل المشاهدة ووين وقفت،
 * الترتيب، صورة الحساب) في ملف واحد — ومع خيار «بيانات الحساب» (اسم المستخدم وكلمة المرور والسيرفر).
 *
 * الحفظ يشتغل على كل الأجهزة (حتى التلفزيونات الرخيصة اللي ما فيها نافذة اختيار ملفات):
 * يتحفظ مباشرة بمجلد التحميلات ← URROX (ويبقى لو مسحت التطبيق)، ونسخة ثانية داخل التطبيق.
 */
object Backup {
    private const val FOLDER = "URROX"
    private const val PREFIX = "URROX-backup"
    private const val ACC = "{acc}"

    /** ملف نسخة لقيناه: من وين، ووقته، ومحتواه */
    data class Found(val label: String, val time: Long, val json: JSONObject)

    // ---------- البناء ----------
    fun build(c: Context, withAccount: Boolean): JSONObject {
        val p = c.getSharedPreferences("urrox", Context.MODE_PRIVATE)
        val acc = Store.current
        val id = acc?.id.orEmpty()
        val others = Store.accounts.map { it.id }.filter { it != id }.toSet()
        val prefs = JSONObject()
        for ((k, v) in p.all) {
            if (k == "accounts" || k == "current" || v == null) continue
            if (others.any { k.endsWith(":$it") }) continue                  // إعدادات حسابات ثانية: لا
            val key = if (id.isNotEmpty() && k.endsWith(":$id")) k.removeSuffix(id) + ACC else k
            prefs.put(key, enc(v))
        }
        val o = JSONObject().put("app", "URROX").put("v", 1).put("created", System.currentTimeMillis()).put("prefs", prefs)
        if (acc != null) {
            val a = JSONObject().put("name", acc.name).put("server", acc.server).put("username", acc.username)
            if (withAccount) a.put("password", acc.password)
            o.put("account", a)
            // صورة الحساب
            val av = c.getSharedPreferences("avatars", Context.MODE_PRIVATE)
            if (av.contains(id)) o.put("avatar", av.all[id]?.let { enc(it) })
            Avatar.file(c, id).takeIf { it.exists() }?.let { f ->
                o.put("avatarPng", android.util.Base64.encodeToString(f.readBytes(), android.util.Base64.NO_WRAP))
            }
        }
        return o
    }

    private fun enc(v: Any): JSONObject = when (v) {
        is String -> JSONObject().put("t", "s").put("v", v)
        is Boolean -> JSONObject().put("t", "b").put("v", v)
        is Int -> JSONObject().put("t", "i").put("v", v)
        is Long -> JSONObject().put("t", "l").put("v", v)
        is Float -> JSONObject().put("t", "f").put("v", v.toDouble())
        is Set<*> -> JSONObject().put("t", "ss").put("v", JSONArray(v.map { it.toString() }))
        else -> JSONObject().put("t", "s").put("v", v.toString())
    }

    /** يرجّع الإعدادات للحساب [accId] (يستبدل اللي عنده) */
    fun apply(c: Context, o: JSONObject, accId: String) {
        val prefs = o.optJSONObject("prefs") ?: return
        val e = c.getSharedPreferences("urrox", Context.MODE_PRIVATE).edit()
        prefs.keys().forEach { k0 ->
            val k = if (k0.endsWith(ACC)) k0.removeSuffix(ACC) + accId else k0
            val x = prefs.optJSONObject(k0) ?: return@forEach
            when (x.optString("t")) {
                "s" -> e.putString(k, x.optString("v"))
                "b" -> e.putBoolean(k, x.optBoolean("v"))
                "i" -> e.putInt(k, x.optInt("v"))
                "l" -> e.putLong(k, x.optLong("v"))
                "f" -> e.putFloat(k, x.optDouble("v").toFloat())
                "ss" -> x.optJSONArray("v")?.let { a -> e.putStringSet(k, (0 until a.length()).map { a.getString(it) }.toSet()) }
            }
        }
        e.commit()
        o.optJSONObject("avatar")?.let { x ->
            val av = c.getSharedPreferences("avatars", Context.MODE_PRIVATE).edit()
            when (x.optString("t")) { "i" -> av.putInt(accId, x.optInt("v")); "s" -> av.putString(accId, x.optString("v")) }
            av.commit()
        }
        o.optString("avatarPng").takeIf { it.isNotEmpty() }?.let { b ->
            runCatching { Avatar.file(c, accId).writeBytes(android.util.Base64.decode(b, android.util.Base64.NO_WRAP)) }
        }
        Store.reloadCaches()
    }

    // ---------- معلومات للعرض ----------
    fun account(o: JSONObject): Account? = o.optJSONObject("account")?.let {
        Account(java.util.UUID.randomUUID().toString().take(10), it.optString("name"), it.optString("server"), it.optString("username"), it.optString("password"))
    }

    fun summary(o: JSONObject): String {
        val prefs = o.optJSONObject("prefs")
        val hist = prefs?.optJSONObject("history:$ACC")?.optString("v")?.let { runCatching { JSONArray(it).length() }.getOrNull() } ?: 0
        val favs = listOf("live", "movie", "series").sumOf { k ->
            prefs?.optJSONObject("fav_$k:$ACC")?.optString("v")?.let { v -> runCatching { JSONArray(v).length() }.getOrElse { v.split(',').count { it.isNotBlank() } } } ?: 0
        }
        val day = java.text.SimpleDateFormat("yyyy/MM/dd HH:mm", java.util.Locale.US).format(java.util.Date(o.optLong("created")))
        return "$day · $hist بالسجل" + if (favs > 0) " · $favs مفضلة" else ""
    }

    // ---------- الحفظ ----------
    /** يحفظ بالتحميلات ← URROX (وداخل التطبيق). يرجّع وين انحفظ، أو null لو فشل (أو يحتاج إذن). */
    fun save(c: Context, o: JSONObject): String? {
        val bytes = o.toString().toByteArray()
        runCatching { File(c.filesDir, "$PREFIX.json").writeBytes(bytes) }
        val user = o.optJSONObject("account")?.optString("username").orEmpty().replace(Regex("[^A-Za-z0-9_-]"), "")
        val name = if (user.isEmpty()) "$PREFIX.json" else "$PREFIX-$user.json"
        return try {
            if (Build.VERSION.SDK_INT >= 29) {
                val r = c.contentResolver
                // نسخة قديمة بنفس الاسم (حقتنا): نكتب فوقها
                val old = r.query(MediaStore.Downloads.EXTERNAL_CONTENT_URI, arrayOf(MediaStore.Downloads._ID),
                    "${MediaStore.Downloads.DISPLAY_NAME}=? AND ${MediaStore.Downloads.RELATIVE_PATH} LIKE ?",
                    arrayOf(name, "%$FOLDER%"), null)?.use { cur -> if (cur.moveToFirst()) cur.getLong(0) else null }
                val uri = old?.let { android.content.ContentUris.withAppendedId(MediaStore.Downloads.EXTERNAL_CONTENT_URI, it) }
                    ?: r.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, ContentValues().apply {
                        put(MediaStore.Downloads.DISPLAY_NAME, name)
                        put(MediaStore.Downloads.MIME_TYPE, "application/json")
                        put(MediaStore.Downloads.RELATIVE_PATH, "${Environment.DIRECTORY_DOWNLOADS}/$FOLDER")
                    }) ?: return "داخل التطبيق"
                r.openOutputStream(uri, "wt")?.use { it.write(bytes) } ?: return "داخل التطبيق"
            } else {
                val dir = File(@Suppress("DEPRECATION") Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS), FOLDER)
                dir.mkdirs()
                File(dir, name).writeBytes(bytes)
            }
            "التحميلات ← $FOLDER ← $name"
        } catch (e: Exception) { "داخل التطبيق" }
    }

    // ---------- البحث عن نسخ ----------
    /** كل النسخ اللي نقدر نقراها (التحميلات ← URROX، وداخل التطبيق) — الأحدث أول */
    fun find(c: Context): List<Found> {
        val out = ArrayList<Found>()
        runCatching {
            if (Build.VERSION.SDK_INT >= 29) {
                c.contentResolver.query(MediaStore.Downloads.EXTERNAL_CONTENT_URI,
                    arrayOf(MediaStore.Downloads._ID, MediaStore.Downloads.DISPLAY_NAME, MediaStore.Downloads.DATE_MODIFIED),
                    "${MediaStore.Downloads.DISPLAY_NAME} LIKE ?", arrayOf("$PREFIX%"), "${MediaStore.Downloads.DATE_MODIFIED} DESC")?.use { cur ->
                    while (cur.moveToNext()) {
                        val uri = android.content.ContentUris.withAppendedId(MediaStore.Downloads.EXTERNAL_CONTENT_URI, cur.getLong(0))
                        read(c, uri)?.let { out += Found(cur.getString(1), it.optLong("created"), it) }
                    }
                }
            } else {
                val dir = File(@Suppress("DEPRECATION") Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS), FOLDER)
                dir.listFiles { f -> f.name.startsWith(PREFIX) }?.forEach { f ->
                    parse(f.readText())?.let { out += Found(f.name, it.optLong("created"), it) }
                }
            }
        }
        runCatching { File(c.filesDir, "$PREFIX.json").takeIf { it.exists() }?.readText()?.let { parse(it) }?.let { out += Found("داخل التطبيق", it.optLong("created"), it) } }
        return out.sortedByDescending { it.time }.distinctBy { it.time }
    }

    fun read(c: Context, uri: android.net.Uri): JSONObject? = runCatching {
        c.contentResolver.openInputStream(uri)?.use { parse(it.readBytes().decodeToString()) }
    }.getOrNull()

    fun parse(s: String): JSONObject? = runCatching { JSONObject(s).takeIf { it.optString("app") == "URROX" && it.has("prefs") } }.getOrNull()

    /** أندرويد 9 وأقدم يحتاج إذن الكتابة، و12 وأقدم إذن القراءة (عشان يلقى نسخ قبل ما تمسح التطبيق) */
    fun needWrite(c: Context) = Build.VERSION.SDK_INT >= 23 && Build.VERSION.SDK_INT < 29 &&
        c.checkSelfPermission(android.Manifest.permission.WRITE_EXTERNAL_STORAGE) != android.content.pm.PackageManager.PERMISSION_GRANTED
    fun needRead(c: Context) = Build.VERSION.SDK_INT >= 23 && Build.VERSION.SDK_INT < 33 &&
        c.checkSelfPermission(android.Manifest.permission.READ_EXTERNAL_STORAGE) != android.content.pm.PackageManager.PERMISSION_GRANTED
}
