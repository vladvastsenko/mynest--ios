import json
import plistlib
import re
from pathlib import Path

root = Path(__file__).resolve().parents[1]
plan = "en fi ru et sv nb da it fr es de pl lt lv nl pt cs sk hu ro bg hr sl el uk".split()
resources = root / "MyNest/Resources"
keys = None
for lang in plan:
    loc = resources / (lang + ".lproj")
    values = (loc / "Localizable.strings").read_text()
    found = re.findall(r'^"([^"]+)" = "(.*)";$', values, re.M)
    assert found and all(v for k, v in found), lang
    assert len({k for k, v in found}) == len(found), lang
    if keys is None:
        keys = {k for k, v in found}
    else:
        assert keys == {k for k, v in found}, lang
    assert "NSCameraUsageDescription" in (loc / "InfoPlist.strings").read_text()
for name in ("Finance", "Household", "NestAgenda", "NestCapture", "NestSecurity", "NestAppearance"):
    # The first foundation snapshot precedes the feature tables; later snapshots must include every locale for every table.
    english = resources / "en.lproj" / (name + ".strings")
    if not english.exists():
        continue
    for lang in plan:
        table = resources / (lang + ".lproj") / (name + ".strings")
        raw = table.read_text()
        entries = re.findall(r'^"([^"]+)"\s*=\s*"(.*)";$', raw, re.M)
        expected = set(re.findall(r'^"([^"]+)"\s*=', english.read_text(), re.M))
        assert entries and all(text for _, text in entries), (lang, name)
        assert len(entries) == len(expected) and {k for k, _ in entries} == expected, (lang, name)
for asset in (resources / "Assets.xcassets").glob("*.imageset"):
    for instance in json.loads((asset / "Contents.json").read_text())["images"]:
        assert (asset / instance["filename"]).is_file(), instance
with (root / "MyNest/Info.plist").open("rb") as f:
    assert plistlib.load(f)["CFBundleIdentifier"] == "$(PRODUCT_BUNDLE_IDENTIFIER)"
with (root / "MyNest/PrivacyInfo.xcprivacy").open("rb") as f:
    privacy = plistlib.load(f)
    assert not privacy["NSPrivacyTracking"]
    reasons = {item["NSPrivacyAccessedAPIType"]: set(item["NSPrivacyAccessedAPITypeReasons"])
               for item in privacy["NSPrivacyAccessedAPITypes"]}
    assert "35F9.1" in reasons["NSPrivacyAccessedAPICategorySystemBootTime"]
    assert {"C617.1", "3B52.1"}.issubset(reasons["NSPrivacyAccessedAPICategoryFileTimestamp"])
    assert "CA92.1" in reasons["NSPrivacyAccessedAPICategoryUserDefaults"]
print(f"{len(plan)} locales, {len(keys)} core strings each, branded image and plist validation passed")
