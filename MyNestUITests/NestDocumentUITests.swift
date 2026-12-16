import XCTest

final class NestDocumentUITests: XCTestCase {
    @MainActor func testNativeDocumentCreationRequiresAnAttachment() {
        let app = XCUIApplication()
        app.launchArguments += ["--skip-greeting","--ui-test-bypass-work-gate"]
        app.launch()
        let onboarding = app.buttons["onboardingContinue"]
        if onboarding.waitForExistence(timeout: 5) { onboarding.tap() }
        let documents = app.buttons["home-module-documents"]
        for _ in 0..<4 where !documents.isHittable { app.swipeUp() }
        XCTAssertTrue(documents.waitForExistence(timeout: 5))
        documents.tap()
        let add = app.buttons["document-add"]
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.tap()
        let title = app.textFields["document-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        title.tap()
        title.typeText("Document UI fixture")
        let save = app.buttons["document-save"]
        XCTAssertTrue(save.exists)
        XCTAssertFalse(save.isEnabled)
        // The native Files route is available, but no real provider data is opened by CI.
        let chooseFile = app.buttons["document-choose-file"]
        for _ in 0..<3 where !chooseFile.isHittable { app.swipeUp() }
        XCTAssertTrue(chooseFile.exists)
    }
}
