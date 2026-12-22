import Foundation

enum SummaryStatus: Equatable {
    case ok
    /// Something the user should look at.
    case attention
    /// A neutral note: not checked, or not a problem by itself.
    case info
}

struct SummaryItem: Identifiable {
    let id: String
    let status: SummaryStatus
    let title: BilingualText
    let detail: BilingualText
    /// Section that lets the user act on this row, if there is one.
    let section: AppSection?
}

/// Time Machine as far as the preferences file tells.
enum TimeMachineState: Equatable {
    case notConfigured
    /// `lastBackup` is nil when the file has no snapshot dates.
    case configured(lastBackup: Date?)
}

/// Turns raw readings into the rows of the Summary screen. Pure functions,
/// no system access: the readings come in as arguments, so each rule can be
/// tested on its own. A rule returns nil when there is nothing to say (no
/// battery on a desktop Mac, no backups): the row is left out, not shown as "ok".
///
/// There is deliberately no overall score. A number like "87%" would be
/// invented precision; the screen only counts rows that need attention.
enum SummaryChecks {
    static let lowDiskFraction = 0.10
    static let lowDiskBytes: Int64 = 20_000_000_000
    static let worrisomeBatteryPercent = 80.0
    static let backupsHeavyBytes: Int64 = 20_000_000_000
    static let timeMachineStaleDays = 14

    private static func size(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowsNonnumericFormatting = false
        return formatter.string(fromByteCount: bytes)
    }

    // MARK: Disk

    /// Free space of the startup volume and the drive's S.M.A.R.T. status.
    /// `smart` is the raw text ("Verified", "Failing", ...).
    static func disk(free: Int64?, total: Int64?, smart: String?) -> SummaryItem? {
        let title = BilingualText(en: "Disk", ru: "Диск")
        var lowSpace = false
        var spaceEN: String?
        var spaceRU: String?
        if let free, let total, total > 0 {
            lowSpace = free < lowDiskBytes || Double(free) / Double(total) < lowDiskFraction
            spaceEN = "\(size(free)) free of \(size(total))"
            spaceRU = "Свободно \(size(free)) из \(size(total))"
        }
        // Only values that say the drive is failing count. "Not Supported",
        // "Not Available" or a text diskutil adds later are not an alarm.
        let smartTrouble = smart.map { ["Failing", "About to Fail"].contains($0) } ?? false
        guard spaceEN != nil || smart != nil else { return nil }

        var en: [String] = []
        var ru: [String] = []
        if smartTrouble, let smart {
            en.append("The drive reports S.M.A.R.T. status \"\(smart)\". Back up your data.")
            ru.append("Накопитель сообщает статус S.M.A.R.T. «\(smart)». Сделайте резервную копию данных.")
        }
        if let spaceEN, let spaceRU {
            en.append(lowSpace ? "\(spaceEN). Little space left: see Cleanup and Storage." : "\(spaceEN).")
            ru.append(lowSpace ? "\(spaceRU). Мало места: посмотрите «Чистку» и «Хранилище»." : "\(spaceRU).")
        }
        let status: SummaryStatus = (lowSpace || smartTrouble) ? .attention : .ok
        return SummaryItem(
            id: "disk", status: status, title: title,
            detail: BilingualText(en: en.joined(separator: " "), ru: ru.joined(separator: " ")),
            section: lowSpace ? .storage : .thisMac
        )
    }

    // MARK: Battery

    static func battery(_ info: BatteryInfo?) -> SummaryItem? {
        guard let info else { return nil }
        let title = BilingualText(en: "Battery", ru: "Батарея")
        var badHealth = false
        switch info.health {
        case .poor, .serviceRecommended, .permanentFailure: badHealth = true
        default: break
        }
        let worn = (info.maxCapacityPercent ?? 100) < worrisomeBatteryPercent
        var en: [String] = []
        var ru: [String] = []
        if let percent = info.maxCapacityPercent {
            en.append("Capacity \(Int(percent.rounded()))% of new")
            ru.append("Ёмкость \(Int(percent.rounded()))% от новой")
        }
        if let cycles = info.cycleCount {
            en.append("\(cycles) charge cycles")
            ru.append("циклов зарядки: \(cycles)")
        }
        guard !en.isEmpty || badHealth else { return nil }
        var enSentences: [String] = en.isEmpty ? [] : [en.joined(separator: ", ") + "."]
        var ruSentences: [String] = ru.isEmpty ? [] : [ru.joined(separator: ", ") + "."]
        if badHealth {
            enSentences.append("macOS recommends a battery service.")
            ruSentences.append("macOS рекомендует обслуживание батареи.")
        } else if worn {
            enSentences.append("Below 80% of new capacity: the battery is worn.")
            ruSentences.append("Меньше 80% от новой ёмкости: батарея изношена.")
        }
        return SummaryItem(
            id: "battery", status: (badHealth || worn) ? .attention : .ok, title: title,
            detail: BilingualText(en: enSentences.joined(separator: " "), ru: ruSentences.joined(separator: " ")),
            section: .battery
        )
    }

    // MARK: Security

    static func security(_ status: SystemInfo.SecurityStatus) -> SummaryItem? {
        let title = BilingualText(en: "System protection", ru: "Защита системы")
        let checks: [(name: String, on: Bool?)] = [
            ("SIP", status.sip), ("FileVault", status.fileVault), ("Gatekeeper", status.gatekeeper),
        ]
        guard checks.contains(where: { $0.on != nil }) else { return nil }
        let off = checks.filter { $0.on == false }.map(\.name)
        let unknown = checks.filter { $0.on == nil }.map(\.name)
        var en: String
        var ru: String
        if off.isEmpty {
            let on = checks.filter { $0.on == true }.map(\.name).joined(separator: ", ")
            en = "\(on): on."
            ru = "\(on): включены."
        } else {
            let names = off.joined(separator: ", ")
            en = "Off: \(names)."
            ru = "Выключено: \(names)."
        }
        if !unknown.isEmpty {
            let names = unknown.joined(separator: ", ")
            en += " Could not check: \(names)."
            ru += " Не удалось проверить: \(names)."
        }
        // The macOS firewall is off by default, so off is only mentioned.
        if status.firewall == false {
            en += " The firewall is off."
            ru += " Брандмауэр выключен."
        }
        return SummaryItem(
            id: "security", status: off.isEmpty ? .ok : .attention, title: title,
            detail: BilingualText(en: en, ru: ru), section: .thisMac
        )
    }

    // MARK: iPhone backups

    static func deviceBackups(_ result: DeviceBackupScanResult) -> SummaryItem? {
        let title = BilingualText(en: "iPhone backups", ru: "Копии iPhone")
        switch result {
        case .noBackups:
            return nil
        case .noAccess:
            return SummaryItem(
                id: "backups", status: .info, title: title,
                detail: BilingualText(
                    en: "Not checked: macOS does not let IXAK read the backup folder (needs Full Disk Access).",
                    ru: "Не проверено: macOS не даёт IXAK прочитать папку с копиями (нужен полный доступ к диску)."
                ),
                section: .deviceBackups
            )
        case .linkTargetMissing(let target):
            return SummaryItem(
                id: "backups", status: .info, title: title,
                detail: BilingualText(
                    en: "Not checked: the backup folder points to \(target), which is not available now.",
                    ru: "Не проверено: папка с копиями ведёт в \(target), а это место сейчас недоступно."
                ),
                section: .deviceBackups
            )
        case .failed:
            return SummaryItem(
                id: "backups", status: .info, title: title,
                detail: BilingualText(en: "Not checked: the backup folder could not be read.", ru: "Не проверено: папку с копиями не удалось прочитать."),
                section: .deviceBackups
            )
        case .found(let backups):
            let total = backups.reduce(Int64(0)) { $0 + $1.sizeBytes }
            let heavy = total >= backupsHeavyBytes
            return SummaryItem(
                id: "backups", status: heavy ? .attention : .ok, title: title,
                detail: BilingualText(
                    en: "\(backups.count) on this Mac, \(size(total)) in total." + (heavy ? " Old ones can be removed." : ""),
                    ru: "На этом Mac: \(backups.count), всего \(size(total))." + (heavy ? " Старые можно удалить." : "")
                ),
                section: .deviceBackups
            )
        }
    }

    // MARK: Time Machine

    static func timeMachine(_ state: TimeMachineState, now: Date = Date()) -> SummaryItem {
        let title = BilingualText(en: "Time Machine", ru: "Time Machine")
        switch state {
        case .notConfigured:
            return SummaryItem(
                id: "timemachine", status: .info, title: title,
                detail: BilingualText(
                    en: "Not set up. If you back up this Mac another way, that is fine.",
                    ru: "Не настроен. Если вы делаете копии этого Mac другим способом, это нормально."
                ),
                section: nil
            )
        case .configured(let last):
            guard let last else {
                return SummaryItem(
                    id: "timemachine", status: .info, title: title,
                    detail: BilingualText(
                        en: "Set up; the date of the last backup could not be read.",
                        ru: "Настроен; дату последней копии определить не удалось."
                    ),
                    section: nil
                )
            }
            let days = max(0, Calendar.current.dateComponents([.day], from: last, to: now).day ?? 0)
            let stale = days >= timeMachineStaleDays
            return SummaryItem(
                id: "timemachine", status: stale ? .attention : .ok, title: title,
                detail: BilingualText(
                    en: days == 0 ? "Last backup today." : "Last backup \(days) days ago." + (stale ? " Connect the backup disk." : ""),
                    ru: days == 0 ? "Последняя копия сегодня." : "Последняя копия \(days) дн. назад." + (stale ? " Подключите диск с копиями." : "")
                ),
                section: nil
            )
        }
    }

    /// Reads /Library/Preferences/com.apple.TimeMachine.plist (readable
    /// without admin rights). `tmutil latestbackup` is not used: it tries to
    /// mount the backup disk. The format of `Destinations`/`SnapshotDates`
    /// could not be checked against a configured Mac when this was written;
    /// anything unexpected reads as "date unknown", never as an alarm.
    static func readTimeMachine(plistURL: URL = URL(fileURLWithPath: "/Library/Preferences/com.apple.TimeMachine.plist")) -> TimeMachineState {
        guard let data = try? Data(contentsOf: plistURL),
              let plist = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any],
              let destinations = plist["Destinations"] as? [[String: Any]],
              !destinations.isEmpty
        else { return .notConfigured }
        let dates = destinations.flatMap { ($0["SnapshotDates"] as? [Date]) ?? [] }
        return .configured(lastBackup: dates.max())
    }

    // MARK: Whole screen

    /// Rows that need attention first; otherwise the original order.
    static func ordered(_ items: [SummaryItem]) -> [SummaryItem] {
        let rank: (SummaryStatus) -> Int = { $0 == .attention ? 0 : ($0 == .ok ? 1 : 2) }
        return items.enumerated()
            .sorted { (rank($0.element.status), $0.offset) < (rank($1.element.status), $1.offset) }
            .map(\.element)
    }
}

/// The one reading the Summary needs that has no existing service:
/// S.M.A.R.T. status of the startup drive, from `diskutil` (fast, unlike
/// the `system_profiler` call behind the This Mac tab).
enum SummaryProbe {
    /// Runs every reading and builds the rows. Slow (CLIs, backup folder
    /// walk): call off the main thread.
    static func collect() -> [SummaryItem] {
        let root = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [
            .volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey,
        ])
        let items: [SummaryItem?] = [
            SummaryChecks.disk(
                free: root?.volumeAvailableCapacityForImportantUsage,
                total: root?.volumeTotalCapacity.map(Int64.init),
                smart: smartStatus()
            ),
            SummaryChecks.battery(BatteryInfo.read()),
            SummaryChecks.security(SystemInfo.loadSecurity()),
            SummaryChecks.deviceBackups(DeviceBackupScanner.standard.scan()),
            SummaryChecks.timeMachine(SummaryChecks.readTimeMachine()),
        ]
        return SummaryChecks.ordered(items.compactMap { $0 })
    }

    static func smartStatus() -> String? {
        let executable = "/usr/sbin/diskutil"
        guard FileManager.default.isExecutableFile(atPath: executable) else { return nil }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = ["info", "-plist", "/"]
        let out = Pipe()
        process.standardOutput = out
        process.standardError = Pipe()
        do { try process.run() } catch { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0,
              let plist = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
        else { return nil }
        return plist["SMARTStatus"] as? String
    }
}
