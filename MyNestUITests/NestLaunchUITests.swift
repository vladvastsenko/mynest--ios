import XCTest

final class NestLaunchUITests: XCTestCase {
    @MainActor func testOpensSettingsThroughNativeRoot() {
        let app = XCUIApplication()
        app.launchArguments += ["--skip-greeting"]
        app.launch()
        let onboarding = app.buttons["onboardingContinue"]
        if onboarding.waitForExistence(timeout: 5) { onboarding.tap() }
        let settings = app.buttons["homeSettings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 10))
        settings.tap()
        XCTAssertTrue(app.textFields.firstMatch.waitForExistence(timeout: 5))
    }
}
