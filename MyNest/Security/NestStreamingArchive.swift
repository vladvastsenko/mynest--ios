import CommonCrypto
import CryptoKit
import Foundation

/// Experimental file codec. The public backup screen remains on v1 until verified store integration.
enum NestStreamingArchive {
    struct Source {
        let name: String
        let file: URL
        let bytes: UInt64
    }

    struct Verified {
        let metadata: Data
        let files: [String: URL]
        let folder: URL?
        var ownsStagingFiles: Bool { folder != nil }
    }

    private struct Entry: Codable {
        let name: String
        let bytes: UInt64
    }

    private struct Manifest: Codable {
        let metadata: Data
        let files: [Entry]
    }

    private static let magic = Data("MYNEST-IOS-STREAM".utf8)
    private static let version: UInt8 = 2
    private static let frameSize = 64 * 1024
    private static let maxFiles = 20_000
    private static let maxMetadata = 16 * 1024 * 1024
    private static let maxManifest = 24 * 1024 * 1024
    private static let maxFile: UInt64 = 100 * 1024 * 1024
    private static let maxTotal = 8 * UInt64(1024 * 1024 * 1024)
    private static let maxFrames: UInt32 = 132_000

    static func write(metadata: Data, sources: [Source], password: String, to url: URL) throws {
        let entries = sources.map { Entry(name: $0.name, bytes: $0.bytes) }
        try validate(entries, metadataBytes: metadata.count)
        let manifest = try JSONEncoder().encode(Manifest(metadata: metadata, files: entries))
        guard manifest.count <= maxManifest else { throw NestBackupError.sizeLimit }
        let salt = try NestBackupCodec.randomBytes(count: 16)
        let prefix = try NestBackupCodec.randomBytes(count: 8)
        let header = magic + Data([version]) + salt + prefix
        let key = try derive(password, salt: salt)
        let manager = FileManager.default
        guard !manager.fileExists(atPath: url.path),
              manager.createFile(atPath: url.path, contents: nil, attributes: [.protectionKey: FileProtectionType.complete])
        else { throw NestBackupError.unsupportedFormat }
        do {
            let output = try FileHandle(forWritingTo: url)
            defer { try? output.close() }
            try output.write(contentsOf: header)
            var counter: UInt32 = 0
            var buffer = Data()
            func frame(_ plaintext: Data) throws {
                try Task.checkCancellation()
                guard counter < maxFrames else { throw NestBackupError.sizeLimit }
                let length = bigEndian(UInt32(plaintext.count))
                let id = bigEndian(counter)
                let box = try AES.GCM.seal(plaintext, using: key, nonce: AES.GCM.Nonce(data: prefix + id),
                                           authenticating: header + id + length)
                try output.write(contentsOf: length)
                try output.write(contentsOf: box.ciphertext)
                try output.write(contentsOf: box.tag)
                counter += 1
            }
            func emit(_ data: Data) throws {
                var cursor = data.startIndex
                while cursor < data.endIndex {
                    let end = min(cursor + frameSize - buffer.count, data.endIndex)
                    buffer.append(contentsOf: data[cursor..<end])
                    cursor = end
                    if buffer.count == frameSize { try frame(buffer); buffer.removeAll(keepingCapacity: true) }
                }
            }
            try emit(bigEndian(UInt32(manifest.count)))
            try emit(manifest)
            for source in sources {
                let info = try source.file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                guard info.isRegularFile == true, info.isSymbolicLink != true else { throw NestBackupError.unsupportedFormat }
                let reader = try FileHandle(forReadingFrom: source.file)
                defer { try? reader.close() }
                var checksum = SHA256()
                var remaining = source.bytes
                while remaining > 0 {
                    let content = try readExactly(min(Int(remaining), frameSize), from: reader)
                    checksum.update(data: content)
                    try emit(content)
                    remaining -= UInt64(content.count)
                }
                guard try reader.read(upToCount: 1)?.isEmpty ?? true else { throw NestBackupError.unsupportedFormat }
                try emit(Data(checksum.finalize()))
            }
            if !buffer.isEmpty { try frame(buffer) }
            try frame(Data()) // Mandatory authenticated terminal marker.
            try output.synchronize()
        } catch {
            try? manager.removeItem(at: url)
            throw error
        }
    }

    /// Verify without retaining attachments; pass a trusted app-owned base directory to stage them.
    static func read(from url: URL, password: String, stagingBase: URL? = nil) throws -> Verified {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        var error: NSError?
        var result: Result<Verified, Error>?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &error) { selected in
            result = Result { try readCoordinated(selected, password: password, stagingBase: stagingBase) }
        }
        if let error { throw error }
        guard let result else { throw NestBackupError.unsupportedFormat }
        return try result.get()
    }

    private static func readCoordinated(_ url: URL, password: String, stagingBase: URL?) throws -> Verified {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true else { throw NestBackupError.unsupportedFormat }
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        let header = try readExactly(magic.count + 25, from: input)
        guard header.starts(with: magic) else { throw NestBackupError.unsupportedFormat }
        guard header[magic.count] == version else { throw NestBackupError.unsupportedVersion }
        let key = try derive(password, salt: Data(header[(magic.count + 1)..<(magic.count + 17)]))
        let prefix = Data(header.suffix(8))
        var counter: UInt32 = 0
        var buffer = Data()
        var position = 0
        var terminal = false
        func nextFrame() throws {
            try Task.checkCancellation()
            guard !terminal, counter < maxFrames else { throw NestBackupError.authenticationFailed }
            let lengthData = try readExactly(4, from: input)
            let size = Int(decodeUInt32(lengthData))
            guard size <= frameSize else { throw NestBackupError.sizeLimit }
            let ciphertext = try readExactly(size, from: input)
            let tag = try readExactly(16, from: input)
            let id = bigEndian(counter)
            let nonce = try AES.GCM.Nonce(data: prefix + id)
            let box = try AES.GCM.SealedBox(nonce: nonce, ciphertext: ciphertext, tag: tag)
            do { buffer = try AES.GCM.open(box, using: key, authenticating: header + id + lengthData) }
            catch { throw NestBackupError.authenticationFailed }
            counter += 1
            position = 0
            if size == 0 { terminal = true }
        }
        func logical(_ count: Int) throws -> Data {
            var clear = Data()
            while clear.count < count {
                if position == buffer.count { try nextFrame() }
                guard !terminal else { throw NestBackupError.authenticationFailed }
                let end = min(position + count - clear.count, buffer.count)
                clear.append(contentsOf: buffer[position..<end])
                position = end
            }
            return clear
        }
        let manifestLength = Int(decodeUInt32(try logical(4)))
        guard (1...maxManifest).contains(manifestLength) else { throw NestBackupError.sizeLimit }
        let manifest = try JSONDecoder().decode(Manifest.self, from: logical(manifestLength))
        try validate(manifest.files, metadataBytes: manifest.metadata.count)
        let manager = FileManager.default
        let folder = stagingBase?.appending(path: UUID().uuidString.lowercased(), directoryHint: .isDirectory)
        var files: [String: URL] = [:]
        do {
            if let folder { try NestProtectedFiles.makePrivateDirectory(folder) }
            for entry in manifest.files {
                var output: FileHandle?
                if let folder {
                    let file = folder.appending(path: entry.name)
                    guard manager.createFile(atPath: file.path, contents: nil, attributes: [.protectionKey: FileProtectionType.complete])
                    else { throw NestBackupError.unsupportedFormat }
                    output = try FileHandle(forWritingTo: file)
                    files[entry.name] = file
                }
                defer { try? output?.close() }
                var checksum = SHA256()
                var remaining = entry.bytes
                while remaining > 0 {
                    let content = try logical(min(Int(remaining), frameSize))
                    checksum.update(data: content)
                    try output?.write(contentsOf: content)
                    remaining -= UInt64(content.count)
                }
                guard try logical(32) == Data(checksum.finalize()) else { throw NestBackupError.authenticationFailed }
                try output?.synchronize()
            }
            guard position == buffer.count else { throw NestBackupError.authenticationFailed }
            try nextFrame()
            guard terminal, try input.read(upToCount: 1)?.isEmpty ?? true else { throw NestBackupError.authenticationFailed }
            return Verified(metadata: manifest.metadata, files: files, folder: folder)
        } catch {
            if let folder { try? manager.removeItem(at: folder) }
            throw error
        }
    }

    private static func validate(_ entries: [Entry], metadataBytes: Int) throws {
        guard metadataBytes > 0, metadataBytes <= maxMetadata, entries.count <= maxFiles,
              Set(entries.map(\.name)).count == entries.count else { throw NestBackupError.sizeLimit }
        var total: UInt64 = 0
        for entry in entries {
            let parts = entry.name.split(separator: ".", omittingEmptySubsequences: false)
            guard parts.count == 2, parts[0].count == 36, UUID(uuidString: String(parts[0])) != nil,
                  entry.name == entry.name.lowercased(),
                  parts[1].range(of: #"^[a-z0-9]{1,14}$"#, options: .regularExpression) != nil,
                  (1...maxFile).contains(entry.bytes) else { throw NestBackupError.unsupportedFormat }
            total += entry.bytes
            guard total <= maxTotal else { throw NestBackupError.sizeLimit }
        }
    }

    private static func readExactly(_ count: Int, from handle: FileHandle) throws -> Data {
        var result = Data()
        while result.count < count {
            guard let next = try handle.read(upToCount: count - result.count), !next.isEmpty
            else { throw NestBackupError.authenticationFailed }
            result.append(next)
        }
        return result
    }

    private static func bigEndian(_ number: UInt32) -> Data {
        var value = number.bigEndian
        return Swift.withUnsafeBytes(of: &value) { Data($0) }
    }
    private static func decodeUInt32(_ bytes: Data) -> UInt32 {
        bytes.reduce(0) { ($0 << 8) | UInt32($1) }
    }

    private static func derive(_ password: String, salt: Data) throws -> SymmetricKey {
        guard password.count >= 4, password.utf8.count <= 1024 else { throw NestBackupError.invalidPassword }
        var bytes = Data(count: 32)
        defer { bytes.resetBytes(in: 0..<bytes.count) }
        let status = bytes.withUnsafeMutableBytes { destination in
            salt.withUnsafeBytes { saltBuffer in
                password.withCString { chars in
                    CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), chars, password.utf8.count,
                        saltBuffer.bindMemory(to: UInt8.self).baseAddress, salt.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), 600_000,
                        destination.bindMemory(to: UInt8.self).baseAddress, 32)
                }
            }
        }
        guard status == kCCSuccess else { throw NestBackupError.cryptoUnavailable }
        return SymmetricKey(data: bytes)
    }
}
