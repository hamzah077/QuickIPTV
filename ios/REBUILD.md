# إعادة بناء URROX للآيفون والآيباد بأسلوب Apple TV

الفرع: `ios-rebuild` (لا دمج في main قبل نجاح البناء واكتمال قائمة التكافؤ).
النسخة الاحتياطية: فرع `backup/ios-before-rebuild-v1.0.292` (= v1.0.292) + نسخة مرجعية في `ios-legacy/` (تُحذف في آخر commit بعد تحقق المعايير).

## قواعد العمل المعتمدة من المالك
- كل المراحل على `ios-rebuild`. فحص البناء بعد كل مرحلة عبر `ios.yml` (محاكي بدون توقيع، بدون IPA ولا إصدار ولا اختبارات): `gh workflow run ios.yml --ref ios-rebuild`.
- لا محاكي، لا اختبارات UI، لا تعديل لأندرويد/ويندوز، لا IPA قبل طلب صريح.
- MPVKit مثبّت 1.0.0، الحد الأدنى iOS 26.0، Swift 5.10، `com.urrox.player`.
- لا ميني-بلاير عائم (مستبعد صراحة).
- لا يوجد مترجم Swift محلي: الترجمة تُتحقق فقط من CI.

## 1. جرد المعمارية القديمة (v1.0.292، ~14,300 سطر)
| ملف | أسطر | دوره |
|---|---|---|
| ContentViews.swift | 3553 | الرئيسية/التفاصيل/الأفلام/المسلسلات/البحث/المفضلة، DetailsOverlay/ZoomIn/ZoomFrom/DetailsNav |
| Shell.swift | 2022 | PhoneShell/iPad shell، TabView، الأرفف (ShelfSize)، PhoneHomeTV (الهيرو)، SlideX/parallax |
| PlayerViews.swift | 1938 | المشغل بملء الشاشة، الأزرار، الإيماءات، PiP/AirPlay، كتم/مشاركة |
| PlayerController.swift | 690 | محرك موحد AV/MPV، Automatic (AV ثم MPV بعد ~2.5 ث)، المسارات، السرعة |
| MPVStream.swift | 506 | بروتوكول `urrox://` والتحميل المتوازي بالنطاقات (Parallel-Range) |
| Store.swift | 514 | AppModel: الحسابات، المحتوى، السجل، المفضلة، التحديث التسلسلي، تعلّم التخطي |
| Epg.swift | 485 | XMLTV + الدليل |
| App.swift | 445 | الدخول، اللغة، المظهر |
| Theme.swift | 438 | الألوان/الخطوط/الأزرار (LiftPress, PressDim, Animation.calm) |
| LiveViews.swift | 436 | البث المباشر والقنوات |
| TMDB.swift / Trailer.swift | 393/389 | بيانات TMDB، الشعارات، تريلر YouTube |
| Xtream.swift | 349 | عميل Xtream، failover، RequestGate، InfoCache |
| MPVEngine/MPVOptions | 324/37 | إعدادات MPV |
| Downloads.swift | 293 | التنزيلات (Documents/Downloads) |
| CategoryBrowser.swift | 289 | تصفح التصنيفات + تنظيف |
| Models/WatchPanel/AccountDetails/Sync/Backup/Update/ChannelLogos | 237/242/236/157/132/119/84 | نماذج، لوحة المشاهدة، تفاصيل الحساب، مزامنة، نسخ احتياطي، تحديث، شعارات |

## 2. مصفوفة توافق التخزين (يجب ألا تتغير)
- UserDefaults: `current, appLang, appearance, autoUpdDays, backupWithAcc, engineMemo, enginePref, engineTimes, epgMap, epgUrlsTs, heroCC, heroTrailer, lastDetail, lastServer, lastStart, lastUpd:<acc>, liveTs, recentSearches, syncLast, syncOn, syncUrl, vlcSafe, histDel:<acc>, syncFavTs:<acc>, introS/introE/credits:<series>, AppleLanguages` + بيانات الحسابات/السجل/المفضلة عبر `Persist` (JSON في UserDefaults).
- ملفات: `Documents/Downloads/`، `Caches/content-<acc>.json`، `Caches/chlogos.json`، `Caches/guide/`، `Caches/xinfo/`، `Caches/urrox-stream/`، `Caches/mpv-shaders|mpv.log`.
- لا Keychain في القديم (كلمة المرور داخل Account JSON). لا ترحيل = لا خطر: أي تغيير في المفاتيح ممنوع.

## 3. مصفوفة توافق التشغيل
AVPlayer (HLS/PiP/AirPlay) أساسي؛ MPVKit 1.0.0 ثانوي (أفلام/مسلسلات)؛ Automatic: AV ثم MPV؛ PiP لـ MPV عبر تحويل مؤقت إلى AV؛ `urrox://` + ranges متوازية بدون تغيير.

## 4. توافق النسخ الاحتياطي (Backup v2) والمزامنة
- `HistoryBackup`: app/version/created/account/history/favs/settings/server/username/password(اختياري). قراءة متساهلة + استيراد أندرويد (`fromAndroid`). الأحدث يفوز.
- المزامنة: Cloudflare Worker، المعرّف SHA256 لـ `v3|username|password|secret`، المسار `/v1/sync/<id>`. **لا يُعدَّل** `Sync.swift`.

## 5. خريطة قديم ← جديد (هيكل الوحدات)
القرار الهندسي (انحراف موثّق): بدل حذف الكود المجرَّب ثم إعادة كتابته بلا مترجم محلي، تُنقل الملفات بـ `git mv` إلى وحدات المواصفات (الترجمة غير متأثرة لأن XcodeGen يقرأ المجلد كله)، وتُعاد كتابة طبقات الواجهة وتُقسَّم الملفات الضخمة تدريجياً مع فحص CI بعد كل مرحلة.

## 6. المراحل والحالة (الترجمة ≠ التحقق وقت التشغيل)
| مرحلة | التنفيذ | ترجمة CI | تحقق وقت التشغيل |
|---|---|---|---|
| 0 جرد + نسخة احتياطية | ✅ | ✅ 49499567093 | — |
| 1أ نقل الملفات للوحدات | ✅ | ✅ | — |
| 1ب فصل المحرك عن الواجهة القديمة (Legacy/) + نظام التصميم الجديد | ✅ | ✅ 49500960941, 49502079920 | ❌ لم يُختبر |
| 2 الدخول/الحسابات/تحديث القوائم/هيكل التبويبات والشريط الجانبي | ✅ | ✅ 49503969128 | ❌ |
| 3 الرئيسية والتفاصيل (هيرو، تريلر IFrame رسمي، رفوف، صفحة فيلم/مسلسل، مواسم/حلقات، طاقم، مجموعة، مشابه، تنزيل) | ✅ | ✅ 49508431414 | ❌ |
| 4 المشغل الجديد + PiP أصلي + تشغيل داخل الصفحة بالآيباد + تبديل نقطة الدخول إلى AppRoot | ✅ | ✅ 49510146105 | ❌ |
| 5 التصفح (مباشر/دليل/أفلام/مسلسلات/بحث) | | | |
| 6 المكتبة (مفضلة/سجل/تنزيلات) | | | |
| 7 الإعدادات/النسخ/المزامنة/الترجمة | | | |
| 8 المراجعة وحذف Legacy/ و ios-legacy/ | | | |

### قرارات هندسية
- الواجهة الجديدة مكتوبة من الصفر في `DesignSystem/` و`Features/` و`App/AppRoot.swift` و`App/AppRouter.swift`. الواجهة القديمة كلها معزولة في `Legacy/` وتبقى تُترجم (غير مستخدمة بعد تبديل نقطة الدخول) حتى تُحذف في المرحلة 8.
- نقطة الدخول (`URROXApp`) تبقى على `RootView` القديم حتى يكتمل المشغل الجديد (نهاية المرحلة 4)، ثم تتحول إلى `AppRoot`.
- التريلر: `YouTubeTrailerView` يستخدم IFrame API الرسمي فقط (بدون إخفاء شعارات يوتيوب ولا قص الفيديو) — يُعرض 16:9 داخل الهيرو فوق الصورة. هذا انحراف مقصود عن القديم (كان يخفي واجهة يوتيوب) التزاماً بشروط يوتيوب.
- `MediaCoordinator`: تريلر واحد فقط، يتوقف عند فتح المشغل أو الخلفية أو مغادرة الصفحة.
- المشغل: إغلاق ✕ أو سحب لتحت = إيقاف وحفظ التقدم. PiP: إغلاق النافذة = إيقاف، الرجوع منها = يرجع المشغل بملء الشاشة.
- `InterimScreen` سقالة مؤقتة للتبويبات غير المنفذة بعد — ممنوع بقاؤها عند الدمج.
- الترجمة: النصوص الجديدة مفاتيحها إنجليزية؛ في المرحلة 7 يتحول الكتالوج إلى sourceLanguage=en مع ترجمة عربية، والمفاتيح العربية القديمة في المحرك تأخذ قيمة ar = المفتاح.
- الميني-بلاير: بنيته موجودة في `PlayerController` (mini, miniCorner, closeMini, leftHost, watchVod/watchLive) وتُحذف مع Legacy في المرحلة 8؛ الواجهة الجديدة لا تستخدمها.
- الألوان من `generate_palette.py --seed 352` (ios-taste).

## 7. قيود معروفة
- لا تحقق وقت التشغيل (لا محاكي/جهاز): كل شيء "ترجمة فقط" حتى يجرّبه المالك.
- تشغيل التريلر عبر YouTube محكوم بقيود المنصة (iframe مكتوم، بدون استخراج روابط).
- التحديث التلقائي بالخلفية محدود بقيود iOS.

## 8. نقطة استئناف
الفرع `ios-rebuild`. سكربت الفحص: commit + push + `gh workflow run ios.yml --ref ios-rebuild` ثم انتظار النتيجة وقراءة `error:` من السجل.
التالي: المرحلة 5 — Live TV (تصنيفات، قنوات، دليل EPG، مصادر EPG، ربط قناة بالدليل)، Movies/Series (شبكة + تصنيفات + ترتيب)، Search (فهرس + تطبيع عربي). تبقى InterimScreen لـ live/movies/series/search/favorites/history/downloads/settings.
