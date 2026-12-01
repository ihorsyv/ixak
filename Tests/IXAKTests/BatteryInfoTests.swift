import Foundation
import XCTest
@testable import IXAK

final class BatteryInfoTests: XCTestCase {
    /// Shape of the real readings taken on the audit Mac (2026-12-01).
    private let powerSource: [String: Any] = [
        "Current Capacity": 49, "Max Capacity": 100, "Is Charging": false,
        "BatteryHealth": "Check Battery", "BatteryHealthCondition": "",
        "Type": "InternalBattery",
    ]
    private let registry: [String: Any] = [
        "CycleCount": 785, "DesignCapacity": 5103, "MaxCapacity": 100,
        "AppleRawMaxCapacity": 4033, "AppleRawCurrentCapacity": 1903, "Temperature": 3005,
    ]

    func testChargeComesFromPowerSourceNotRawRegistry() {
        let info = BatteryInfo.parse(powerSource: powerSource, registry: registry)
        XCTAssertEqual(info.chargePercent, 49) // pmset said 49%; raw 1903/4033 would be 47%
    }

    func testCheckBatteryInHealthKeyMeansServiceRecommended() {
        let info = BatteryInfo.parse(powerSource: powerSource, registry: registry)
        XCTAssertEqual(info.health, .serviceRecommended)
    }

    func testConditionKeyWinsWhenPresent() {
        var source = powerSource
        source["BatteryHealth"] = "Good"
        source["BatteryHealthCondition"] = "Permanent Battery Failure"
        XCTAssertEqual(BatteryInfo.parse(powerSource: source, registry: nil).health, .permanentFailure)
    }

    func testUnknownHealthIsKeptVerbatim() {
        var source = powerSource
        source["BatteryHealth"] = "Something New"
        XCTAssertEqual(BatteryInfo.parse(powerSource: source, registry: nil).health, .other("Something New"))
    }

    func testCapacityAndTemperatureUnits() throws {
        let info = BatteryInfo.parse(powerSource: powerSource, registry: registry)
        XCTAssertEqual(info.maxCapacity, 4033) // mAh, not the registry's 100%
        XCTAssertEqual(try XCTUnwrap(info.maxCapacityPercent), 79.0, accuracy: 0.1)
        XCTAssertEqual(try XCTUnwrap(info.temperatureCelsius), 30.05, accuracy: 0.001)
        XCTAssertEqual(info.cycleCount, 785)
    }

    func testMissingValuesAreNilNotZero() {
        let info = BatteryInfo.parse(powerSource: ["Type": "InternalBattery"], registry: [:])
        XCTAssertEqual(info, BatteryInfo())
        XCTAssertNil(info.maxCapacityPercent)

        let noRegistry = BatteryInfo.parse(powerSource: powerSource, registry: nil)
        XCTAssertNil(noRegistry.cycleCount)
        XCTAssertNil(noRegistry.temperatureCelsius)
        XCTAssertNil(BatteryInfo.parse(powerSource: powerSource, registry: ["DesignCapacity": 0]).designCapacity)
    }

    /// Read-only comparison with `pmset -g batt` on this Mac; skipped on desktops.
    func testLiveChargeMatchesPmset() throws {
        guard let info = BatteryInfo.read() else { throw XCTSkip("No internal battery") }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        process.arguments = ["-g", "batt"]
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        guard let match = output.range(of: #"\d+(?=%)"#, options: .regularExpression),
              let pmset = Int(output[match]) else { throw XCTSkip("pmset output not recognized") }
        let charge = try XCTUnwrap(info.chargePercent)
        XCTAssertLessThanOrEqual(abs(charge - pmset), 1)
    }
}

final class BatteryInfoIntelFallbackTests: XCTestCase {
    func testMaxCapacityInMilliampHoursIsUsedWithoutRawKey() {
        let info = BatteryInfo.parse(powerSource: [:], registry: ["MaxCapacity": 4500, "DesignCapacity": 5000])
        XCTAssertEqual(info.maxCapacity, 4500)
        let percentOnly = BatteryInfo.parse(powerSource: [:], registry: ["MaxCapacity": 100, "DesignCapacity": 5000])
        XCTAssertNil(percentOnly.maxCapacity)
    }
}
