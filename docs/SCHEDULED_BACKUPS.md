# Scheduled backups on iOS

The Android reference (72414bac) uses Android WorkManager, a 1- or 7-day cadence, real Play Premium, and explicit Files-tree permission. It makes a series of separate encrypted backups for all households. This iOS implementation intentionally requires selecting one named household when configuring a schedule; it never consults the active household when choosing what to copy. To back up additional households use manual backup, or deliberately change the schedule. It does not silently export another household.

## Current implementation

1. Open Settings → Scheduled encrypted backups. A verified StoreKit Premium entitlement (including its valid verified offline lease, if available) is required. Debug Premium cannot authorize these operations.
2. Select a named household, daily or weekly cadence, enter and confirm the archive password, and choose a folder in Files. The password and security-scoped bookmark are stored together in a non-synchronizing, unlocked-only, device-bound Keychain item. Keep the password in a separate trusted place for recovery.
3. A due export is attempted at foreground launch/return or after verified Premium becomes available. The first due time is one configured interval later and subsequent due times are measured from a successful copy. Run backup now creates an immediate copy. There is no background iOS promise, calendar notification, or custom timer.
4. The active household is not switched. Independent files use a random suffix and are opened with exclusive creation (no overwrite). The delivered ciphertext is reopened, compared byte-for-byte, and decrypted/authenticated against the selected household's original snapshot before recording the copy as successful.
5. The app attempts to remove a failed or revoked in-flight output that it created, without touching previous copies. A provider can revoke permission or fail during cleanup; the app cannot promise deletion in a folder it can no longer access. Check that folder before using a partially completed copy.
6. Stop removes the bookmark and password from this installation. Previously created copies remain where you chose to save them. Erase MyNest data removes the schedule credential too; it does not delete externally saved files.

## Platform differences and device verification

- Foreground catch-up is used on purpose. The active iOS app database and Keychain are unavailable while the device is locked, and Apple does not promise a BGProcessing start time. A future BGProcessing integration must register early with the required Info.plist identifier/background mode, use OS expiry cancellation, honor those existing Data Protection classes, and defer safely when files cannot be opened. Do not weaken them to make a task appear to run.
- Recheck actual folder access after app termination/relaunch with local Files and iCloud Drive. Older provider/bookmark versions can require choosing the folder again; stale permissions fail closed. Selected folders are not synchronized by MyNest.
- The current native encrypted archive encodes a maximum 256 MiB payload including serialized attachment overhead; this does not increase the v1 backup size cap. Android framed .mynest files are not directly interchangeable.
- On a disposable test device, test target A while B remains active, revoke access during creation, lose Premium, create a filename collision, test wrong-password restore and never delete originals. The included automated fixtures test file writer/collision/reopened verification; they do not prove iCloud bookmark persistence, actual StoreKit purchase, or OS background delivery.
