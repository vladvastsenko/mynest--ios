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
        XCTAssertTrue(post.isHittable); post.coordinate(withNormalizedOffset: CGVector(dx: 0.91, dy: 0.5)).tap()
        if (post.value as? String) != "1" {
            post.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tap()
        }
        XCTAssertEqual(post.value as? String, "1", "The form must actually enable the linked expense")
        app.buttons["finance-save"].tap()

        let original = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label == %@", "finance-entry-", first)).firstMatch
        XCTAssertTrue(original.waitForExistence(timeout: 6))
        let sharedIdentifier = original.identifier
        XCTAssertFalse(sharedIdentifier.isEmpty)
        original.tap()
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertEqual(title.value as? String, first)
        XCTAssertEqual((amount.value as? String)?.filter { $0.isNumber }, "12", "The amount must be persisted")
        title.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: 0.5)).tap()
        title.typeText("X")
        for _ in 0..<4 where !post.isHittable { app.swipeUp() }
        XCTAssertEqual(post.value as? String, "1", "Editing must preserve the linked-expense toggle")
        app.buttons["finance-save"].tap()
        let renamedShoppingRow = app.buttons[sharedIdentifier]
        XCTAssertTrue(renamedShoppingRow.waitForExistence(timeout: 6))
        XCTAssertEqual(renamedShoppingRow.label, final)

        app.terminate(); app.launch()
        enter("expenses")
        let linked = app.buttons[sharedIdentifier]
        for _ in 0..<4 where !linked.isHittable { app.swipeUp() }
        XCTAssertTrue(linked.waitForExistence(timeout: 6), app.debugDescription)
        XCTAssertEqual(linked.label, final)
        XCTAssertEqual(app.buttons.matching(identifier: sharedIdentifier).count, 1)
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label == %@", "finance-entry-", first)).firstMatch.exists)
    }
}
