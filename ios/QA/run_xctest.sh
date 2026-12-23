#!/bin/bash
# يشغل اختبارات xcodebuild ويطلع سطور النتيجة بس، ويرجع كود فشل حقيقي.
#   run_xctest.sh <كم اختبار متوقع> <فلتر السطور> <فلتر الاستبعاد أو -> xcodebuild ...
# كان «… | grep … || true» يبلع كل فشل: الجولة تطلع خضرا والاختبارات فاشلة أو ما اشتغلت أصلا.
# يفشل لو: xcodebuild رجع خطأ، أو أي QA|FAIL، أو عدد الاختبارات الناجحة أقل من المتوقع (انهيار بالنص، أو اسم اختبار غلط)
set -u -o pipefail
want=$1; keep=$2; drop=$3; shift 3
log=$(mktemp); trap 'rm -f "$log"' EXIT
"$@" 2>&1 | tee "$log" | { grep --line-buffered -E "$keep" || true; } | { if [ "$drop" = - ]; then cat; else grep --line-buffered -vE "$drop" || true; fi; } | cut -c1-2600
rc=${PIPESTATUS[0]}
passed=$(grep -cE "Test Case .* passed" "$log" || true); failed=$(grep -cE "Test Case .* failed" "$log" || true); bad=$(grep -cE '^QA\|FAIL' "$log" || true); skipped=$(grep -cE "Test Case .* skipped" "$log" || true)
echo "RESULT xcodebuild=$rc passed=$passed failed=$failed skipped=$skipped checks_failed=$bad expected=$want"
[ "$rc" = 0 ] && [ "$failed" = 0 ] && [ "$bad" = 0 ] && [ "$passed" -ge "$want" ]
