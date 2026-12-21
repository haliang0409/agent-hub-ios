#!/usr/bin/env python3
"""Builds AgentHub/Resources/Localizable.xcstrings from the Chinese (zh-Hans, source language)
literals in the Swift sources plus the English table in scripts/en.json.
Run after adding UI strings:  python3 scripts/strings.py   (fails if a translation is missing)."""
import json, os, re, sys
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = os.path.join(ROOT, 'AgentHub')
CJK = re.compile(r'[\u3400-\u9fff\uff00-\uffef\u3000-\u303f]')
LIT = re.compile(r'"((?:[^"\\\n]|\\.)*)"')
keys = set()
for dp, _, fs in os.walk(SRC):
    for f in fs:
        if not f.endswith('.swift'):
            continue
        for line in open(os.path.join(dp, f), encoding='utf-8'):
            if 'nolocalize' in line or line.strip().startswith('//') or '"""' in line:
                continue
            code = line.split(' // ')[0]
            for m in LIT.finditer(code):
                s = m.group(1)
                if CJK.search(s):
                    if '\\(' in s:
                        sys.exit(f'interpolated localized string not supported: {s!r} in {f}')
                    keys.add(s.encode().decode('unicode_escape').encode('latin1').decode('utf-8') if '\\' in s else s)
en = json.load(open(os.path.join(ROOT, 'scripts', 'en.json'), encoding='utf-8'))
missing = sorted(k for k in keys if k not in en)
if missing:
    print('missing English for:'); [print('  ', json.dumps(k, ensure_ascii=False)) for k in missing]
    sys.exit(1)
cat = {'sourceLanguage': 'zh-Hans', 'version': '1.0', 'strings': {}}
for k in sorted(keys):
    cat['strings'][k] = {'localizations': {'en': {'stringUnit': {'state': 'translated', 'value': en[k]}}}}
out = os.path.join(SRC, 'Resources', 'Localizable.xcstrings')
json.dump(cat, open(out, 'w', encoding='utf-8'), ensure_ascii=False, indent=2)
print(f'{len(keys)} strings -> {os.path.relpath(out, ROOT)}')
