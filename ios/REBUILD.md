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

## 6. المراحل والحالة
| مرحلة | الحالة |
|---|---|
| 0 جرد/نسخة احتياطية/REBUILD.md | مكتملة (ترجمة CI ✅ run 49499567093) |
| 1أ نقل الملفات لهيكل الوحدات | مكتملة، ترجمة CI ✅ |
| 1ب الأساس (تقسيم الملفات الضخمة، DesignSystem، String Catalog إنجليزي أولاً) | التالية |
| 2 التنقل والحسابات | لم تبدأ |
| 3 الرئيسية والتفاصيل | لم تبدأ |
| 4 المشغل | لم تبدأ |
| 5 التصفح | لم تبدأ |
| 6 المكتبة الشخصية | لم تبدأ |
| 7 الإعدادات والتوافق | لم تبدأ |
| 8 المراجعة النهائية | لم تبدأ |

## 7. قيود معروفة
- لا تحقق وقت التشغيل (لا محاكي/جهاز): كل شيء "ترجمة فقط" حتى يجرّبه المالك.
- تشغيل التريلر عبر YouTube محكوم بقيود المنصة (iframe مكتوم، بدون استخراج روابط).
- التحديث التلقائي بالخلفية محدود بقيود iOS.

## 8. نقطة استئناف
الفرع `ios-rebuild`. آخر إنجاز: 1أ (ترجمة ✅). التالي: 1ب — تقسيم ContentViews/Shell/PlayerViews لملفات أصغر حسب الميزة، واستخراج DesignSystem (Typography/Colors/Glass)، ثم فحص `gh workflow run ios.yml --ref ios-rebuild` وانتظار النتيجة قبل أي مرحلة تالية.
