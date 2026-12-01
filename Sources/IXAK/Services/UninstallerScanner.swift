import AppKit
import Foundation

struct InstalledApp: Identifiable {
    let id = UUID()
    let url: URL
    let name: String
    let bundleID: String?
    let sizeBytes: Int64

    var sizeFormatted: String {
        ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file)
    }
}

struct LeftoverItem: Identifiable {
    let id = UUID()
    let url: URL
    let sizeBytes: Int64
    /// Nothing is pre-selected: the user ticks each item deliberately.
    var isSelected: Bool = false

    var sizeFormatted: String {
        ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file)
    }
}

/// Finds installed .app bundles and, given one, the files it scatters
/// across ~/Library - and separately, files that look like app leftovers
/// but whose owning app isn't installed anywhere IXAK can see: leftovers
/// from a past uninstall that only dragged the .app to Trash.
///
/// Directories are injected so tests can run against temporary folders
/// instead of the real ~/Library; the app uses `standard`.
struct UninstallerScanner: Sendable {
    /// Folders whose apps the user may uninstall.
    let appDirectories: [URL]
    /// Folders whose apps are only used to know which bundle IDs are
    /// installed (orphan check) and are never offered for removal.
    let systemAppDirectories: [URL]
    let leftoverDirectories: [URL]
    /// Whether macOS itself knows an app with this ID, wherever it lives
    /// (Downloads, an external disk, ...). Injected so tests stay hermetic.
    var isKnownToSystem: @Sendable (String) -> Bool = { _ in false }

    static let standard: UninstallerScanner = {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let library = home.appendingPathComponent("Library")
        return UninstallerScanner(
            appDirectories: [
                URL(fileURLWithPath: "/Applications"),
                home.appendingPathComponent("Applications"),
            ],
            systemAppDirectories: [URL(fileURLWithPath: "/System/Applications")],
            leftoverDirectories: [
                "Caches", "Application Support", "Preferences", "Saved Application State",
                "Logs", "Containers", "WebKit", "HTTPStorages",
            ].map { library.appendingPathComponent($0) },
            // A copy still sitting in the Trash doesn't count as installed.
            isKnownToSystem: { id in
                NSWorkspace.shared.urlsForApplications(withBundleIdentifier: id).contains {
                    FileManager.default.fileExists(atPath: $0.path)
                        && !$0.pathComponents.contains { $0 == ".Trash" || $0 == ".Trashes" }
                }
            }
        )
    }()

    /// Apple's own apps (com.apple.*) are never offered: their ~/Library
    /// data is often shared with system services. This also hides Apple's
    /// App Store apps (Xcode, Pages, ...) - remove those via Finder.
    static func isProtected(bundleID: String?) -> Bool {
        bundleID?.lowercased().hasPrefix("com.apple.") == true
    }

    /// Apple data under any prefix: "com.apple.x", but also
    /// "systemgroup.com.apple.x" or "group.com.apple.x".
    static func isAppleData(name: String) -> Bool {
        let lower = name.lowercased()
        return lower.hasPrefix("com.apple.") || lower.contains(".com.apple.")
    }

    /// Extensions macOS puts after a bundle ID in ~/Library file names.
    private static let knownExtensions: Set<String> = ["plist", "savedstate", "binarycookies", "lockfile"]
    /// A bundle ID extended by one of these is a separately installed
    /// edition of the app, not part of it.
    private static let editionSuffixes: Set<String> = ["alpha", "beta", "canary", "dev", "nightly"]

    /// "com.foo.app" itself, optionally followed by one component or a
    /// "helper..." chain ("com.foo.app.helper.renderer") and/or known
    /// extensions. Other long tails ("com.google.chrome.for.testing") are
    /// treated as another app.
    private static func fileName(_ file: String, matchesBundleID id: String) -> Bool {
        if file == id { return true }
        guard file.hasPrefix(id + ".") else { return false }
        var tail = file.dropFirst(id.count + 1).split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        while let last = tail.last, knownExtensions.contains(last) { tail.removeLast() }
        guard let first = tail.first else { return true }
        if first == "helper" { return true }
        return tail.count == 1 && !editionSuffixes.contains(first)
    }

    /// True when a ~/Library entry name belongs to the app: it matches the
    /// bundle ID (see above) or is exactly the app's name (with or without
    /// an extension). No substring matching: "tv" must not match
    /// "tvOS-sim", and "com.foo.app" must not match "com.foo.application".
    static func entry(named fileName: String, belongsTo app: InstalledApp) -> Bool {
        let file = fileName.lowercased()
        if let id = app.bundleID?.lowercased(), !id.isEmpty {
            if Self.fileName(file, matchesBundleID: id) { return true }
        }
        let name = app.name.lowercased()
        guard !name.isEmpty else { return false }
        if file == name { return true }
        let stem = (file as NSString).deletingPathExtension
        return stem != file && stem == name
    }

    /// Removable apps only: nothing from the system app folders and
    /// nothing with a com.apple.* bundle ID.
    func installedApps() -> [InstalledApp] {
        let fm = FileManager.default
        var apps: [InstalledApp] = []
        for dir in appDirectories {
            guard let entries = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { continue }
            for url in entries where url.pathExtension == "app" {
                // A link to an app: trashing it removes only the link while
                // the real app (and its data) stays in use.
                if (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true { continue }
                let bundleID = Bundle(url: url)?.bundleIdentifier
                guard !Self.isProtected(bundleID: bundleID) else { continue }
                // displayName keeps ".app" when Finder shows all extensions;
                // exact-name matching needs the bare name.
                var name = fm.displayName(atPath: url.path)
                if name.lowercased().hasSuffix(".app") { name = String(name.dropLast(4)) }
                let size = FileSizeUtil.directorySize(at: url) ?? 0
                apps.append(InstalledApp(url: url, name: name, bundleID: bundleID, sizeBytes: size))
            }
        }
        return apps.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Same enumeration as `installedApps()` but skips `FileSizeUtil.directorySize`
    /// (a full recursive disk walk per app) - for callers that only need bundle IDs.
    private func installedBundleIDs() -> Set<String> {
        Set(allInstalledBundles().compactMap { Bundle(url: $0)?.bundleIdentifier?.lowercased() })
    }

    /// Every .app in the app folders, including subfolders such as
    /// "Utilities" or a vendor's folder, without looking inside bundles.
    private func allInstalledBundles() -> [URL] {
        var found: [URL] = []
        func walk(_ dir: URL, depth: Int) {
            guard let entries = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else { return }
            for url in entries {
                if url.pathExtension == "app" {
                    found.append(url)
                } else if depth < 3, (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                    walk(url, depth: depth + 1)
                }
            }
        }
        for dir in appDirectories + systemAppDirectories {
            walk(dir, depth: 1)
        }
        return found
    }

    /// Another installed .app with the same bundle ID. The two share their
    /// ~/Library data, so none of it is a leftover while one remains.
    func otherCopy(of app: InstalledApp) -> URL? {
        guard let id = app.bundleID?.lowercased(), !id.isEmpty else { return nil }
        let own = app.url.resolvingSymlinksInPath().path
        return allInstalledBundles().first {
            $0.resolvingSymlinksInPath().path != own && Bundle(url: $0)?.bundleIdentifier?.lowercased() == id
        }
    }

    /// Entries under the leftover directories that belong to the app by
    /// bundle ID or exact name - see `entry(named:belongsTo:)`.
    func leftovers(for app: InstalledApp) -> [LeftoverItem] {
        guard !Self.isProtected(bundleID: app.bundleID), otherCopy(of: app) == nil else { return [] }
        // An entry claimed by another installed app with a longer bundle ID
        // ("com.foo.app.pro" next to "com.foo.app") stays with that app.
        let ownID = app.bundleID?.lowercased() ?? ""
        let longerIDs = ownID.isEmpty ? [] : installedBundleIDs().filter { $0.hasPrefix(ownID + ".") }
        return scanLeftoverDirectories { url in
            let file = url.lastPathComponent.lowercased()
            guard !longerIDs.contains(where: { file == $0 || file.hasPrefix($0 + ".") }) else { return false }
            return Self.entry(named: file, belongsTo: app)
        }
    }

    /// Entries that look like a reverse-DNS bundle identifier (the naming
    /// convention macOS itself uses for these files) but don't match any
    /// currently installed app.
    ///
    /// Two safety filters beyond the exact-ID check:
    /// - com.apple.* is always excluded, under any prefix. Most of it is background daemons
    ///   (com.apple.homed, com.apple.remindd, ...) that never appear as a
    ///   .app in /Applications yet are very much alive - flagging their
    ///   caches/state as "orphaned" would be actively misleading.
    /// - A vendor-prefix match (first two dotted components, e.g.
    ///   "com.microsoft") also counts as installed, since helper processes
    ///   often write under a sibling ID to the app's own bundle ID (e.g.
    ///   "com.microsoft.autoupdate.fba" next to the app's
    ///   "com.microsoft.autoupdate2") - an exact-ID match alone would flag
    ///   live helper data from an app that's still installed.
    func orphanedLeftovers() -> [LeftoverItem] {
        let installedIDs = installedBundleIDs()
        let installedVendorPrefixes = Set(installedIDs.compactMap(Self.vendorPrefix))
        guard let bundleIDPattern = try? NSRegularExpression(pattern: #"^[a-z0-9]+(\.[a-z0-9-]+){2,}$"#) else { return [] }
        let appTraces = bundleIDsWithAppTraces()

        return scanLeftoverDirectories { url in
            // Folders keep their full name (see bundleIDStem); a file's
            // last component is an extension, so "install.2024.log" is not
            // mistaken for a bundle ID.
            let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
            let stemLower = isDirectory
                ? Self.bundleIDStem(of: url.lastPathComponent)
                : url.deletingPathExtension().lastPathComponent.lowercased()
            guard !Self.isAppleData(name: url.lastPathComponent) else { return false }
            let range = NSRange(stemLower.startIndex..., in: stemLower)
            guard bundleIDPattern.firstMatch(in: stemLower, range: range) != nil else { return false }
            // "group.com.vendor.x" is shared data of vendor "com.vendor".
            var owner = stemLower
            for prefix in ["group.", "systemgroup."] where owner.hasPrefix(prefix) {
                owner.removeFirst(prefix.count)
            }
            if installedIDs.contains(owner) { return false }
            if let prefix = Self.vendorPrefix(of: owner), installedVendorPrefixes.contains(prefix) { return false }
            // Command-line tools and background helpers also name folders in
            // reverse-DNS style (org.swift.swiftpm). Offer a folder only if
            // the same ID left a trace that apps with a UI leave.
            if isDirectory, !appTraces.contains(stemLower) { return false }
            // The app may live outside the scanned folders.
            if isKnownToSystem(owner) { return false }
            return true
        }
    }

    /// IDs that have a sandbox container, a preferences file or saved
    /// window state.
    private func bundleIDsWithAppTraces() -> Set<String> {
        let traceFolders: Set<String> = ["Containers", "Preferences", "Saved Application State"]
        var ids = Set<String>()
        for dir in leftoverDirectories where traceFolders.contains(dir.lastPathComponent) {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
            ids.formUnion(names.map(Self.bundleIDStem))
        }
        return ids
    }

    /// Lowercased name without known file extensions. A folder named after
    /// a bundle ID ("com.vendor.tool") keeps its last component - treating
    /// it as an extension would hide the folder from the orphan check.
    static func bundleIDStem(of fileName: String) -> String {
        var parts = fileName.lowercased().split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        while parts.count > 1, let last = parts.last, knownExtensions.contains(last) { parts.removeLast() }
        return parts.joined(separator: ".")
    }

    private static func vendorPrefix(of bundleID: String) -> String? {
        let parts = bundleID.split(separator: ".")
        guard parts.count >= 2 else { return nil }
        return "\(parts[0]).\(parts[1])"
    }

    private func scanLeftoverDirectories(matching predicate: (URL) -> Bool) -> [LeftoverItem] {
        let fm = FileManager.default
        var results: [LeftoverItem] = []
        var seenPaths = Set<String>()

        for dir in leftoverDirectories {
            guard let entries = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { continue }
            for url in entries {
                guard predicate(url), seenPaths.insert(url.path).inserted else { continue }
                let size = FileSizeUtil.directorySize(at: url) ?? 0
                results.append(LeftoverItem(url: url, sizeBytes: size))
            }
        }
        return results.sorted { $0.sizeBytes > $1.sizeBytes }
    }

    static func moveToTrash(_ items: [LeftoverItem]) -> [URL: Error] {
        var failures: [URL: Error] = [:]
        for item in items {
            do {
                try FileManager.default.trashItem(at: item.url, resultingItemURL: nil)
            } catch {
                failures[item.url] = error
            }
        }
        return failures
    }

    /// A permission refusal (not "file not found" and the like) for
    /// something inside ~/Library/Containers.
    static func isBlockedContainer(_ url: URL, error: Error) -> Bool {
        guard url.path.contains("/Library/Containers/") else { return false }
        var current: NSError? = error as NSError
        while let e = current {
            if e.domain == NSCocoaErrorDomain, e.code == NSFileWriteNoPermissionError || e.code == NSFileReadNoPermissionError { return true }
            if e.domain == NSPOSIXErrorDomain, e.code == Int(EPERM) || e.code == Int(EACCES) { return true }
            current = e.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return false
    }

    static func moveAppToTrash(_ app: InstalledApp) throws {
        try FileManager.default.trashItem(at: app.url, resultingItemURL: nil)
    }
}
