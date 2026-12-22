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

    func testInterpretersAreRecognised() {
        XCTAssertTrue(AutostartSignature.isInterpreter("/bin/bash"))
        XCTAssertTrue(AutostartSignature.isInterpreter("/usr/bin/python3.12"))
        XCTAssertFalse(AutostartSignature.isInterpreter("/usr/bin/open"))
        XCTAssertFalse(AutostartSignature.isInterpreter("/usr/bin/env"))
        XCTAssertFalse(AutostartSignature.isInterpreter("/Library/PrivilegedHelperTools/us.zoom.ZoomDaemon"))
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
