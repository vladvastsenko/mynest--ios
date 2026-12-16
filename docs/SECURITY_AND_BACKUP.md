# MyNest iOS security and portable backup

## Threat model

MyNest stores records locally. Core file protection is iOS Data Protection (`NSFileProtectionComplete`); primary storage must be outside Files sharing and excluded from automatic backup. The primary snapshot uses the authenticated AES-256-GCM local storage codec with a Keychain-held, unlocked-only, device-bound key. This is not SQLCipher; media attachments use platform Data Protection rather than an application-level media vault. Device passcode configuration and locked-device behavior must be checked on physical hardware. Never create a replacement Keychain key when opening or rewriting a pre-existing store; a missing or inaccessible key is a fail-closed read error. A portable backup does not depend on a Keychain secret. The optional app lock prompts LocalAuthentication for Face ID, Touch ID or the device passcode, not an app PIN. A non-interactive opaque UIKit cover is placed over the scene’s application windows at scene deactivation/backgrounding, above sheets as well as navigation content. On a locked resume that cover remains until protected SwiftUI content has been unmounted and UIKit reports no app presentations. Saved records are retained; unsaved drafts may be discarded when their editors close. Sensitive UI is also obscured in the SwiftUI root while a scene is inactive/backgrounded and re-authentication is required after backgrounding while the app lock is enabled. This does not block voluntary screenshots while the app is in use.

## Portable format V1

Binary fields, in order:

1. ASCII `MYNEST-IOS`, exactly 10 bytes.
2. Version byte `0x01`.
3. Sixteen random salt bytes.
4. CryptoKit AES-256-GCM combined representation (12-byte random nonce, ciphertext, 16-byte tag).

Use PBKDF2-HMAC-SHA256 with 600,000 iterations and a 32-byte derived key, password bytes encoded as UTF-8 exactly as entered. Authenticate the entire header (items 1–3) as AEAD associated data. No archive data may be applied unless authentication succeeds and the snapshot passes store-level schema, identifier and relationship checks. Restore replaces records in the selected household and applies portable settings; it does not merge or alter other households. Confirmation captures the selected household ID and revision. Any subsequent record edit, settings change, household switch or local erase invalidates that confirmation before replacement, so restart restore after such a change. Verification authenticates and validates a backup without writing records or requiring a destination. A structurally valid archive can still be rejected during restore if its record IDs already belong to another household on the device. The separate Verify action authenticates and validates an archive without replacing records or files. No password is persisted or placed in logs, and no plaintext backup is written to Files. The current bounded, in-memory codec permits 256 MiB of snapshot payload (including serialized attachment overhead); it does not yet support arbitrarily large household archives. Tighter limits may be appropriate for low-memory hardware after measurement.

Suggested filename extension: `.mynestios`; exported UTType `fi.vladi.mynest.encrypted-backup` should declare it in Info.plist, conforming to `public.data`. Use the native Files picker for export/import; choosing iCloud Drive is optional and user-directed.

## Android migration status

Examined Android source at `72414bac2015b8c8240a01ee4655567a4872fbe5`. Android's `.mynest` authenticates a sequence of 64 KiB AES-GCM frames with a mandatory terminal tag and uses backup schema versions 11–16 carried in a SQL data/settings payload. Its PBKDF2 algorithm is shared, but framing and payload are not. Direct restore of Android exports is not supported by this iOS codec. The separate offline [migration inventory tool](ANDROID_MIGRATION_FORMAT.md) authenticates supported Android archives and inspects schema inventory; it does not make an Android archive restorable in iOS. A compatible future bridge must use an authenticated Android reader, an explicit allowlisted mapping per Android schema, validated attachment/media digests and remapped UUID links, then stage and atomically apply the converted snapshot only on success. Keep originals unchanged; test against synthetic source archives from each supported Android schema. Do not copy subscriptions/receipts, biometrics lock state, consent, keys or QA entitlements in portable copies. Here “subscriptions/receipts” refers to StoreKit/Play billing, not the user-entered subscription or purchase records.

## Device checks before calling this released

- Create an encrypted backup in Files, save to local and iCloud locations, reinstall, then restore entries, relationships, attachments and settings into a disposable dataset.
- Interrupt restore and try wrong passwords, corrupted file, changed header/version, oversized payload, full storage and app force-quit. Confirm no existing data was lost and no plaintext archive remains.
- Check Face ID, Touch ID where available, passcode fallback, cancel/retry and no passcode case. Verify app switcher redaction, app lock after background/relaunch and device-file protection on locked hardware.
- Check app data remains unavailable to ordinary Files browsing, Keychain entries do not sync, and device-specific keys do not appear in test exports.
- Reconcile local notifications only after a successful data commit. Test platform notification delivery on iPhone/Apple Watch separately.
