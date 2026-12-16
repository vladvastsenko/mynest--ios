# Verification

Record the **commit**, workflow run URL, Xcode/SDK, test devices and actual outcome. Keep build, simulator, unsigned device compilation, macOS signing, physical installation and App Store sandbox outcomes separate.

| Area | Automated acceptance | Physical verification |
|---|---|---|
| First run/home | Language choice persists; later greeting; navigation; no blank destination. | Portrait, landscape, large type, iPhone and iPad; dark/light and launch after termination. |
| Store | Create/edit/reopen and delete; household isolation; linked expense stable after editing and disabling; failed import leaves prior state intact. | Suspend/hard kill/reboot during normal work; update over previous signed build. |
| Money and utilities | Locale decimal, precision, month anchor across February, distinct currencies, kept source identity, atomic payment and next due; chronological meter tests. | Real receipts with decimal commas/dots and different tax/discount formats. |
| Documents | PDF/image import and invalid files, streamed size cap, safe storage and viewer. | Files provider and iCloud, 100 MiB threshold, long PDF paging/zoom, share. |
| Receipts and barcodes | Parsing, correction, stable receipt identity where implemented; no duplication after repeat save. | Camera permission denied and allowed, low light, scanner, gallery and original JPEG/PDF. |
| Notifications | Update/delete/recreate stable requests, private preview, restore reschedule, time zone and repeating cases. | Denied/allowed notifications, lock state with Apple Watch paired and appropriate mirroring; no claim that watch delivery is guaranteed. |
| Backup/lock | Key derivation/cipher round trip, bad password/tamper rejection, failed recovery rollback, restore to intended household. | Face ID/Touch ID/system credential and unavailable biometrics, app switcher protection, Files/iCloud, reinstall then restore. |
| Commerce | Verified/QA state isolation, product missing, expiry and offline lease tests without live purchase. | Sandbox purchase/pending/cancel/revoke/restore/manage, offline cache expiry, release without developer override. |

A test fixture exercising the correct helper is not a UI or installation test. On failure retain raw CI logs and, when safe, artificial screenshots or test results only; never upload user records.
