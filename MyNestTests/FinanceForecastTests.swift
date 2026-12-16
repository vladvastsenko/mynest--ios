import Foundation
import XCTest
@testable import MyNest

final class FinanceForecastTests: XCTestCase {
    func testUsesCompletedCurrencyMonthsAndSchedulesWithoutDuplicatingBills() throws {
        let today = try XCTUnwrap(FinanceRules.date("2026-01-19"))
        let history: [FinanceForecast.Historical] = [
            .init(day: "2025-11-02", amount: 40, currency: "EUR", category: "food", scheduleSource: false),
            .init(day: "2025-12-02", amount: 20, currency: "EUR", category: "food", scheduleSource: false),
            .init(day: "2025-12-04", amount: 20, currency: "USD", category: "food", scheduleSource: false),
            .init(day: "2025-12-04", amount: 80, currency: "EUR", category: "utilities", scheduleSource: true),
            .init(day: "2026-01-02", amount: 90, currency: "EUR", category: "food", scheduleSource: false)
        ]
        let future: [FinanceForecast.FuturePayment] = [
            .init(day: "2025-12-31", months: 2, anchor: 31, amount: 50, currency: "EUR", category: "utilities"),
            .init(day: "2025-12-06", months: 0, anchor: 6, amount: 19, currency: "EUR", category: "utilities")
        ]
        let result = FinanceForecast.project(history: history, payments: future, currency: "EUR", today: today)
        XCTAssertEqual(result.month, "2026-02")
        XCTAssertEqual(result.observedMonths, 2)
        XCTAssertEqual(result.totals, ["food": 30, "utilities": 50])
    }
}
