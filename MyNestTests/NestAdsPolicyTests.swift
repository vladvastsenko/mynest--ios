import XCTest
@testable import MyNest

final class NestAdsPolicyTests: XCTestCase {
    func testCountsTwentyModuleReturnsAndWaitsFiveMinutesIncludingAtLaunch() {
        var policy = NestAdReturnPolicy(startedAt: 10_000)
        for _ in 0..<19 { policy.recordReturn() }
        XCTAssertFalse(policy.mayPresent(now: 10_300, adReady: true))
        policy.recordReturn()
        XCTAssertFalse(policy.mayPresent(now: 10_299, adReady: true))
        XCTAssertFalse(policy.mayPresent(now: 10_300, adReady: false))
        XCTAssertTrue(policy.mayPresent(now: 10_300, adReady: true))
        policy.presented(now: 10_300)
        XCTAssertEqual(policy.count, 0)
        XCTAssertFalse(policy.mayPresent(now: 10_600, adReady: true))
    }

    func testAdPresentationRequiresVerifiedFreeForegroundCleanHomeAndNetwork() {
        XCTAssertTrue(NestAdContext(verifiedFree: true, network: true, cleanHome: true, foreground: true).mayPresent)
        XCTAssertFalse(NestAdContext(verifiedFree: false, network: true, cleanHome: true, foreground: true).mayPresent)
        XCTAssertFalse(NestAdContext(verifiedFree: true, network: false, cleanHome: true, foreground: true).mayPresent)
        XCTAssertFalse(NestAdContext(verifiedFree: true, network: true, cleanHome: false, foreground: true).mayPresent)
        XCTAssertFalse(NestAdContext(verifiedFree: true, network: true, cleanHome: true, foreground: false).mayPresent)
    }
}
