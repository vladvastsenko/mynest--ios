import XCTest
@testable import MyNest

final class HouseholdRulesTests: XCTestCase {
    func testRealLocalDatesAndOdometerValidation() {
        XCTAssertNil(HouseholdRules.date("2025-02-29"))
        XCTAssertNotNil(HouseholdRules.date("2024-02-29"))
        XCTAssertEqual(HouseholdRules.adding(.month, 1, to: "2025-01-31"), "2025-02-28")
        XCTAssertEqual(HouseholdRules.odometerCandidate("ODO: 58234 km"), "58234")
        XCTAssertNil(HouseholdRules.odometerCandidate("ODO: 12345\nODO: 45678"))
        let vehicle = HouseholdSchema.newRoot(.transport)
        var prior = HouseholdSchema.newChild("vehicleLog", vehicle)
        prior.fields["date"] = "2024-01-01"
        prior.fields["km"] = "12000"
        var next = HouseholdSchema.newChild("vehicleLog", vehicle)
        next.fields["date"] = "2024-06-01"
        next.fields["km"] = "11999"
        XCTAssertFalse(HouseholdRules.checkOdometer(next, [prior]))
        next.fields["km"] = "12000"
        XCTAssertTrue(HouseholdRules.checkOdometer(next, [prior]))
    }

    func testStockUsesEarliestExpiryAndNeverPartiallyAllocates() throws {
        let product = HouseholdSchema.newRoot(.stock)
        var firstArrival = HouseholdSchema.newChild("stockBatch", product)
        firstArrival.fields["received"] = "2026-01-01"
        firstArrival.fields["expires"] = "2026-04-01"
        firstArrival.fields["quantity"] = "2"
        var firstExpiry = HouseholdSchema.newChild("stockBatch", product)
        firstExpiry.fields["received"] = "2026-01-05"
        firstExpiry.fields["expires"] = "2026-03-01"
        firstExpiry.fields["quantity"] = "1.25"
        let all = [firstArrival, firstExpiry]
        let changes = try HouseholdRules.consume(product, quantity: "1,5", date: "2026-02-01", records: all)
        XCTAssertEqual(changes.first?.id, firstExpiry.id)
        XCTAssertEqual(changes.first?.h("quantity"), "0")
        XCTAssertEqual(changes[1].h("quantity"), "-1.25")
        XCTAssertEqual(changes[2].id, firstArrival.id)
        XCTAssertEqual(changes[2].h("quantity"), "1.75")
        XCTAssertThrowsError(try HouseholdRules.consume(product, quantity: "4", date: "2026-02-01", records: all))
        XCTAssertThrowsError(try HouseholdRules.consume(product, quantity: "2.5", date: "2026-01-03", records: all))
        XCTAssertEqual(HouseholdRules.total(product, all), Decimal(string: "3.25"))
    }

    func testShortageReusesShoppingItemAndPreservesBiggerQuantity() throws {
        var product = HouseholdSchema.newRoot(.stock)
        product.title = "Fixture"
        product.fields["unit"] = "kg"
        var batch = HouseholdSchema.newChild("stockBatch", product)
        batch.fields["quantity"] = "3"
        var requested = NestRecord(module: .shopping, title: "Fixture")
        requested.fields["finance.stock_id"] = product.id.uuidString
        requested.fields["finance.group"] = "Weekly"
        requested.fields["finance.quantity"] = "10"
        let change = try XCTUnwrap(HouseholdRules.shoppingShortage(product: product, required: 8, stock: [batch], shopping: [requested]))
        XCTAssertEqual(change.upsert.id, requested.id)
        XCTAssertEqual(change.upsert.h("finance.quantity"), "10")
        XCTAssertEqual(change.upsert.h("finance.group"), "Weekly")
        XCTAssertNil(HouseholdRules.shoppingShortage(product: product, required: 2, stock: [batch], shopping: []))
    }

    func testStableKindAndDoseValidation() throws {
        var record = HouseholdSchema.newRoot(.medicine)
        record.title = "Fixture"
        record.fields["times"] = "08:00,20:15"
        XCTAssertThrowsError(try HouseholdSchema.validate(record, siblings: []))
        record.fields["startDate"] = "2026-12-01"
        XCTAssertNoThrow(try HouseholdSchema.validate(record, siblings: []))
        record.fields["endDate"] = "2026-11-30"
        XCTAssertThrowsError(try HouseholdSchema.validate(record, siblings: []))
        record.fields["endDate"] = ""
        record.fields["times"] = "24:00"
        XCTAssertThrowsError(try HouseholdSchema.validate(record, siblings: []))
        XCTAssertEqual(record.householdKind, "record")
    }
}
