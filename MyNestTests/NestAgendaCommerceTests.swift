import Foundation
import XCTest
@testable import MyNest

final class NestAgendaCommerceTests: XCTestCase {
    let c = NestCivilTime.calendar(timeZone: TimeZone(secondsFromGMT: 0)!)

    func testCalendarRecurrenceAnchorsToOriginalDay() throws {
        let event = NestAgendaEvent(id: "fixture", title: "Test", day: "2028-01-31", recurrence: .monthly)
        let from = try XCTUnwrap(NestCivilTime.day("2028-01-01", in: c))
        let through = try XCTUnwrap(NestCivilTime.day("2028-04-30", in: c))
        XCTAssertEqual(event.days(from: from, through: through, calendar: c).map { NestCivilTime.key($0, in: c) },
                       ["2028-01-31", "2028-02-29", "2028-03-31", "2028-04-30"])
        XCTAssertNil(NestCivilTime.day("2029-02-29", in: c))
        XCTAssertEqual(NestCivilTime.offsets("15, 0, 15"), [15, 0])
        XCTAssertNil(NestCivilTime.offsets("0,"))
        XCTAssertNil(NestCivilTime.offsets("-1"))
    }

    func testSourceOverridesAndReconcileIDsAreDeterministic() throws {
        var doc = NestRecord(module: .documents, title: "Private document")
        doc.fields = ["expires": "2028-08-25", "reminderDays": "7"]
        let base = try XCTUnwrap(NestAgenda.events(from: [doc]).first)
        var override = NestRecord(module: .calendar, title: "sourceOverride")
        override.fields = ["kind": "sourceOverride", "sourceID": base.id, "eventTime": "10:35", "offsets": "0,60"]
        let from = try XCTUnwrap(NestCivilTime.day("2028-08-20", in: c))
        let a = NestReminder.build(from: [doc, override], now: from, calendar: c)
        let b = NestReminder.build(from: [override, doc], now: from, calendar: c)
        XCTAssertEqual(a, b)
        XCTAssertEqual(a.count, 2)
        XCTAssertTrue(a.allSatisfy { !$0.id.contains("Private document") })
        XCTAssertTrue(NestReminder.build(from: [override], now: from, calendar: c).isEmpty)
    }

    func testLocalCivilDateAtDaylightSavingGap() throws {
        let helsinki = NestCivilTime.calendar(timeZone: try XCTUnwrap(TimeZone(identifier: "Europe/Helsinki")))
        let spring = try XCTUnwrap(NestCivilTime.day("2028-03-26", in: helsinki))
        let next = try XCTUnwrap(NestCivilTime.combine(spring, clock: "03:30", calendar: helsinki))
        XCTAssertEqual(NestCivilTime.key(next, in: helsinki), "2028-03-26")
        XCTAssertEqual(NestCivilTime.clock(next, in: helsinki), "04:30")
    }

    func testPaymentCadenceDoesNotDriftAndAmountsRespectCurrencyMinorUnits() {
        XCTAssertEqual(NestPaymentRules.nextDue("2028-01-31", months: 1, anchor: 31), "2028-02-29")
        XCTAssertEqual(NestPaymentRules.nextDue("2028-02-29", months: 1, anchor: 31), "2028-03-31")
        XCTAssertNil(NestPaymentRules.nextDue("2028-02-29", months: 0, anchor: 31))
        let locale = Locale(identifier: "fi")
        XCTAssertEqual(NestPaymentRules.amount("12,99", currency: "EUR", locale: locale), Decimal(string: "12.99"))
        XCTAssertNil(NestPaymentRules.amount("57,50", currency: "JPY", locale: locale))
        XCTAssertEqual(NestSubscriptionCatalog.suggestions("Apple TV+"), ["Apple TV"])
    }

    func testOfflinePremiumLeaseRejectsExpiryAndClockRollback() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let lease = NestPremiumLease(productID: "test", verifiedAt: now, expiry: now.addingTimeInterval(10 * 86_400), uptime: 60_000)
        XCTAssertTrue(lease.valid(now: now.addingTimeInterval(30), currentUptime: 60_030))
        XCTAssertFalse(lease.valid(now: now.addingTimeInterval(-30), currentUptime: 60_030))
        XCTAssertFalse(lease.valid(now: now.addingTimeInterval(1), currentUptime: 62_000))
        XCTAssertFalse(lease.valid(now: now.addingTimeInterval(7 * 86_400), currentUptime: 60_000 + 7 * 86_400))
        XCTAssertTrue(lease.valid(now: now.addingTimeInterval(2 * 86_400), currentUptime: 300))
    }

    func testStoreKitNeedsAuthoritativeNegativeBeforeRevokingVerifiedLease() {
        let configured: Set<String> = ["monthly", "yearly"]
        XCTAssertFalse(NestStoreReview.canRevokeLease(configured: configured, checked: ["monthly"], verifiedStatuses: true))
        XCTAssertFalse(NestStoreReview.canRevokeLease(configured: configured, checked: configured, verifiedStatuses: false))
        XCTAssertFalse(NestStoreReview.canRevokeLease(configured: [], checked: [], verifiedStatuses: true))
        XCTAssertTrue(NestStoreReview.canRevokeLease(configured: configured, checked: configured, verifiedStatuses: true))
    }
}
