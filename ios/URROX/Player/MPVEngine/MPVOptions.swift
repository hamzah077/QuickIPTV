import Foundation

/// إعدادات MPV المشتركة (التطبيق + اختبار السرعة على الماك يستخدمون نفس القائمة بالضبط)
enum MPVOptions {
    static let common: [(String, String)] = [
        ("video-rotate", "no"),
        ("audio-buffer", "0.5"),                 // بفر صوت أكبر شوي = ما يقطع
        ("video-sync", "audio"),
        ("framedrop", "vo"),                     // لو العرض تأخر يرمي صورة بدل ما يقطع الصوت
        ("vd-lavc-threads", "0"),
        ("keep-open", "yes"),                    // آخر الملف: يوقف على آخر صورة (ما يمسح المشغل)
        ("idle", "yes"),
        // بداية سريعة مع سيرفرات IPTV
        ("demuxer-lavf-probesize", "1000000"),
        ("demuxer-lavf-analyzeduration", "1.5"),
        ("demuxer-lavf-o", "fflags=+fastseek"),
        ("hr-seek", "no"),
        ("cache", "yes"),
        // يبدأ يعرض أول ما تجهز أول صورة (قبل: yes = بعد أول صورة يوقف ينتظر البفر —
        // بجوالك: أول صورة ٥٫٢ ث وبدأ يمشي ١٥٫٣ ث = ١٠ ثواني انتظار بعد ما الفيلم جاهز)
        ("cache-pause-initial", "no"),
        ("cache-pause-wait", "1"),
        ("cache-secs", "60"),
        ("demuxer-readahead-secs", "60"),
        ("demuxer-max-bytes", "80MiB"),           // ذاكرة: أكثر = خطر النظام يقفل التطبيق
        ("demuxer-max-back-bytes", "20MiB"),
        ("force-seekable", "yes"),
        ("network-timeout", "20"),
        ("user-agent", "IPTVSmartersPro"),
        ("stream-lavf-o", "reconnect=1,reconnect_streamed=1,reconnect_delay_max=4,multiple_requests=1,seekable=1"),
        ("demuxer-mkv-probe-start-time", "no"),
        ("demuxer-mkv-subtitle-preroll", "no"),
        ("subs-match-os-language", "yes"),
        ("subs-fallback", "yes"),
        ("sub-auto", "no"),                      // ما يدور على ملفات ترجمة بالسيرفر
    ]
}
