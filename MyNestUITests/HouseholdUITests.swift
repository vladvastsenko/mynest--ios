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
        let row = app.staticTexts[String(fixture)]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        // Reopening the app demonstrates the record was persisted, not just displayed in a draft.
        app.terminate()
        app.launch()
        XCTAssertTrue(belongings.waitForExistence(timeout: 10))
        belongings.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        let edit = app.buttons["household-edit"]
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
        edit.tap()
        XCTAssertEqual(name.value as? String, String(fixture))
        name.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: 0.5)).tap()
        name.typeText("X")
        app.buttons["household-save"].tap()
        XCTAssertTrue(app.navigationBars[String(fixture) + "X"].waitForExistence(timeout: 5))
    }
}
