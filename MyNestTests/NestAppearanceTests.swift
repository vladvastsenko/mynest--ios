import XCTest
@testable import MyNest

final class NestAppearanceTests: XCTestCase {
    func testStoredPremiumPaletteFallsBackWithoutEntitlement() {
        XCTAssertEqual(NestAppearance.effective("lavender", premium: false), .system)
        XCTAssertEqual(NestAppearance.effective("lavender", premium: true), .lavender)
        XCTAssertEqual(NestAppearance.effective("dark", premium: false), .dark)
        XCTAssertEqual(NestAppearance.effective("unsupported", premium: true), .system)
    }
}
