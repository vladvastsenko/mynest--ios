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
        let developerLink = app.descendants(matching: .any)["developerWebsite"]
        for _ in 0..<12 {
            if developerLink.exists && developerLink.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(developerLink.exists && developerLink.isHittable)
        XCTAssertEqual(developerLink.label, "VLADI Mobile Tools & Vision · vladi.fi")
    }
}
