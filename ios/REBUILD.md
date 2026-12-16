# إعادة بناء URROX للآيفون والآيباد بأسلوب Apple TV

الفرع: `ios-rebuild` (لا دمج في main قبل نجاح البناء واكتمال قائمة التكافؤ).
النسخة الاحتياطية: فرع `backup/ios-before-rebuild-v1.0.292` (= v1.0.292) (النسخة المرجعية `ios-legacy/` حُذفت في المرحلة 8 بعد اكتمال التنفيذ؛ القديم كاملاً موجود في فرع النسخة الاحتياطية).

## قواعد العمل المعتمدة من المالك
- كل المراحل على `ios-rebuild`. فحص البناء بعد كل مرحلة عبر `ios.yml` (محاكي بدون توقيع، بدون IPA ولا إصدار ولا اختبارات): `gh workflow run ios.yml --ref ios-rebuild`.
- لا محاكي، لا اختبارات UI، لا تعديل لأندرويد/ويندوز، لا IPA قبل طلب صريح.
- MPVKit مثبّت 1.0.0، الحد الأدنى iOS 26.0، Swift 5.10، `com.urrox.player`.
- لا ميني-بلاير عائم (مستبعد صراحة).
- لا يوجد مترجم Swift محلي: الترجمة تُتحقق فقط من CI.

## 1. المعمارية الجديدة (~9,700 سطر Swift)
- `App/`: نقطة الدخول `URROXApp` → `AppRoot` (دخول ← تجهيز المكتبة ← `MainShell`، والمشغل فوق كل شي)، `AppModel` (الحالة العامة، بدون تغيير صيغ التخزين)، `AppRouter` (مسار لكل تبويب).
- `DesignSystem/`: ألوان من بذرة 352° (`Palette`)، `TypeScale`، `LayoutMetrics` (مقاسات حسب عرض العمود الفعلي)، `Motion` + `LiftButtonStyle`، `Artwork` (ImageStore: كاش ذاكرة/جهاز، تصغير، إلغاء)، زجاج iOS 26 (`GlassIconButton`، `PrimaryPlayButton`، `Badge`، `ProgressCapsule`)، `PosterLockup` 2:3، `WideLockup` 16:9، `ChannelLockup`، `Shelf`، حالات التحميل/الخطأ.
- `Features/`: Login, Accounts, Shell (TabView `.sidebarAdaptable`: شريط زجاج بالآيفون، شريط جانبي بالآيباد)، Home (هيرو + رفوف)، Details، Live (+ Guide + Reminders)، Movies/Series، Search، Favorites، History، Downloads، Settings، Library refresh.
- `Player/`: المحرك كما هو (`PlayerController`، MPVKit 1.0.0، `urrox://` + التحميل المتوازي)، `PlaybackLauncher` (طلبات التشغيل وقواعد الاستئناف)، واجهة جديدة: `PlayerScreen`/`PlayerChrome`/`PlayerPanels`/`InlinePlayerView`.
- `Services/`: Xtream, TMDB, EPG, Sync, Backup, Downloads, ImageCache, Trailer (`YouTubeTrailerView` + `MediaCoordinator`).

## 2. توافق التخزين (بدون ترحيل)
كل مفاتيح UserDefaults والملفات والصيغ كما هي (انظر القائمة أدناه) — المستخدم الحالي ما يحتاج يدخل من جديد ولا يسترجع شي.
UserDefaults: `current, accounts, history:<acc>, favs:<acc>, appLang, appearance, autoUpdDays, backupWithAcc, engineMemo, enginePref, engineTimes, epgMap, epgUrlsTs, heroCC, heroTrailer, lastDetail, lastServer, lastStart, lastUpd:<acc>, liveTs, recentSearches, syncLast, syncOn, syncUrl, vlcSafe, histDel:<acc>, syncFavTs:<acc>, introS/introE/credits:<series>, acctInfo:<acc>, downloads, liveReminders, AppleLanguages`.
جديد فقط: `librarySort` (ترتيب الشبكة). `enginePref` صار يقبل `av` إضافة على `auto/mpv` (القيم القديمة تبقى صالحة).
ملفات: `Documents/Downloads/`، `Caches/content-<acc>.json`، `chlogos.json`، `guide/`، `xinfo/`، `urrox-stream/`، `mpv-shaders`. لا Keychain (كما في القديم).

## 3. التشغيل
AVPlayer + MPVKit 1.0.0 بدون تغيير؛ Automatic (آبل ثم MPV)، و`urrox://` + النطاقات المتوازية بدون تغيير (`ParallelStream.prewarm` من صفحة التفاصيل كما في القديم). إضافات صغيرة بالمحرك: `fillsScreen` (ملء/احتواء للمحركين)، `retry()`، `inlineHost`، خيار AVPlayer اليدوي (MPV فقط للصيغ اللي آبل ما يفتحها أو بعد 20 ثانية بدون تشغيل)، معالجة رجوع/إغلاق PiP. حُذفت بنية المشغل الصغير العائم بالكامل (mini, miniCorner, closeMini, leftHost, watchVod/watchLive, hosts…).

## 4. النسخ الاحتياطي والمزامنة
`HistoryBackup` v2 وقراءة الأندرويد وقواعد الأحدث يفوز بدون تغيير. `Sync.swift` (Cloudflare Worker) بدون تغيير بالبروتوكول.

## 5. مصفوفة التكافؤ
الأعمدة: القديم موجود · نُفذ بالجديد · ترجمة CI · تحقق تشغيل (❌ = لم يُختبر على جهاز/محاكي حسب قواعد المشروع)
| الميزة | نُفذ | ترجمة | تشغيل | ملاحظات |
|---|---|---|---|---|
| دخول Xtream، رموز الخوادم، عناوين متعددة، لصق رابط الاشتراك، استرجاع نسخة من شاشة الدخول | ✅ | ✅ | ❌ | `AccountFormModel` |
| حسابات متعددة، تبديل، تعديل، حذف، تفاصيل الاشتراك (انتهاء، اتصالات، تجريبي) | ✅ | ✅ | ❌ | |
| تحديث القوائم بالترتيب مع التقدم + نافذة من الإعدادات + تحديث تلقائي (إيقاف/يومي/يومين/3/أسبوع/شهر) | ✅ | ✅ | ❌ | التلقائي يشتغل عند فتح التطبيق/الرجوع له بعد المدة (قيود iOS للخلفية) |
| الرئيسية: هيرو بصفحات وتدوير تلقائي وشعار TMDB وتشغيل/مفضلة | ✅ | ✅ | ❌ | |
| تريلر الهيرو (مكتوم، زر صوت، يتوقف مع المشغل/الخلفية/المغادرة، واحد فقط) | ✅ | ✅ | ❌ | IFrame API رسمي، 16:9 بدون قص |
| رفوف: متابعة المشاهدة، يعرض الآن، أحدث الأفلام/المسلسلات، المفضلة، التصنيفات | ✅ | ✅ | ❌ | |
| صفحة الفيلم/المسلسل: خلفية ممتدة، شعار، بيانات، قصة، تشغيل/استئناف، تريلر، تنزيل، مفضلة، طاقم، سلسلة، مشابه، معلومات | ✅ | ✅ | ❌ | |
| المواسم والحلقات (صور TMDB، وصف، مدة، تقدم، تنزيل الحلقة) | ✅ | ✅ | ❌ | |
| المشغل: تشغيل/إيقاف، ±10، ضغطتين متراكمة، شريط، الوقت والمتبقي، صوت/ترجمة/سرعة، ملء/احتواء، حلقات، التالية، قنوات، قناة ±، رجوع للمباشر، تخطي المقدمة، العد التنازلي، سحب الحافة للصوت/السطوع، سحب لتحت للإغلاق، كتم، تدوير، مشاركة، خطأ + إعادة | ✅ | ✅ | ❌ | |
| PiP أصلي (+ تحويل MPV→آبل)، AirPlay | ✅ | ✅ | ❌ | |
| تشغيل داخل صفحة التفاصيل على الآيباد | ✅ | ✅ | ❌ | |
| المشغل الصغير العائم | 🚫 مستبعد | — | — | حسب المواصفات |
| البث المباشر: تصنيفات، مفضلة، بحث بالاسم/الرقم، الآن/التالي مع التقدم، بطاقة «تشاهد الآن» | ✅ | ✅ | ❌ | |
| دليل البرامج الزمني (خط الآن، تنقل أفقي/رأسي، تفاصيل البرنامج) | ✅ | ✅ | ❌ | الشبكة دائماً يسار→يمين |
| ربط القناة بالدليل يدوياً، مصادر XMLTV، تذكير البرامج (الجرس) | ✅ | ✅ | ❌ | |
| الأفلام/المسلسلات: رفوف كل التصنيفات + شبكة بترتيب (الأحدث/الاسم/التقييم/السنة) وتصفية | ✅ | ✅ | ❌ | |
| البحث الموحد: فوري، تأخير، تطبيع عربي/تشكيل/حالة، الأخيرة، مجموعات | ✅ | ✅ | ❌ | الفلترة خارج الخيط الرئيسي |
| المفضلة، السجل (حسب اليوم، حذف)، متابعة المشاهدة (حذف) | ✅ | ✅ | ❌ | |
| التنزيلات: تقدم، إيقاف/استئناف/إلغاء/حذف، تشغيل بدون نت، المساحة | ✅ | ✅ | ❌ | |
| الإعدادات: المحرك (تلقائي/AVPlayer/MPV)، التريلرات، المظهر، اللغة، المزامنة، النسخ v2 | ✅ | ✅ | ❌ | |
| الإنجليزي أساسي + العربي (كتالوج مولّد `ios/tools/gen_strings.py`) | ✅ | ✅ | ❌ | |
| الآيباد: شريط جانبي، مقاسات حسب عرض العمود، مؤشر (hover) | ✅ | ✅ | ❌ | |

## 6. المراحل والحالة (الترجمة ≠ التحقق وقت التشغيل)
| مرحلة | التنفيذ | ترجمة CI | تحقق تشغيل |
|---|---|---|---|
| 0 جرد + نسخة احتياطية | ✅ | ✅ 49499567093 | — |
| 1 الأساس ونظام التصميم | ✅ | ✅ 49500960941، 49502079920 | ❌ |
| 2 الدخول والحسابات والتبويبات | ✅ | ✅ 49503969128 | ❌ |
| 3 الرئيسية والتفاصيل | ✅ | ✅ 49508431414 | ❌ |
| 4 المشغل + PiP + الآيباد داخل الصفحة + نقطة الدخول الجديدة | ✅ | ✅ 49510146105 | ❌ |
| 5 المباشر/الدليل/الأفلام/المسلسلات/البحث | ✅ | ✅ 49514204502 | ❌ |
| 6 المفضلة/السجل/التنزيلات | ✅ | ✅ 49514204502 | ❌ |
| 7 الإعدادات/النسخ/المزامنة/الترجمة | ✅ | ✅ 49515307210، 49516407863 | ❌ |
| 8 حذف القديم والمشغل الصغير + المراجعة | ✅ | ✅ 49520041306، 49521476834، 49522143463 | ❌ |

## 6ب. التحقق وقت التشغيل (محاكي حقيقي iOS 26.5، Xcode 26.6، اشتراك حقيقي)
تفاصيل كاملة: `TEST_REPORT.md`، `VISUAL_QA.md`، `PLAYBACK_BENCHMARKS.md`. ملخص: الدخول والتحديث والرئيسية والتفاصيل والحلقات والبحث والمفضلة والمباشر وتبديل القناة والتشغيل الفعلي على المحركات الثلاثة **تحققت على المحاكي**. لم يُتحقق: PiP، AirPlay، التنزيل الكامل/بدون نت، الصوت/السطوع، أي شيء على جهاز حقيقي. الاختبار متوقف حالياً لأن الحساب صار مرفوضاً (HTTP 404 من كل العناوين).

## 7. قيود معروفة
- التحقق وقت التشغيل على المحاكي جزئي (انظر 6ب)؛ لا تحقق على جهاز حقيقي. يحتاج تجربة على آيفون وآيباد حقيقي (الهيرو، التريلر، PiP، التنزيلات، الإيماءات، الآيباد داخل الصفحة، الترجمة العربية RTL).
- تريلر يوتيوب: IFrame API الرسمي؛ قد تظهر علامات يوتيوب، والتشغيل التلقائي المكتوم يعتمد على سماح يوتيوب. الترجمة عبر `cc_load_policy`/`cc_lang_pref` بدل النص المخصص القديم.
- هدف URROXUITests ما ينبني في `ios.yml` (يُبنى فقط للاختبار)، والكود فيه ما تغيّر.
- المستودعات المرجعية (Lume, Swiftfin, KSPlayer, MPVKit, Nuke, YouTubePlayerKit) لم تُدرس فعلياً في هذه الجلسة؛ الاعتماد كان على الكود الحالي ومهارات آبل المثبتة. لا اعتماديات جديدة.
- مهارة `hig` تعمل كاستعلام (forked) — حُمّلت بدون أسئلة محددة.
- العرض العربي: الواجهة تتبع اتجاه اللغة، لكن أزرار النقل والشريط ودليل البرامج ثابتة يسار→يمين (عرف تطبيقات الفيديو).

## 8. نقطة استئناف
الفرع `ios-rebuild` مكتمل التنفيذ ويترجم. لم يُدمج في main: ينتظر قرار المالك بعد تجربة نسخة من الفرع (لا IPA بدون طلب).

## Apple TV experience pass (Dec 16, 2026)
- Cinematic hero teaser restored in the new architecture — see `TEASER_RESTORATION.md`.
- Home header like the reference: "Home" over the hero (top-left), teaser mute/captions + avatar (top-right).
- Player redesigned per the reference: ✕ · [PiP | AirPlay | Share] · mute on top; −10 / play / +10; episode line,
  bold title › (details), "…" options, thin scrubber, chips.
- Continue Watching inside the player: portrait — the picture and transport move up and a real-history list rises
  under them (same `VideoSurface`, only translated → no restart/flash); landscape — horizontal shelf. Not a sheet,
  push or mini-player.
- Player-level mute for both engines (AVPlayer `isMuted`, MPV `mute`) instead of the system volume.
- Player slides up from the bottom and back down; all timings centralized in `Motion` (Reduce Motion → fades).
- iPad: hero/detail headers are 16:9 so teasers fill them; tray uses list (portrait) / shelf (landscape).
- Measurements: `MOTION_REFERENCE.md`. Build: compiles on Xcode 26 (iOS build check run 49713341789 ✅).
