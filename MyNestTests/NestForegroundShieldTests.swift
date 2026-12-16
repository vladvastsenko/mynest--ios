import UIKit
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

    @MainActor func testNativeSheetIsDismissedBeforeTheActiveLockScreenIsUncovered() async throws {
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive }) else {
            throw XCTSkip("No foreground test-host scene")
        }
        let previous = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        let host = UIViewController()
        window.rootViewController = host
        window.makeKeyAndVisible()
        let anchor = SnapshotAnchor()
        host.view.addSubview(anchor)
        defer {
            anchor.disconnect()
            window.isHidden = true
            previous?.makeKey()
        }
        anchor.configure(swiftUISceneActive: true, lockEnabled: true,
                         protectedContentMounted: true, onBackground: {})

        let sheet = UIViewController()
        sheet.modalPresentationStyle = .pageSheet
        host.present(sheet, animated: false)
        for _ in 0..<20 {
            if host.presentedViewController === sheet { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        guard host.presentedViewController === sheet else {
            XCTFail("Could not present the fixture sheet in the foreground scene")
            return
        }
        anchor.configure(swiftUISceneActive: true, lockEnabled: true,
                         protectedContentMounted: false, onBackground: {})
        XCTAssertEqual(window.subviews.last?.accessibilityLabel, "MyNest",
                       "The redaction view must immediately cover the old sheet")
        for _ in 0..<40 {
            if host.presentedViewController == nil &&
                window.subviews.last?.accessibilityLabel != "MyNest" { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertNil(host.presentedViewController)
        XCTAssertNotEqual(window.subviews.last?.accessibilityLabel, "MyNest",
                          "Redaction must not keep covering the safe lock screen")
    }
}
