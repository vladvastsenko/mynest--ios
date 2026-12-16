import Foundation
import XCTest
@testable import MyNest

final class FinanceShoppingRulesTests: XCTestCase {
    func testIntervalRequiresThreeDistinctRecentDates() {
        let now = FinanceRules.date("2026-03-20")!
        XCTAssertNil(FinanceShoppingRules.medianInterval(["2026-03-01", "2026-03-01", "2026-03-07"], now: now))
        XCTAssertEqual(FinanceShoppingRules.medianInterval(["2026-03-01", "2026-03-07", "2026-03-14", "2024-01-01"], now: now), 7)
    }

    func testBasketUsesOnlyUnitlessWholeCountsAndMatchingCurrency() {
        let prices: [FinanceShoppingRules.Price] = [
            .init(title: "Milk", merchant: "Shop", date: "2026-03-01", currency: "EUR", amount: 2),
            .init(title: "Milk", merchant: "Shop", date: "2026-03-11", currency: "USD", amount: 9)
        ]
        let estimate = FinanceShoppingRules.basket(items: [("milk", "3", ""), ("milk", "1.5", ""), ("milk", "1", "L")],
                                                  prices: prices, currency: "EUR")
        XCTAssertEqual(estimate.amount, 6)
        XCTAssertEqual(estimate.matched, 1)
        XCTAssertEqual(estimate.active, 3)
    }

    func testSignedLinesAndUnknownSubtotalReconcileToReceiptTotal() {
        let receipt = NestReceiptScan(merchant: "Shop", date: "2026-03-01", currency: "EUR", total: "8",
                                      lines: [.init(name: "Food", amount: "9"), .init(name: "Coupon", amount: "-2")])
        let totals = FinanceShoppingRules.categoryTotals([receipt], currency: "EUR", groups: ["food": "groceries"])
        XCTAssertEqual(totals["groceries"], 9)
        XCTAssertEqual(totals[""], -1)
        XCTAssertEqual(totals.values.reduce(0, +), 8)
    }
}
