# Build, sign and install

## Build and simulator

1. On a Mac, install the stable Xcode used in the workflow, open it once, install the iOS Simulator runtime, and select it via Xcode Settings or xcode-select.
2. From the repository directory, generate the project if it is not checked in: xcodegen generate.
3. Open MyNest.xcodeproj, select scheme MyNest and an iPhone or iPad simulator, then run or test. Record Xcode version and runtime.
4. Check the [GitHub Actions runs](https://github.com/vladvastsenko/mynest--ios/actions) for the exact revision. An unsigned device build or archived unsigned app is not a test of installation or signing.

## Physical iPhone/iPad

With the project in Xcode on a Mac, use **Signing & Capabilities** to select your Apple team for the app target; do not commit certificates, device IDs, profiles or passwords. The suggested bundle ID is **fi.vladi.mynest**; it must be available to your team. Connect a trusted, supported device, select it, enable Developer Mode if prompted, and run in Xcode. A personal development team can be useful for testing where the entitlement set permits it; it does not provision App Store distribution.

Verify actual launch with the device locked/unlocked, and check this team's bundle ID, signing certificate/profile, iOS version and available capabilities. Do not install an unsigned archive directly. Other signing tools are not a verified installation route until tested with the exact package and device.

Для тестовой установки через Android/Termux см. [отдельное руководство](docs/TERMUX_IPA_TESTING_RU.md).

## Sandbox and distribution

Use a StoreKit test configuration locally or Apple sandbox on-device with products configured in App Store Connect. Check purchase, restore, pending approval, expiry, and manage-subscription link. Distribution and TestFlight require separate authorization; no upload or publication in this work. Recheck [Apple's current SDK minimum](https://developer.apple.com/support/upcoming-requirements/) before submission.
