# Architecture

MyNest for iOS is a native SwiftUI client for iPhone and iPad. No WebView shell, user database server, Firebase, account creation or background polling is required by the data model. Build with the stable Xcode selected by the macOS workflow; verify the app deployment target against project.yml, not the runner SDK. Initial target: iOS/iPadOS 17.

- **App and navigation**: native navigation and adaptive home, system launch screen, in-app welcome, environment-based localization and UI theme.
- **Core**: main-actor store with versioned local state, typed module boundaries, shared attachment references and atomic writes. Financial projection uses the originating record's identity rather than a title, so a change updates that entry instead of creating a duplicate. Parsed decimal values and civil dates are persisted independently of display locale.
- **Domain**: household, shopping/finances/utilities, documents/capture, calendar, commerce and security components depend on store APIs, not each other's UI.
- **Media**: bounded import into private storage, system security-scoped Files URLs, PDFKit/PhotosPicker and original-preserving local Vision. Do not copy entire large PDFs into a review screen.
- **Notifications**: UserNotifications and stable IDs scoped to the source record. No mandatory external messaging or always-running background process.
- **Security boundary**: protected private files, device-bound Keychain, optional device-owner verification; public exports are explicit and beyond the app's protections. Validate backup version, ciphertext/authentication and complete candidate state before replacing local data.
- **Commerce**: independently configured StoreKit products and verified entitlement. Keep purchase decisions away from backup and app lock. Release must never use developer overrides.

Model contracts are versioned. A future alternative persistence engine must migrate a verified copy, preserve attachment IDs and relationship integrity, and support rollback; it may not clear local data to make a migration succeed. See [parity](ANDROID_IOS_PARITY.md), [privacy](PRIVACY.md) and [testing](TESTING.md).
