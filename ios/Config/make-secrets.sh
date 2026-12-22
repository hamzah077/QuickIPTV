#!/bin/sh
# يكتب Config/Secrets.xcconfig قبل توليد مشروع Xcode. ما يطبع المفتاح أبدا.
# الأولوية: ملف محلي موجود ← متغير البيئة TMDB_API_KEY (سر GitHub) ← مؤقتا: المفتاح الموجود بكود الأندرويد
cd "$(dirname "$0")" || exit 0
# رقم الـ commit يطلع بالإعدادات ← الإصدار: نعرف أي نسخة مثبتة بالضبط
printf 'BUILD_COMMIT = %s\n' "$(git rev-parse --short=7 HEAD 2>/dev/null)" > Build.xcconfig
OUT=Secrets.xcconfig
[ -f $OUT ] && grep -qE '^TMDB_(API_KEY|PROXY_HOST) = ..' $OUT && exit 0
K="$TMDB_API_KEY"
SRC="بيئة البناء"
if [ -z "$K" ] && [ -z "$TMDB_PROXY_HOST" ]; then
  # الأندرويد والويندوز لسا فيهم المفتاح القديم (برا نطاق هذا الفحص): نستخدمه وقت البناء عشان الصور والتريلرات ما توقف
  K=$(grep -oE '"[0-9a-f]{32}"' ../../app/src/main/java/com/urrox/player/TMDB.kt 2>/dev/null | head -1 | tr -d '"')
  SRC="كود الأندرويد (مؤقت: أضف السر TMDB_API_KEY)"
fi
[ -n "$GITHUB_ACTIONS" ] && [ -n "$K" ] && echo "::add-mask::$K"
printf 'TMDB_API_KEY = %s\nTMDB_PROXY_HOST = %s\n' "$K" "$TMDB_PROXY_HOST" > $OUT
if [ -n "$K$TMDB_PROXY_HOST" ]; then echo "TMDB: مضبوط من $SRC"; else echo "TMDB: بدون مفتاح — الصور والتريلرات من السيرفر بس"; fi
