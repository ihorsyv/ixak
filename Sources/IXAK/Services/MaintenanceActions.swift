import Foundation

struct MaintenanceAction: Identifiable {
    let id: String
    let title: BilingualText
    /// The symptom this command fixes, so the user can tell whether it applies.
    let whenToUse: BilingualText
    /// What the user should expect once the command has finished.
    let afterRun: BilingualText
    /// Shown up front: the command goes through the macOS admin-password prompt.
    let needsAdmin: Bool
    /// Returns the command's raw output (possibly empty), shown only under "Details".
    let run: () throws -> String
    /// These commands exit 0 even when they did not do the job (indexing
    /// off, nothing to remove, a verb dropped in a newer macOS), and the
    /// wording of those cases varies. So the success text is shown only
    /// when the output is exactly what the command prints on success;
    /// anything else is shown to the user as is.
    let succeeded: (String) -> Bool
}

/// The output split into trimmed, non-empty lines.
private func lines(_ output: String) -> [String] {
    output.split(whereSeparator: \.isNewline)
        .map { $0.trimmingCharacters(in: .whitespaces) }
        .filter { !$0.isEmpty }
}

enum MaintenanceError: LocalizedError {
    /// The user dismissed the admin-password prompt.
    case cancelled
    case failed(output: String)

    var errorDescription: String? {
        switch self {
        case .cancelled: "Cancelled"
        case .failed(let output): output.isEmpty ? "Command failed" : output
        }
    }
}

/// One-shot system maintenance commands - no scheduling, no background
/// timer, nothing runs until the user taps its button, same as every other
/// action in IXAK.
///
/// "Purge inactive memory" was removed on purpose: on current macOS memory
/// is managed by the system and `purge` gives no lasting effect, so the
/// button promised a speed-up it could not deliver.
enum MaintenanceActions {
    static let all: [MaintenanceAction] = [
        MaintenanceAction(
            id: "spotlight",
            title: BilingualText(en: "Rebuild Spotlight Index", ru: "Пересоздать индекс Spotlight"),
            whenToUse: BilingualText(
                en: "Spotlight or Finder search does not find files that are definitely there.",
                ru: "Поиск Spotlight или Finder не находит файлы, которые точно есть."
            ),
            afterRun: BilingualText(
                en: "Spotlight is re-indexing the disk in the background. This can take up to a couple of hours; search results are incomplete until it finishes.",
                ru: "Spotlight переиндексирует диск в фоне. Это может занять до пары часов, пока не закончит, поиск будет неполным."
            ),
            needsAdmin: true,
            run: { try runPrivileged("mdutil -E /") },
            // On success mdutil prints "/:" and "Indexing enabled."
            succeeded: { lines($0) == ["/:", "Indexing enabled."] }
        ),
        MaintenanceAction(
            id: "dns",
            title: BilingualText(en: "Flush DNS Cache", ru: "Сбросить кэш DNS"),
            whenToUse: BilingualText(
                en: "Sites stop opening after switching networks or VPN, while other devices open them fine.",
                ru: "Сайты перестали открываться после смены сети или VPN, хотя на других устройствах открываются."
            ),
            afterRun: BilingualText(
                en: "The DNS cache is cleared. Reload the page in your browser.",
                ru: "Кэш DNS очищен. Перезагрузите страницу в браузере."
            ),
            needsAdmin: true,
            run: { try runPrivileged("dscacheutil -flushcache; killall -HUP mDNSResponder") },
            // Both commands print nothing on success.
            succeeded: { lines($0).isEmpty }
        ),
        MaintenanceAction(
            id: "fonts",
            title: BilingualText(en: "Rebuild Font Cache", ru: "Пересоздать кэш шрифтов"),
            whenToUse: BilingualText(
                en: "Text shows in the wrong font, letters are garbled, or installed fonts are missing from menus.",
                ru: "Текст отображается не тем шрифтом, буквы искажены или установленные шрифты пропали из меню."
            ),
            afterRun: BilingualText(
                en: "Your user font cache is removed. Quit and reopen the apps that had font problems; if that does not help, restart the Mac.",
                ru: "Пользовательский кэш шрифтов удалён. Закройте и снова откройте программы, где были проблемы со шрифтами. Если не помогло, перезагрузите Mac."
            ),
            needsAdmin: false,
            // Only the user database is removed. The `atsutil server` verbs
            // that used to restart the font service are gone since macOS 14
            // (they print "not supported" and exit 0), so the app restart
            // in afterRun is what makes the change take effect.
            run: { try run("/usr/bin/atsutil", ["databases", "-removeUser"]) },
            // On success it prints only "Removing: <path>" lines. When the
            // cache is already gone it prints an error and still exits 0.
            succeeded: { output in
                let lines = lines(output)
                return !lines.isEmpty && lines.allSatisfy { $0.hasPrefix("Removing:") }
            }
        ),
    ]

    /// Runs a command and returns its output with surrounding whitespace
    /// trimmed, so an empty result really is empty: osascript, for one,
    /// prints a lone newline when the shell command printed nothing.
    @discardableResult
    private static func run(_ executable: String, _ arguments: [String]) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        // Drain the pipe before waiting: a child that writes more than the
        // pipe buffer (~64 KB) blocks until someone reads, so waiting first
        // would deadlock both sides.
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let output = (String(data: data, encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard process.terminationStatus == 0 else {
            throw MaintenanceError.failed(output: output)
        }
        return output
    }

    /// Routes the command through the standard macOS admin-password prompt
    /// (osascript's "with administrator privileges") rather than IXAK
    /// itself running with elevated rights.
    private static func runPrivileged(_ shellCommand: String) throws -> String {
        let escaped = shellCommand.replacingOccurrences(of: "\"", with: "\\\"")
        let script = "do shell script \"\(escaped)\" with administrator privileges"
        do {
            return try run("/usr/bin/osascript", ["-e", script])
        } catch MaintenanceError.failed(let output) where output.contains("(-128)") {
            // -128 is AppleScript's "user cancelled": the password prompt was dismissed.
            throw MaintenanceError.cancelled
        }
    }
}
