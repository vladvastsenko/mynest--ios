import CryptoKit
import Darwin
import Foundation

// An internal export input, not a MyNest wire schema or an importable archive.
// Deliberately not Codable: native records and paths must pass through a future mapper.
struct NestMigrationInventory {
    struct Household {
        let id: UUID
        let name: String
        let records: [NestRecord]
    }

    struct Preferences {
        let language: String?
        let userName: String
        let currency: String
        let country: String
        let units: String
        let dashboard: [NestModule]
        let hidden: Set<NestModule>
        let theme: String

        init(_ value: NestSettings) {
            (language, userName, currency, country) = (value.language, value.userName, value.currency, value.country)
            (units, dashboard, hidden, theme) = (value.units, value.dashboard, value.hidden, value.theme)
            // App lock, credentials, reminders authorization and billing are not user data to migrate.
        }
    }

    struct VerifiedOriginal: Equatable, Sendable {
        let id: UUID
        let byteCount: Int64
        let sha256: String
    }

    let activeHouseholdID: UUID
    let households: [Household]
    let preferences: Preferences
    let originals: [VerifiedOriginal]
}

enum NestMigrationPreparationError: Error, Equatable {
    case sourceChanged, malformedMetadata, originalMissingOrChanged, limitExceeded
}

@MainActor
final class NestMigrationDraft {
    // At most 9999 originals plus the records entry in VLADIXFR.
    static let maxOriginals = 9_999
    static let maxRecords = 2_000_000
    static let maxOriginalBytes: Int64 = 8 * 1024 * 1024 * 1024
    static let maxPerOriginal: Int64 = 100 * 1024 * 1024

    struct Original: Sendable {
        let id: UUID
        let expectedBytes: Int64
        let privateURL: URL
    }

    private let activeHouseholdID: UUID
    private let households: [NestMigrationInventory.Household]
    private let preferences: NestMigrationInventory.Preferences
    private let sources: [Original]
    private let stillCurrent: @MainActor () -> Bool

    init(
        activeHouseholdID: UUID, households: [NestMigrationInventory.Household],
        preferences: NestMigrationInventory.Preferences, locateOriginal: (NestAttachment) -> URL,
        stillCurrent: @escaping @MainActor () -> Bool
    ) throws {
        guard households.contains(where: { $0.id == activeHouseholdID }),
              Set(households.map(\.id)).count == households.count else {
            throw NestMigrationPreparationError.malformedMetadata
        }
        var canonical: [UUID: NestAttachment] = [:]
        var rowCount = 0
        var totalBytes: Int64 = 0
        for home in households {
            guard home.records.count <= Self.maxRecords - rowCount else {
                throw NestMigrationPreparationError.limitExceeded
            }
            rowCount += home.records.count
            for record in home.records {
                guard record.createdAt.timeIntervalSince1970.isFinite,
                      record.updatedAt.timeIntervalSince1970.isFinite else {
                    throw NestMigrationPreparationError.malformedMetadata
                }
                for media in record.attachments {
                    if let previous = canonical[media.id] {
                        guard previous == media else { throw NestMigrationPreparationError.malformedMetadata }
                    } else {
                        guard canonical.count < Self.maxOriginals, media.byteCount > 0,
                              media.byteCount <= Self.maxPerOriginal,
                              media.byteCount <= Self.maxOriginalBytes - totalBytes else {
                            throw NestMigrationPreparationError.limitExceeded
                        }
                        canonical[media.id] = media
                        totalBytes += media.byteCount
                    }
                }
            }
        }
        // The global records/manifest serialization still counts against total wire bounds.
        self.sources = canonical.values.sorted { $0.id.uuidString < $1.id.uuidString }.map {
            .init(id: $0.id, expectedBytes: $0.byteCount, privateURL: locateOriginal($0))
        }
        self.activeHouseholdID = activeHouseholdID
        self.households = households
        self.preferences = preferences
        self.stillCurrent = stillCurrent
    }

    func verifyOriginals() async throws -> NestMigrationInventory {
        guard stillCurrent() else { throw NestMigrationPreparationError.sourceChanged }
        let originals = sources
        let task = Task.detached(priority: .utility) {
            try originals.map { try Self.hashOriginal($0) }
        }
        let digests = try await withTaskCancellationHandler(operation: { try await task.value }, onCancel: { task.cancel() })
        try Task.checkCancellation()
        guard stillCurrent() else { throw NestMigrationPreparationError.sourceChanged }
        return .init(activeHouseholdID: activeHouseholdID, households: households,
                     preferences: preferences, originals: digests)
    }

    /// Hash a bounded stream and reject swapped, resized or symlinked originals.
    /// These checks do not replace re-hashing during a future export copy.
    private nonisolated static func hashOriginal(_ source: Original) throws -> NestMigrationInventory.VerifiedOriginal {
        try Task.checkCancellation()
        let fd = Darwin.open(source.privateURL.path, O_RDONLY | O_NONBLOCK | O_NOFOLLOW)
        guard fd >= 0 else { throw NestMigrationPreparationError.originalMissingOrChanged }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var before = stat(), after = stat(), path = stat()
        guard Darwin.fstat(fd, &before) == 0,
              (before.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG),
              before.st_size == source.expectedBytes else {
            throw NestMigrationPreparationError.originalMissingOrChanged
        }
        var digest = SHA256()
        var received: Int64 = 0
        while let chunk = try handle.read(upToCount: 256 * 1024), !chunk.isEmpty {
            try Task.checkCancellation()
            guard Int64(chunk.count) <= source.expectedBytes - received else {
                throw NestMigrationPreparationError.originalMissingOrChanged
            }
            received += Int64(chunk.count)
            digest.update(data: chunk)
        }
        guard received == source.expectedBytes,
              Darwin.fstat(fd, &after) == 0,
              Darwin.lstat(source.privateURL.path, &path) == 0,
              sameVersion(before, after), sameVersion(after, path) else {
            throw NestMigrationPreparationError.originalMissingOrChanged
        }
        return .init(id: source.id, byteCount: received,
                     sha256: digest.finalize().map { String(format: "%02x", $0) }.joined())
    }

    private nonisolated static func sameVersion(_ a: stat, _ b: stat) -> Bool {
        a.st_dev == b.st_dev && a.st_ino == b.st_ino && a.st_size == b.st_size &&
        a.st_mtimespec.tv_sec == b.st_mtimespec.tv_sec && a.st_mtimespec.tv_nsec == b.st_mtimespec.tv_nsec &&
        a.st_ctimespec.tv_sec == b.st_ctimespec.tv_sec && a.st_ctimespec.tv_nsec == b.st_ctimespec.tv_nsec
    }
}
