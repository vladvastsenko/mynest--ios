#!/usr/bin/env python3
"""Generate untracked opt-in XcodeGen files; does not execute XcodeGen or fetch anything."""
import argparse
import os
from pathlib import Path
import plistlib
import re

DEBUG_PUBLISHER = "ca-app-pub-3940256099942544"
ROOT = Path(__file__).resolve().parents[1]

def value(key, pattern, required=False):
    s = os.environ.get(key, "").strip()
    if not s and not required:
        return None
    if not re.fullmatch(pattern, s):
        raise SystemExit(f"Missing or malformed {key}. No files were written.")
    return s

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--mode", choices=["debug", "release"], default="debug")
    parser.add_argument("--allow-release", action="store_true", help="explicitly prepare a local release build with owner ads")
    args = parser.parse_args()
    debug = args.mode == "debug"
    if not debug and not args.allow_release:
        parser.error("release requires --allow-release after owner privacy review")
    app = value("MYNEST_ADMOB_APP_ID", r"ca-app-pub-[0-9]{16}~[0-9]{10}", True)
    banner = value("MYNEST_ADMOB_BANNER_ID", r"ca-app-pub-[0-9]{16}/[0-9]{10}")
    interstitial = value("MYNEST_ADMOB_INTERSTITIAL_ID", r"ca-app-pub-[0-9]{16}/[0-9]{10}")
    if not banner and not interstitial:
        parser.error("configure at least one ad unit")
    for identifier in filter(None, [app, banner, interstitial]):
        if identifier.startswith(DEBUG_PUBLISHER) != debug:
            parser.error("Debug accepts only Google's test publisher; Release rejects it")
    if any(not unit.startswith(app.split("~")[0]+"/") for unit in filter(None, [banner, interstitial])):
        parser.error("app and ad units must use the same publisher")
    skad_file = os.environ.get("MYNEST_SKADNETWORK_LIST")
    if not debug and not skad_file:
        parser.error("release requires the list of approved SKAdNetwork identifiers")
    networks = []
    if skad_file:
        networks = list(dict.fromkeys(Path(skad_file).read_text().split()))
        if not networks or not all(re.fullmatch(r"[a-z0-9]{10}\.skadnetwork", n) for n in networks):
            parser.error("invalid SKAdNetwork file; use whitespace-separated identifiers")
    info = plistlib.loads((ROOT / "MyNest/Info.plist").read_bytes())
    if not debug and (not info.get("MyNestSubscriptionProductIDs") or
                      not str(info.get("MyNestPrivacyPolicyURL", "")).startswith("https://")):
        parser.error("release requires owner-approved StoreKit product identifiers and HTTPS app privacy policy")
    info["GADApplicationIdentifier"] = app
    info["GADDelayAppMeasurementInit"] = True
    if banner: info["MyNestAdBannerUnitID"] = banner
    if interstitial: info["MyNestAdInterstitialUnitID"] = interstitial
    if networks: info["SKAdNetworkItems"] = [{"SKAdNetworkIdentifier": v} for v in networks]
    configuration = "Debug" if debug else "Release"
    specification = f"""# Generated locally. Never commit.
include:
  - project.yml
packages:
  GoogleMobileAds:
    url: https://github.com/googleads/swift-package-manager-google-mobile-ads.git
    exactVersion: 13.13.0
  GoogleUserMessagingPlatform:
    url: https://github.com/googleads/swift-package-manager-google-user-messaging-platform.git
    exactVersion: 3.1.0
targets:
  MyNest:
    dependencies:
      - package: GoogleMobileAds
        product: GoogleMobileAds
      - package: GoogleUserMessagingPlatform
        product: GoogleUserMessagingPlatform
    settings:
      configs:
        {configuration}:
          SWIFT_ACTIVE_COMPILATION_CONDITIONS: "$(inherited) MYNEST_ENABLE_ADS"
          INFOPLIST_FILE: MyNestAds.local.plist
"""
    (ROOT / "MyNestAds.local.plist").write_bytes(plistlib.dumps(info, sort_keys=False))
    (ROOT / "project.ads.local.yml").write_text(specification)
    print(f"Generated local {configuration}-only ads settings. Default project.yml is unchanged.")
if __name__ == "__main__":
    main()
