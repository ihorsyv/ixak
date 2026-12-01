import Foundation

enum UpdateCheckResult {
    case upToDate
    /// Built locally with uncommitted changes - it has no matching release,
    /// so comparing SHAs would always (wrongly) report an update.
    case localBuild
    case updateAvailable(latestSHA: String)
    case failed(BilingualText)
}

/// Compares the commit baked into this build (see IXAKGitCommit in
/// Info.plist, set by Scripts/build_app.sh) against the latest GitHub
/// Release (tagged build-<shortsha>, published manually via
/// .github/workflows/release.yml). Only runs when the user taps a button -
/// no background polling, no telemetry, no account needed.
///
/// IXAK never downloads or installs anything itself: the release package
/// is not signed by a trusted identity, so the app only tells the user a
/// newer build exists and opens the release page in the browser.
struct UpdateCheckError: Error {
    let text: BilingualText
}

enum UpdateChecker {
    private static let apiBase = "https://api.github.com/repos/ihorsyv/ixak"
    static let releasesPageURL = URL(string: "https://github.com/ihorsyv/ixak/releases/latest")!

    static func check() async -> UpdateCheckResult {
        guard let builtSHA = Bundle.main.object(forInfoDictionaryKey: "IXAKGitCommit") as? String,
              !builtSHA.isEmpty, builtSHA != "unknown" else {
            return .failed(BilingualText(en: "Build commit not recorded", ru: "Коммит сборки не записан"))
        }
        if builtSHA.hasSuffix("-dirty") {
            return .localBuild
        }

        do {
            guard let release = try await fetchJSON("\(apiBase)/releases/latest"),
                  let tagName = release["tag_name"] as? String else {
                return .failed(BilingualText(en: "Unexpected response", ru: "Неожиданный ответ"))
            }
            let latestSHA = tagName.hasPrefix("build-") ? String(tagName.dropFirst("build-".count)) : tagName
            if latestSHA == builtSHA {
                return .upToDate
            }

            // Inequality alone would offer an older release as an "update"
            // (e.g. a build made from a newer, unreleased commit). Ask GitHub
            // how the two commits relate instead.
            guard isCommitRef(builtSHA), isCommitRef(latestSHA),
                  let comparison = try? await fetchJSON("\(apiBase)/compare/\(builtSHA)...\(latestSHA)"),
                  let status = comparison["status"] as? String else {
                return .failed(BilingualText(en: "Could not compare with the latest release", ru: "Не удалось сравнить с последним релизом"))
            }
            return result(forCompareStatus: status, latestSHA: latestSHA)
        } catch let error as UpdateCheckError {
            return .failed(error.text)
        } catch {
            let message = error.localizedDescription
            return .failed(BilingualText(en: message, ru: message))
        }
    }

    /// Maps GitHub's compare status ("base...head" = "built...latest").
    /// "ahead": the release has commits this build lacks. "diverged": the
    /// release is on another line of history - shown as available so the
    /// user can decide. "behind"/"identical": nothing newer to offer.
    static func result(forCompareStatus status: String, latestSHA: String) -> UpdateCheckResult {
        switch status {
        case "ahead", "diverged":
            return .updateAvailable(latestSHA: latestSHA)
        case "behind", "identical":
            return .upToDate
        default:
            return .failed(BilingualText(en: "Unexpected response", ru: "Неожиданный ответ"))
        }
    }

    /// Only hex commit IDs go into the compare URL.
    static func isCommitRef(_ value: String) -> Bool {
        (4...40).contains(value.count) && value.allSatisfy(\.isHexDigit)
    }

    private static func fetchJSON(_ urlString: String) async throws -> [String: Any]? {
        guard let url = URL(string: urlString) else { return nil }
        var request = URLRequest(url: url)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw UpdateCheckError(text: BilingualText(en: "GitHub request failed", ru: "Запрос к GitHub не удался"))
        }
        return try JSONSerialization.jsonObject(with: data) as? [String: Any]
    }
}
