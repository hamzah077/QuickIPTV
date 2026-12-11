package com.urrox.player

import android.app.Application
import coil.ImageLoader
import coil.ImageLoaderFactory
import coil.disk.DiskCache
import coil.memory.MemoryCache
import coil.request.CachePolicy

/** التطبيق: إعداد تحميل الصور بأقل استهلاك للذاكرة (مهم للأجهزة الضعيفة). */
class App : Application(), ImageLoaderFactory {

    override fun onCreate() {
        super.onCreate()
        instance = this
        Store.init(this)
        C.resolve(this)
        Downloads.init(this)
        // أعلى معدل تحديث للشاشة (١٢٠ هرتز) في كل الشاشات
        registerActivityLifecycleCallbacks(object : android.app.Application.ActivityLifecycleCallbacks {
            override fun onActivityResumed(a: android.app.Activity) {
                runCatching {
                    @Suppress("DEPRECATION") val d = a.windowManager.defaultDisplay
                    val cur = d.mode
                    val best = d.supportedModes.filter { it.physicalWidth == cur.physicalWidth && it.physicalHeight == cur.physicalHeight }.maxByOrNull { it.refreshRate }
                    if (best != null) a.window.attributes = a.window.attributes.also { it.preferredDisplayModeId = best.modeId; it.preferredRefreshRate = best.refreshRate }
                }
            }
            override fun onActivityCreated(a: android.app.Activity, b: android.os.Bundle?) {}
            override fun onActivityStarted(a: android.app.Activity) {}
            override fun onActivityPaused(a: android.app.Activity) {}
            override fun onActivityStopped(a: android.app.Activity) {}
            override fun onActivitySaveInstanceState(a: android.app.Activity, b: android.os.Bundle) {}
            override fun onActivityDestroyed(a: android.app.Activity) {}
        })
    }

    override fun newImageLoader(): ImageLoader =
        ImageLoader.Builder(this)
            .memoryCache { MemoryCache.Builder(this).maxSizePercent(0.15).build() }
            .diskCache { DiskCache.Builder().directory(cacheDir.resolve("img")).maxSizeBytes(80L * 1024 * 1024).build() }
            .allowRgb565(true)              // نصف الذاكرة للصور بدون شفافية
            // تلفزيون أندرويد 11 وأقل: صور عادية (مو "hardware") عشان زجاج ليكود جلاس يقدر يرسم اللي وراه مموه
            .allowHardware(!(isTv() && android.os.Build.VERSION.SDK_INT < 31))
            .crossfade(false)               // بدون حركات = أسرع على الأجهزة الضعيفة
            .respectCacheHeaders(false)     // الصور تبقى محفوظة حتى لو السيرفر قال لا
            .diskCachePolicy(CachePolicy.ENABLED)
            // روابط صور السيرفر أحيانا فيها مسافات أو فراغ بالآخر = الصورة ما تطلع: ننظفها قبل التحميل
            .components {
                add(object : coil.map.Mapper<String, android.net.Uri> {
                    override fun map(data: String, options: coil.request.Options): android.net.Uri? {
                        val t = data.trim()
                        if (t.isEmpty() || !(t.startsWith("http://", true) || t.startsWith("https://", true))) return null
                        return android.net.Uri.parse(t.replace(" ", "%20"))
                    }
                })
            }
            .build()

    companion object {
        lateinit var instance: App
            private set
    }
}
