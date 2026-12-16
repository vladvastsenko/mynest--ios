import Foundation
import SwiftData
import Combine
import UniformTypeIdentifiers
import CryptoKit

@Model
final class NestDatabaseSnapshot {
    @Attribute(.unique) var key: String
    var payload: Data
    init(key: String, payload: Data) { self.key = key; self.payload = payload }
}

private struct NestDatabaseState: Codable {
    static let currentVersion = 1
    var version = currentVersion
    var settings = NestSettings()
    var households: [NestHousehold]
    var activeID: UUID
    var byHousehold: [UUID: [NestRecord]] = [:]

    init() {
        let home = NestHousehold(name: "")
        households = [home]
        activeID = home.id
    }
}

private struct NestPortableArchive: Codable {
    var version = NestDatabaseState.currentVersion
    var state: NestDatabaseState
    var attachmentData: [String: Data]
    var checksums: [String: String]
}

@MainActor
final class NestStore: ObservableObject {
    static let maxDocumentBytes: Int64 = 100 * 1024 * 1024
    static let maxBackupBytes: Int64 = 256 * 1024 * 1024

    @Published private var state: NestDatabaseState
    private var revision = UUID()
    let folder: URL
    private let attachmentRoot: URL
    private let container: ModelContainer
    private let row: NestDatabaseSnapshot
    private let encoder = JSONEncoder()
    var records: [NestRecord] { state.byHousehold[state.activeID] ?? [] }
    var reminderRecords: [NestRecord] { state.byHousehold.values.flatMap { $0 } }
    var settings: NestSettings { state.settings }
    var households: [NestHousehold] { state.households }
    var activeHouseholdID: UUID { state.activeID }

    init(folder base: URL? = nil) throws {
        let fm = FileManager.default
        let support = try base ?? fm.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                         appropriateFor: nil, create: true).appending(path: "MyNest", directoryHint: .isDirectory)
        folder = support
        attachmentRoot = support.appending(path: "Documents", directoryHint: .isDirectory)
        for directory in [folder, attachmentRoot] {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true,
                                   attributes: [.protectionKey: FileProtectionType.complete])
            try fm.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: directory.path)
            var directoryURL = directory
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try directoryURL.setResourceValues(values)
        }
        let schema = Schema([NestDatabaseSnapshot.self])
        let configuration = ModelConfiguration("Personal", schema: schema, url: support.appending(path: "Personal.store"),
                                               cloudKitDatabase: .none)
        let container = try ModelContainer(for: schema, configurations: [configuration])
        let context = container.mainContext
        context.autosaveEnabled = false
        self.container = container
        let saved = try context.fetch(FetchDescriptor<NestDatabaseSnapshot>())
        if let existing = saved.first {
            guard saved.count == 1, existing.key.hasPrefix("state:"),
                  UUID(uuidString: String(existing.key.dropFirst(6))) != nil else { throw NestDataError.damagedBackup }
            let clear = try NestLocalStoreCipher.open(existing.payload, account: existing.key)
            let decoded = try JSONDecoder().decode(NestDatabaseState.self, from: clear)
            guard decoded.version <= NestDatabaseState.currentVersion else { throw NestDataError.futureVersion }
            try Self.validate(decoded)
            state = decoded
            row = existing
        } else {
            let initial = NestDatabaseState()
            state = initial
            let account = "state:" + UUID().uuidString
            let sealed = try NestLocalStoreCipher.seal(JSONEncoder().encode(initial), allowKeyCreation: true, account: account)
            let fresh = NestDatabaseSnapshot(key: account, payload: sealed)
            row = fresh
            context.insert(fresh)
            try context.save()
        }
        try protectionForStoreFiles()
        sweepStagedAttachments()
    }

    func records(in module: NestModule) -> [NestRecord] {
        records.filter { $0.module == module }.sorted { ($0.updatedAt, $0.id.uuidString) > ($1.updatedAt, $1.id.uuidString) }
    }

    func updateSettings(_ update: (inout NestSettings) -> Void) throws {
        var next = state
        update(&next.settings)
        try save(next)
    }

    func selectHousehold(_ id: UUID) throws {
        guard households.contains(where: { $0.id == id }) else { throw NestDataError.invalidRecord }
        var next = state; next.activeID = id
        try save(next)
    }

    func saveHousehold(_ household: NestHousehold) throws {
        guard !household.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              household.name.count <= 200 else { throw NestDataError.invalidRecord }
        var next = state
        if let i = next.households.firstIndex(where: { $0.id == household.id }) {
            next.households[i] = household
        } else {
            next.households.append(household)
        }
        try save(next)
    }

    func deleteHousehold(_ household: NestHousehold) throws {
        guard households.count > 1, households.contains(where: { $0.id == household.id }) else {
            throw NestDataError.invalidRecord
        }
        let previous = Set(attachmentIndex(state).keys)
        var next = state
        next.households.removeAll { $0.id == household.id }
        next.byHousehold.removeValue(forKey: household.id)
        if next.activeID == household.id { next.activeID = next.households[0].id }
        try save(next)
        prune(previous.subtracting(attachmentIndex(next).keys))
    }

    func upsert(_ record: NestRecord) throws { try transact(upserting: [record], deleting: []) }
    func delete(_ record: NestRecord) throws { try transact(upserting: [], deleting: [record]) }

    func transact(upserting: [NestRecord], deleting: [NestRecord]) throws {
        var next = state
        var rows = Dictionary(uniqueKeysWithValues: records.map { ($0.id, $0) })
        guard Set(upserting.map(\.id)).count == upserting.count else { throw NestDataError.invalidRecord }
        for item in deleting {
            if let linkedID = rows[item.id]?.linkedExpenseID { rows.removeValue(forKey: linkedID) }
            if let sourceID = rows[item.id]?.fields["sourceID"].flatMap(UUID.init(uuidString:)),
               rows[sourceID]?.linkedExpenseID == item.id {
                rows[sourceID]?.linkedExpenseID = nil
                rows[sourceID]?.addToExpenses = false
            }
            rows.removeValue(forKey: item.id)
        }
        for original in upserting {
            var item = original
            if let prior = rows[item.id] {
                guard prior.module == item.module else { throw NestDataError.invalidRecord }
                item.createdAt = prior.createdAt
            }
            item.updatedAt = .now
            let knownLinkedID = rows[item.id]?.linkedExpenseID
            let expenseApplies = item.module != .expenses && item.module != .income && item.addToExpenses
            if expenseApplies, let amount = item.amount, let currency = item.currency {
                let expenseID = knownLinkedID ?? UUID()
                var expense = rows[expenseID] ?? NestRecord(id: expenseID, module: .expenses, title: item.title)
                expense.title = item.title
                expense.amount = amount
                expense.currency = currency
                expense.updatedAt = item.updatedAt
                expense.fields["sourceID"] = item.id.uuidString
                expense.fields["sourceModule"] = item.module.rawValue
                expense.fields["paidOn"] = item.fields["finance.date"] ?? item.fields["paidOn"] ?? expense.fields["paidOn"]
                if expense.fields["finance.category"] == nil {
                    expense.fields["finance.category"] = item.fields["finance.category"] ?? item.fields["category"]
                }
                rows[expenseID] = expense
                item.linkedExpenseID = expenseID
            } else {
                if let knownLinkedID { rows.removeValue(forKey: knownLinkedID) }
                item.linkedExpenseID = nil
            }
            rows[item.id] = item
        }
        next.byHousehold[next.activeID] = rows.values.sorted { $0.id.uuidString < $1.id.uuidString }
        let previousAttachments = Set(attachmentIndex(state).keys)
        try save(next)
        prune(previousAttachments.subtracting(attachmentIndex(next).keys))
    }

    func url(for attachment: NestAttachment) -> URL {
        attachmentRoot.appending(path: Self.validStoredName(attachment.storedName) ? attachment.storedName : "unavailable")
    }

    func importAttachment(from source: URL, contentType: String) throws -> NestAttachment {
        let accessed = source.startAccessingSecurityScopedResource()
        defer { if accessed { source.stopAccessingSecurityScopedResource() } }
        let resource = try source.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard resource.isRegularFile == true, resource.isSymbolicLink != true else { throw NestDataError.invalidFile }
        guard let type = UTType(contentType), type.conforms(to: .pdf) || type.conforms(to: .image) else {
            throw NestDataError.invalidFile
        }
        let id = UUID()
        let ext = type.preferredFilenameExtension ?? "image"
        let storedName = id.uuidString.lowercased() + "." + ext
        guard Self.validStoredName(storedName) else { throw NestDataError.invalidFile }
        let target = attachmentRoot.appending(path: storedName)
        let fm = FileManager.default
        guard fm.createFile(atPath: target.path, contents: nil, attributes: [.protectionKey: FileProtectionType.complete]) else {
            throw NestDataError.invalidFile
        }
        do {
            let input = try FileHandle(forReadingFrom: source)
            defer { try? input.close() }
            let output = try FileHandle(forWritingTo: target)
            defer { try? output.close() }
            var count: Int64 = 0
            while let data = try input.read(upToCount: 128 * 1024), !data.isEmpty {
                count += Int64(data.count)
                guard count <= Self.maxDocumentBytes else { throw NestDataError.fileTooLarge }
                try output.write(contentsOf: data)
            }
            guard count > 0 else { throw NestDataError.invalidFile }
            try output.synchronize()
            let safeName = String(source.lastPathComponent.prefix(255))
            return NestAttachment(id: id, filename: safeName, contentType: type.identifier, byteCount: count, storedName: storedName)
        } catch {
            try? fm.removeItem(at: target)
            throw error
        }
    }

    func discardUnreferencedAttachment(_ attachment: NestAttachment) throws {
        guard attachmentIndex(state)[attachment.storedName] == nil else { return }
        let candidate = url(for: attachment)
        if FileManager.default.fileExists(atPath: candidate.path) { try FileManager.default.removeItem(at: candidate) }
    }

    /// Internal migration preflight only. No package is written or imported.
    func prepareMigrationInventory() throws -> NestMigrationDraft {
        try Self.validate(state)
        let expected = revision
        let groups = state.households.map { home in
            NestMigrationInventory.Household(id: home.id, name: home.name, records: state.byHousehold[home.id] ?? [])
        }
        return try NestMigrationDraft(activeHouseholdID: state.activeID, households: groups,
                                      preferences: .init(state.settings), locateOriginal: url(for:)) { [weak self] in
            self?.revision == expected
        }
    }

    func backupData() throws -> Data {
        // A portable backup contains one household. Never disclose other household records implicitly.
        var activeState = state
        activeState.households = households.filter { $0.id == activeHouseholdID }
        activeState.byHousehold = [activeHouseholdID: records]
        let index = attachmentIndex(activeState)
        let total = index.values.reduce(Int64.zero) { $0 + $1.byteCount }
        guard total <= Self.maxBackupBytes else { throw NestDataError.limitExceeded }
        var files: [String: Data] = [:], checksums: [String: String] = [:]
        for (name, attachment) in index {
            let data = try Data(contentsOf: url(for: attachment), options: .mappedIfSafe)
            guard Int64(data.count) == attachment.byteCount else { throw NestDataError.invalidFile }
            files[name] = data; checksums[name] = Self.digest(data)
        }
        return try encoder.encode(NestPortableArchive(state: activeState, attachmentData: files, checksums: checksums))
    }

    func prepareBackupRestore() -> @MainActor (Data) throws -> Void {
        let expectedHouseholdID = activeHouseholdID
        let expectedRevision = revision
        return { [weak self] data in
            guard let self, self.activeHouseholdID == expectedHouseholdID, self.revision == expectedRevision else {
                throw NestDataError.restoreDestinationChanged
            }
            try self.applyBackup(data)
        }
    }

    private func validatedArchive(_ data: Data) throws -> NestPortableArchive {
        guard data.count <= Int(Self.maxBackupBytes * 2) else { throw NestDataError.limitExceeded }
        let archive = try JSONDecoder().decode(NestPortableArchive.self, from: data)
        guard archive.version <= NestDatabaseState.currentVersion else { throw NestDataError.futureVersion }
        guard archive.version == NestDatabaseState.currentVersion, archive.state.households.count == 1 else {
            throw NestDataError.damagedBackup
        }
        try Self.validate(archive.state)
        let index = attachmentIndex(archive.state)
        guard Set(archive.attachmentData.keys) == Set(index.keys),
              Set(archive.checksums.keys) == Set(index.keys) else { throw NestDataError.damagedBackup }
        guard index.values.reduce(Int64.zero, { $0 + $1.byteCount }) <= Self.maxBackupBytes else {
            throw NestDataError.limitExceeded
        }
        for (name, attachment) in index {
            guard let bytes = archive.attachmentData[name], Int64(bytes.count) == attachment.byteCount,
                  archive.checksums[name] == Self.digest(bytes) else { throw NestDataError.damagedBackup }
        }
        return archive
    }

    func validateBackup(_ data: Data) throws {
        _ = try validatedArchive(data)
    }

    private func applyBackup(_ data: Data) throws {
        let archive = try validatedArchive(data)
        let index = attachmentIndex(archive.state)
        // Never overwrite an existing file before the DB commits; reusable names require identical bytes.
        var newFiles: Set<String> = []
        do {
            for (name, attachment) in index {
                guard let bytes = archive.attachmentData[name] else { throw NestDataError.damagedBackup }
                let destination = url(for: attachment)
                if FileManager.default.fileExists(atPath: destination.path) {
                    let original = try Data(contentsOf: destination, options: .mappedIfSafe)
                    guard original == bytes else { throw NestDataError.damagedBackup }
                } else {
                    try bytes.write(to: destination, options: [.atomic, .completeFileProtection])
                    newFiles.insert(name)
                }
            }
            var next = state
            next.settings = archive.state.settings
            next.byHousehold[next.activeID] = archive.state.byHousehold[archive.state.activeID] ?? []
            let previous = Set(attachmentIndex(state).keys)
            try save(next)
            prune(previous.subtracting(attachmentIndex(next).keys))
        } catch {
            prune(newFiles)
            throw error
        }
    }

    func eraseAllData() throws {
        let previous = Set(attachmentIndex(state).keys)
        let previousKey = row.key
        let freshKey = "state:" + UUID().uuidString
        do { try save(NestDatabaseState(), freshKey: freshKey) }
        catch { try? NestLocalStoreCipher.eraseKey(account: freshKey); throw error }
        let manager = FileManager.default
        var firstFailure: Error?
        func attempt(_ operation: () throws -> Void) {
            do { try operation() } catch { if firstFailure == nil { firstFailure = error } }
        }
        attempt { try NestLocalStoreCipher.eraseKey(account: previousKey) }
        UserDefaults.standard.removeObject(forKey: NestSecurity.lockPreference)
        prune(previous)
        attempt {
            for file in try manager.contentsOfDirectory(at: attachmentRoot, includingPropertiesForKeys: nil) {
                attempt { try manager.removeItem(at: file) }
            }
        }
        attempt {
            for file in try manager.contentsOfDirectory(at: manager.temporaryDirectory, includingPropertiesForKeys: nil) {
                let name = file.lastPathComponent
                let base = file.deletingPathExtension().lastPathComponent
                if name == "mynest-staging" || name == "mynest-share-staging" ||
                    (name.hasPrefix("mynest-pdf-") && UUID(uuidString: String(name.dropFirst(11))) != nil) ||
                    UUID(uuidString: base) != nil {
                    attempt { try manager.removeItem(at: file) }
                }
            }
        }
        if let firstFailure { throw firstFailure }
    }

    private func sweepStagedAttachments() {
        // Only after authenticated, consistent database load, with no draft editors running.
        let committed = Set(attachmentIndex(state).keys)
        let candidates = (try? FileManager.default.contentsOfDirectory(at: attachmentRoot,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey])) ?? []
        let stale = candidates.compactMap { file -> String? in
            let name = file.lastPathComponent
            guard Self.validStoredName(name), !committed.contains(name),
                  let attributes = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
                  attributes.isRegularFile == true, attributes.isSymbolicLink != true else { return nil }
            return name
        }
        prune(Set(stale))
    }

    private func protectionForStoreFiles() throws {
        for file in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            where file.lastPathComponent.hasPrefix("Personal.store") {
            try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: file.path)
        }
    }

    private func save(_ next: NestDatabaseState, freshKey: String? = nil) throws {
        try Self.validate(next)
        for attachment in attachmentIndex(next).values {
            let attrs = try? FileManager.default.attributesOfItem(atPath: url(for: attachment).path)
            guard (attrs?[.size] as? NSNumber)?.int64Value == attachment.byteCount else { throw NestDataError.invalidFile }
        }
        let account = freshKey ?? row.key
        let value = try NestLocalStoreCipher.seal(encoder.encode(next), allowKeyCreation: freshKey != nil, account: account)
        row.key = account
        row.payload = value
        do {
            try container.mainContext.save()
        } catch {
            container.mainContext.rollback()
            throw error
        }
        revision = UUID()
        state = next
    }

    private static func validate(_ data: NestDatabaseState) throws {
        let householdIDs = Set(data.households.map(\.id))
        guard data.version == NestDatabaseState.currentVersion,
              householdIDs.count == data.households.count, householdIDs.contains(data.activeID),
              Set(data.byHousehold.keys).isSubset(of: householdIDs),
              data.settings.userName.count <= 200,
              data.settings.language.map({ NestText.languages.contains($0) }) ?? true,
              NestAppearance(rawValue: data.settings.theme) != nil,
              ["metric", "imperial"].contains(data.settings.units),
              Set(data.settings.dashboard).count == data.settings.dashboard.count,
              NSLocale.isoCurrencyCodes.contains(data.settings.currency) else { throw NestDataError.invalidRecord }
        var globalAttachment: [String: NestAttachment] = [:]
        var globalRecordIDs: Set<UUID> = []
        for rows in data.byHousehold.values {
            guard Set(rows.map(\.id)).count == rows.count else { throw NestDataError.invalidRecord }
            let records = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })
            for record in rows {
                guard globalRecordIDs.insert(record.id).inserted,
                      !record.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, record.title.count <= 1024,
                      record.notes.count <= 1_000_000, record.fields.count <= 512,
                      record.fields.allSatisfy({ !$0.key.isEmpty && $0.key.count <= 96 && $0.value.count <= 1_000_000 }),
                      record.currency.map({ NSLocale.isoCurrencyCodes.contains($0) }) ?? true,
                      record.amount.map({ !$0.isNaN && $0.magnitude <= Decimal(1_000_000_000_000_000) }) ?? true,
                      Set(record.attachments.map(\.id)).count == record.attachments.count else { throw NestDataError.invalidRecord }
                if let linkedID = record.linkedExpenseID {
                    guard record.module != .expenses, record.module != .income, record.addToExpenses,
                          let expense = records[linkedID], expense.module == .expenses,
                          expense.fields["sourceID"] == record.id.uuidString else { throw NestDataError.invalidRecord }
                }
                for attachment in record.attachments {
                    let name = attachment.storedName
                    guard validStoredName(name), name.hasPrefix(attachment.id.uuidString.lowercased() + "."),
                          !attachment.filename.isEmpty, attachment.filename.count <= 255,
                          !attachment.filename.contains("/"), !attachment.filename.contains("\\"),
                          attachment.byteCount > 0, attachment.byteCount <= maxDocumentBytes,
                          let type = UTType(attachment.contentType), type.conforms(to: .pdf) || type.conforms(to: .image),
                          globalAttachment[name].map({ $0 == attachment }) ?? true else { throw NestDataError.invalidFile }
                    globalAttachment[name] = attachment
                }
            }
        }
    }

    private func attachmentIndex(_ data: NestDatabaseState) -> [String: NestAttachment] {
        var index: [String: NestAttachment] = [:]
        for record in data.byHousehold.values.joined() {
            for attachment in record.attachments { index[attachment.storedName] = attachment }
        }
        return index
    }

    private func prune(_ names: Set<String>) {
        for name in names where Self.validStoredName(name) {
            try? FileManager.default.removeItem(at: attachmentRoot.appending(path: name))
        }
    }

    private static func validStoredName(_ value: String) -> Bool {
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2, UUID(uuidString: String(parts[0])) != nil,
              (1...10).contains(parts[1].count) else { return false }
        return parts[1].utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) }
    }

    private static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
