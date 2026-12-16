import Combine
import CryptoKit
import Darwin
import Foundation

struct NestScheduledBackupConfiguration: Codable, Equatable, Sendable {
    enum Cadence: Int, CaseIterable, Codable, Sendable { case daily = 1, weekly = 7 }
    let generation: UUID
    let householdID: UUID
    let cadence: Cadence
    let bookmark: Data
    let password: String
    let configuredAt: Date
    var lastSuccess: Date?
    var nextDue: Date {
        let start = lastSuccess ?? configuredAt
        return Calendar.current.date(byAdding: .day, value: cadence.rawValue, to: start)
            ?? start.addingTimeInterval(Double(cadence.rawValue) * 86_400)
    }

    var publicState: NestScheduledBackupInfo {
        .init(householdID: householdID, cadence: cadence, lastSuccess: lastSuccess, nextDue: nextDue)
    }
}

struct NestScheduledBackupInfo: Equatable {
    let householdID: UUID
    let cadence: NestScheduledBackupConfiguration.Cadence
    let lastSuccess: Date?
    let nextDue: Date
}

enum NestScheduledBackupError: Error, Equatable {
    case premiumRequired, folderUnavailable, missingConfiguration, credentialInvalid
    case incompatibleFile, fileCreateFailed, superseded
}

@MainActor
final class NestScheduledBackup: ObservableObject {
    static let credential = "scheduled-export-v1"
    @Published private(set) var info: NestScheduledBackupInfo?
    @Published private(set) var working = false
    @Published private(set) var failed = false
    private var revision = UUID()
    private var operation: Task<Void, Never>?

    init() { reload() }

    func reload() {
        do { info = try read()?.publicState }
        catch { failed = true }
    }

    func configure(folder: URL, householdID: UUID, cadence: NestScheduledBackupConfiguration.Cadence,
                   password: String, hasVerifiedPremium: Bool) throws {
        guard hasVerifiedPremium else { throw NestScheduledBackupError.premiumRequired }
        guard password.count >= 4, password.utf8.count <= 1024 else { throw NestScheduledBackupError.credentialInvalid }
        let scoped = folder.startAccessingSecurityScopedResource()
        guard scoped else { throw NestScheduledBackupError.folderUnavailable }
        defer { folder.stopAccessingSecurityScopedResource() }
        guard try folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else {
            throw NestScheduledBackupError.folderUnavailable
        }
        let bookmark = try folder.bookmarkData(options: [.minimalBookmark], includingResourceValuesForKeys: nil, relativeTo: nil)
        let config = NestScheduledBackupConfiguration(
            generation: UUID(), householdID: householdID, cadence: cadence,
            bookmark: bookmark, password: password, configuredAt: Date(), lastSuccess: nil
        )
        try write(config)
        revision = UUID()
        operation?.cancel()
        failed = false
        info = config.publicState
    }

    func disable() throws {
        try NestKeychain.remove(account: Self.credential)
        revision = UUID()
        operation?.cancel()
        info = nil
        failed = false
    }

    func pause() { operation?.cancel() }

    func run(force: Bool = false, now: Date = Date(), hasVerifiedPremium: @escaping @MainActor () -> Bool,
             householdExists: @escaping @MainActor (UUID) -> Bool,
             snapshot: @escaping @MainActor (UUID) throws -> Data) {
        guard operation == nil, hasVerifiedPremium() else { return }
        let config: NestScheduledBackupConfiguration
        do {
            guard let saved = try read(), force || saved.nextDue <= now else { return }
            guard householdExists(saved.householdID) else { failed = true; return }
            config = saved
        } catch { failed = true; return }
        let ticket = revision
        working = true
        failed = false
        operation = Task { @MainActor [weak self] in
            defer { self?.working = false; self?.operation = nil }
            guard let self, self.revision == ticket, hasVerifiedPremium(), !Task.isCancelled else { return }
            do {
                let payload = try snapshot(config.householdID)
                let sealed = try await Self.utility {
                    try Task.checkCancellation()
                    return try NestBackupCodec.seal(payload, password: config.password)
                }
                try Task.checkCancellation()
                guard self.revision == ticket, hasVerifiedPremium(), householdExists(config.householdID),
                      try self.read()?.generation == config.generation else { return }
                let output = try await Self.utility {
                    try NestScheduledBackupWriter.writeAndVerify(sealed, expectedPayload: payload, config: config)
                }
                // The user may disable this while a provider is processing the verified copy.
                // Revoke only the file created by this run, not prior copies.
                guard !Task.isCancelled, self.revision == ticket, hasVerifiedPremium(), householdExists(config.householdID),
                      (try? self.read()?.generation) == config.generation else {
                    do {
                        try await Task.detached(priority: .utility) {
                            try NestScheduledBackupWriter.retract(output, config: config)
                        }.value
                    } catch { self.failed = true }
                    return
                }
                var updated = config
                updated.lastSuccess = Date()
                do {
                    try self.write(updated)
                    self.info = updated.publicState
                } catch {
                    // Without durable state, retry would create an untracked duplicate.
                    // Preserve older copies and roll back only this verified file.
                    _ = try? await Task.detached(priority: .utility) {
                        try NestScheduledBackupWriter.retract(output, config: config)
                    }.value
                    throw error
                }
            } catch is CancellationError {} catch {
                if self.revision == ticket { self.failed = true }
            }
        }
    }

    private nonisolated static func utility<T: Sendable>(
        _ action: @escaping @Sendable () throws -> T
    ) async throws -> T {
        let task = Task.detached(priority: .utility) { try action() }
        return try await withTaskCancellationHandler(operation: { try await task.value }, onCancel: { task.cancel() })
    }

    private func read() throws -> NestScheduledBackupConfiguration? {
        guard let value = try NestKeychain.secret(account: Self.credential) else { return nil }
        return try JSONDecoder().decode(NestScheduledBackupConfiguration.self, from: value)
    }

    private func write(_ value: NestScheduledBackupConfiguration) throws {
        try NestKeychain.save(JSONEncoder().encode(value), account: Self.credential)
    }
}

enum NestScheduledBackupWriter {
    struct Output: Sendable {
        let filename: String
        let fingerprint: Data
        let device: dev_t
        let inode: ino_t
    }

    static func writeAndVerify(_ sealed: Data, expectedPayload: Data,
                               config: NestScheduledBackupConfiguration) throws -> Output {
        try withFolder(config) { folder in
            // No names/address/household data in the visible path.
            let filename = "MyNest-auto-\(Int(Date().timeIntervalSince1970))-\(UUID().uuidString.lowercased()).mynestios"
            return try writeUnique(sealed, expectedPayload: expectedPayload, password: config.password,
                                   folder: folder, filename: filename)
        }
    }

    static func writeUnique(_ sealed: Data, expectedPayload: Data, password: String,
                            folder: URL, filename: String) throws -> Output {
        guard filename.hasPrefix("MyNest-auto-"), filename.hasSuffix(".mynestios"),
              !filename.contains("/"), !filename.contains("\\") else { throw NestScheduledBackupError.fileCreateFailed }
        try Task.checkCancellation()
        // Verify bytes before the device leaves private staging. Below, the reopened
        // ciphertext is compared against these exact authenticated bytes by chunks.
        guard try NestBackupCodec.open(sealed, password: password) == expectedPayload else {
            throw NestScheduledBackupError.incompatibleFile
        }
        try Task.checkCancellation()
        let target = folder.appendingPathComponent(filename, isDirectory: false)
        let fd = Darwin.open(target.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, mode_t(S_IRUSR | S_IWUSR))
        guard fd >= 0 else { throw NestScheduledBackupError.fileCreateFailed }
        var created = stat()
        guard fstat(fd, &created) == 0 else {
            _ = Darwin.close(fd)
            throw NestScheduledBackupError.fileCreateFailed
        }
        var committed = false
        let writer = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer {
            try? writer.close()
            var current = stat()
            if !committed, Darwin.lstat(target.path, &current) == 0,
               current.st_dev == created.st_dev, current.st_ino == created.st_ino {
                try? FileManager.default.removeItem(at: target)
            }
        }
        try writer.write(contentsOf: sealed)
        try writer.synchronize()
        try writer.close()
        guard try readBackMatches(target, expected: sealed) else { throw NestScheduledBackupError.incompatibleFile }
        try Task.checkCancellation()
        committed = true
        return Output(filename: filename, fingerprint: digest(sealed), device: created.st_dev, inode: created.st_ino)
    }

    static func retract(_ output: Output, config: NestScheduledBackupConfiguration) throws {
        try withFolder(config) { folder in
            let target = folder.appendingPathComponent(output.filename, isDirectory: false)
            var media = stat()
            guard Darwin.lstat(target.path, &media) == 0,
                  media.st_dev == output.device, media.st_ino == output.inode,
                  try readBackFingerprint(target, output: output) == output.fingerprint,
                  Darwin.lstat(target.path, &media) == 0,
                  media.st_dev == output.device, media.st_ino == output.inode else {
                throw NestScheduledBackupError.superseded
            }
            try FileManager.default.removeItem(at: target)
        }
    }

    private static func digest(_ data: Data) -> Data { Data(SHA256.hash(data: data)) }

    private static func readBackMatches(_ file: URL, expected: Data) throws -> Bool {
        let fd = Darwin.open(file.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { throw NestScheduledBackupError.folderUnavailable }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var status = stat()
        guard fstat(fd, &status) == 0,
              (status.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG),
              status.st_size == Int64(expected.count) else { return false }
        var offset = 0
        while let chunk = try handle.read(upToCount: min(1 << 20, expected.count - offset + 1)), !chunk.isEmpty {
            try Task.checkCancellation()
            guard chunk.count <= expected.count - offset else { return false }
            let start = expected.index(expected.startIndex, offsetBy: offset)
            let end = expected.index(start, offsetBy: chunk.count)
            guard chunk.elementsEqual(expected[start..<end]) else { return false }
            offset += chunk.count
        }
        return offset == expected.count
    }

    private static func readBackFingerprint(_ file: URL, output: Output) throws -> Data {
        let fd = Darwin.open(file.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { throw NestScheduledBackupError.folderUnavailable }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var status = stat()
        guard fstat(fd, &status) == 0,
              (status.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG),
              status.st_dev == output.device, status.st_ino == output.inode,
              status.st_size >= 0, status.st_size <= Int64(NestBackupCodec.maxEnvelope) else {
            throw NestScheduledBackupError.incompatibleFile
        }
        let count = Int(status.st_size)
        var received = 0
        var hash = SHA256()
        while let chunk = try handle.read(upToCount: min(1 << 20, count - received + 1)), !chunk.isEmpty {
            guard chunk.count <= count - received else { throw NestBackupError.sizeLimit }
            hash.update(data: chunk)
            received += chunk.count
        }
        guard received == count else { throw NestScheduledBackupError.incompatibleFile }
        return Data(hash.finalize())
    }

    private static func withFolder<T>(_ config: NestScheduledBackupConfiguration,
                                      _ operation: (URL) throws -> T) throws -> T {
        var stale = false
        let folder = try URL(resolvingBookmarkData: config.bookmark, options: [], relativeTo: nil, bookmarkDataIsStale: &stale)
        guard !stale, folder.startAccessingSecurityScopedResource() else { throw NestScheduledBackupError.folderUnavailable }
        defer { folder.stopAccessingSecurityScopedResource() }
        let coordinator = NSFileCoordinator()
        var coordinationError: NSError?
        var result: Result<T, Error>?
        coordinator.coordinate(writingItemAt: folder, options: .forMerging, error: &coordinationError) { coordinated in
            result = Result {
                guard try coordinated.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else {
                    throw NestScheduledBackupError.folderUnavailable
                }
                return try operation(coordinated)
            }
        }
        // Some providers report an error after the coordinated accessor actually
        // succeeded. Preserve its result so an existing output can be retracted.
        if let result { return try result.get() }
        if let coordinationError { throw coordinationError }
        throw NestScheduledBackupError.folderUnavailable
    }
}
