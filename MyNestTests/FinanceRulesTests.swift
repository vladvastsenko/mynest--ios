import XCTest
@testable import MyNest

final class FinanceRulesTests: XCTestCase {
    func testMoneyUsesLocaleAndCurrencyPrecision() {
        let locale = Locale(identifier: "fi_FI")
        XCTAssertEqual(FinanceRules.money("12,04", currency: "EUR", locale: locale), Decimal(string: "12.04"))
        XCTAssertNil(FinanceRules.money("12,041", currency: "EUR", locale: locale))
        XCTAssertNil(FinanceRules.money("8,5", currency: "JPY", locale: locale))
        XCTAssertNil(FinanceRules.money("-4", currency: "EUR", locale: locale))
    }

    func testAnchorSurvivesShortMonth() {
        let start = "2024-01-31"
        let short = FinanceRules.nextDue(after: start, months: 1, anchor: 31)
        XCTAssertEqual(short, "2024-02-29")
        XCTAssertEqual(FinanceRules.nextDue(after: short!, months: 1, anchor: 31), "2024-03-31")
        XCTAssertNil(FinanceRules.date("2024-02-31"))
    }

    func testMeterValidatesChronologyNotEntryOrder() {
        XCTAssertTrue(FinanceRules.meterValuesAreValid([("2026-03-03", 15), ("2026-02-28", 10)]))
        XCTAssertFalse(FinanceRules.meterValuesAreValid([("2026-03-03", 9), ("2026-02-28", 10)]))
        XCTAssertFalse(FinanceRules.meterValuesAreValid([("2026-03-03", 15), ("2026-03-03", 15)]))
    }

    func testCSVDoesNotExecuteFormulaInSpreadsheet() {
        XCTAssertEqual(FinanceRules.csvField("=2+2"), "\"'=2+2\"")
        XCTAssertEqual(FinanceRules.csvField("A,\"B\""), "\"A,\"\"B\"\"\"")
    }
}
