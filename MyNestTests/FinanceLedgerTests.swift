import Foundation
import XCTest
@testable import MyNest

final class FinanceLedgerTests: XCTestCase {
    func testOneReceiptAcrossSourceDocumentPurchaseAndVehicle() throws {
        let reviewed = NestReceiptScan(merchant: "Shop", date: "2026-01-10", currency: "EUR", total: "24.40")
        let json = String(decoding: try JSONEncoder().encode(reviewed), as: UTF8.self)
        let checksum = String(repeating: "a", count: 64)
        var document = NestRecord(module: .documents, title: "receipt")
        document.fields = ["receipt": json, "finance.receipt_sha256": checksum]
        var purchase = NestRecord(module: .shopping, title: "Shop")
        purchase.fields = ["finance.receipt_review": json, "finance.receipt_sha256": checksum]
        var service = NestRecord(module: .transport, title: "Car wash")
        service.fields["documentID"] = document.id.uuidString
        let expenses = [service, purchase, document].map { source in
            var cost = NestRecord(module: .expenses, title: source.title)
            cost.fields["sourceID"] = source.id.uuidString
            cost.amount = 22
            cost.currency = "EUR"
            return cost
        }
        var independent = NestRecord(module: .expenses, title: "Shop")
        independent.amount = 22
        independent.currency = "EUR"
        let effective = FinanceLedger.effective(expenses + [independent], sources: [document, purchase, service])
        XCTAssertEqual(effective.count, 2)
        XCTAssertEqual(effective.first { $0.title == "receipt" }?.amount, Decimal(string: "24.40"))
        XCTAssertEqual(effective.first { $0.id == independent.id }?.amount, 22)
    }
}
