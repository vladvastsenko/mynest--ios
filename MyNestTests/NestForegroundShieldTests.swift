import XCTest
@testable import MyNest

final class NestForegroundShieldTests: XCTestCase {
    func testWaitsForProtectedHierarchyToUnmountAndThenForPresentedViews() {
        let action = NestForegroundShieldPolicy.action
        XCTAssertEqual(action(false, false, false, true, false), .redact)
        // UIKit became active before the SwiftUI lock state was acknowledged.
        XCTAssertEqual(action(true, true, true, true, false), .redact)
        XCTAssertEqual(action(true, false, false, false, false), .redact)
        XCTAssertEqual(action(true, true, false, false, false), .drainPresentations)
        XCTAssertEqual(action(true, true, false, false, true), .reveal)
    }

    func testAnUnlockedForegroundSceneMayShowContentAndInactiveNeverDoes() {
        let action = NestForegroundShieldPolicy.action
        XCTAssertEqual(action(true, true, false, true, false), .reveal)
        XCTAssertEqual(action(false, true, false, true, true), .redact)
    }
}
