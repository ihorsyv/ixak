import Foundation
import XCTest
@testable import IXAK

/// Runs against a throwaway folder - never the real MobileSync/Backup.
final class DeviceBackupScannerTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("IXAKBackupTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path)
        try? FileManager.default.removeItem(at: root)
    }

    private func date(_ day: Int) -> Date {
        Date(timeIntervalSince1970: TimeInterval(day) * 86_400)
    }

    private func write(_ plist: [String: Any], to url: URL) throws {
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)
        try data.write(to: url)
    }

    @discardableResult
    private func makeBackup(
        _ folder: String,
        device: String? = nil,
        name: String? = "iPhone Igor",
        day: Int? = 10,
        encrypted: Bool? = false,
        payloadBytes: Int = 1000
    ) throws -> URL {
        let url = root.appendingPathComponent(folder)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        var info: [String: Any] = ["Product Type": "iPhone15,2", "Product Version": "18.1"]
        if let device { info["Target Identifier"] = device }
        if let name { info["Device Name"] = name }
        if let day { info["Last Backup Date"] = date(day) }
        try write(info, to: url.appendingPathComponent("Info.plist"))
        if let encrypted {
            try write(["IsEncrypted": encrypted], to: url.appendingPathComponent("Manifest.plist"))
        }
        try Data(count: payloadBytes).write(to: url.appendingPathComponent("payload"))
        return url
    }

    private func found() throws -> [DeviceBackup] {
        guard case .found(let backups) = DeviceBackupScanner(root: root).scan() else {
            XCTFail("expected backups")
            return []
        }
        return backups
    }

    func testMissingFolderMeansNoBackups() {
        let scanner = DeviceBackupScanner(root: root.appendingPathComponent("absent"))
        guard case .noBackups = scanner.scan() else { return XCTFail("expected noBackups") }
    }

    func testEmptyFolderMeansNoBackups() {
        guard case .noBackups = DeviceBackupScanner(root: root).scan() else { return XCTFail("expected noBackups") }
    }

    func testUnreadableFolderMeansNoAccess() throws {
        try makeBackup("A")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: root.path)
        guard case .noAccess = DeviceBackupScanner(root: root).scan() else { return XCTFail("expected noAccess") }
    }

    func testReadsDeviceDetailsAndSize() throws {
        try makeBackup("A", device: "udid-1", encrypted: true, payloadBytes: 5000)
        let backup = try XCTUnwrap(try found().first)
        XCTAssertEqual(backup.deviceID, "UDID-1")
        XCTAssertEqual(backup.deviceName, "iPhone Igor")
        XCTAssertEqual(backup.model, "iPhone15,2")
        XCTAssertEqual(backup.osVersion, "18.1")
        XCTAssertEqual(backup.lastBackup, date(10))
        XCTAssertEqual(backup.isEncrypted, true)
        XCTAssertGreaterThanOrEqual(backup.sizeBytes, 5000)
        XCTAssertFalse(backup.isSelected, "nothing is selected for deletion by default")
    }

    func testLooseFilesAreIgnoredAndBrokenBackupIsStillListed() throws {
        try Data("x".utf8).write(to: root.appendingPathComponent("stray.txt"))
        let broken = root.appendingPathComponent("broken")
        try FileManager.default.createDirectory(at: broken, withIntermediateDirectories: true)
        let backups = try found()
        XCTAssertEqual(backups.count, 1)
        XCTAssertNil(backups[0].deviceName)
        XCTAssertNil(backups[0].isEncrypted)
        XCTAssertEqual(backups[0].deviceID, "BROKEN")
    }

    func testOnlyNewestBackupOfEachDeviceIsLatest() throws {
        try makeBackup("old", device: "phone", day: 1)
        try makeBackup("new", device: "phone", day: 5)
        try makeBackup("pad", device: "ipad", day: 2)
        let latest = Set(try found().filter(\.isLatestOfDevice).map(\.url.lastPathComponent))
        XCTAssertEqual(latest, ["new", "pad"])
    }

    func testUndatedBackupIsLatestOnlyWhenAlone() throws {
        try makeBackup("undated", device: "phone", day: nil)
        try makeBackup("dated", device: "phone", day: 3)
        try makeBackup("solo", device: "pad", day: nil)
        try makeBackup("w1", device: "watch", day: nil)
        try makeBackup("w2", device: "watch", day: nil)
        let latest = Set(try found().filter(\.isLatestOfDevice).map(\.url.lastPathComponent))
        XCTAssertEqual(latest, ["dated", "solo"])
    }

    private func impact(deleting names: Set<String>) throws -> DeviceBackupScanner.DeletionImpact {
        let all = try found()
        return DeviceBackupScanner.deletionImpact(of: all.filter { names.contains($0.url.lastPathComponent) }, among: all)
    }

    func testDeletionImpact() throws {
        try makeBackup("old", device: "phone", name: "iPhone", day: 1)
        try makeBackup("new", device: "phone", name: "iPhone", day: 5)
        try makeBackup("pad", device: "ipad", name: "iPad", day: 2)
        XCTAssertEqual(try impact(deleting: ["old"]), .init())
        XCTAssertEqual(try impact(deleting: ["new"]), .init(noneLeft: [], latestGone: ["iPhone"]))
        XCTAssertEqual(try impact(deleting: ["old", "new"]), .init(noneLeft: ["iPhone"], latestGone: []))
        XCTAssertEqual(try impact(deleting: ["pad"]), .init(noneLeft: ["iPad"], latestGone: []))
    }

    func testDeletingAllUndatedBackupsSaysNoneLeft() throws {
        try makeBackup("w1", device: "watch", name: "Pad", day: nil)
        try makeBackup("w2", device: "watch", name: "Pad", day: nil)
        XCTAssertEqual(try impact(deleting: ["w1", "w2"]), .init(noneLeft: ["Pad"], latestGone: []))
    }

    func testLinkToMissingPlaceIsReported() throws {
        let link = root.appendingPathComponent("Backup")
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: "/Volumes/IXAKTestNoSuchDisk/Backup")
        guard case .linkTargetMissing(let target) = DeviceBackupScanner(root: link).scan() else {
            return XCTFail("expected linkTargetMissing")
        }
        XCTAssertEqual(target, "/Volumes/IXAKTestNoSuchDisk/Backup")
    }

    func testBackupsBehindAWorkingLinkAreListed() throws {
        let real = root.appendingPathComponent("External")
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        let saved = root
        root = real
        try makeBackup("A", device: "1")
        root = saved
        let link = root.appendingPathComponent("Backup")
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: real.path)
        guard case .found(let backups) = DeviceBackupScanner(root: link).scan() else {
            return XCTFail("expected backups")
        }
        XCTAssertEqual(backups.map(\.url.lastPathComponent), ["A"])
    }

    func testAllStillPresent() throws {
        try makeBackup("a", device: "1")
        let gone = try makeBackup("b", device: "2")
        let listed = try found()
        XCTAssertTrue(DeviceBackupScanner.allStillPresent(listed))
        try FileManager.default.removeItem(at: gone)
        XCTAssertFalse(DeviceBackupScanner.allStillPresent(listed))
    }

    func testNewestFirst() throws {
        try makeBackup("a", device: "1", day: 1)
        try makeBackup("b", device: "2", day: 9)
        try makeBackup("c", device: "3", day: nil)
        XCTAssertEqual(try found().map(\.url.lastPathComponent), ["b", "a", "c"])
    }
}
