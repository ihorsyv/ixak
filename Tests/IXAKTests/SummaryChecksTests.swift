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
        XCTAssertEqual(item.reasons, [.lowDiskSpace])
    }

    func testDiskAttentionBelowTwentyGigabytes() throws {
        let item = try XCTUnwrap(SummaryChecks.disk(free: 15 * gb, total: 100 * gb, smart: nil))
        XCTAssertEqual(item.status, .attention)
    }

    func testDiskSmartProblemIsAttentionEvenWithSpace() throws {
        let item = try XCTUnwrap(SummaryChecks.disk(free: 100 * gb, total: 250 * gb, smart: "Failing"))
        XCTAssertEqual(item.status, .attention)
        XCTAssertEqual(item.reasons, [.driveFailing])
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
        XCTAssertNil(SummaryChecks.disk(free: nil, total: nil, smart: "Verified"), "a row with nothing to say is not shown")
    }

    func testSmartIsMentionedOnlyWhenRead() throws {
        let read = try XCTUnwrap(SummaryChecks.disk(free: 100 * gb, total: 250 * gb, smart: "Verified"))
        XCTAssertTrue(read.detail.en.contains("S.M.A.R.T."))
        let notRead = try XCTUnwrap(SummaryChecks.disk(free: 100 * gb, total: 250 * gb, smart: nil))
        XCTAssertFalse(notRead.detail.en.contains("S.M.A.R.T."))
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

    /// Phrasings printed by macOS 26.6 (on) and their documented off forms.
    func testSwitchStateOnRealToolPhrasings() {
        let state = SystemInfo.switchState
        XCTAssertEqual(state("assessments enabled", "assessments enabled", "assessments disabled"), true)
        XCTAssertEqual(state("assessments disabled", "assessments enabled", "assessments disabled"), false)
        XCTAssertEqual(state("Firewall is enabled. (State = 1)", "is enabled", "is disabled"), true)
        XCTAssertEqual(state("Firewall is disabled. (State = 0)", "is enabled", "is disabled"), false)
        XCTAssertNil(state("Firewall is on", "is enabled", "is disabled"), "an unknown phrasing is unknown, not off")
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
        XCTAssertEqual(capacityOnly.reasons, [.batteryBelowThreshold], "macOS rated it good, so it must not claim so")
        let rated = try XCTUnwrap(SummaryChecks.battery(battery(health: .serviceRecommended)))
        XCTAssertEqual(rated.reasons, [.batteryRatedByMacOS])
    }

    // MARK: Security

    func testSecurityOk() throws {
        let item = try XCTUnwrap(SummaryChecks.security(.init(sip: true, fileVault: true, gatekeeper: true, firewall: false)))
        XCTAssertEqual(item.status, .ok, "an off firewall is only mentioned")
        XCTAssertEqual(item.reasons, [.firewallOff])
    }

    func testSecurityNamesWhatIsOff() throws {
        let item = try XCTUnwrap(SummaryChecks.security(.init(sip: true, fileVault: false, gatekeeper: true, firewall: true)))
        XCTAssertEqual(item.status, .attention)
        XCTAssertEqual(item.reasons, [.protectionOff(["FileVault"])])
    }

    func testSecurityUnknownIsNotTreatedAsOff() throws {
        let item = try XCTUnwrap(SummaryChecks.security(.init(sip: true, fileVault: nil, gatekeeper: true, firewall: nil)))
        XCTAssertEqual(item.status, .info, "not verified is not a green check")
        XCTAssertEqual(item.reasons, [.protectionUnchecked(["FileVault"])])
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
        XCTAssertEqual(heavy.reasons, [.backupsHeavy])
    }

    // MARK: Order

    func testAttentionRowsComeFirstOtherwiseOrderIsKept() {
        func item(_ id: String, _ status: SummaryStatus) -> SummaryItem {
            SummaryItem(id: id, status: status, title: BilingualText(en: id, ru: id), detail: BilingualText(en: "", ru: ""), section: nil)
        }
        let ordered = SummaryChecks.ordered([item("a", .info), item("b", .ok), item("c", .attention), item("d", .ok), item("e", .attention)])
        XCTAssertEqual(ordered.map(\.id), ["c", "e", "b", "d", "a"])
    }

    func testPercentRuleDoesNotFlagBigDisks() {
        // 8% of 4 TB is 320 GB free: plenty.
        let big = SummaryChecks.disk(free: 320 * gb, total: 4000 * gb, smart: nil)
        XCTAssertEqual(big?.reasons, [])
        // 8% of 500 GB is 40 GB free: the percentage rule still applies.
        let small = SummaryChecks.disk(free: 40 * gb, total: 500 * gb, smart: nil)
        XCTAssertEqual(small?.reasons, [.lowDiskSpace])
    }

    func testDiskThresholdBoundaries() {
        // Exactly 20 GB free is not "under 20 GB"; just under it is.
        XCTAssertEqual(SummaryChecks.disk(free: 20 * gb, total: 1000 * gb, smart: nil)?.reasons, [.lowDiskSpace])
        XCTAssertEqual(SummaryChecks.disk(free: 20 * gb - 1, total: 1000 * gb, smart: nil)?.reasons, [.lowDiskSpace])
        XCTAssertEqual(SummaryChecks.disk(free: 20 * gb, total: 100 * gb, smart: nil)?.reasons, [])
        // 99 GB of 1 TB is 9.9%: flagged. 100 GB is at the cap: not flagged.
        XCTAssertEqual(SummaryChecks.disk(free: 99 * gb, total: 1000 * gb, smart: nil)?.reasons, [.lowDiskSpace])
        XCTAssertEqual(SummaryChecks.disk(free: 100 * gb, total: 1001 * gb, smart: nil)?.reasons, [])
    }
}
