import Foundation
import XCTest
@testable import IXAK

/// Runs against a throwaway folder tree - never the real ~/Library or /Applications.
final class UninstallerScannerTests: XCTestCase {
    private var root: URL!
    private var scanner: UninstallerScanner!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("IXAKTests-\(UUID().uuidString)")
        let dirs = ["Applications", "SystemApplications", "Library/Caches", "Library/Preferences", "Library/Containers"]
        for dir in dirs {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(dir), withIntermediateDirectories: true)
        }
        scanner = UninstallerScanner(
            appDirectories: [root.appendingPathComponent("Applications")],
            systemAppDirectories: [root.appendingPathComponent("SystemApplications")],
            leftoverDirectories: ["Caches", "Preferences", "Containers"].map {
                root.appendingPathComponent("Library").appendingPathComponent($0)
            }
        )
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    @discardableResult
    private func makeApp(_ name: String, bundleID: String, in dir: String = "Applications") throws -> URL {
        let app = root.appendingPathComponent(dir).appendingPathComponent("\(name).app")
        let contents = app.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let plist: [String: Any] = ["CFBundleIdentifier": bundleID, "CFBundleName": name, "CFBundlePackageType": "APPL"]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: contents.appendingPathComponent("Info.plist"))
        return app
    }

    private func touch(_ relative: String, directory: Bool = false) throws {
        let url = root.appendingPathComponent("Library").appendingPathComponent(relative)
        if directory {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        } else {
            try Data("x".utf8).write(to: url)
        }
    }

    private func leftoverNames(for name: String, bundleID: String?) -> Set<String> {
        let app = InstalledApp(url: root.appendingPathComponent("Applications/\(name).app"), name: name, bundleID: bundleID, sizeBytes: 0)
        return Set(scanner.leftovers(for: app).map(\.url.lastPathComponent))
    }

    func testShortNameMatchesOnlyExactName() throws {
        try touch("Caches/TV", directory: true)
        try touch("Caches/tvOS-sim", directory: true)
        try touch("Caches/com.example.tvguide", directory: true)
        try touch("Preferences/MyTVApp.plist")

        XCTAssertEqual(leftoverNames(for: "TV", bundleID: "com.example.tv"), ["TV"])
    }

    func testBundleIDMatchesOnDotBoundaryOnly() throws {
        try touch("Caches/com.foo.app", directory: true)
        try touch("Preferences/com.foo.app.plist")
        try touch("Containers/com.foo.app.helper", directory: true)
        try touch("Caches/com.foo.application", directory: true)
        try touch("Preferences/com.foo.apps.plist")
        try touch("Caches/xcom.foo.app", directory: true)

        XCTAssertEqual(
            leftoverNames(for: "Foo", bundleID: "com.foo.app"),
            ["com.foo.app", "com.foo.app.plist", "com.foo.app.helper"]
        )
    }

    func testNameMatchIsExactWithOrWithoutExtension() throws {
        try touch("Caches/Slack", directory: true)
        try touch("Preferences/Slack.plist")
        try touch("Caches/SlackHelper", directory: true)
        try touch("Caches/Slack Beta", directory: true)

        XCTAssertEqual(leftoverNames(for: "Slack", bundleID: nil), ["Slack", "Slack.plist"])
    }

    func testOtherEditionsAndLongTailsAreNotTheApps() throws {
        try touch("Preferences/com.google.Chrome.plist")
        try touch("Preferences/com.google.Chrome.for.testing.plist")
        try touch("Preferences/com.google.Chrome.canary.plist")
        try touch("Caches/com.google.Chrome.helper", directory: true)

        XCTAssertEqual(
            leftoverNames(for: "Google Chrome", bundleID: "com.google.Chrome"),
            ["com.google.Chrome.plist", "com.google.Chrome.helper"]
        )
    }

    func testHelperChainsAndCompoundSuffixesStayWithApp() throws {
        try touch("Caches/com.foo.app.helper.Renderer", directory: true)
        try touch("Preferences/com.foo.app.helper.GPU.plist")
        try touch("Preferences/com.foo.app.plist.lockfile")

        XCTAssertEqual(
            leftoverNames(for: "Foo", bundleID: "com.foo.app"),
            ["com.foo.app.helper.Renderer", "com.foo.app.helper.GPU.plist", "com.foo.app.plist.lockfile"]
        )
    }

    private func makeSubfolder(_ name: String) throws {
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Applications/\(name)"), withIntermediateDirectories: true)
    }

    func testAppsInSubfoldersCountAsInstalled() throws {
        try makeSubfolder("Suite")
        try makeApp("Foo Pro", bundleID: "com.foo.app.pro", in: "Applications/Suite")
        try touch("Preferences/com.foo.app.pro.plist")
        try touch("Preferences/com.foo.app.plist")

        XCTAssertEqual(leftoverNames(for: "Foo", bundleID: "com.foo.app"), ["com.foo.app.plist"])
        XCTAssertTrue(scanner.orphanedLeftovers().isEmpty)
    }

    func testSecondCopyMeansNoLeftovers() throws {
        let first = try makeApp("Foo", bundleID: "com.foo.app")
        try makeSubfolder("Old")
        try makeApp("Foo 2", bundleID: "com.foo.app", in: "Applications/Old")
        try touch("Caches/com.foo.app", directory: true)
        let app = InstalledApp(url: first, name: "Foo", bundleID: "com.foo.app", sizeBytes: 0)

        XCTAssertEqual(scanner.otherCopy(of: app)?.lastPathComponent, "Foo 2.app")
        XCTAssertTrue(scanner.leftovers(for: app).isEmpty)
    }

    func testSingleCopyIsNotItsOwnDuplicate() throws {
        let url = try makeApp("Foo", bundleID: "com.foo.app")
        let app = InstalledApp(url: url, name: "Foo", bundleID: "com.foo.app", sizeBytes: 0)

        XCTAssertNil(scanner.otherCopy(of: app))
    }

    func testOrphanFoldersNamedByThreePartIDAreFound() throws {
        try makeApp("Thing", bundleID: "org.live.thing")
        try touch("Containers/com.gone.sandboxed", directory: true)
        try touch("Preferences/com.gone.tool.plist")
        try touch("Caches/com.gone.tool", directory: true)
        try touch("Containers/group.org.live.shared", directory: true)
        try touch("Caches/org.live.thing", directory: true)

        XCTAssertEqual(
            Set(scanner.orphanedLeftovers().map(\.url.lastPathComponent)),
            ["com.gone.sandboxed", "com.gone.tool", "com.gone.tool.plist"]
        )
    }

    func testFoldersWithoutAppTracesAreNotOffered() throws {
        try touch("Caches/org.swift.swiftpm", directory: true)
        try touch("Caches/com.vercel.cli", directory: true)

        XCTAssertTrue(scanner.orphanedLeftovers().isEmpty)
    }

    func testAppKnownToSystemElsewhereIsNotOrphaned() throws {
        try touch("Containers/com.elsewhere.app", directory: true)
        scanner.isKnownToSystem = { $0 == "com.elsewhere.app" }

        XCTAssertTrue(scanner.orphanedLeftovers().isEmpty)
    }

    func testSymlinkedAppIsNotOffered() throws {
        let real = try makeApp("Foo", bundleID: "com.foo.app", in: "SystemApplications")
        try FileManager.default.createSymbolicLink(
            at: root.appendingPathComponent("Applications/Foo.app"), withDestinationURL: real)

        XCTAssertTrue(scanner.installedApps().isEmpty)
    }

    func testOnlyPermissionErrorsInContainersCountAsBlocked() {
        let container = URL(fileURLWithPath: "/x/Library/Containers/com.a.b")
        let denied = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError)
        let wrapped = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteUnknownError,
                              userInfo: [NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(EPERM))])
        let missing = NSError(domain: NSCocoaErrorDomain, code: NSFileNoSuchFileError)

        XCTAssertTrue(UninstallerScanner.isBlockedContainer(container, error: denied))
        XCTAssertTrue(UninstallerScanner.isBlockedContainer(container, error: wrapped))
        XCTAssertFalse(UninstallerScanner.isBlockedContainer(container, error: missing))
        XCTAssertFalse(UninstallerScanner.isBlockedContainer(URL(fileURLWithPath: "/x/Library/Caches/a"), error: denied))
    }

    func testOrdinaryDottedFilesAreNotOrphans() throws {
        try touch("Caches/install.2024.log")
        try touch("Preferences/settings.v2.json")

        XCTAssertTrue(scanner.orphanedLeftovers().isEmpty)
    }

    func testEntryOfAnotherInstalledAppIsLeftAlone() throws {
        try makeApp("Foo", bundleID: "com.foo.app")
        try makeApp("Foo Pro", bundleID: "com.foo.app.pro")
        try touch("Preferences/com.foo.app.plist")
        try touch("Preferences/com.foo.app.pro.plist")

        XCTAssertEqual(leftoverNames(for: "Foo", bundleID: "com.foo.app"), ["com.foo.app.plist"])
    }

    func testPrefixedAppleDataIsNeverOrphaned() throws {
        try touch("Preferences/systemgroup.com.apple.icloud.searchpartyd.sharedsettings.plist")
        try touch("Containers/group.com.apple.notes", directory: true)
        try touch("Preferences/org.gone.vendor.tool.plist")

        XCTAssertEqual(scanner.orphanedLeftovers().map(\.url.lastPathComponent), ["org.gone.vendor.tool.plist"])
    }

    func testNothingIsPreselected() throws {
        try touch("Caches/com.foo.app", directory: true)
        try touch("Preferences/com.gone.vendor.app.plist")
        let app = InstalledApp(url: root.appendingPathComponent("Applications/Foo.app"), name: "Foo", bundleID: "com.foo.app", sizeBytes: 0)

        let leftovers = scanner.leftovers(for: app)
        let orphans = scanner.orphanedLeftovers()
        XCTAssertFalse(leftovers.isEmpty)
        XCTAssertFalse(orphans.isEmpty)
        XCTAssertTrue((leftovers + orphans).allSatisfy { !$0.isSelected })
    }

    func testSystemAndAppleAppsAreNotOffered() throws {
        try makeApp("Mail", bundleID: "com.apple.mail", in: "SystemApplications")
        try makeApp("Pages", bundleID: "com.apple.iWork.Pages")
        try makeApp("Foo", bundleID: "com.foo.app")

        // Also holds when Finder shows all extensions (displayName "Foo.app").
        XCTAssertEqual(scanner.installedApps().map(\.name), ["Foo"])
    }

    func testAppleBundleIDYieldsNoLeftovers() throws {
        try touch("Caches/com.apple.mail", directory: true)
        try touch("Caches/Mail", directory: true)

        XCTAssertEqual(leftoverNames(for: "Mail", bundleID: "com.apple.mail"), [])
    }

    func testOrphanCheckStillKnowsSystemAppIDs() throws {
        try makeApp("Thing", bundleID: "org.vendor.thing", in: "SystemApplications")
        try touch("Preferences/org.vendor.thing.plist")

        XCTAssertTrue(scanner.orphanedLeftovers().isEmpty)
    }
}
