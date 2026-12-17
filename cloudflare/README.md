# نشر خادم المزامنة (Cloudflare + D1)

الخادم يخزن في **D1** (قاعدة بيانات Cloudflare): الكتابة المجانية فيها 100 ألف باليوم (بدل 1000 في KV)،
والتطبيقات تسأل الخادم كل ~6 ثواني وهي مفتوحة، فأي تغيير (إضافة، حذف، مشاهدة، مفضلة) ينتقل للأجهزة الثانية مباشرة.

## أول مرة
1. https://dash.cloudflare.com ← **Storage & Databases ← D1 SQL database ← Create database**، الاسم `urrox-sync` ← Create.
   (ما تحتاج تسوي جداول — الـ Worker ينشئ الجدول بنفسه.)
2. **Workers & Pages ← Create ← Create Worker** (Hello World)، الاسم `urrox-sync` ← Deploy.
3. **Edit code**: احذف الموجود والصق محتوى `worker.js` كاملاً ← **Deploy**.
4. الـ Worker ← **Settings ← Bindings ← Add ← D1 database**:
   - Variable name: `DB`
   - D1 database: `urrox-sync`
   ← Save / Deploy.
5. انسخ رابط الـ Worker والصقه في التطبيق (الإعدادات ← المزامنة)، لو غيرته.

## لو عندك Worker قديم شغال (KV)
- افتح نفس الـ Worker، **لا تحذف** الـ binding القديم `SYNC` (KV): أول مزامنة لكل حساب تنقل بياناته من KV إلى D1 تلقائياً.
- سوي الخطوات 1 و4 فقط (إنشاء D1 وربطه باسم `DB`)، ثم الخطوة 3 (الصق `worker.js` الجديد) ← Deploy.
- بعد ما تتأكد إن كل أجهزتك تزامنت، تقدر تحذف الـ binding `SYNC`.

## ملاحظات
- حد Cloudflare المجاني للطلبات: 100 ألف طلب باليوم للـ Worker كله. كل جهاز مفتوح يسوي ~14 ألف طلب خفيف باليوم لو ظل مفتوح 24 ساعة،
  فالخطة المجانية تكفي أجهزتك الشخصية. لو كثرت الأجهزة، الخطة المدفوعة ($5 بالشهر) تفك الحدود.
- أي تعديل على `worker.js`: Edit code ← الصق الملف الجديد كاملاً ← Deploy.
