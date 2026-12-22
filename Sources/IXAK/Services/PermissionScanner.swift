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
    /// `detail` is the raw reason, shown small under the Full Disk Access
    /// text, so a user who already granted access can see it is not that.
    case noAccess(detail: String)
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

    /// Pure part: rows -> grants. For each app and service only the newest
    /// row counts (a later "denied" in either database beats an older
    /// "allowed"); then only "allowed" ones of the listed services are kept.
    static func grants(from rows: [TCCRow]) -> [PermissionGrant] {
        var newest: [String: TCCRow] = [:]
        for row in rows where PermissionService(rawValue: row.service) != nil {
            let key = "\(row.service)|\(row.clientType)|\(row.client)"
            if let existing = newest[key], existing.lastModified >= row.lastModified { continue }
            newest[key] = row
        }
        return newest.values
            .filter { $0.authValue == allowedValue }
            .compactMap { row in
                PermissionService(rawValue: row.service).map {
                    PermissionGrant(
                        service: $0,
                        client: row.client,
                        isPath: row.clientType == 1,
                        changed: Date(timeIntervalSince1970: TimeInterval(row.lastModified))
                    )
                }
            }
    }

    static func scan() -> PermissionScan {
        var rows: [TCCRow] = []
        for path in [userDatabase, systemDatabase] {
            switch readRows(path: path) {
            case .success(let r): rows += r
            case .failure(let error):
                return error.isAccess ? .noAccess(detail: error.message) : .failed(error.message)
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

    struct ReadError: Error {
        /// The open or read was refused; shown as the Full Disk Access case.
        let isAccess: Bool
        let message: String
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
        let message = "\((path as NSString).lastPathComponent): \(text)"
        // Whether a refusal comes from missing Full Disk Access or from
        // something else cannot be told apart reliably (file permissions say
        // "readable" either way), so every refusal is shown as the access
        // case, with the raw reason underneath. Any other code is its own error.
        let refused: Set<Int32> = [SQLITE_CANTOPEN, SQLITE_PERM, SQLITE_AUTH, SQLITE_READONLY]
        return ReadError(isAccess: refused.contains(code), message: message)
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
