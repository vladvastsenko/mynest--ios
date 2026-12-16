# MyNest iOS privacy design

MyNest does not require an app account. Home records and documents are designed to stay in the application container, and OCR runs on-device using Apple Vision. Users explicitly pick or share files via system interfaces. A selected Files folder can be in iCloud Drive or another provider; the destination may retain its own copies.

- Optional app lock uses device-owner authentication. The app does not set or receive a Face ID template, fingerprint or device passcode.
- The app stores no bank cards or payment credentials. StoreKit handles purchases; subscription verification is separate from application records.
- Do not pass names, locations of property, medicines, receipts or financial data to advertising or analytics. Any optional advertising path must be audited for real SDK network data, consent and platform tracking requirements before release.
- User-chosen exports (such as CSV or shared originals) may be unencrypted. Portable backup is encrypted and password-protected. Deleting the local app data does not delete copies already shared or cancel a subscription.
- Use app-specific privacy permission prompts for camera, photo reading when appropriate, notifications and Face ID. The Privacy Manifest must reflect the actual compiled first- and third-party APIs and any data collection; this document is not a substitute for the App Store declarations.

Production privacy copy and actual store disclosures are release items. See [Apple user privacy](https://developer.apple.com/support/user-privacy-and-data-use/) and [required reason APIs](https://developer.apple.com/documentation/bundleresources/describing-use-of-required-reason-api). No edits to vladi.fi are part of the iOS development task.

The [Apple required-reason manifest](https://developer.apple.com/documentation/BundleResources/describing-use-of-required-reason-api) declares elapsed-time checks for the local StoreKit entitlement (35F9.1), file metadata in the app container and of user-selected imports (C617.1 and 3B52.1), and app-local preferences (CA92.1). Uptime and file metadata are not transmitted by MyNest.

Opt-in scheduled backups keep the selected household UUID, folder bookmark and backup password in an unlocked-only, device-bound, non-synchronizing Keychain item. They do not include that item in portable backups. Only password-encrypted output is written to the selected Files folder. Turning off scheduling removes the credential but does not delete already exported copies. See [scheduled backups](docs/SCHEDULED_BACKUPS.md).
