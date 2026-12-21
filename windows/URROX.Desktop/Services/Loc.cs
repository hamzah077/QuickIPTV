using System.Windows;

namespace Urrox.Services;

/// <summary>
/// Localization. English is the source language (keys are the English text itself); Arabic is a translation table.
/// A missing Arabic entry falls back to English instead of showing a key.
/// </summary>
public static class Loc
{
    public static bool Arabic => Store.Data.Language == "ar";
    /// <summary>Dates and numbers follow the app language (never the Windows regional setting), Gregorian calendar either way</summary>
    public static System.Globalization.CultureInfo Culture => Arabic ? ArCulture : EnCulture;
    static readonly System.Globalization.CultureInfo ArCulture = new("ar-AE"), EnCulture = new("en-US");
    public static FlowDirection Flow => Arabic ? FlowDirection.RightToLeft : FlowDirection.LeftToRight;
    public static event Action Changed;

    public static string T(string en) => Arabic && Ar.TryGetValue(en, out var a) ? a : en;
    public static string F(string en, params object[] args) => string.Format(T(en), args);

    public static void Set(string lang)
    {
        Store.Data.Language = lang == "ar" ? "ar" : "en";
        Store.Save();
        Changed?.Invoke();
    }

    static readonly Dictionary<string, string> Ar = new()
    {
        // shell
        ["Home"] = "الرئيسية", ["Live TV"] = "المباشر", ["Movies"] = "الأفلام", ["Series"] = "المسلسلات", ["Search"] = "بحث",
        ["Library"] = "المكتبة", ["Favorites"] = "المفضلة", ["History"] = "السجل", ["Downloads"] = "التحميلات", ["Settings"] = "الإعدادات",
        ["Collapse sidebar"] = "تصغير القائمة", ["Expand sidebar"] = "توسيع القائمة", ["Back"] = "رجوع", ["Close"] = "إغلاق",
        ["Minimize"] = "تصغير", ["Maximize"] = "تكبير", ["Restore"] = "استعادة", ["Account"] = "الحساب",
        ["Switch account"] = "تبديل الحساب", ["Add account"] = "إضافة حساب", ["Sign out"] = "تسجيل خروج",
        ["Something went wrong on this screen."] = "صار خطأ في هذي الشاشة.",
        // home / hero
        ["Movie"] = "فيلم", ["Play"] = "تشغيل", ["Resume"] = "متابعة", ["More info"] = "التفاصيل",
        ["Add to favorites"] = "أضف للمفضلة", ["Remove from favorites"] = "شيل من المفضلة",
        ["Continue Watching"] = "متابعة المشاهدة", ["Live Now"] = "يعرض الآن", ["Latest Movies"] = "أحدث الأفلام",
        ["Latest Series"] = "أحدث المسلسلات", ["See All"] = "عرض الكل", ["Previous"] = "السابق", ["Next"] = "التالي",
        ["Teaser sound on"] = "تشغيل صوت الإعلان", ["Teaser sound off"] = "كتم صوت الإعلان",
        ["{0}h {1}m left"] = "باقي {0} س {1} د", ["{0}m left"] = "باقي {0} د", ["S{0} · E{1}"] = "م{0} · ح{1}",
        ["Go to details"] = "روح للتفاصيل", ["Remove from Continue Watching"] = "شيل من متابعة المشاهدة",
        ["Loading your library…"] = "نجهز مكتبتك…", ["Nothing here yet"] = "ما فيه شي هنا",
        // browse
        ["Recently added"] = "المضاف حديثاً", ["Title"] = "الاسم", ["Release year"] = "سنة الإصدار", ["Rating"] = "التقييم",
        ["Sort"] = "ترتيب", ["All"] = "الكل", ["Categories"] = "الأقسام", ["{0} titles"] = "{0} عمل",
        // details
        ["Download"] = "تحميل", ["Downloaded"] = "محمّل", ["Downloading {0}%"] = "يحمّل {0}%", ["Trailer"] = "الإعلان",
        ["Seasons"] = "المواسم", ["Season {0}"] = "الموسم {0}", ["Episodes"] = "الحلقات", ["Episode {0}"] = "الحلقة {0}",
        ["Cast & Crew"] = "الطاقم", ["Director"] = "مخرج", ["Cast"] = "تمثيل", ["More Like This"] = "أعمال مشابهة",
        ["Collection"] = "السلسلة", ["Show more"] = "المزيد", ["Show less"] = "أقل", ["Extras"] = "إضافات",
        ["Play S{0} E{1}"] = "شغّل م{0} ح{1}", ["Resume S{0} E{1}"] = "تابع م{0} ح{1}",
        // search
        ["Movies, series and channels"] = "أفلام ومسلسلات وقنوات", ["Recent searches"] = "آخر عمليات البحث",
        ["Clear"] = "مسح", ["Top results"] = "أفضل النتائج", ["Channels"] = "القنوات", ["No results for “{0}”"] = "ما فيه نتائج لـ «{0}»",
        ["Browse categories"] = "تصفح الأقسام", ["Suggestions"] = "اقتراحات",
        // live / guide
        ["Now"] = "الآن", ["Up next"] = "التالي", ["LIVE"] = "مباشر", ["Guide"] = "دليل البرامج", ["No program information"] = "ما فيه معلومات برامج",
        ["Search channels"] = "ابحث في القنوات", ["Channel {0}"] = "قناة {0}", ["Watch"] = "شاهد", ["Back to live"] = "رجوع للمباشر",
        // player
        ["Audio"] = "الصوت", ["Subtitles"] = "الترجمة", ["Off"] = "إيقاف", ["Speed"] = "السرعة", ["Normal"] = "عادي",
        ["Fit"] = "ملائم", ["Fill"] = "تعبئة", ["Fullscreen"] = "ملء الشاشة", ["Exit fullscreen"] = "خروج من ملء الشاشة",
        ["Picture in picture"] = "صورة داخل صورة", ["Volume"] = "الصوت", ["Mute"] = "كتم", ["Unmute"] = "إلغاء الكتم",
        ["Back 10 seconds"] = "رجوع ١٠ ثواني", ["Forward 10 seconds"] = "تقديم ١٠ ثواني", ["Pause"] = "إيقاف مؤقت",
        ["Next Episode"] = "الحلقة التالية", ["More"] = "المزيد", ["Up Next in {0}"] = "الحلقة التالية بعد {0}", ["Play now"] = "شغّل الحين",
        ["Cancel"] = "إلغاء", ["The stream stopped."] = "انقطع البث.", ["The server could not play this file."] = "السيرفر ما قدر يشغّل الملف.",
        ["This channel did not start. Try another channel."] = "القناة ما اشتغلت. جرّب قناة ثانية.",
        ["Trying another server address…"] = "نجرب عنوان سيرفر ثاني…", ["Playback info"] = "معلومات التشغيل",
        ["libmpv-2.dll is missing next to URROX.exe."] = "ملف libmpv-2.dll ناقص جنب URROX.exe.",
        // library
        ["Clear history"] = "مسح السجل", ["Connecting…"] = "جارٍ الاتصال…", ["Refresh"] = "تحديث", ["Disabled"] = "معطّل", ["Unknown"] = "غير معروف", ["Subscription type"] = "نوع الاشتراك", ["Standard"] = "عادي", ["Subscription"] = "الاشتراك", ["Server"] = "السيرفر", ["Server addresses"] = "عناوين السيرفر", ["Opening…"] = "جارٍ فتح البث…", ["Buffering…"] = "جارٍ التحميل…", ["Remove"] = "حذف", ["Pause"] = "إيقاف مؤقت", ["Retry"] = "إعادة المحاولة",
        ["Delete"] = "حذف", ["Queued"] = "بالانتظار", ["Paused"] = "متوقف", ["Failed"] = "فشل", ["Done"] = "خلص",
        ["{0} free on {1}"] = "{0} فاضي في {1}", ["Waiting: playback is using the connection"] = "ينتظر: التشغيل ماسك الاتصال",
        ["Open folder"] = "افتح المجلد", ["Movies & Series"] = "أفلام ومسلسلات",
        // login / accounts
        ["Welcome to URROX"] = "أهلاً في URROX", ["Sign in with your Xtream Codes subscription."] = "سجّل دخولك باشتراك Xtream Codes.",
        ["Server address or code"] = "عنوان السيرفر أو الرمز", ["Username"] = "اسم المستخدم", ["Password"] = "كلمة المرور",
        ["Name (optional)"] = "الاسم (اختياري)", ["Sign in"] = "دخول", ["Paste a subscription link"] = "الصق رابط الاشتراك",
        ["Restore a backup"] = "استرجاع نسخة احتياطية", ["Signing in…"] = "يسجل دخول…", ["Save"] = "حفظ", ["Edit account"] = "تعديل الحساب",
        ["Unknown server code."] = "رمز السيرفر مو معروف.", ["Could not reach the server."] = "ما قدر يوصل للسيرفر.",
        ["Fill in the server, username and password."] = "عبّ السيرفر واسم المستخدم وكلمة المرور.",
        ["Status"] = "الحالة", ["Active"] = "فعّال", ["Expired"] = "منتهي", ["Expires"] = "ينتهي", ["Never"] = "أبداً",
        ["Connections"] = "الاتصالات", ["{0} of {1} in use"] = "{0} من {1} مستخدمة", ["Days left"] = "الأيام الباقية", ["Trial"] = "تجريبي",
        ["Refresh lists"] = "تحديث القوائم", ["Delete account"] = "حذف الحساب", ["Accounts"] = "الحسابات", ["Current"] = "الحالي",
        // settings
        ["Appearance"] = "المظهر", ["System"] = "النظام", ["Dark"] = "ليلي", ["Light"] = "فاتح", ["Language"] = "اللغة",
        ["English"] = "English", ["Arabic"] = "العربية", ["Playback"] = "التشغيل", ["Hardware acceleration"] = "تسريع العتاد",
        ["Automatic (recommended)"] = "تلقائي (مستحسن)", ["Software decoding"] = "فك بالمعالج", ["Play next episode automatically"] = "شغّل الحلقة التالية تلقائياً",
        ["Preferred subtitles"] = "الترجمة المفضلة", ["Preferred audio"] = "الصوت المفضل", ["Subtitle size"] = "حجم الترجمة",
        ["Network"] = "الشبكة", ["Teasers"] = "الإعلانات", ["Play teasers in the hero"] = "شغّل الإعلان في الواجهة",
        ["Official trailers only, muted until you turn the sound on."] = "إعلانات رسمية بس، بدون صوت لين تشغّله.",
        ["Library updates"] = "تحديث القوائم", ["Update lists automatically"] = "تحديث القوائم تلقائياً", ["Manual"] = "يدوي",
        ["Every day"] = "كل يوم", ["Every 2 days"] = "كل يومين", ["Every 3 days"] = "كل ٣ أيام", ["Every week"] = "كل أسبوع", ["Every month"] = "كل شهر",
        ["Download folder"] = "مجلد التحميل", ["Change"] = "تغيير", ["Pause downloads while watching"] = "وقّف التحميل وقت المشاهدة",
        ["Keeps single-connection subscriptions from being blocked."] = "يحمي الاشتراكات اللي تسمح باتصال واحد من الحظر.",
        ["Synchronization"] = "المزامنة", ["Sync history and favorites across devices"] = "زامن السجل والمفضلة بين الأجهزة",
        ["Sync now"] = "زامن الحين", ["Live sync"] = "مزامنة مباشرة", ["Sync is now live between all your devices: any delete, add or watch moves instantly."] = "صارت المزامنة مباشرة بين كل أجهزتك: أي حذف أو إضافة أو مشاهدة ينتقل فوراً.", ["Sync now so your old watch history moves to the new system?"] = "تزامن الحين عشان ينتقل سجل المشاهدة القديم للنظام الجديد؟", ["Last synced {0}"] = "آخر مزامنة {0}", ["Backup and Restore"] = "النسخة الاحتياطية",
        ["Export backup"] = "تصدير نسخة", ["Import backup"] = "استيراد نسخة", ["Include password"] = "مع كلمة المرور",
        ["{0} items merged."] = "اندمج {0} عنصر.", ["About"] = "عن التطبيق", ["Version {0}"] = "الإصدار {0}",
        ["Program guide (XMLTV)"] = "دليل البرامج (XMLTV)", ["Add guide URL"] = "أضف رابط دليل", ["Use the subscription's guide"] = "استخدم دليل الاشتراك",
        ["Reload guide"] = "تحديث الدليل", ["{0} channels, {1} programs"] = "{0} قناة، {1} برنامج", ["Subtitles"] = "الترجمة", ["Audio"] = "الصوت",
        ["Off"] = "إيقاف", ["Small"] = "صغير", ["Medium"] = "متوسط", ["Large"] = "كبير",
        ["The server rejected the username or password, or the subscription is not active."] = "السيرفر رفض اسم المستخدم أو كلمة المرور، أو الاشتراك مو فعّال.",
    };
}
