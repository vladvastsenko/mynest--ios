import CryptoKit
import Foundation
import Security

enum NestLocalStoreError: Error, Equatable {
    case keyMissing, invalidKey, unreadableDatabase
}

enum NestLocalStoreCipher {
    private static let service = "fi.vladi.mynest.local"
    static let defaultAccount = "snapshot-key-v1"
    private static let header = Data("MYNEST-DB\u{0001}".utf8)

    static func seal(_ data: Data, allowKeyCreation: Bool, account: String = defaultAccount) throws -> Data {
        try seal(data, key: storedKey(create: allowKeyCreation, account: account))
    }

    static func open(_ data: Data, account: String = defaultAccount) throws -> Data {
        guard data.starts(with: header) else { throw NestLocalStoreError.unreadableDatabase }
        return try open(data, key: storedKey(create: false, account: account))
    }

    /// The caller must first remove all local state that used this key.
    static func eraseKey(account: String = defaultAccount) throws {
        try NestKeychain.remove(account: account, service: service)
    }

    private static func storedKey(create: Bool, account: String) throws -> SymmetricKey {
        if let raw = try NestKeychain.secret(account: account, service: service) {
            guard raw.count == 32 else { throw NestLocalStoreError.invalidKey }
            return SymmetricKey(data: raw)
        }
        guard create else { throw NestLocalStoreError.keyMissing }
        // Add-only avoids overwriting a key if another caller just created it.
        var raw = try NestBackupCodec.randomBytes(count: 32)
        defer { raw.resetBytes(in: raw.startIndex..<raw.endIndex) }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: account, kSecAttrService as String: service,
            kSecAttrSynchronizable as String: false,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
            kSecValueData as String: raw
        ]
        let status = SecItemAdd(query as CFDictionary, nil)
        if status == errSecDuplicateItem { return try storedKey(create: false, account: account) }
        guard status == errSecSuccess else { throw NestKeychain.Failure(status: status) }
        return SymmetricKey(data: raw)
    }

    static func seal(_ data: Data, key: SymmetricKey) throws -> Data {
        let encrypted = try AES.GCM.seal(data, using: key, authenticating: header)
        guard let combined = encrypted.combined else { throw NestLocalStoreError.unreadableDatabase }
        return header + combined
    }

    static func open(_ data: Data, key: SymmetricKey) throws -> Data {
        guard data.starts(with: header) else { throw NestLocalStoreError.unreadableDatabase }
        do {
            let box = try AES.GCM.SealedBox(combined: data.dropFirst(header.count))
            return try AES.GCM.open(box, using: key, authenticating: header)
        } catch { throw NestLocalStoreError.unreadableDatabase }
    }
}
