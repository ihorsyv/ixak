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
    /// A script, or an Apple system tool started with arguments; what it
    /// actually runs is not checked, so nothing is claimed about it.
    case script
    /// Signed, but the certificate does not chain to Apple.
    case foreignCertificate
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

    /// Seal of the program itself; bundled resources are not walked (slow, and
    /// one edited localisation file would look like tampering).
    private static let fastFlags = SecCSFlags(rawValue: kSecCSDoNotValidateResources)

    private static let systemToolDirs = ["/bin/", "/usr/bin/", "/sbin/", "/usr/sbin/"]

    /// An Apple system tool started with arguments (`/bin/sh -c ...`,
    /// `/usr/bin/open ...`, `/usr/bin/env ...`) runs whatever its arguments
    /// say, so Apple's signature on the tool says nothing about what runs.
    static func isSystemToolWithArguments(path: String, argumentCount: Int) -> Bool {
        argumentCount > 1 && systemToolDirs.contains { path.hasPrefix($0) }
    }

    static func check(plistAt url: URL) -> SignatureKind {
        guard let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return .unknown }
        guard let path = executablePath(in: plist) else {
            // A bundle-relative program is not resolved here: claim nothing.
            return plist["BundleProgram"] != nil ? .unknown : .noProgram
        }
        let kind = check(executableAt: path)
        let argumentCount = (plist["ProgramArguments"] as? [Any])?.count ?? 0
        if kind == .apple, isSystemToolWithArguments(path: path, argumentCount: argumentCount) {
            return .script
        }
        return kind
    }

    static func check(executableAt path: String) -> SignatureKind {
        guard path.hasPrefix("/") else { return .unknown }
        guard FileManager.default.fileExists(atPath: path) else { return .missing }

        var staticCode: SecStaticCode?
        let url = URL(fileURLWithPath: path) as CFURL
        guard SecStaticCodeCreateWithPath(url, [], &staticCode) == errSecSuccess,
              let code = staticCode else { return .unknown }

        let validity = SecStaticCodeCheckValidity(code, fastFlags, nil)
        if validity == errSecCSUnsigned { return startsWithShebang(path) ? .script : .unsigned }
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

        // The name inside a certificate is free text unless Apple issued it.
        guard satisfies(code, "anchor apple generic") else { return .foreignCertificate }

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

    private static func startsWithShebang(_ path: String) -> Bool {
        guard let handle = FileHandle(forReadingAtPath: path) else { return false }
        defer { try? handle.close() }
        return (try? handle.read(upToCount: 2)) == Data("#!".utf8)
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
        return SecStaticCodeCheckValidity(code, fastFlags, req) == errSecSuccess
    }
}
