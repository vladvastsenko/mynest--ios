import CommonCrypto
import CryptoKit
import Foundation
import Security
import UniformTypeIdentifiers

enum NestBackupError: Error, Equatable {
    case unsupportedFormat, unsupportedVersion, invalidPassword, authenticationFailed
    case sizeLimit, cryptoUnavailable
}

enum NestBackupCodec {
    // Includes base64 overhead of the underlying snapshot if it encodes attachments.
    static let maxPayload = 256 * 1024 * 1024
    static let rounds: UInt32 = 600_000
    private static let magic = Data("MYNEST-IOS".utf8)
    private static let version: UInt8 = 1
    private static let saltSize = 16
    private static let aesGCMOverhead = 12 + 16
    private static var headerSize: Int { magic.count + 1 + saltSize }
    static var maxEnvelope: Int { maxPayload + headerSize + aesGCMOverhead }
    static let fileType = UTType(exportedAs: "fi.vladi.mynest.encrypted-backup", conformingTo: .data)

    static func seal(_ payload: Data, password: String) throws -> Data {
        guard payload.count <= maxPayload else { throw NestBackupError.sizeLimit }
        let salt = try randomBytes(count: saltSize)
        var header = magic
        header.append(version)
        header.append(salt)
        let key = try deriveKey(password, salt: salt)
        let sealed = try AES.GCM.seal(payload, using: key, authenticating: header)
        guard let combined = sealed.combined else { throw NestBackupError.cryptoUnavailable }
        header.append(combined)
        return header
    }

    static func open(_ envelope: Data, password: String) throws -> Data {
        guard envelope.count <= maxEnvelope else { throw NestBackupError.sizeLimit }
        guard envelope.count >= headerSize + aesGCMOverhead, envelope.starts(with: magic) else {
            throw NestBackupError.unsupportedFormat
        }
        let v = envelope[envelope.index(envelope.startIndex, offsetBy: magic.count)]
        guard v == version else { throw NestBackupError.unsupportedVersion }
        let header = envelope.prefix(headerSize)
        let salt = Data(header.suffix(saltSize))
        let key = try deriveKey(password, salt: salt)
        do {
            let box = try AES.GCM.SealedBox(combined: envelope.dropFirst(headerSize))
            return try AES.GCM.open(box, using: key, authenticating: header)
        } catch {
            throw NestBackupError.authenticationFailed
        }
    }

    static func readEnvelope(_ url: URL) throws -> Data {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let coordinator = NSFileCoordinator()
        var coordinationError: NSError?
        var reading: Result<Data, Error>?
        coordinator.coordinate(readingItemAt: url, options: [], error: &coordinationError) { coordinated in
            reading = Result {
                let info = try coordinated.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
                guard info.isRegularFile == true else { throw NestBackupError.unsupportedFormat }
                if let size = info.fileSize, size > maxEnvelope { throw NestBackupError.sizeLimit }
                let handle = try FileHandle(forReadingFrom: coordinated)
                defer { try? handle.close() }
                var data = Data()
                while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
                    guard chunk.count <= maxEnvelope - data.count else { throw NestBackupError.sizeLimit }
                    data.append(chunk)
                }
                return data
            }
        }
        if let coordinationError { throw coordinationError }
        guard let reading else { throw NestBackupError.unsupportedFormat }
        return try reading.get()
    }

    static func randomBytes(count: Int) throws -> Data {
        var data = Data(count: count)
        let status = data.withUnsafeMutableBytes { bytes in
            SecRandomCopyBytes(kSecRandomDefault, count, bytes.baseAddress!)
        }
        guard status == errSecSuccess else { throw NestBackupError.cryptoUnavailable }
        return data
    }

    private static func deriveKey(_ password: String, salt: Data) throws -> SymmetricKey {
        guard password.count >= 4, password.utf8.count <= 1024 else { throw NestBackupError.invalidPassword }
        var result = Data(count: 32)
        defer { result.resetBytes(in: result.startIndex..<result.endIndex) }
        let status = result.withUnsafeMutableBytes { destination in
            salt.withUnsafeBytes { saltBytes in
                password.withCString { chars in
                    CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), chars, password.utf8.count,
                        saltBytes.bindMemory(to: UInt8.self).baseAddress, salt.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), rounds,
                        destination.bindMemory(to: UInt8.self).baseAddress, 32)
                }
            }
        }
        guard status == kCCSuccess else { throw NestBackupError.cryptoUnavailable }
        return SymmetricKey(data: result)
    }
}

enum NestProtectedFiles {
    static func atomicWrite(_ data: Data, to url: URL) throws {
        try data.write(to: url, options: [.atomic, .completeFileProtection])
    }

    static func makePrivateDirectory(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: url.path)
        var protectedURL = url
        var policy = URLResourceValues()
        policy.isExcludedFromBackup = true
        try protectedURL.setResourceValues(policy)
    }
}
