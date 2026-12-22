import XCTest
@testable import IXAK

final class AutostartSignatureTests: XCTestCase {
    func testProgramKeyWins() {
        let plist: [String: Any] = ["Program": "/a/b", "ProgramArguments": ["/c/d"]]
        XCTAssertEqual(AutostartSignature.executablePath(in: plist), "/a/b")
    }

    func testFallsBackToFirstArgument() {
        XCTAssertEqual(AutostartSignature.executablePath(in: ["ProgramArguments": ["/c/d", "-x"]]), "/c/d")
    }

    func testEmptyPlistNamesNoProgram() {
        XCTAssertNil(AutostartSignature.executablePath(in: [:]))
    }

    func testMissingProgram() {
        XCTAssertEqual(AutostartSignature.check(executableAt: "/nonexistent/ixak-test"), .missing)
    }

    func testRelativePathIsUnknown() {
        XCTAssertEqual(AutostartSignature.check(executableAt: "sh"), .unknown)
    }

    func testSystemBinaryIsApple() {
        XCTAssertEqual(AutostartSignature.check(executableAt: "/bin/ls"), .apple)
    }

    func testPlainScriptIsScript() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let script = dir.appendingPathComponent("run.sh")
        try "#!/bin/sh\necho hi\n".write(to: script, atomically: true, encoding: .utf8)
        XCTAssertEqual(AutostartSignature.check(executableAt: script.path), .script)
    }

    func testDisplayNameDropsPrefixAndTeamId() {
        XCTAssertEqual(AutostartSignature.displayName("Developer ID Application: Zoom Video Communications, Inc. (BJ4HAAB9B3)"), "Zoom Video Communications, Inc.")
        XCTAssertEqual(AutostartSignature.displayName("Acme"), "Acme")
    }

    func testSystemToolWithArgumentsIsNotVouchedFor() {
        XCTAssertTrue(AutostartSignature.isSystemToolWithArguments(path: "/usr/bin/open", argumentCount: 3))
        XCTAssertTrue(AutostartSignature.isSystemToolWithArguments(path: "/usr/bin/env", argumentCount: 2))
        XCTAssertFalse(AutostartSignature.isSystemToolWithArguments(path: "/usr/bin/open", argumentCount: 1))
        XCTAssertFalse(AutostartSignature.isSystemToolWithArguments(path: "/Library/PrivilegedHelperTools/x", argumentCount: 3))
    }

    private func makeCopyOfTrue() throws -> (dir: URL, file: URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("prog")
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"), to: file)
        return (dir, file)
    }

    private func codesign(_ args: [String]) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        p.arguments = args
        p.standardError = FileHandle.nullDevice
        try p.run()
        p.waitUntilExit()
        XCTAssertEqual(p.terminationStatus, 0)
    }

    func testStrippedBinaryIsUnsigned() throws {
        let (dir, file) = try makeCopyOfTrue()
        defer { try? FileManager.default.removeItem(at: dir) }
        try codesign(["--remove-signature", file.path])
        XCTAssertEqual(AutostartSignature.check(executableAt: file.path), .unsigned)
    }

    func testAdHocBinaryIsAdHoc() throws {
        let (dir, file) = try makeCopyOfTrue()
        defer { try? FileManager.default.removeItem(at: dir) }
        try codesign(["--force", "-s", "-", file.path])
        XCTAssertEqual(AutostartSignature.check(executableAt: file.path), .adHoc)
    }

    func testBinaryEditedAfterSigningIsInvalid() throws {
        let (dir, universal) = try makeCopyOfTrue()
        defer { try? FileManager.default.removeItem(at: dir) }
        // One slice only, for the architecture the checker will pick.
        #if arch(arm64)
        let arch = "arm64e"
        #else
        let arch = "x86_64"
        #endif
        let file = dir.appendingPathComponent("thin")
        let lipo = Process()
        lipo.executableURL = URL(fileURLWithPath: "/usr/bin/lipo")
        lipo.arguments = [universal.path, "-thin", arch, "-output", file.path]
        lipo.standardError = FileHandle.nullDevice
        try lipo.run()
        lipo.waitUntilExit()
        try XCTSkipIf(lipo.terminationStatus != 0, "no \(arch) slice to test with")
        try codesign(["--force", "-s", "-", file.path])
        let handle = try FileHandle(forUpdating: file)
        try handle.seek(toOffset: 16384)
        try handle.write(contentsOf: Data([0xFF, 0xFF, 0xFF, 0xFF]))
        try handle.close()
        XCTAssertEqual(AutostartSignature.check(executableAt: file.path), .invalid)
    }

    func testBundleProgramPlistClaimsNothing() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".plist")
        defer { try? FileManager.default.removeItem(at: url) }
        try PropertyListSerialization.data(fromPropertyList: ["BundleProgram": "Contents/MacOS/h"], format: .xml, options: 0).write(to: url)
        XCTAssertEqual(AutostartSignature.check(plistAt: url), .unknown)
    }

    func testShellPlistIsScriptNotApple() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".plist")
        defer { try? FileManager.default.removeItem(at: url) }
        try PropertyListSerialization.data(fromPropertyList: ["ProgramArguments": ["/bin/bash", "-c", "true"]], format: .xml, options: 0).write(to: url)
        XCTAssertEqual(AutostartSignature.check(plistAt: url), .script)
    }
}
