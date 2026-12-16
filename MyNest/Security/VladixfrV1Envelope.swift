import CommonCrypto
import CryptoKit
import Darwin
import Foundation

/// A conformance verifier for the encrypted outer VLADIXFR v1 envelope only.
/// A matching signature does not establish a valid app manifest, target schema,
/// compatible records, or permission to import. No decrypted content is returned.
enum VladixfrV1Envelope {
    struct Verification: Equatable, Sendable {
        let bodyBytes: UInt64
        let sha256: String
    }

    enum Failure: Error, Equatable {
        case inputUnavailable, unauthorizedSize, unsupportedHeader, invalidPassword
        case authenticationFailed, invalidFraming, cryptographyUnavailable
    }

    static let maxBody: UInt64 = 8 * 1024 * 1024 * 1024
    static let blockSize: UInt64 = 65536
    private static let terminalSize: UInt64 = 40
    private static let headerSize: UInt64 = 32
    private static let overhead: UInt64 = 5 + 16
    private static let minWire = headerSize + (1 + overhead) + (terminalSize + overhead)
    private static let signature = Data("VLADIXFR".utf8)
    private static let noncePrefix = Data("XFR1".utf8)
    private static let iter: UInt32 = 600_000

    /// A future caller must obtain and protect an app-private staging copy before
    /// invoking this verifier. It must not pass a live or previously edited file.
    /// No filesystem output and no side effects on the source file.
    static func verify(privateFile: URL, password: String, maximumBody: UInt64 = maxBody) throws -> Verification {
        guard privateFile.isFileURL, (1...maxBody).contains(maximumBody) else {
            throw Failure.unauthorizedSize
        }
        try Task.checkCancellation()
        let fd = Darwin.open(privateFile.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { throw Failure.inputUnavailable }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var original = stat()
        guard Darwin.fstat(fd, &original) == 0,
              (original.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG),
              original.st_size >= 0 else { throw Failure.inputUnavailable }
        let wireBytes = UInt64(original.st_size)
        let maxFrames = (maximumBody + blockSize - 1) / blockSize
        let maxWire = headerSize + maximumBody + (maxFrames + 1) * overhead + terminalSize
        // Check the physical bound before deriving the password key or allocating frame storage.
        guard (minWire...maxWire).contains(wireBytes) else { throw Failure.unauthorizedSize }
        var remaining = wireBytes
        let header = try readExactly(handle, size: headerSize, remaining: &remaining)
        guard header.prefix(8) == signature, header[8] == 1, header[9] == 1, header[10] == 1,
              header[11] == 0, unsigned(header[12..<16]) == UInt64(iter) else {
            throw Failure.unsupportedHeader
        }
        let key = try deriveKey(password, salt: Data(header[16..<32]))
        var aggregate = SHA256()
        var indexed: UInt64 = 0
        var bodyBytes: UInt64 = 0
        var shortData = false

        while remaining != 0 {
            try Task.checkCancellation()
            let frame = try readExactly(handle, size: 5, remaining: &remaining)
            let kind = frame[0], count = unsigned(frame.dropFirst())
            switch kind {
            case 0:
                guard !shortData, indexed < maxFrames, (1...blockSize).contains(count) else {
                    throw Failure.invalidFraming
                }
                guard count <= maximumBody - bodyBytes else { throw Failure.unauthorizedSize }
            case 1:
                guard count == terminalSize, indexed > 0 else { throw Failure.invalidFraming }
            default:
                throw Failure.invalidFraming
            }
            guard count + 16 <= remaining else { throw Failure.invalidFraming }
            let ciphertext = try readExactly(handle, size: count + 16, remaining: &remaining)
            let index = bytes(indexed)
            let clear: Data
            do {
                let box = try AES.GCM.SealedBox(combined: noncePrefix + index + ciphertext)
                clear = try AES.GCM.open(box, using: key, authenticating: header + index + frame)
            } catch {
                throw Failure.authenticationFailed
            }
            if kind == 1 {
                let hash = Data(aggregate.finalize())
                let expected = bytes(bodyBytes) + hash
                guard clear.elementsEqual(expected), remaining == 0,
                      (try handle.read(upToCount: 1) ?? Data()).isEmpty else {
                    throw Failure.invalidFraming
                }
                var latest = stat(), path = stat()
                guard Darwin.fstat(fd, &latest) == 0,
                      Darwin.lstat(privateFile.path, &path) == 0,
                      sameVersion(original, latest), sameVersion(latest, path) else {
                    throw Failure.inputUnavailable
                }
                try Task.checkCancellation()
                return .init(bodyBytes: bodyBytes, sha256: hash.map { String(format: "%02x", $0) }.joined())
            }
            aggregate.update(data: clear)
            bodyBytes += count
            indexed += 1
            shortData = count != blockSize
        }
        throw Failure.invalidFraming
    }

    private static func deriveKey(_ password: String, salt: Data) throws -> SymmetricKey {
        var utf8 = Data(password.precomposedStringWithCanonicalMapping.utf8)
        defer { utf8.resetBytes(in: utf8.startIndex..<utf8.endIndex) }
        guard !utf8.isEmpty, utf8.count <= 1024, !utf8.contains(0) else { throw Failure.invalidPassword }
        var output = Data(count: 32)
        defer { output.resetBytes(in: output.startIndex..<output.endIndex) }
        let status = output.withUnsafeMutableBytes { destination in
            salt.withUnsafeBytes { saltPtr in
                utf8.withUnsafeBytes { chars in
                    CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), chars.bindMemory(to: CChar.self).baseAddress, utf8.count,
                        saltPtr.bindMemory(to: UInt8.self).baseAddress, salt.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), iter,
                        destination.bindMemory(to: UInt8.self).baseAddress, 32)
                }
            }
        }
        guard status == kCCSuccess else { throw Failure.cryptographyUnavailable }
        return SymmetricKey(data: output)
    }

    private static func readExactly(_ handle: FileHandle, size: UInt64, remaining: inout UInt64) throws -> Data {
        guard size <= remaining, size <= blockSize + 16 else { throw Failure.invalidFraming }
        var value = Data()
        let count = Int(size)
        while value.count < count {
            try Task.checkCancellation()
            guard let part = try handle.read(upToCount: count - value.count), !part.isEmpty else {
                throw Failure.invalidFraming
            }
            value.append(part)
        }
        remaining -= size
        return value
    }

    private static func unsigned<Bytes: Collection>(_ octets: Bytes) -> UInt64 where Bytes.Element == UInt8 {
        octets.reduce(0) { ($0 << 8) | UInt64($1) }
    }

    private static func bytes(_ number: UInt64) -> Data {
        var big = number.bigEndian
        return withUnsafeBytes(of: &big) { Data($0) }
    }

    private static func sameVersion(_ a: stat, _ b: stat) -> Bool {
        a.st_dev == b.st_dev && a.st_ino == b.st_ino && a.st_size == b.st_size &&
        a.st_mtimespec.tv_sec == b.st_mtimespec.tv_sec && a.st_mtimespec.tv_nsec == b.st_mtimespec.tv_nsec &&
        a.st_ctimespec.tv_sec == b.st_ctimespec.tv_sec && a.st_ctimespec.tv_nsec == b.st_ctimespec.tv_nsec
    }
}
