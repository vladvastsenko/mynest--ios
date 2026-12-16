# Release checklist

- [ ] Green simulator build/test, UI tests, localization/resource audits and unsigned device compile on the exact candidate revision.
- [ ] Confirm iOS deployment target and current App Store-accepted Xcode/SDK; complete [App Review Guidelines](https://developer.apple.com/app-store/review/guidelines/) audit.
- [ ] Actual signed iPhone and iPad launches, portrait/landscape, old supported iOS and current iOS, VoiceOver and enlarged type.
- [ ] Re-run physical scenarios in TESTING.md, including lock, photo/camera, Files/iCloud, backup restart and Apple Watch forwarding.
- [ ] StoreKit 2 Sandbox configured; price/currency/trial disclosures, pending/expiry/revoke/restore/manage checked. No unapproved introductory offer.
- [ ] Validate that release cannot enable a Debug entitlement, fixture data, or test advertisements. Audit any production ad SDK and consent path before enabling.
- [ ] Verify Info permission strings and Privacy Manifest against final binary and SDKs; owner completes App Store privacy data labels.
- [ ] Public support/privacy links valid, no changes to site without authorization.
- [ ] Separate owner authorization for signing infrastructure, uploading, TestFlight and publishing. No secret committed.
