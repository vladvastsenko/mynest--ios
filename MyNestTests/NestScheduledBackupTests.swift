import Foundation
import XCTest
@testable import MyNest

final class NestScheduledBackupTests: XCTestCase {
    func testCadenceIsMeasuredFromConfigurationThenSuccessfulCopy() {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        var config = NestScheduledBackupConfiguration(
            generation: UUID(), householdID: UUID(), cadence: .weekly,
            bookmark: Data(), password: "fixture-password", configuredAt: start, lastSuccess: nil
        )
        XCTAssertEqual(config.nextDue, Calendar.current.date(byAdding: .day, value: 7, to: start))
        let succeeded = start.addingTimeInterval(1000)
        config.lastSuccess = succeeded
        XCTAssertEqual(config.nextDue, Calendar.current.date(byAdding: .day, value: 7, to: succeeded))
        XCTAssertEqual(config.publicState.householdID, config.householdID)
    }

    @MainActor func testNamedExportNeverReadsOrSwitchesTheActiveHousehold() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try NestStore(folder: folder)
        let first = store.activeHouseholdID
        try store.upsert(NestRecord(module: .shopping, title: "Only first fixture"))
        let second = NestHousehold(name: "Other fixture")
        try store.saveHousehold(second)
        try store.selectHousehold(second.id)
        try store.upsert(NestRecord(module: .shopping, title: "Only second fixture"))
        let archive = try store.backupData(householdID: first)
        try store.validateBackup(archive)
        XCTAssertTrue(String(decoding: archive, as: UTF8.self).contains("Only first fixture"))
        XCTAssertFalse(String(decoding: archive, as: UTF8.self).contains("Only second fixture"))
        XCTAssertEqual(store.activeHouseholdID, second.id)
        XCTAssertEqual(store.records(in: .shopping).map(\.title), ["Only second fixture"])
    }

    func testAuthenticatedReadBackNeverOverwritesAndFailedOutputIsRemoved() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let payload = Data("encrypted fixture".utf8)
        let archive = try NestBackupCodec.seal(payload, password: "fixture-password")
        let name = "MyNest-auto-fixture.mynestios", bad = "MyNest-auto-bad.mynestios"
        let target = folder.appendingPathComponent(name)
        try Data([99]).write(to: target)
        XCTAssertThrowsError(try NestScheduledBackupWriter.writeUnique(
            archive, expectedPayload: payload, password: "fixture-password", folder: folder, filename: name))
        XCTAssertEqual(try Data(contentsOf: target), Data([99]))
        XCTAssertThrowsError(try NestScheduledBackupWriter.writeUnique(
            archive, expectedPayload: payload, password: "wrong-password", folder: folder, filename: bad))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent(bad).path))
        try FileManager.default.removeItem(at: target)
        let output = try NestScheduledBackupWriter.writeUnique(
            archive, expectedPayload: payload, password: "fixture-password", folder: folder, filename: name)
        XCTAssertEqual(output.filename, name)
        XCTAssertEqual(try NestBackupCodec.open(Data(contentsOf: target), password: "fixture-password"), payload)
    }
}
