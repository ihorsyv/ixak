import XCTest
import SQLite3
@testable import IXAK

final class PermissionScannerTests: XCTestCase {
    private func row(_ service: String, _ client: String, auth: Int = 2, type: Int = 0, at: Int = 100) -> TCCRow {
        TCCRow(service: service, client: client, clientType: type, authValue: auth, lastModified: at)
    }

    func testOnlyAllowedRowsOfListedServicesAreKept() {
        let grants = PermissionScanner.grants(from: [
            row("kTCCServiceCamera", "a.allowed"),
            row("kTCCServiceCamera", "b.denied", auth: 0),
            row("kTCCServicePhotos", "c.other-service"),
            row("kTCCServiceMicrophone", "d.mic"),
        ])
        XCTAssertEqual(Set(grants.map(\.client)), ["a.allowed", "d.mic"])
    }

    func testClientInBothDatabasesIsListedOnceWithNewestChange() {
        let grants = PermissionScanner.grants(from: [
            row("kTCCServiceScreenCapture", "x.app", at: 100),
            row("kTCCServiceScreenCapture", "x.app", at: 300),
            row("kTCCServiceScreenCapture", "x.app", at: 200),
        ])
        XCTAssertEqual(grants.count, 1)
        XCTAssertEqual(grants.first?.changed, Date(timeIntervalSince1970: 300))
    }

    func testNewerDenialInAnotherDatabaseBeatsOlderAllow() {
        let grants = PermissionScanner.grants(from: [
            row("kTCCServiceCamera", "x.app", auth: 2, at: 100),
            row("kTCCServiceCamera", "x.app", auth: 0, at: 300),
            row("kTCCServiceCamera", "y.app", auth: 0, at: 100),
            row("kTCCServiceCamera", "y.app", auth: 2, at: 300),
        ])
        XCTAssertEqual(grants.map(\.client), ["y.app"])
    }

    func testPathClientsAreMarked() {
        let grants = PermissionScanner.grants(from: [row("kTCCServiceCamera", "/usr/local/bin/tool", type: 1)])
        XCTAssertEqual(grants.first?.isPath, true)
    }

    func testMissingDatabaseIsNoAccessNeverEmpty() {
        let result = PermissionScanner.readRows(path: "/nonexistent/dir/TCC.db")
        guard case .failure(let error) = result else { return XCTFail("expected failure") }
        XCTAssertTrue(error.isAccess)
    }

    func testReadsRowsFromADatabaseWithTheTCCColumns() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".db").path
        defer { try? FileManager.default.removeItem(atPath: path) }
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(path, &db), SQLITE_OK)
        let sql = """
        CREATE TABLE access (service TEXT, client TEXT, client_type INTEGER, auth_value INTEGER, last_modified INTEGER);
        INSERT INTO access VALUES ('kTCCServiceCamera', 'com.example.app', 0, 2, 1700000000);
        """
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)

        guard case .success(let rows) = PermissionScanner.readRows(path: path) else { return XCTFail("expected rows") }
        XCTAssertEqual(rows, [TCCRow(service: "kTCCServiceCamera", client: "com.example.app", clientType: 0, authValue: 2, lastModified: 1700000000)])
    }

    func testUnexpectedSchemaIsFailureNotNoAccess() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".db").path
        defer { try? FileManager.default.removeItem(atPath: path) }
        var db: OpaquePointer?
        sqlite3_open(path, &db)
        sqlite3_exec(db, "CREATE TABLE access (only_one TEXT);", nil, nil, nil)
        sqlite3_close(db)
        guard case .failure(let error) = PermissionScanner.readRows(path: path) else { return XCTFail("expected failure") }
        XCTAssertFalse(error.isAccess)
    }
}
