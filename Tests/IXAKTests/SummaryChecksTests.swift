import Foundation
import XCTest
@testable import IXAK

final class SummaryChecksTests: XCTestCase {
    private let gb: Int64 = 1_000_000_000

    // MARK: Disk

    func testDiskOkWhenPlentyOfSpace() throws {
        let item = try XCTUnwrap(SummaryChecks.disk(free: 100 * gb, total: 250 * gb, smart: "Verified"))
        XCTAssertEqual(item.status, .ok)
    }

    func testDiskAttentionBelowTenPercent() throws {
        let item = try XCTUnwrap(SummaryChecks.disk(free: 90 * gb, total: 1000 * gb, smart: "Verified"))
        XCTAssertEqual(item.status, .attention)
        XCTAssertEqual(item.section, .storage)
    }

    func testDiskAttentionBelowTwentyGigabytes() throws {
        let item = try XCTUnwrap(SummaryChecks.disk(free: 15 * gb, total: 100 * gb, smart: nil))
        XCTAssertEqual(item.status, .attention)
    }

    func testDiskSmartProblemIsAttentionEvenWithSpace() throws {
        let item = try XCTUnwrap(SummaryChecks.disk(free: 100 * gb, total: 250 * gb, smart: "Failing"))
        XCTAssertEqual(item.status, .attention)
        XCTAssertTrue(item.detail.en.contains("Failing"))
    }

    func testOnlyKnownBadSmartValuesAreAProblem() throws {
        for fine in ["Not Supported", "Not Available", "Verified", "Something New"] {
            let item = try XCTUnwrap(SummaryChecks.disk(free: 100 * gb, total: 250 * gb, smart: fine))
            XCTAssertEqual(item.status, .ok, fine)
        }
        let item = try XCTUnwrap(SummaryChecks.disk(free: 100 * gb, total: 250 * gb, smart: "About to Fail"))
        XCTAssertEqual(item.status, .attention)
    }

    func testDiskWithNoReadingsIsLeftOut() {
        XCTAssertNil(SummaryChecks.disk(free: nil, total: nil, smart: nil))
    }

    // MARK: Security readings

    func testSwitchStateIsStrict() {
        let state = SystemInfo.switchState
        XCTAssertEqual(state("FileVault is On.", "is On", "is Off"), true)
        XCTAssertEqual(state("FileVault is Off.", "is On", "is Off"), false)
        XCTAssertNil(state("Error: unable to read FileVault state", "is On", "is Off"), "a failing tool is unknown, not off")
        XCTAssertNil(state("", "is On", "is Off"))
        XCTAssertNil(state(nil, "is On", "is Off"))
        XCTAssertEqual(state("System Integrity Protection status: enabled.", "enabled", "disabled"), true)
        XCTAssertEqual(state("System Integrity Protection status: disabled.", "enabled", "disabled"), false)
        XCTAssertNil(state("System Integrity Protection status: unknown (Custom Configuration).\nKext Signing: enabled\nDebugging Restrictions: disabled", "enabled", "disabled"),
                     "a custom configuration mentions both words")
    }

    // MARK: Battery

    private func battery(health: BatteryHealth? = .good, max: Int? = 4500, design: Int? = 5000, cycles: Int? = 200) -> BatteryInfo {
        var info = BatteryInfo()
        info.health = health
        info.maxCapacity = max
        info.designCapacity = design
        info.cycleCount = cycles
        return info
    }

    func testNoBatteryMeansNoRow() {
        XCTAssertNil(SummaryChecks.battery(nil))
    }

    func testHealthyBatteryIsOk() throws {
        XCTAssertEqual(try XCTUnwrap(SummaryChecks.battery(battery())).status, .ok)
    }

    func testWornCapacityIsAttentionAtBelowEightyPercent() throws {
        XCTAssertEqual(try XCTUnwrap(SummaryChecks.battery(battery(max: 3999))).status, .attention)
        XCTAssertEqual(try XCTUnwrap(SummaryChecks.battery(battery(max: 4000))).status, .ok)
    }

    func testServiceRecommendedIsAttentionAndHasNoDoublePeriod() throws {
        let item = try XCTUnwrap(SummaryChecks.battery(battery(health: .serviceRecommended, max: nil, design: nil, cycles: nil)))
        XCTAssertEqual(item.status, .attention)
        XCTAssertFalse(item.detail.en.contains(".."))
        XCTAssertFalse(item.detail.ru.contains(".."))
    }

    func testBatteryReasonIsNamedHonestly() throws {
        let capacityOnly = try XCTUnwrap(SummaryChecks.battery(battery(health: .good, max: 3500)))
        XCTAssertFalse(capacityOnly.detail.en.contains("macOS recommends"), "macOS rated it good")
        XCTAssertTrue(capacityOnly.detail.en.contains("80%"))
        let rated = try XCTUnwrap(SummaryChecks.battery(battery(health: .serviceRecommended)))
        XCTAssertTrue(rated.detail.en.contains("macOS recommends"))
    }

    // MARK: Security

    func testSecurityOk() throws {
        let item = try XCTUnwrap(SummaryChecks.security(.init(sip: true, fileVault: true, gatekeeper: true, firewall: false)))
        XCTAssertEqual(item.status, .ok, "an off firewall is only mentioned")
        XCTAssertTrue(item.detail.en.contains("firewall"))
    }

    func testSecurityNamesWhatIsOff() throws {
        let item = try XCTUnwrap(SummaryChecks.security(.init(sip: true, fileVault: false, gatekeeper: true, firewall: true)))
        XCTAssertEqual(item.status, .attention)
        XCTAssertTrue(item.detail.en.contains("FileVault"))
        XCTAssertFalse(item.detail.en.contains("SIP"))
    }

    func testSecurityUnknownIsNotTreatedAsOff() throws {
        let item = try XCTUnwrap(SummaryChecks.security(.init(sip: true, fileVault: nil, gatekeeper: true, firewall: nil)))
        XCTAssertEqual(item.status, .ok)
        XCTAssertTrue(item.detail.en.contains("Could not check"))
    }

    func testSecurityAllUnknownIsLeftOut() {
        XCTAssertNil(SummaryChecks.security(.init(sip: nil, fileVault: nil, gatekeeper: nil, firewall: nil)))
    }

    // MARK: iPhone backups

    private func backup(_ name: String, bytes: Int64) -> DeviceBackup {
        DeviceBackup(
            url: URL(fileURLWithPath: "/tmp/\(name)"), deviceID: name, deviceName: name,
            model: nil, osVersion: nil, lastBackup: nil, isEncrypted: nil, sizeBytes: bytes
        )
    }

    func testBackupsRules() throws {
        XCTAssertNil(SummaryChecks.deviceBackups(.noBackups))
        XCTAssertEqual(try XCTUnwrap(SummaryChecks.deviceBackups(.noAccess)).status, .info)
        XCTAssertEqual(try XCTUnwrap(SummaryChecks.deviceBackups(.failed("x"))).status, .info)
        XCTAssertEqual(try XCTUnwrap(SummaryChecks.deviceBackups(.found([backup("a", bytes: 5 * gb)]))).status, .ok)
        let heavy = try XCTUnwrap(SummaryChecks.deviceBackups(.found([backup("a", bytes: 12 * gb), backup("b", bytes: 12 * gb)])))
        XCTAssertEqual(heavy.status, .attention)
        XCTAssertEqual(heavy.section, .deviceBackups)
    }

    // MARK: Time Machine

    func testTimeMachineRules() {
        let now = Date()
        let day: TimeInterval = 86_400
        XCTAssertEqual(SummaryChecks.timeMachine(.notConfigured, now: now).status, .info)
        XCTAssertEqual(SummaryChecks.timeMachine(.configured(lastBackup: nil), now: now).status, .info)
        XCTAssertEqual(SummaryChecks.timeMachine(.configured(lastBackup: now.addingTimeInterval(-3 * day)), now: now).status, .ok)
        XCTAssertEqual(SummaryChecks.timeMachine(.configured(lastBackup: now.addingTimeInterval(-20 * day)), now: now).status, .attention)
    }

    func testReadTimeMachinePlist() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("IXAKSummary-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        func write(_ plist: [String: Any], _ name: String) throws -> URL {
            let url = dir.appendingPathComponent(name)
            try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: url)
            return url
        }
        let older = Date(timeIntervalSince1970: 1_000_000)
        let newer = Date(timeIntervalSince1970: 2_000_000)

        XCTAssertEqual(SummaryChecks.readTimeMachine(plistURL: dir.appendingPathComponent("absent.plist")), .notConfigured)
        XCTAssertEqual(SummaryChecks.readTimeMachine(plistURL: try write(["PreferencesVersion": 6], "bare.plist")), .notConfigured)
        XCTAssertEqual(SummaryChecks.readTimeMachine(plistURL: try write(["Destinations": [[String: Any]]()], "empty.plist")), .notConfigured)
        let configured = try write(["Destinations": [["SnapshotDates": [older, newer]], ["SnapshotDates": [older]]]], "tm.plist")
        XCTAssertEqual(SummaryChecks.readTimeMachine(plistURL: configured), .configured(lastBackup: newer))
        let noDates = try write(["Destinations": [["DestinationID": "x"]]], "nodates.plist")
        XCTAssertEqual(SummaryChecks.readTimeMachine(plistURL: noDates), .configured(lastBackup: nil))
    }

    // MARK: Order

    func testAttentionRowsComeFirstOtherwiseOrderIsKept() {
        func item(_ id: String, _ status: SummaryStatus) -> SummaryItem {
            SummaryItem(id: id, status: status, title: BilingualText(en: id, ru: id), detail: BilingualText(en: "", ru: ""), section: nil)
        }
        let ordered = SummaryChecks.ordered([item("a", .info), item("b", .ok), item("c", .attention), item("d", .ok), item("e", .attention)])
        XCTAssertEqual(ordered.map(\.id), ["c", "e", "b", "d", "a"])
    }
}
