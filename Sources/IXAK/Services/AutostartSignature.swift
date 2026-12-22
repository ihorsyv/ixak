import Foundation
import Security

/// What can honestly be said about the program an autostart entry starts.
/// This is a code-signature fact, not a verdict: a signed program can still be
/// unwanted, and an unsigned one (for example a shell script) can be harmless.
enum SignatureKind: Equatable {
    /// The plist names no program (empty plist, or it relies on a bundle).
    case noProgram
    /// The plist names a program, but nothing is at that path.
    case missing
    /// Signed by Apple.
    case apple
    /// Signed with a developer certificate (name may be unknown).
    case developer(name: String?)
    /// Signed without a certificate (e.g. built locally).
    case adHoc
    /// No signature at all (also every plain script).
    case unsigned
    /// A signature exists but does not match the file any more.
    case invalid
    /// The check itself failed; nothing is claimed.
    case unknown
}

enum AutostartSignature {
    /// The program path a launchd plist starts, if it names one.
    static func executablePath(in plist: [String: Any]) -> String? {
        if let program = plist["Program"] as? String, !program.isEmpty { return program }
        if let args = plist["ProgramArguments"] as? [String],
           let first = args.first, !first.isEmpty { return first }
        return nil
    }

    static func check(plistAt url: URL) -> SignatureKind {
        guard let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return .unknown }
        guard let path = executablePath(in: plist) else { return .noProgram }
        return check(executableAt: path)
    }

    static func check(executableAt path: String) -> SignatureKind {
        guard path.hasPrefix("/") else { return .unknown }
        guard FileManager.default.fileExists(atPath: path) else { return .missing }

        var staticCode: SecStaticCode?
        let url = URL(fileURLWithPath: path) as CFURL
        guard SecStaticCodeCreateWithPath(url, [], &staticCode) == errSecSuccess,
              let code = staticCode else { return .unknown }

        let validity = SecStaticCodeCheckValidity(code, [], nil)
        if validity == errSecCSUnsigned { return .unsigned }
        if validity != errSecSuccess {
            // Expired certificates and similar are not tampering; only a
            // broken seal is reported as invalid, everything else as unknown.
            return isBrokenSeal(validity) ? .invalid : .unknown
        }

        var infoRef: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &infoRef) == errSecSuccess,
              let info = infoRef as? [String: Any] else { return .unknown }

        let flags = (info[kSecCodeInfoFlags as String] as? UInt32) ?? 0
        if flags & SecCodeSignatureFlags.adhoc.rawValue != 0 { return .adHoc }

        if satisfies(code, "anchor apple") { return .apple }

        var name: String?
        if let certs = info[kSecCodeInfoCertificates as String] as? [SecCertificate], let leaf = certs.first {
            name = (SecCertificateCopySubjectSummary(leaf) as String?).map(displayName)
        }
        return .developer(name: name)
    }

    /// "Developer ID Application: Zoom Video Communications, Inc. (BJ4HAAB9B3)"
    /// -> "Zoom Video Communications, Inc."
    static func displayName(_ summary: String) -> String {
        var name = summary
        if let colon = name.range(of: ": ") { name = String(name[colon.upperBound...]) }
        if name.hasSuffix(")"), let open = name.range(of: " (", options: .backwards) {
            name = String(name[..<open.lowerBound])
        }
        return name
    }

    private static func isBrokenSeal(_ status: OSStatus) -> Bool {
        status == errSecCSSignatureFailed
            || status == errSecCSSignatureInvalid
            || status == errSecCSBadResource
            || status == errSecCSResourcesNotFound
            || status == errSecCSSignatureNotVerifiable
    }

    private static func satisfies(_ code: SecStaticCode, _ requirement: String) -> Bool {
        var req: SecRequirement?
        guard SecRequirementCreateWithString(requirement as CFString, [], &req) == errSecSuccess,
              let req else { return false }
        return SecStaticCodeCheckValidity(code, [], req) == errSecSuccess
    }
}
