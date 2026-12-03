# نشر خادم المزامنة (Cloudflare)

1. ادخل https://dash.cloudflare.com وسجّل الدخول.
2. من القائمة الجانبية: **Storage & Databases ← KV** (أو Workers & Pages ← KV) ← **Create a namespace**، وسمّه `urrox-sync` ← Create.
3. من القائمة الجانبية: **Workers & Pages ← Create ← Create Worker** (اختر Hello World)، وسمّه `urrox-sync` ← **Deploy**.
4. اضغط **Edit code**، واحذف الكود الموجود، والصق محتوى الملف `worker.js` كاملاً ← **Deploy**.
5. ارجع لصفحة الـ Worker ← **Settings ← Bindings ← Add ← KV namespace**:
   - Variable name: `SYNC`
   - KV namespace: `urrox-sync`
   ← Save (ثم Deploy لو طلب).
6. انسخ رابط الـ Worker (يكون مثل `https://urrox-sync.اسمك.workers.dev`).
7. في التطبيق: الإعدادات ← المزامنة ← **رابط المزامنة** ← الصق الرابط، ثم شغّل المزامنة.
   الصق نفس الرابط في كل الأجهزة. الأجهزة اللي فيها نفس الاشتراك (نفس السيرفر واسم المستخدم وكلمة المرور) تتزامن مع بعض تلقائياً.
8. أي تعديل على `worker.js`: افتح الـ Worker ← Edit code ← الصق الملف الجديد كاملاً ← Deploy.
