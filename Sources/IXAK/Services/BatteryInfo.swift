import Foundation
import IOKit
import IOKit.ps

/// Battery health as macOS reports it. No UI text here - views map it to
/// words (see BatteryView), so this file can be reused as-is elsewhere.
enum BatteryHealth: Equatable {
    case good
    case fair
    case poor
    /// "Check Battery" - shown by macOS as "Service Recommended".
    case serviceRecommended
    case permanentFailure
    /// A value this code doesn't know yet, kept verbatim.
    case other(String)

    /// Maps the raw IOPS string. Verified on a real Mac: IOPS returned
    /// "Check Battery" while System Settings / system_profiler showed
    /// "Service Recommended" (system_profiler -json carries the same raw
    /// "Check Battery"). The other values come from IOPSKeys.h.
    init?(raw: String?) {
        guard let raw = raw?.trimmingCharacters(in: .whitespaces), !raw.isEmpty else { return nil }
        switch raw {
        case "Good": self = .good
        case "Fair": self = .fair
        case "Poor": self = .poor
        case "Check Battery": self = .serviceRecommended
        case "Permanent Battery Failure": self = .permanentFailure
        default: self = .other(raw)
        }
    }
}

/// One battery reading. Every field is optional: a value macOS didn't
/// report is nil ("no data"), never 0.
///
/// Sources: charge, charging state and health come from the public IOKit
/// power-source API (IOPSCopyPowerSourcesInfo) - the same numbers as the
/// menu bar and `pmset -g batt`. Capacity in mAh, cycles and temperature
/// are only in the AppleSmartBattery registry entry, which is not a
/// documented contract and may change between macOS versions.
struct BatteryInfo: Equatable {
    var chargePercent: Int?
    var isCharging: Bool?
    var health: BatteryHealth?
    var cycleCount: Int?
    var designCapacity: Int?
    var maxCapacity: Int?
    var temperatureCelsius: Double?

    /// Current full-charge capacity relative to design, like macOS's
    /// "Maximum Capacity".
    var maxCapacityPercent: Double? {
        guard let maxCapacity, let designCapacity, designCapacity > 0 else { return nil }
        return Double(maxCapacity) / Double(designCapacity) * 100
    }

    /// Returns nil when there is no internal battery (desktop Mac).
    static func read() -> BatteryInfo? {
        guard let powerSource = internalBatteryDescription() else { return nil }
        return parse(powerSource: powerSource, registry: smartBatteryProperties())
    }

    /// Pure mapping from the two raw dictionaries - testable without hardware.
    static func parse(powerSource: [String: Any], registry: [String: Any]?) -> BatteryInfo {
        var info = BatteryInfo()

        if let current = int(powerSource[kIOPSCurrentCapacityKey]),
           let max = int(powerSource[kIOPSMaxCapacityKey]), max > 0 {
            info.chargePercent = Int((Double(current) / Double(max) * 100).rounded())
        }
        info.isCharging = powerSource[kIOPSIsChargingKey] as? Bool
        // The header documents "Check Battery" under BatteryHealthCondition,
        // but macOS has been seen to put it in BatteryHealth with the
        // condition empty - so read both, condition first.
        info.health = BatteryHealth(raw: powerSource[kIOPSBatteryHealthConditionKey] as? String)
            ?? BatteryHealth(raw: powerSource[kIOPSBatteryHealthKey] as? String)

        if let registry {
            info.cycleCount = int(registry["CycleCount"])
            info.designCapacity = positive(int(registry["DesignCapacity"]))
            // "MaxCapacity" is a percentage (<= 100) on Apple Silicon, so the
            // raw mAh value comes first. Older Intel Macs may lack the raw key
            // and report mAh in MaxCapacity - not verified on Intel hardware.
            info.maxCapacity = positive(int(registry["AppleRawMaxCapacity"]))
                ?? int(registry["MaxCapacity"]).flatMap { $0 > 100 ? $0 : nil }
            // Reported in hundredths of a degree Celsius (3005 = 30.05 °C).
            if let raw = int(registry["Temperature"]) {
                info.temperatureCelsius = Double(raw) / 100
            }
        }
        return info
    }

    private static func int(_ value: Any?) -> Int? {
        (value as? NSNumber)?.intValue
    }

    private static func positive(_ value: Int?) -> Int? {
        guard let value, value > 0 else { return nil }
        return value
    }

    private static func internalBatteryDescription() -> [String: Any]? {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else {
            return nil
        }
        for source in list {
            guard let description = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue() as? [String: Any] else { continue }
            if description[kIOPSTypeKey] as? String == kIOPSInternalBatteryType {
                return description
            }
        }
        return nil
    }

    private static func smartBatteryProperties() -> [String: Any]? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }

        var propsUnmanaged: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &propsUnmanaged, kCFAllocatorDefault, 0) == KERN_SUCCESS else {
            return nil
        }
        return propsUnmanaged?.takeRetainedValue() as? [String: Any]
    }
}
