import Foundation
import Shared

// Each caught host gets a certificate authority of its own that can sign for that name only. Root alone reads
// its key; Caddy reads the key of the certificate made with it.
extension Store {
    func authorityKey(_ host: String) -> String { "\(dir)/\(Place.authority)/\(host).key" }
    func authorityFile(_ host: String) -> String { "\(dir)/\(Place.certificates)/\(host)-ca.pem" }
    func certificateFile(_ host: String) -> String { "\(dir)/\(Place.certificates)/\(host).pem" }
    func certificateKey(_ host: String) -> String { "\(dir)/private/tls-\(host).key" }    // ids have no dot: no clash

    /// Makes what is not there yet: the authority and the certificate, or only the certificate.
    func makeCertificates(for host: String) throws {
        func there(_ paths: String...) -> Bool { paths.allSatisfy { FileManager.default.fileExists(atPath: $0) } }
        if !there(authorityKey(host), authorityFile(host)) || !excludesAddresses(host) { try inScratch(host) { try makeAuthority(host, $0); try makeCertificate(host, $0) } }
        else if !there(certificateKey(host), certificateFile(host)) { try inScratch(host) { try makeCertificate(host, $0) } }
    }

    /// An authority made without this could vouch for any IP address: a limit on names does not touch those.
    private func excludesAddresses(_ host: String) -> Bool {
        openssl("x509", "-noout", "-text", "-in", authorityFile(host)).text.contains("Excluded:")
    }

    /// A new certificate of the same authority once less than 60 days are left, so nothing has to be trusted again.
    func renewCertificate(for host: String) throws {
        if openssl("x509", "-checkend", String(60 * 86_400), "-noout", "-in", certificateFile(host)).code == 0 { return }
        try inScratch(host) { try makeCertificate(host, $0) }
    }

    func dropCertificates(for host: String) {
        for path in [authorityKey(host), certificateKey(host), certificateFile(host), authorityFile(host)] { unlink(path) }
    }

    /// Both files exist also when nothing is caught: a program whose settings name a missing one trusts nothing at all.
    func writeBundles(_ services: [Service]) throws {
        let ours = services.caught.reduce(into: Data()) { $0.append(FileManager.default.contents(atPath: authorityFile($1.host)) ?? Data()) }
        guard let system = FileManager.default.contents(atPath: systemRoots) else { throw Failure("could not read \(systemRoots)") }
        try write(ours, to: "\(dir)/\(Place.bundle)", mode: 0o644)
        try write(system + Data("\n".utf8) + ours, to: "\(dir)/\(Place.fullBundle)", mode: 0o644)
    }

    private func openssl(_ arguments: String...) -> (code: Int32, text: String) { runAll(["/usr/bin/openssl"] + arguments) }

    /// A fresh folder only root can enter, with the settings for openssl; gone with all in it afterwards.
    private func inScratch(_ host: String, _ work: (String) throws -> Void) throws {
        var name = Array("\(dir)/\(Place.authority)/scratch.XXXXXX".utf8CString)
        guard let made = name.withUnsafeMutableBufferPointer({ mkdtemp($0.baseAddress) }) else { throw Failure("could not make a certificate") }
        let folder = String(cString: made)
        defer { try? FileManager.default.removeItem(atPath: folder) }
        let settings = """
        [req]
        distinguished_name=dn
        [dn]
        [ca]
        basicConstraints=critical,CA:true,pathlen:0
        keyUsage=critical,keyCertSign,cRLSign
        nameConstraints=critical,permitted;DNS:\(host),excluded;IP:0.0.0.0/0.0.0.0,excluded;IP:0:0:0:0:0:0:0:0/0:0:0:0:0:0:0:0
        subjectKeyIdentifier=hash
        [leaf]
        basicConstraints=critical,CA:false
        keyUsage=critical,digitalSignature
        extendedKeyUsage=serverAuth
        subjectAltName=DNS:\(host)
        authorityKeyIdentifier=keyid
        subjectKeyIdentifier=hash

        """
        try write(Data(settings.utf8), to: "\(folder)/settings", mode: 0o600)
        try work(folder)
    }

    private func step(_ arguments: String...) throws {
        let answer = runAll(["/usr/bin/openssl"] + arguments)
        if answer.code != 0 { throw Failure("could not make a certificate: \(answer.text.suffix(200))") }
    }

    private func newKey(_ path: String) throws { try step("ecparam", "-name", "prime256v1", "-genkey", "-noout", "-out", path) }

    /// Into its place as every other file: new, closed, then renamed.
    private func keep(_ made: String, as path: String, mode: mode_t, owner: (uid_t, gid_t)? = nil) throws {
        guard let data = FileManager.default.contents(atPath: made) else { throw Failure("could not make a certificate") }
        try write(data, to: path, mode: mode, owner: owner)
    }

    private func makeAuthority(_ host: String, _ folder: String) throws {
        try newKey("\(folder)/ca.key")
        try step("req", "-x509", "-new", "-sha256", "-key", "\(folder)/ca.key", "-out", "\(folder)/ca.pem", "-days", "3650",
                 "-subj", "/CN=Key Proxy \(host)", "-config", "\(folder)/settings", "-extensions", "ca")
        try keep("\(folder)/ca.key", as: authorityKey(host), mode: 0o400)
        try keep("\(folder)/ca.pem", as: authorityFile(host), mode: 0o644)
    }

    private func makeCertificate(_ host: String, _ folder: String) throws {
        try newKey("\(folder)/leaf.key")
        try step("req", "-new", "-key", "\(folder)/leaf.key", "-out", "\(folder)/leaf.csr", "-subj", "/CN=\(host)", "-config", "\(folder)/settings")
        try step("x509", "-req", "-sha256", "-in", "\(folder)/leaf.csr", "-CA", authorityFile(host), "-CAkey", authorityKey(host),
                 "-CAcreateserial", "-CAserial", "\(folder)/serial", "-out", "\(folder)/leaf.pem", "-days", "800",
                 "-extfile", "\(folder)/settings", "-extensions", "leaf")
        try keep("\(folder)/leaf.key", as: certificateKey(host), mode: 0o400, owner: owner)
        try keep("\(folder)/leaf.pem", as: certificateFile(host), mode: 0o644)
    }
}
