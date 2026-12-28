import Foundation
import Security
import Shared

/// Whether this Mac trusts the certificates of the caught hosts. Only the window can ask for trust: macOS shows
/// its own dialog for it, which root's helper cannot bring up.
enum Trust {
    struct Leftover: Identifiable {
        let host: String
        let certificate: SecCertificate
        var id: Data { SecCertificateCopyData(certificate) as Data }
    }

    /// The first certificate of a PEM file.
    static func certificate(pem: String) -> SecCertificate? {
        guard let start = pem.range(of: "-----BEGIN CERTIFICATE-----"),
              let end = pem.range(of: "-----END CERTIFICATE-----", range: start.upperBound..<pem.endIndex),
              let data = Data(base64Encoded: String(pem[start.upperBound..<end.lowerBound]), options: .ignoreUnknownCharacters) else { return nil }
        return SecCertificateCreateWithData(nil, data as CFData)
    }

    /// Only a plain file of root's: nothing another program could have put there gets the owner's trust.
    private static func certificate(of path: String) -> SecCertificate? {
        let file = open(path, O_RDONLY | O_NOFOLLOW)
        guard file >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: file, closeOnDealloc: true)
        var info = stat()
        guard fstat(file, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == 0,
              let data = try? handle.readToEnd() else { return nil }
        return certificate(pem: String(decoding: data, as: UTF8.self))
    }

    private static func path(_ host: String, _ dir: String, _ end: String) -> String? {
        Rules.isHostName(host) ? "\(dir)/\(Place.certificates)/\(host)\(end)" : nil
    }

    static func isTrusted(_ host: String, dir: String) -> Bool {
        guard let leaf = path(host, dir, ".pem").flatMap(certificate(of:)) else { return false }
        var trust: SecTrust?
        guard SecTrustCreateWithCertificates(leaf, SecPolicyCreateSSL(true, host as CFString), &trust) == errSecSuccess, let trust else { return false }
        return SecTrustEvaluateWithError(trust, nil)
    }

    /// Returns why it did not work; nil when done, or when the owner closed the dialog.
    static func add(_ host: String, dir: String) -> String? {
        guard let authority = path(host, dir, "-ca.pem").flatMap(certificate(of:)) else {
            return String(localized: "The certificate of \(host) is not where it should be.")
        }
        let settings: [String: Any] = [kSecTrustSettingsPolicy: SecPolicyCreateSSL(true, nil),
                                       kSecTrustSettingsResult: SecTrustSettingsResult.trustRoot.rawValue]
        return problem(SecTrustSettingsSetTrustSettings(authority, .admin, settings as CFDictionary))
    }

    /// Whether the owner has given this host's authority trust, which can then be taken back.
    static func isSet(_ host: String, dir: String) -> Bool {
        var settings: CFArray?
        guard let authority = path(host, dir, "-ca.pem").flatMap(certificate(of:)) else { return false }
        return SecTrustSettingsCopyTrustSettings(authority, .admin, &settings) == errSecSuccess
    }

    static func take(back host: String, dir: String) -> String? {
        guard let authority = path(host, dir, "-ca.pem").flatMap(certificate(of:)) else { return nil }
        return problem(SecTrustSettingsRemoveTrustSettings(authority, .admin))
    }

    /// Trusted certificates of ours that serve no caught host any more.
    static func leftovers(caught: [String], dir: String) -> [Leftover] {
        var found: CFArray?
        guard SecTrustSettingsCopyCertificates(.admin, &found) == errSecSuccess, let all = found as? [SecCertificate] else { return [] }
        let current = Set(caught.compactMap { path($0, dir, "-ca.pem").flatMap(certificate(of:)) }.map { SecCertificateCopyData($0) as Data })
        return all.compactMap { certificate in
            let name = SecCertificateCopySubjectSummary(certificate) as String? ?? ""
            guard name.hasPrefix("Key Proxy "), !current.contains(SecCertificateCopyData(certificate) as Data) else { return nil }
            return Leftover(host: String(name.dropFirst("Key Proxy ".count)), certificate: certificate)
        }
    }

    static func remove(_ leftover: Leftover) -> String? { problem(SecTrustSettingsRemoveTrustSettings(leftover.certificate, .admin)) }

    private static func problem(_ status: OSStatus) -> String? {
        switch status {
        case errSecSuccess, errSecUserCanceled, errAuthorizationCanceled: nil
        default: String(localized: "macOS did not change what it trusts (error \(Int(status))).")
        }
    }
}
