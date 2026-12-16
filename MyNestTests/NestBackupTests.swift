import Foundation
import XCTest
@testable import MyNest

final class NestBackupTests: XCTestCase {
    func testAuthenticatedRoundTripAndUniqueSalt() throws {
        let contents = Data("record:\u{2603}; attachment:\u{1F4F7}".utf8)
        let password = "test only : Æ01"
        let first = try NestBackupCodec.seal(contents, password: password)
        let second = try NestBackupCodec.seal(contents, password: password)
        XCTAssertNotEqual(first, second)
        XCTAssertNotEqual(first, contents)
        XCTAssertNil(first.range(of: contents))
        XCTAssertEqual(try NestBackupCodec.open(first, password: password), contents)
        XCTAssertEqual(try NestBackupCodec.open(second, password: password), contents)
    }

    func testDecryptsIndependentPBKDF2AndAESGCMVector() throws {
        // Generated with Python hashlib.pbkdf2_hmac and cryptography AESGCM.
        // Fixed salt and nonce are fixture-only; app exports generate both randomly.
        let encoded = "TVlORVNULUlPUwEAAQIDBAUGBwgJCgsMDQ4PEBESExQVFhcYGRobsFLTahTJca5TsuRXZCTlgmniotoLMiarynFfKs0hRwE="
        let envelope = try XCTUnwrap(Data(base64Encoded: encoded))
        XCTAssertEqual(try NestBackupCodec.open(envelope, password: "Fińnish-1234"),
                       Data("{\"fixture\":true}".utf8))
    }

    func testWrongPasswordAndTamperingFailClosed() throws {
        let envelope = try NestBackupCodec.seal(Data([1, 2, 3]), password: "pass")
        XCTAssertThrowsError(try NestBackupCodec.open(envelope, password: "fail")) { error in
            XCTAssertEqual(error as? NestBackupError, .authenticationFailed)
        }
        var changed = envelope
        changed[changed.index(before: changed.endIndex)] ^= 1
        XCTAssertThrowsError(try NestBackupCodec.open(changed, password: "pass")) { error in
            XCTAssertEqual(error as? NestBackupError, .authenticationFailed)
        }
        var futureVersion = envelope
        futureVersion[Data("MYNEST-IOS".utf8).count] = 2
        XCTAssertThrowsError(try NestBackupCodec.open(futureVersion, password: "pass")) { error in
            XCTAssertEqual(error as? NestBackupError, .unsupportedVersion)
        }
        XCTAssertThrowsError(try NestBackupCodec.open(Data(envelope.prefix(12)), password: "pass"))
        XCTAssertThrowsError(try NestBackupCodec.seal(Data(), password: "abc"))
    }

    func testFileImportSizeLimitRejectsOversizeBeforeReading() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        XCTAssertTrue(FileManager.default.createFile(atPath: url.path, contents: nil))
        defer { try? FileManager.default.removeItem(at: url) }
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: UInt64(NestBackupCodec.maxEnvelope + 1))
        try handle.close()
        XCTAssertThrowsError(try NestBackupCodec.readEnvelope(url)) { error in
            XCTAssertEqual(error as? NestBackupError, .sizeLimit)
        }
    }
}
