"""Verify the archive is an unsigned app for the intended iPhone/iPad target."""
from pathlib import PurePosixPath
import plistlib
import sys
import zipfile

with zipfile.ZipFile(sys.argv[1]) as ipa:
    root = "Payload/MyNest.app/"
    keys = set(ipa.namelist())
    assert root + "MyNest" in keys
    assert b"NestLaunchCream" in ipa.read(root + "Assets.car")
    assert root + "PrivacyInfo.xcprivacy" in keys
    assert not any(PurePosixPath(path).name == "embedded.mobileprovision" for path in keys)
    assert not any("_CodeSignature" in PurePosixPath(path).parts for path in keys)
    info = plistlib.loads(ipa.read(root + "Info.plist"))
    assert info["UILaunchScreen"]["UIColorName"] == "NestLaunchCream"
    assert info["CFBundleIdentifier"] == "fi.vladi.mynest"
    assert info["MinimumOSVersion"] == "17.0"
    assert set(info["UIDeviceFamily"]) == {1, 2}
    assert info["NSCameraUsageDescription"] and info["NSFaceIDUsageDescription"]
    for locale in "en fi ru et sv nb da it fr es de pl lt lv nl pt cs sk hu ro bg hr sl el uk".split():
        for table in ("Localizable", "InfoPlist", "Finance", "Household", "NestAgenda", "NestCapture", "NestSecurity", "NestGuide", "NestAppearance"):
            assert root + locale + ".lproj/" + table + ".strings" in keys, (locale, table)
print("Unsigned IPA: native app, iOS 17+, iPhone/iPad, all 25 languages and privacy manifest")
