import Foundation
import XCTest
@testable import MyNest

final class NestStreamingArchiveTests: XCTestCase {
    func testMultiFrameRoundTripAndVerifyWithoutLeavingFiles() throws {
        let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try NestProtectedFiles.makePrivateDirectory(home)
        defer { try? FileManager.default.removeItem(at: home) }
        let source = home.appending(path: "source")
        let bytes = Data((0..<190_000).map { UInt8(truncatingIfNeeded: $0) })
        try bytes.write(to: source, options: .completeFileProtection)
        let fileName = UUID().uuidString.lowercased() + ".pdf"
        let metadata = Data("{\"household\":\"Synthetic\"}".utf8)
        let archive = home.appending(path: "roundtrip.mynestios")
        try NestStreamingArchive.write(metadata: metadata, sources: [.init(name: fileName, file: source, bytes: UInt64(bytes.count))],
                                       password: "backup password", to: archive)
        let check = try NestStreamingArchive.read(from: archive, password: "backup password")
        XCTAssertEqual(check.metadata, metadata)
        XCTAssertTrue(check.files.isEmpty)
        let unpacked = try NestStreamingArchive.read(from: archive, password: "backup password", stagingBase: home)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(unpacked.files[fileName])), bytes)
        XCTAssertThrowsError(try NestStreamingArchive.read(from: archive, password: "wrong password", stagingBase: home))
        let truncated = home.appending(path: "truncated")
        try Data(try Data(contentsOf: archive).dropLast(20)).write(to: truncated)
        XCTAssertThrowsError(try NestStreamingArchive.read(from: truncated, password: "backup password", stagingBase: home))
        let staging = try FileManager.default.contentsOfDirectory(at: home, includingPropertiesForKeys: [.isDirectoryKey]).filter {
            (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        }
        XCTAssertEqual(staging.count, 1, "Failed verification must remove protected staging files")
    }

    func testRejectsPathComponentsAndDuplicateIdentifiers() throws {
        let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let file = home.appending(path: "copy")
        let metadata = Data([1])
        XCTAssertThrowsError(try NestStreamingArchive.write(metadata: metadata, sources: [.init(name: "../copy.pdf", file: file, bytes: 1)],
                                                             password: "safe password", to: home))
        let name = UUID().uuidString.lowercased() + ".jpg"
        let source = NestStreamingArchive.Source(name: name, file: file, bytes: 1)
        XCTAssertThrowsError(try NestStreamingArchive.write(metadata: metadata, sources: [source, source],
                                                             password: "safe password", to: home))
        XCTAssertFalse(FileManager.default.fileExists(atPath: home.path))
    }
}
