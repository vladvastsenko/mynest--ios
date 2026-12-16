import CommonCrypto
import CryptoKit
import Foundation
import XCTest
@testable import MyNest

final class VladixfrV1EnvelopeTests: XCTestCase {
    private let pass = "fixture-Re\u{0301}sume\u{0301}-\u{03a9}"
    private let python = "564c41444958465201010100000927c0000102030405060708090a0b0c0d0e0f00000000f540ee3386d753626f63062a7e37d110299be0a2ed28e75453c2dff0bf8dc977a15431779672cc235f5ccaf5cdc9ed3e707e45d91b1aa51c3e19772b789385a961acda6ceb2c8cc2c42ffe491254e07b9b0e3a5e21544507c67a4ff0d490540de47a04fd361f869aa0b3f3c7cedae1941f8ff5809252786a2b781757149e34666875a77e9b4922d62cfd7c4f4aa2a812f650f1484419bed2df3af8895b75e24943768ef88777ee91e28399cc6d64852be9b9dde646c242a75c9ff4743d5b5c9586895e97b1ffd638532b074a5b57a1379730faeebf7467d4d06d95d741819d81b337cacca71980ba4b837b4147c72fdba92d6b7516aea88af1c07bcad2563503e312765e9a19010000002820dad01e810f2d21e8bc2ddd4f3bae58248267f1c2282d8a7b88c541dd9e9bd44d8b615bf2e887138cac48552687516ebc2bc5a0ff9a4934"

    func testIndependentPythonCiphertextAndNFCPassword() throws {
        let wire = try XCTUnwrap(hex(python))
        let actual = try verify(wire, password: pass.precomposedStringWithCanonicalMapping)
        XCTAssertEqual(actual.bodyBytes, 245)
        XCTAssertEqual(actual.sha256, "582c564647251a4c845196cce63d67c1b2ac70bbe854ad8743566e209de100ad")
    }

    func testJavaReferenceIdentityAndNativeMultiframeVerification() throws {
        let body = try javaBody()
        XCTAssertEqual(body.count, 70371)
        XCTAssertEqual(digest(body), "1712aeca549f7bdf6521918cd65362229d79994f148fc0c0edbd4c4d4aa15b69")
        let wire = try syntheticWire(body, salt: Data((16..<32).map { UInt8($0) }))
        XCTAssertEqual(digest(wire), "33b0669431f19e248ef9e93f3ec78953d9d97765d7ba2331079eae96b6a2fad2")
        XCTAssertEqual(try verify(wire).sha256, digest(body))

        let first = Data(wire[32..<(32 + 65536 + 21)])
        let second = Data(wire[(32 + first.count)..<(wire.count - 61)])
        let last = Data(wire.suffix(61))
        let header = Data(wire.prefix(32))
        let reordered = concatenate([header, second, first, last])
        let duplicated = concatenate([header, first, first, second, last])
        let missingFirst = concatenate([header, second, last])
        for invalid in [reordered, duplicated, missingFirst] {
            XCTAssertThrowsError(try verify(invalid))
        }
    }

    func testWrongPasswordTamperLimitsAndAuthenticatedWrongDigest() throws {
        let wire = try XCTUnwrap(hex(python))
        XCTAssertThrowsError(try verify(wire, password: "wrong")) {
            XCTAssertEqual($0 as? VladixfrV1Envelope.Failure, .authenticationFailed)
        }
        XCTAssertThrowsError(try verify(wire, password: "valid\u{0}nonvalid")) {
            XCTAssertEqual($0 as? VladixfrV1Envelope.Failure, .invalidPassword)
        }
        XCTAssertThrowsError(try verify(wire, maximumBody: 244)) {
            XCTAssertEqual($0 as? VladixfrV1Envelope.Failure, .unauthorizedSize)
        }
        var flags = wire; flags[11] = 4
        XCTAssertThrowsError(try verify(flags)) {
            XCTAssertEqual($0 as? VladixfrV1Envelope.Failure, .unsupportedHeader)
        }
        var altered = wire; altered[40] ^= 0x40
        XCTAssertThrowsError(try verify(altered)) {
            XCTAssertEqual($0 as? VladixfrV1Envelope.Failure, .authenticationFailed)
        }
        for invalid in [Data(wire.dropLast(1)), Data(wire.dropLast(61)), wire + Data([1])] {
            XCTAssertThrowsError(try verify(invalid))
        }
        let wrongTerminal = try syntheticWire(Data("standalone synthetic body".utf8),
                                              salt: Data((32..<48).map { UInt8($0) }), malformedTerminal: true)
        XCTAssertThrowsError(try verify(wrongTerminal)) {
            XCTAssertEqual($0 as? VladixfrV1Envelope.Failure, .invalidFraming)
        }
    }

    private func verify(_ wire: Data, password: String? = nil,
                        maximumBody: UInt64 = VladixfrV1Envelope.maxBody) throws -> VladixfrV1Envelope.Verification {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try wire.write(to: path, options: [.atomic, .completeFileProtection])
        defer { try? FileManager.default.removeItem(at: path) }
        let result = try VladixfrV1Envelope.verify(privateFile: path, password: password ?? pass, maximumBody: maximumBody)
        XCTAssertEqual(try Data(contentsOf: path), wire, "Verification must not modify source")
        return result
    }

    private func hex(_ text: String) -> Data? {
        let raw = Array(text.utf8)
        guard raw.count % 2 == 0 else { return nil }
        var result = Data()
        for i in stride(from: 0, to: raw.count, by: 2) {
            guard let byte = UInt8(String(decoding: raw[i..<(i+2)], as: UTF8.self), radix: 16) else { return nil }
            result.append(byte)
        }
        return result
    }

    private func concatenate(_ pieces: [Data]) -> Data {
        var result = Data()
        for piece in pieces { result.append(piece) }
        return result
    }

    private func digest(_ body: Data) -> String {
        SHA256.hash(data: body).map { String(format: "%02x", $0) }.joined()
    }

    private func be64(_ n: UInt64) -> Data {
        var big = n.bigEndian
        return withUnsafeBytes(of: &big) { Data($0) }
    }

    private func be32(_ n: UInt32) -> Data {
        var big = n.bigEndian
        return withUnsafeBytes(of: &big) { Data($0) }
    }

    private func javaBody() throws -> Data {
        let records = Data(#"{"fixture":"java","title":"Café 東京"}"#.utf8)
        let asset = Data((0..<70_000).map { UInt8(($0 * 13 + 19) & 255) })
        let json = [
            "app": "mynest", "appSchema": 1, "createdUTC": "2026-01-01T00:00:00Z",
            "entries": [
                ["id": "asset_001", "role": "attachment", "size": asset.count, "sha256": digest(asset)],
                ["id": "records", "role": "records", "size": records.count, "sha256": digest(records)]
            ]
        ] as [String: Any]
        let manifest = try JSONSerialization.data(withJSONObject: json, options: [.sortedKeys, .withoutEscapingSlashes])
        return concatenate([be32(UInt32(manifest.count)), manifest, asset, records])
    }

    // Test-only writer with deterministic fixture salts. Not an app encoder.
    private func syntheticWire(_ body: Data, salt: Data, malformedTerminal: Bool = false) throws -> Data {
        var keyData = Data(count: 32)
        let normalized = pass.precomposedStringWithCanonicalMapping
        let status = keyData.withUnsafeMutableBytes { out in
            salt.withUnsafeBytes { sp in
                normalized.withCString { chars in
                    CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), chars, normalized.utf8.count,
                        sp.bindMemory(to: UInt8.self).baseAddress, salt.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), 600_000,
                        out.bindMemory(to: UInt8.self).baseAddress, 32)
                }
            }
        }
        guard status == kCCSuccess else { throw VladixfrV1Envelope.Failure.cryptographyUnavailable }
        let key = SymmetricKey(data: keyData)
        let header = concatenate([Data("VLADIXFR".utf8), Data([1,1,1,0]), be32(600_000), salt])
        func protect(_ clear: Data, index: UInt64, kind: UInt8) throws -> Data {
            let frame = Data([kind]) + be32(UInt32(clear.count))
            let counter = be64(index)
            let nonce = try AES.GCM.Nonce(data: Data("XFR1".utf8) + counter)
            let aad = concatenate([header, counter, frame])
            let encrypted = try AES.GCM.seal(clear, using: key, nonce: nonce, authenticating: aad)
            return concatenate([frame, encrypted.ciphertext, encrypted.tag])
        }
        var result = header
        var index: UInt64 = 0
        for offset in stride(from: 0, to: body.count, by: 65536) {
            result.append(try protect(Data(body[offset..<min(offset + 65536, body.count)]), index: index, kind: 0))
            index += 1
        }
        let final = malformedTerminal ? Data(repeating: 0, count: 40) : be64(UInt64(body.count)) + Data(SHA256.hash(data: body))
        result.append(try protect(final, index: index, kind: 1))
        return result
    }
}
