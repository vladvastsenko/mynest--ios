import XCTest

final class NestPrivacyUITests: XCTestCase {
    @MainActor func testLockedLaunchAndReactivationNeverExposeProtectedRoot() {
        let app = XCUIApplication()
        // The standard UserDefaults argument domain affects only this process.
        app.launchArguments += ["--skip-greeting", "-security.appLockEnabled", "YES"]
        app.launch()
        XCTAssertTrue(app.buttons["privacyUnlock"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["homeSettings"].exists)
        XCTAssertFalse(app.buttons["onboardingContinue"].exists)

        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(app.buttons["privacyUnlock"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["homeSettings"].exists)
        XCTAssertFalse(app.buttons["onboardingContinue"].exists)
    }
}
