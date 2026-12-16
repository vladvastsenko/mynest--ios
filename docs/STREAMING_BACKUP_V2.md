# iOS streaming archive v2 codec

Experimental, not selected by the backup menu. Version 1 archives remain readable by the current v1 reader. No Android import claim: Android's MYNESTB1 cleartext schema is different.

- Header: ASCII MYNEST-IOS-STREAM, byte 2, 16-byte random salt, 8-byte random nonce prefix.
- PBKDF2-HMAC-SHA256 with 600,000 iterations derives a 256-bit AES key. Frame nonce is the prefix plus a four-byte big-endian frame index. AES-GCM authenticates the header, index and big-endian frame length. On disk: length, ciphertext, 16-byte tag, in frame order. Maximum cleartext frame 65,536 bytes; dedicated authenticated zero-length final frame; trailing bytes rejected.
- Logical contents: manifest length as big-endian UInt32, JSON manifest with bounded opaque store metadata and its exact unique attachment map, then the files in manifest order, each followed by its SHA-256 digest. The manifest's file names may only be lowercase UUIDs with short alphanumeric extensions. Per-file limit 100 MiB, total files at most 8 GiB; metadata limit 16 MiB. Never treat authenticated producer data as structurally trusted.
- Verify may discard files while reading. Restore may stage fresh files only inside an app-private, protection-complete, excluded-from-OS-backup directory. On parse, size, authentication, checksum or cancellation failure the stage is removed.
- Before enabling in UI, validate metadata and attachment map against an exact store schema and confirmed household+revision; stage the remote provider stream, atomically publish the database and roll back new files on failure; verify provider behavior and install on iPhone/iPad. Do not lower Data Protection to run backups on the lock screen.
