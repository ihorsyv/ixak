import Foundation
import AppKit
import SQLite3

/// The privacy permissions IXAK lists. Names are macOS's internal TCC service
/// names; the settings anchor opens the matching System Settings pane.
enum PermissionService: String, CaseIterable, Identifiable {
    case camera = "kTCCServiceCamera"
    case microphone = "kTCCServiceMicrophone"
    case screenRecording = "kTCCServiceScreenCapture"

    var id: String { rawValue }

    var title: BilingualText {
        switch self {
        case .camera: BilingualText(en: "Camera", ru: "Камера")
        case .microphone: BilingualText(en: "Microphone", ru: "Микрофон")
        case .screenRecording: BilingualText(en: "Screen recording", ru: "Запись экрана")
        }
    }

    var settingsAnchor: String {
        switch self {
        case .camera: "Privacy_Camera"
        case .microphone: "Privacy_Microphone"
        case .screenRecording: "Privacy_ScreenCapture"
        }
    }
}

/// One row of the TCC `access` table, only the columns IXAK needs.
struct TCCRow: Equatable {
    let service: String
    let client: String
    let clientType: Int
    let authValue: Int
    let lastModified: Int
}

struct PermissionGrant: Identifiable, Equatable {
    let service: PermissionService
    /// Bundle identifier, or a path for clients macOS tracks by path.
    let client: String
    let isPath: Bool
    let changed: Date
    var id: String { service.rawValue + "|" + client }
}

struct PermissionListEntry: Identifiable {
    let grant: PermissionGrant
    let name: String
    /// False when no app with this identifier is found on this Mac any more.
    let isInstalled: Bool
    var id: String { grant.id }
}

enum PermissionScan {
    /// A permission database could not be opened: macOS protects them and
    /// IXAK needs Full Disk Access.
    case noAccess
    case failed(String)
    case found([PermissionListEntry])
}

/// Reads who has been allowed camera, microphone and screen recording from
/// the two TCC databases (user and system). The files are macOS-internal and
/// undocumented, so anything unexpected is reported, never guessed around.
enum PermissionScanner {
    static let userDatabase = NSHomeDirectory() + "/Library/Application Support/com.apple.TCC/TCC.db"
    static let systemDatabase = "/Library/Application Support/com.apple.TCC/TCC.db"

    /// `auth_value` 2 means "allowed" in the TCC table; 0 denied, 3 limited.
    private static let allowedValue = 2

    /// Pure part: rows -> grants. Only "allowed" rows of the listed services;
    /// a client present in both databases is listed once, newest change.
    static func grants(from rows: [TCCRow]) -> [PermissionGrant] {
        var byKey: [String: PermissionGrant] = [:]
        for row in rows where row.authValue == allowedValue {
            guard let service = PermissionService(rawValue: row.service) else { continue }
            let grant = PermissionGrant(
                service: service,
                client: row.client,
                isPath: row.clientType == 1,
                changed: Date(timeIntervalSince1970: TimeInterval(row.lastModified))
            )
            if let existing = byKey[grant.id], existing.changed >= grant.changed { continue }
            byKey[grant.id] = grant
        }
        return Array(byKey.values)
    }

    static func scan() -> PermissionScan {
        var rows: [TCCRow] = []
        for path in [userDatabase, systemDatabase] {
            switch readRows(path: path) {
            case .success(let r): rows += r
            case .failure(let error):
                return error == .noAccess ? .noAccess : .failed(error.message)
            }
        }
        let entries = grants(from: rows)
            .map { grant -> PermissionListEntry in
                let info = describe(grant)
                return PermissionListEntry(grant: grant, name: info.name, isInstalled: info.installed)
            }
            .sorted {
                if $0.grant.service != $1.grant.service {
                    return PermissionService.allCases.firstIndex(of: $0.grant.service)! <
                        PermissionService.allCases.firstIndex(of: $1.grant.service)!
                }
                return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
        return .found(entries)
    }

    struct ReadError: Error, Equatable {
        let code: Int32
        let message: String
        static let noAccess = ReadError(code: SQLITE_CANTOPEN, message: "no access")
        static func == (a: ReadError, b: ReadError) -> Bool { a.code == b.code }
    }

    static func readRows(path: String) -> Result<[TCCRow], ReadError> {
        var db: OpaquePointer?
        let opened = sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil)
        defer { sqlite3_close(db) }
        guard opened == SQLITE_OK else { return .failure(error(opened, db, path: path)) }

        let sql = "SELECT service, client, client_type, auth_value, last_modified FROM access"
        var statement: OpaquePointer?
        let prepared = sqlite3_prepare_v2(db, sql, -1, &statement, nil)
        defer { sqlite3_finalize(statement) }
        guard prepared == SQLITE_OK else { return .failure(error(prepared, db, path: path)) }

        var rows: [TCCRow] = []
        while true {
            let step = sqlite3_step(statement)
            if step == SQLITE_DONE { break }
            guard step == SQLITE_ROW else { return .failure(error(step, db, path: path)) }
            guard let service = sqlite3_column_text(statement, 0),
                  let client = sqlite3_column_text(statement, 1) else { continue }
            rows.append(TCCRow(
                service: String(cString: service),
                client: String(cString: client),
                clientType: Int(sqlite3_column_int(statement, 2)),
                authValue: Int(sqlite3_column_int(statement, 3)),
                lastModified: Int(sqlite3_column_int64(statement, 4))
            ))
        }
        return .success(rows)
    }

    private static func error(_ code: Int32, _ db: OpaquePointer?, path: String) -> ReadError {
        let text = db.flatMap { sqlite3_errmsg($0) }.map { String(cString: $0) } ?? "error \(code)"
        let named = ReadError(code: code, message: "\((path as NSString).lastPathComponent): \(text)")
        // Permission codes mean Full Disk Access. "Cannot open" means it only
        // when the file is not readable at all; a readable file that still
        // fails to open is a different problem and is reported as one.
        switch code {
        case SQLITE_AUTH, SQLITE_PERM:
            return .noAccess
        case SQLITE_CANTOPEN:
            return access(path, R_OK) == 0 ? named : .noAccess
        default:
            return named
        }
    }

    private static func describe(_ grant: PermissionGrant) -> (name: String, installed: Bool) {
        let fm = FileManager.default
        if grant.isPath {
            let exists = fm.fileExists(atPath: grant.client)
            return ((grant.client as NSString).lastPathComponent, exists)
        }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: grant.client) {
            var name = fm.displayName(atPath: url.path)
            if name.hasSuffix(".app") { name.removeLast(4) }
            return (name, true)
        }
        return (grant.client, false)
    }
}
