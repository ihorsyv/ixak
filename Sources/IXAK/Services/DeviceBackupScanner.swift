import Foundation

/// One iPhone/iPad backup that Finder (or iTunes) made on this Mac.
struct DeviceBackup: Identifiable {
    let url: URL
    var id: URL { url }
    /// Groups backups of the same device; from Info.plist, else the folder name.
    let deviceID: String
    let deviceName: String?
    /// "iPhone 14 Pro" when Info.plist has it, else the model code ("iPhone15,2").
    let model: String?
    let osVersion: String?
    let lastBackup: Date?
    /// nil when Manifest.plist is missing or unreadable.
    let isEncrypted: Bool?
    let sizeBytes: Int64
    /// The newest backup of its device on this Mac: deleting it leaves
    /// nothing on this Mac to restore that device from.
    var isLatestOfDevice = false
    var isSelected = false

    var sizeFormatted: String {
        ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file)
    }
}

enum DeviceBackupScanResult {
    /// There is no backup folder: this Mac never backed up a device.
    case noBackups
    /// macOS refused to list the folder; it needs Full Disk Access.
    case noAccess
    case failed(String)
    /// The backup folder is a link to a place that is not there now,
    /// usually an external disk that is not connected.
    case linkTargetMissing(String)
    case found([DeviceBackup])
}

/// Reads backups from ~/Library/Application Support/MobileSync/Backup.
/// Each backup is a folder; Info.plist describes the device and the date,
/// Manifest.plist says whether the backup is encrypted. Serial number,
/// IMEI and phone number in Info.plist are ignored: not shown or stored.
struct DeviceBackupScanner {
    let root: URL

    static let standard = DeviceBackupScanner(
        root: FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/MobileSync/Backup")
    )

    func scan() -> DeviceBackupScanResult {
        let fm = FileManager.default
        // The folder is often a link to an external disk to save space.
        // Listing a link by URL does not follow it, so resolve it first;
        // a link whose target is gone usually means the disk is unplugged.
        var folder = root
        if let target = try? fm.destinationOfSymbolicLink(atPath: root.path) {
            let resolved = URL(fileURLWithPath: target, relativeTo: root.deletingLastPathComponent()).standardizedFileURL
            guard fm.fileExists(atPath: resolved.path) else { return .linkTargetMissing(target) }
            folder = resolved
        }
        let entries: [URL]
        do {
            entries = try fm.contentsOfDirectory(
                at: folder,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            )
        } catch {
            if Self.isMissing(error) { return .noBackups }
            if Self.isPermissionDenied(error) { return .noAccess }
            return .failed(error.localizedDescription)
        }

        var backups = entries
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .map(read)
        Self.markLatest(&backups)
        backups.sort { ($0.lastBackup ?? .distantPast) > ($1.lastBackup ?? .distantPast) }
        return backups.isEmpty ? .noBackups : .found(backups)
    }

    private func read(_ folder: URL) -> DeviceBackup {
        let info = Self.plist(folder.appendingPathComponent("Info.plist"))
        let manifest = Self.plist(folder.appendingPathComponent("Manifest.plist"))
        let deviceID = (info?["Target Identifier"] as? String)
            ?? (info?["Unique Identifier"] as? String)
            ?? folder.lastPathComponent
        return DeviceBackup(
            url: folder,
            deviceID: deviceID.uppercased(),
            deviceName: (info?["Device Name"] as? String) ?? (info?["Display Name"] as? String),
            model: (info?["Product Name"] as? String) ?? (info?["Product Type"] as? String),
            osVersion: info?["Product Version"] as? String,
            lastBackup: (info?["Last Backup Date"] as? Date) ?? (manifest?["Date"] as? Date),
            isEncrypted: manifest?["IsEncrypted"] as? Bool,
            sizeBytes: FileSizeUtil.directorySize(at: folder) ?? 0
        )
    }

    /// Marks the newest dated backup of each device, or a device's sole
    /// backup. Undated backups cannot be ordered, so several undated backups
    /// of one device get no mark; deleting all of them is still caught by
    /// `deletionImpact` (no backup left).
    static func markLatest(_ backups: inout [DeviceBackup]) {
        let byDevice = Dictionary(grouping: backups.indices, by: { backups[$0].deviceID })
        for indices in byDevice.values {
            let dated = indices.filter { backups[$0].lastBackup != nil }
            if let newest = dated.max(by: { backups[$0].lastBackup! < backups[$1].lastBackup! }) {
                backups[newest].isLatestOfDevice = true
            } else if indices.count == 1 {
                backups[indices[0]].isLatestOfDevice = true
            }
        }
    }

    /// What deleting `selected` does to each device's backups on this Mac.
    struct DeletionImpact: Equatable {
        /// Devices that would have no backup left on this Mac.
        var noneLeft: [String] = []
        /// Devices losing their newest backup but keeping others, which are
        /// older or undated (not checked for being complete).
        var latestGone: [String] = []
    }

    static func deletionImpact(of selected: [DeviceBackup], among all: [DeviceBackup]) -> DeletionImpact {
        let selectedIDs = Set(selected.map(\.id))
        var impact = DeletionImpact()
        let byDevice = Dictionary(grouping: all, by: \.deviceID)
        for deviceID in byDevice.keys.sorted() {
            let backups = byDevice[deviceID]!
            let going = backups.filter { selectedIDs.contains($0.id) }
            guard !going.isEmpty else { continue }
            let name = backups.compactMap(\.deviceName).first ?? deviceID
            if going.count == backups.count {
                impact.noneLeft.append(name)
            } else if going.contains(where: \.isLatestOfDevice) {
                impact.latestGone.append(name)
            }
        }
        return impact
    }

    /// True when every listed backup folder is still on disk. A backup
    /// removed elsewhere (Finder) after the scan would make the warnings in
    /// the confirmation wrong, so the list must be rescanned first.
    static func allStillPresent(_ backups: [DeviceBackup]) -> Bool {
        backups.allSatisfy { FileManager.default.fileExists(atPath: $0.url.path) }
    }

    static func moveToTrash(_ backups: [DeviceBackup]) -> [URL: Error] {
        var failures: [URL: Error] = [:]
        for backup in backups {
            do {
                try FileManager.default.trashItem(at: backup.url, resultingItemURL: nil)
            } catch {
                failures[backup.url] = error
            }
        }
        return failures
    }

    private static func plist(_ url: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
    }

    private static func underlyingPOSIXCode(_ error: Error) -> Int32? {
        let ns = error as NSError
        if ns.domain == NSPOSIXErrorDomain { return Int32(ns.code) }
        if let underlying = ns.userInfo[NSUnderlyingErrorKey] as? NSError, underlying.domain == NSPOSIXErrorDomain {
            return Int32(underlying.code)
        }
        return nil
    }

    static func isMissing(_ error: Error) -> Bool {
        let ns = error as NSError
        if ns.domain == NSCocoaErrorDomain && ns.code == NSFileReadNoSuchFileError { return true }
        return underlyingPOSIXCode(error) == ENOENT
    }

    static func isPermissionDenied(_ error: Error) -> Bool {
        let ns = error as NSError
        if ns.domain == NSCocoaErrorDomain && ns.code == NSFileReadNoPermissionError { return true }
        let code = underlyingPOSIXCode(error)
        return code == EPERM || code == EACCES
    }
}
