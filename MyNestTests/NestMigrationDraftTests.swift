import CryptoKit
import Foundation
import XCTest
@testable import MyNest

final class NestMigrationDraftTests: XCTestCase {
    @MainActor func testAllHouseholdsOriginalPDFAndPhotoExpenseLinksAndSettings() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try NestStore(folder: root.appendingPathComponent("DB"))
        let first = store.activeHouseholdID
        let pdf = Data("%PDF-1.7\nsynthetic-only".utf8)
        let png = try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVQIW2P8z8DwHwAFgwJ/lwS0LAAAAABJRU5ErkJggg=="))
        let pdfSource = root.appendingPathComponent("fixture.pdf")
        let pngSource = root.appendingPathComponent("fixture.png")
        try pdf.write(to: pdfSource)
        try png.write(to: pngSource)
        let pdfRef = try store.importAttachment(from: pdfSource, contentType: "com.adobe.pdf")
        let pngRef = try store.importAttachment(from: pngSource, contentType: "public.png")

        var item = NestRecord(module: .belongings, title: "First fixture")
        item.fields["purchaseDate"] = "2024-02-29"
        item.amount = Decimal(string: "12.34")
        item.currency = "EUR"
        item.addToExpenses = true
        item.attachments = [pdfRef]
        try store.upsert(item)

        let other = NestHousehold(name: "Other fixture")
        try store.saveHousehold(other)
        try store.selectHousehold(other.id)
        var photo = NestRecord(module: .documents, title: "Second fixture")
        photo.attachments = [pngRef, pdfRef]
        try store.upsert(photo)
        try store.updateSettings {
            $0.language = "fi"
            $0.country = "FI"
            $0.theme = "dark"
            $0.appLock = true
        }

        let plan = try await store.prepareMigrationInventory().verifyOriginals()
        XCTAssertEqual(plan.activeHouseholdID, other.id)
        XCTAssertEqual(plan.households.map(\.id), [first, other.id])
        let firstRows = try XCTUnwrap(plan.households.first).records
        let copied = try XCTUnwrap(firstRows.first { $0.id == item.id })
        let expense = try XCTUnwrap(firstRows.first { $0.id == copied.linkedExpenseID })
        XCTAssertEqual(expense.fields["sourceID"], copied.id.uuidString)
        XCTAssertEqual(copied.amount, Decimal(string: "12.34"))
        XCTAssertEqual(copied.fields["purchaseDate"], "2024-02-29")
        XCTAssertEqual(plan.households.last?.records.map(\.id), [photo.id])
        XCTAssertEqual(plan.households.last?.records.first?.attachments, [pngRef, pdfRef])
        XCTAssertEqual(plan.originals.count, 2, "Shared reference should not duplicate stored bytes")
        XCTAssertEqual(plan.originals.first { $0.id == pdfRef.id }?.sha256, digest(pdf))
        XCTAssertEqual(plan.originals.first { $0.id == pngRef.id }?.sha256, digest(png))
        XCTAssertEqual(plan.preferences.language, "fi")
        XCTAssertEqual(plan.preferences.theme, "dark")
        XCTAssertFalse(Mirror(reflecting: plan.preferences).children.contains { $0.label == "appLock" })
        XCTAssertEqual(store.activeHouseholdID, other.id)
        XCTAssertEqual(try Data(contentsOf: store.url(for: pdfRef)), pdf)
        XCTAssertEqual(try Data(contentsOf: store.url(for: pngRef)), png)
    }

    @MainActor func testStaleSnapshotOrSymlinkFailsWithoutReturningPartialInventory() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try NestStore(folder: root.appendingPathComponent("DB"))
        let file = root.appendingPathComponent("fixture.pdf")
        try Data("%PDF-1.7\nsynthetic-only".utf8).write(to: file)
        let attachment = try store.importAttachment(from: file, contentType: "com.adobe.pdf")
        var document = NestRecord(module: .documents, title: "Fixture to protect")
        document.attachments = [attachment]
        try store.upsert(document)
        let stale = try store.prepareMigrationInventory()
        try store.upsert(NestRecord(module: .shopping, title: "New fixture"))
        do {
            _ = try await stale.verifyOriginals()
            XCTFail("Stale source yielded a partial inventory")
        } catch { XCTAssertEqual(error as? NestMigrationPreparationError, .sourceChanged) }

        let changed = try store.prepareMigrationInventory()
        let internalURL = store.url(for: attachment)
        try FileManager.default.removeItem(at: internalURL)
        try FileManager.default.createSymbolicLink(at: internalURL, withDestinationURL: file)
        do {
            _ = try await changed.verifyOriginals()
            XCTFail("Accepted an unexpected symlink original")
        } catch { XCTAssertEqual(error as? NestMigrationPreparationError, .originalMissingOrChanged) }
        XCTAssertEqual(store.records(in: .documents).map(\.id), [document.id])
        XCTAssertEqual(store.records(in: .shopping).map(\.title), ["New fixture"])
    }

    private func digest(_ input: Data) -> String {
        SHA256.hash(data: input).map { String(format: "%02x", $0) }.joined()
    }
}
