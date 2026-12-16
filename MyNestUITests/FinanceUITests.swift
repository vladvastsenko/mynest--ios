import XCTest

final class FinanceUITests: XCTestCase {
    @MainActor func testShoppingExpenseRemainsSingleAfterRenameAndRelaunch() {
        let app = XCUIApplication()
        app.launchArguments += ["--skip-greeting", "--ui-test-bypass-work-gate"]
        app.launch()
        if app.buttons["onboardingContinue"].waitForExistence(timeout: 3) { app.buttons["onboardingContinue"].tap() }

        func enter(_ route: String) {
            let item = app.buttons["home-module-" + route]
            for _ in 0..<4 where !item.isHittable { app.swipeUp() }
            XCTAssertTrue(item.isHittable)
            item.tap()
        }

        enter("shopping")
        let add = app.buttons["finance-add"]
        XCTAssertTrue(add.waitForExistence(timeout: 6)); add.tap()
        let suffix = String(UUID().uuidString.prefix(8))
        let first = "Fixture-" + suffix
        let final = first + "X"
        let title = app.textFields["finance-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        title.tap(); title.typeText(first)
        let amount = app.textFields["finance-amount"]
        XCTAssertTrue(amount.exists)
        amount.tap(); amount.typeText("12")
        let post = app.switches["finance-add-expense"]
        for _ in 0..<4 where !post.isHittable { app.swipeUp() }
        XCTAssertTrue(post.isHittable); post.tap()
        app.buttons["finance-save"].tap()

        let original = app.staticTexts[first]
        XCTAssertTrue(original.waitForExistence(timeout: 6)); original.tap()
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertEqual(title.value as? String, first)
        title.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: 0.5)).tap()
        title.typeText("X")
        app.buttons["finance-save"].tap()
        XCTAssertTrue(app.staticTexts[final].waitForExistence(timeout: 6))

        app.terminate(); app.launch()
        enter("expenses")
        XCTAssertTrue(app.staticTexts[final].waitForExistence(timeout: 6))
        XCTAssertEqual(app.staticTexts.matching(identifier: final).count, 1)
        XCTAssertFalse(app.staticTexts[first].exists)
    }
}
