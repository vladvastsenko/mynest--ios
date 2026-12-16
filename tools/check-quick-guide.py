#!/usr/bin/env python3
"""Check all MyNest bundled guide translations have the same complete keys."""
import json
import re
from pathlib import Path

root = Path(__file__).resolve().parents[1] / "MyNest"
languages = "en fi ru et sv nb da it fr es de pl lt lv nl pt cs sk hu ro bg hr sl el uk".split()
guide = root / "Guide"
required = {"guide_title"} | {
    f"guide_{chapter}_{kind}"
    for chapter in ("scan", "documents", "backups", "notifications", "premium")
    for kind in ("title", "body")
}
found = {file.parent.stem for file in guide.glob("*.lproj/NestGuide.strings")}
assert found == set(languages), (found, set(languages))
for tag in languages:
    content = (guide / f"{tag}.lproj/NestGuide.strings").read_text(encoding="utf-8")
    fields = {}
    for line in content.splitlines():
        if line.startswith("//") or not line.strip():
            continue
        match = re.fullmatch(r'("(?:[^"\\]|\\.)*")\s*=\s*("(?:[^"\\]|\\.)*");', line)
        assert match, (tag, line)
        key, value = map(json.loads, match.groups())
        assert key not in fields and value.strip() and key != value, (tag, key)
        fields[key] = value
    assert set(fields) == required, (tag, set(fields) ^ required)
    assert all(len(value.split()) >= 12 for key, value in fields.items() if key.endswith("_body")), tag
print("MyNest guide: 25 locales, 11 nonempty keys each")
