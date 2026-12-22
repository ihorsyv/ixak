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
    /// Returns the command's standard output (possibly empty).
    let run: () throws -> String
    /// These commands can exit 0 without doing the job (mdutil on a volume
    /// with indexing off), and the wording of those cases varies. So the
    /// success text is shown only when standard output is what the command
    /// prints on success; anything else is shown to the user as is.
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
/// Removed on purpose:
/// - "Purge inactive memory": on current macOS memory is managed by the
///   system and `purge` gives no lasting effect, so the button promised a
///   speed-up it could not deliver.
/// - "Rebuild font cache": since macOS 14 `atsutil` can only delete the user
///   font cache folder, which the system rebuilds anyway, and its output
///   gives no reliable sign of success. Apple's advice for font problems is
///   a Safe Mode boot.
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
            // On success mdutil prints "/:" and "Indexing enabled.", which
            // may be followed by a note on the same line.
            succeeded: { output in
                let lines = lines(output)
                return lines.count == 2 && lines[0] == "/:" && lines[1].hasPrefix("Indexing enabled.")
            }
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
            run: { try runPrivileged("dscacheutil -flushcache && killall -HUP mDNSResponder") },
            // Both commands print nothing on success.
            succeeded: { lines($0).isEmpty }
        ),
    ]

    /// Runs a command and returns its standard output with surrounding
    /// whitespace trimmed, so an empty result really is empty: osascript,
    /// for one, prints a lone newline when the shell command printed nothing.
    /// Standard error is kept apart, so log noise there does not affect the
    /// success check; it is shown only when the command fails.
    private static func run(_ executable: String, _ arguments: [String]) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        try process.run()
        // Drain both pipes before waiting: a child that writes more than the
        // pipe buffer (~64 KB) blocks until someone reads, so waiting first
        // would deadlock both sides. Standard error is read on another
        // thread so a full stderr cannot stall the stdout read.
        var errData = Data()
        let errRead = DispatchGroup()
        errRead.enter()
        DispatchQueue.global().async {
            errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            errRead.leave()
        }
        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        errRead.wait()
        process.waitUntilExit()
        let output = text(outData)
        guard process.terminationStatus == 0 else {
            let error = text(errData)
            throw MaintenanceError.failed(output: [output, error].filter { !$0.isEmpty }.joined(separator: "\n"))
        }
        return output
    }

    private static func text(_ data: Data) -> String {
        (String(data: data, encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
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
