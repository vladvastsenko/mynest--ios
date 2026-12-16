import Foundation
import XCTest
@testable import MyNest

final class NestStoreTests: XCTestCase {
    @MainActor func testLinkedExpenseIsStableAndUnlinkDoesNotDeleteManualExpense() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try NestStore(folder: folder)
        var record = NestRecord(module: .belongings, title: "Phone")
        record.amount = 49
        record.currency = "EUR"
        record.addToExpenses = true
        try store.upsert(record)
        let expenseID = try XCTUnwrap(store.records(in: .expenses).first?.id)
        record.amount = 59
        try store.upsert(record)
        XCTAssertEqual(store.records(in: .expenses).map(\.id), [expenseID])
        XCTAssertEqual(store.records(in: .expenses).first?.amount, 59)
        let manual = NestRecord(module: .expenses, title: "Other")
        try store.upsert(manual)
        record.addToExpenses = false
        try store.upsert(record)
        XCTAssertEqual(store.records(in: .expenses).map(\.id), [manual.id])
    }

    @MainActor func testRestoreRejectsInvalidSnapshotAndKeepsCurrentRecords() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try NestStore(folder: folder)
        try store.upsert(NestRecord(module: .shopping, title: "Tea"))
        let archive = try store.backupData()
        XCTAssertThrowsError(try store.prepareBackupRestore()(Data("garbage".utf8)))
        XCTAssertEqual(store.records(in: .shopping).map(\.title), ["Tea"])
        try store.upsert(NestRecord(module: .shopping, title: "Coffee"))
        try store.prepareBackupRestore()(archive)
        XCTAssertEqual(store.records(in: .shopping).map(\.title), ["Tea"])
    }
    @MainActor func testRestoreRejectsStaleHouseholdAndConcurrentEdits() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try NestStore(folder: folder)
        let first = store.activeHouseholdID
        try store.upsert(NestRecord(module: .shopping, title: "First home"))
        let archive = try store.backupData()
        let other = NestHousehold(name: "Other")
        try store.saveHousehold(other)
        let confirmed = store.prepareBackupRestore()
        try store.selectHousehold(other.id)
        try store.upsert(NestRecord(module: .shopping, title: "Second home"))
        XCTAssertThrowsError(try confirmed(archive))
        XCTAssertThrowsError(try store.prepareBackupRestore()(archive))
        XCTAssertEqual(store.records(in: .shopping).map(\.title), ["Second home"])
        try store.selectHousehold(first)
        let confirmedAgain = store.prepareBackupRestore()
        try store.upsert(NestRecord(module: .shopping, title: "Newer entry"))
        XCTAssertThrowsError(try confirmedAgain(archive))
        XCTAssertEqual(Set(store.records(in: .shopping).map(\.title)), Set(["First home", "Newer entry"]))
    }
    @MainActor func testStartupRemovesAbandonedPrivateAssetButKeepsReferencedFiles() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let source = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".pdf")
        defer {
            try? FileManager.default.removeItem(at: folder)
            try? FileManager.default.removeItem(at: source)
        }
        try Data("%PDF-1.7 fixture".utf8).write(to: source)
        let (committed, staged): (NestAttachment, NestAttachment) = try {
            let store = try NestStore(folder: folder)
            let committed = try store.importAttachment(from: source, contentType: "com.adobe.pdf")
            let staged = try store.importAttachment(from: source, contentType: "com.adobe.pdf")
            var record = NestRecord(module: .documents, title: "Kept PDF")
            record.attachments = [committed]
            try store.upsert(record)
            return (committed, staged)
        }()
        let reopened = try NestStore(folder: folder)
        XCTAssertTrue(FileManager.default.fileExists(atPath: reopened.url(for: committed).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: reopened.url(for: staged).path))
    }
}
