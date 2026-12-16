# VLADIXFR v1: encrypted transfer between Android and iOS

**Candidate wire standard, not app support.** The container transports a snapshot of one product; it is not a workspace, sync service, cross-product import, native backup, or Google Drive API. Use extension `.vladi-transfer`, MIME `application/octet-stream` and a neutral suggested name `Transfer.vladi-transfer`. No app installs or existing backups are changed. Android uses its system file picker and iOS uses Files; a user may select a local or cloud provider or share the encrypted file. No account, server, hardware key, or network is required to decode.

## Outer bytes (normative)

All integer fields below are unsigned big-endian. Reject arithmetic overflow, trailing content, unknown choices, unsupported versions and structurally impossible lengths before allocation or expensive processing. The 32-byte header is:

| Offset | Bytes | Value |
|---:|---:|---|
| 0 | 8 | ASCII VLADIXFR |
| 8 | 1 | major version 1 |
| 9 | 1 | PBKDF2-HMAC-SHA-256 = 1 |
| 10 | 1 | AES-256-GCM = 1 |
| 11 | 1 | flags = 0 |
| 12 | 4 | iterations = 600000 (fixed in v1) |
| 16 | 16 | independent, random salt from OS CSPRNG; fresh for every export |

Normalize password with Unicode NFC, encode UTF-8 without BOM, no trimming or case changes. Reject empty, malformed Unicode, embedded U+0000 or more than 1024 encoded bytes. The product export UI MUST reject trivial passphrases: require at least 12 Unicode scalar values after NFC, reject numeric-only input and common-password blocklist matches, recommend a unique multiword or randomly generated passphrase, and require confirmation. Import retains the exact wire acceptance rule above (including synthetic conformance input); do not apply today's export-strength policy to an existing encrypted transfer. Use PBKDF2-HMAC-SHA-256(salt, 600000, dkLen=32) over those exact bytes. Production must not accept caller-controlled salts or reuse a salt/key for a second export. Do not retain passwords or plaintext data in provider-visible paths. Authenticated encryption does not protect a weak password against offline guesses.

Every frame consists of an unencrypted 5-byte frame header (1-byte type, 4-byte plaintext length), followed by AES-256-GCM ciphertext of that length and a 16-byte GCM tag. Frame index starts at 0 and increases by exactly one; it is implicit, not separately written. For frame index i, nonce = ASCII XFR1 (4 bytes) concatenated with u64(i); associated data = exact outer header (32 bytes) || u64(i) || exact frame header (5 bytes). Never reuse a derived key across exports. Type 0 holds 1–65536 bytes; all but the last type-0 frame must be 65536 bytes. Type 1 occurs exactly once and has exactly 40 plaintext bytes: u64(total length of type-0 plaintexts) || SHA-256(concatenated type-0 plaintexts). A valid stream has at least one type-0 frame and EOF immediately after the terminator tag. Reject short, removed, duplicated, reordered, appended or unauthenticated frames; never apply authenticated prefixes of an invalid stream.

Cap plaintext body at 8 GiB, frame count at 131073 (131072 data plus final), manifest at 1 MiB, entries at 10000 and individual attachments at 100 MiB. The wire cap is 8 GiB plus 32 bytes header, 131073×21 bytes frame overhead, and 40 bytes terminator payload. Implementations may temporarily declare smaller limits but must never partly import a larger archive or advertise support beyond tested storage and memory limits. Verify arithmetic and free disk space, avoid allocating by untrusted lengths and process one bounded frame at a time. Never use ZIP paths, path separators, symlinks, archive-driven decompression or recursively nested transfers. Report unsupported type/version distinctly from wrong password/corruption without exposing any decrypted metadata before complete authentication.

## Inner bytes and product registry (normative)

Concatenate type-0 plaintexts. Body = u32(manifest UTF-8 length) || strict UTF-8 JSON manifest || entry bodies in the manifest's exact array order, no inter-entry padding or trailing data. Manifest has precisely these keys in v1; order inside JSON objects is not material, duplicate keys and unknown keys are invalid. No UTF-8 BOM, non-finite numbers, float sizes, or implicit coercions. V1 UTC timestamp form is YYYY-MM-DDTHH:MM:SSZ; appSchema is a positive u32. Sizes are integer bytes, digests lowercase 64 hex characters. Manifest example:

```json
{"app":"mynest","appSchema":1,"createdUTC":"2026-01-01T00:00:00Z","entries":[{"id":"records","role":"records","size":2,"sha256":"44136fa355b3678a1146ad16f7e8649e94fb4fc21fe77e8310c060f61caaff8a"}]}
```

Entries contain exactly id, role, size and sha256. IDs are unique ASCII matching [a-z0-9][a-z0-9_-]{0,63}; they are logical references, **not paths**. Require exactly one records entry with id records. Attachment entries use role attachment and a distinct ID; zero-byte attachment bodies are invalid. Sort entries strictly by ASCII id; wire entry sequence follows the array. Verify SHA-256 for each exact body, require cumulative lengths to exhaust the authenticated body, reject unknown roles, and resolve referenced IDs by mapping them to locally allocated safe file names. Manifest, app identity/schema, names (stored only in product records), IDs, timestamps and file hashes are encrypted. The public header, frame sizes/count and visible provider metadata still disclose format and approximate size; do not encode app, household or person in file names.

Use canonical app IDs independent of platform suffixes: mynest, tarkastus.cloud, tarkastus.pro, tarkastus.site, renovateit, makeit. RenovateIt and MakeIt IDs reserve namespace only and do not imply any iOS app, codec or migration support. IDs other than MyNest are reserved in this candidate; no product codec is frozen by this transport. Each product MUST publish and implement its own bilateral appSchema mapping before enabling the user-facing switch, with required property/type/enum/relationship/reference/attachment semantics and explicit migration/unsupported decisions. Never dump SQLite, Realm, Room, platform-specific archives or implementation-native storage. Do not migrate passwords, encrypted key material, schedule/destination credentials, biometrics, StoreKit/Play entitlements, consent, notification permissions, analytics identifiers or provider tokens. The matching product may translate known older app schemas explicitly; reject future app schemas until a bilateral mapper is released. No implicit Pro↔Cloud/Site/MyNest mapping.

## Safe import/export and compatibility

Open in private protection-enabled staging. Hold all decoded records/files private behind complete authentication, manifest validation, destination/app validation and authenticated schema/attachment/relationship checks. Show confirmable source summary only then; capture intended destination and revision at confirmation, fail if altered, commit via recoverable transaction without touching original input or existing files on failure. Review existing settings/IDs and choose documented replace/import rules per app, never silently merge. If network/provider fails, use uniquely named exports, do not overwrite, re-open and verify actual output, remove only one's own partial output when possible, and report provider cleanup limitations. Staging expires on cancel/failed/abandoned imports. No secret logging or automatic data disclosure. Adopt app-specific Free/Premium decisions explicitly rather than smuggling them into the container; authenticated bytes alone do not authorize a restore.

Existing .mynest (Android), .mynestios (iOS), native Tarkastus ZIP/local backups, shared PDFs and Drive selectors remain independent formats and workflows. Detect by exact magic, never infer by extension or silently convert. This standard does not make old archives compatible. If a separate authenticated legacy bridge is built, it must explicitly map validated old payloads and publish tested schema ranges. Transport V1 advances independently of appSchema; reject unknown transport versions/flags/algorithms before KDF. No auto fallback to unauthenticated formats.

## References

- [RFC 8018: PBKDF2](https://www.rfc-editor.org/rfc/rfc8018#section-5.2)
- [NIST SP 800-38D: AES-GCM](https://csrc.nist.gov/pubs/sp/800/38/d/final)

## Conformance

Sibling synthetic generators exercise UTF-8 NFC password, short/last partial and multi-frame payloads, Java→Python and Python→Java authenticated decode, wrong passphrase/header/ciphertext, removal or reordering, truncated final and trailing bytes. Deterministic salts exist solely in fixture code; never copy them to production. The fixture records JSON is synthetic schema test data, not a released MyNest product schema. Java/Python establish only independently implemented envelope interoperability over synthetic bodies; no production Swift/Kotlin app migration has been tested. Following these vectors does not prove app data parity, signed device import/export, cloud persistence or production security review.
