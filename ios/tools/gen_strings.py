#!/usr/bin/env python3
"""Rebuilds URROX/Resources/Localizable.xcstrings with English as the source language.
- New UI keys are English; Arabic translations come from ar_strings.AR.
- Older Arabic-keyed strings (still used by the engine: errors, units, episode labels) keep their English
  translation and get an explicit Arabic value equal to the key."""
import json, os, sys
here = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, here)
from ar_strings import AR
path = os.path.join(here, '..', 'URROX', 'Resources', 'Localizable.xcstrings')
cat = json.load(open(path, encoding='utf-8'))
old = cat['strings']
out = {}
def unit(v): return {"stringUnit": {"state": "translated", "value": v}}
for k, v in old.items():
    locs = dict(v.get('localizations', {}))
    if cat.get('sourceLanguage') == 'ar':
        # Arabic was the source: the key itself is the Arabic text.
        locs.setdefault('ar', unit(k))
        if 'en' not in locs: locs['en'] = unit(k)
    entry = {"localizations": locs}
    if 'comment' in v: entry['comment'] = v['comment']
    out[k] = entry
for k, ar in AR.items():
    e = out.setdefault(k, {"localizations": {}})
    e['localizations']['ar'] = unit(ar)
    e['extractionState'] = 'manual'
cat['sourceLanguage'] = 'en'
cat['strings'] = dict(sorted(out.items()))
json.dump(cat, open(path, 'w', encoding='utf-8'), ensure_ascii=False, indent=2)
print(f"{len(out)} strings ({len(AR)} new UI keys)")
