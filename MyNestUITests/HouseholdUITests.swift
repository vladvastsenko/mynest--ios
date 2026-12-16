import XCTest

final class HouseholdUITests: XCTestCase {
    @MainActor func testCreatesAndEditsItemThroughNativeEntryPoint() {
        let app = XCUIApplication()
        app.launchArguments += ["--skip-greeting", "--ui-test-bypass-work-gate"]
        app.launch()
        let onboarding = app.buttons["onboardingContinue"]
        if onboarding.waitForExistence(timeout: 4) { onboarding.tap() }
        let belongings = app.buttons["home-module-belongings"]
        XCTAssertTrue(belongings.waitForExistence(timeout: 12))
        belongings.tap()
        let add = app.buttons["household-add"]
        XCTAssertTrue(add.waitForExistence(timeout: 6))
        add.tap()
        let name = app.textFields["household-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        let fixture = "Fixture-" + UUID().uuidString.prefix(8)
        name.tap()
        name.typeText(String(fixture))
        app.buttons["household-save"].tap()
        XCTAssertTrue(name.waitForNonExistence(timeout: 8), "Save should dismiss the item editor")
        XCTAssertFalse(app.alerts.firstMatch.exists, "Saving a valid item should not show a validation alert")
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label == %@",
                                                   "household-record-", String(fixture))).firstMatch
        guard row.waitForExistence(timeout: 8) else { XCTFail("Saved household item button was not found"); return }
        let stableID = row.identifier
        app.terminate()
        app.launch()
        XCTAssertTrue(belongings.waitForExistence(timeout: 10))
        belongings.tap()
        let persisted = app.buttons[stableID]
        guard persisted.waitForExistence(timeout: 8) else { XCTFail("Saved row did not survive relaunch"); return }
        XCTAssertEqual(persisted.label, String(fixture))
        persisted.tap()
        let edit = app.buttons["household-edit"]
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
        edit.tap()
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        XCTAssertEqual(name.value as? String, String(fixture))
        name.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: 0.5)).tap()
        name.typeText("X")
        app.buttons["household-save"].tap()
        let updated = String(fixture) + "X"
        let heading = app.navigationBars[updated].firstMatch
        let headingText = app.navigationBars.staticTexts[updated].firstMatch
        let changed = NSPredicate { _, _ in heading.exists || headingText.exists }
        let expectation = XCTNSPredicateExpectation(predicate: changed, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 8), .completed, "Detail should display the saved rename")
    }
}
