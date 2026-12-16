#if DEBUG
import XCTest
@testable import MyNest

final class NestDebugSubscriptionMarksTests: XCTestCase {
    func testPinnedAndroidServiceMarksDecodeAndUnknownServicesFallBack() {
        let displayed = [
            "spotify",
            "netflix",
            "apple tv",
            "apple tv+",
            "youtube premium",
            "youtube music",
            "apple music",
            "hbo max",
            "icloud+",
            "google one",
            "dropbox",
            "notion",
            "discord nitro",
            "deezer",
            "tidal",
            "soundcloud go+",
            "audible",
            "crunchyroll",
            "paramount+",
            "mubi",
            "duolingo super",
            "strava",
            "fitbit premium",
            "playstation plus",
            "apple arcade",
            "twitch turbo",
            "nordvpn",
            "surfshark",
        ]
        XCTAssertEqual(displayed.count, 28)
        for label in displayed {
            let image = NestDebugSubscriptionMarks.image(for: label)
            XCTAssertEqual(image?.cgImage?.width, 64, label)
            XCTAssertEqual(image?.cgImage?.height, 64, label)
        }
        XCTAssertNotNil(NestDebugSubscriptionMarks.image(for: "  ApPlE TV+   "))
        XCTAssertNil(NestDebugSubscriptionMarks.image(for: "My local service"))
        XCTAssertNil(NestDebugSubscriptionMarks.image(for: ""))
    }
}
#endif
