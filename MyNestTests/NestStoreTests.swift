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
        XCTAssertThrowsError(try store.restoreBackup(Data("garbage".utf8)))
        XCTAssertEqual(store.records(in: .shopping).map(\.title), ["Tea"])
        try store.upsert(NestRecord(module: .shopping, title: "Coffee"))
        try store.restoreBackup(archive)
        XCTAssertEqual(store.records(in: .shopping).map(\.title), ["Tea"])
    }
}
