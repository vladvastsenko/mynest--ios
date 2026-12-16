import XCTest

final class NestAgendaUITests: XCTestCase {
    @MainActor func testCreatesCalendarEventAndFindsItAfterRestart() {
        let app = XCUIApplication()
        app.launchArguments += ["--skip-greeting", "--ui-test-bypass-work-gate"]
        app.launch()
        let onboarding = app.buttons["onboardingContinue"]
        if onboarding.waitForExistence(timeout: 3) { onboarding.tap() }
        func openCalendar() {
            let home = app.buttons["calendar.home.open"]
            XCTAssertTrue(home.waitForExistence(timeout: 10))
            home.tap()
        }
        openCalendar()
        let add = app.buttons["calendar.add"]
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.tap()
        let title = "UITest-" + UUID().uuidString.prefix(8)
        let field = app.textFields["calendar.editor.title"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(String(title))
        app.buttons["calendar.editor.save"].tap()
        XCTAssertTrue(app.staticTexts[String(title)].firstMatch.waitForExistence(timeout: 5))
        app.terminate()
        app.launch()
        openCalendar()
        XCTAssertTrue(app.staticTexts[String(title)].firstMatch.waitForExistence(timeout: 5))
    }
}
