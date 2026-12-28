import Foundation
import Shared

private let marker = "# Key Proxy"    // the first line of the files we may change in /etc/resolver
private let systemKeychain = "/Library/Keychains/System.keychain"

extension Store {
    func resolverFile(_ host: String) -> String { "\(resolvers)/\(host)" }

    /// A plain file that begins with our line. Anything else there is another program's, and stays.
    func isOurResolver(_ host: String) -> Bool {
        let path = resolverFile(host)
        var info = stat()
        guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              let text = try? String(contentsOfFile: path, encoding: .utf8) else { return false }
        return text.split(separator: "\n").first.map(String.init) == marker
    }

    func isForeignResolver(_ host: String) -> Bool {
        var info = stat()
        return lstat(resolverFile(host), &info) == 0 && !isOurResolver(host)
    }

    /// From here on this Mac asks our name service where the host is.
    func redirect(_ host: String) throws {
        if isForeignResolver(host) { throw Failure("Another program already sets how this Mac finds \(host).") }
        if mkdir(resolvers, 0o755) == 0 { chmod(resolvers, 0o755) } else if errno != EEXIST { throw Failure("could not create \(resolvers)") }
        try write(Data("\(marker)\nnameserver 127.0.0.1\nport \(Place.nameServicePort)\n".utf8), to: resolverFile(host), mode: 0o644)
    }

    func unredirect(_ host: String) {
        if isOurResolver(host) { unlink(resolverFile(host)) }
    }

    func writeCaught(_ services: [Service]) throws {
        try write(Data(services.caught.map { $0.host + "\n" }.joined().utf8), to: "\(dir)/\(Place.intercepted)", mode: 0o644)
    }

    /// The names macOS remembers must go, or programs keep to the old address for a while.
    func flushNames() {
        guard resolvers == Place.resolvers else { return }    // not in tests
        run("/usr/bin/dscacheutil", "-flushcache")
        run("/usr/bin/killall", "-HUP", "mDNSResponder")
    }
}

/// Puts the authority into the keychain, without any trust: the window asks the owner for that, and macOS
/// lists and finds only the certificates it has.
func addToKeychain(_ path: String) { run("/usr/bin/security", "add-certificates", "-k", systemKeychain, path) }

/// For removal of the program: every authority of ours, also those of hosts caught no more. May fail; with their
/// keys destroyed, those left there can sign nothing.
func removeFromKeychain() {
    for print in fingerprints(in: run("/usr/bin/security", "find-certificate", "-a", "-c", "Key Proxy ", "-Z", systemKeychain).text) {
        run("/usr/bin/security", "delete-certificate", "-Z", print, systemKeychain)
    }
}

/// Those named exactly "Key Proxy <host>": security finds by any part of the name, in any case, so "Monkey Proxy" too.
func fingerprints(in found: String) -> [String] {
    var prints: [String] = [], current: String?
    for line in found.split(separator: "\n").map({ $0.trimmingCharacters(in: .whitespaces) }) {
        if line.hasPrefix("SHA-256 hash: ") { current = nil }
        if line.hasPrefix("SHA-1 hash: ") { current = String(line.dropFirst("SHA-1 hash: ".count)) }
        let label = "\"labl\"<blob>=\"Key Proxy "
        if let print = current, line.hasPrefix(label), line.hasSuffix("\""),
           Rules.isHostName(String(line.dropFirst(label.count).dropLast())) {
            prints.append(print); current = nil
        }
    }
    return prints
}

extension Changes {
    /// In this order, so that names point here only once we answer. A failure takes back what was made.
    func startIntercepting(_ id: String, _ services: [Service]) throws {
        var new = services
        guard let index = new.firstIndex(where: { $0.id == id }) else { throw Failure("There is no such service.") }
        new[index].intercepts = true
        let host = new[index].host
        do {
            try store.makeCertificates(for: host)
            try store.writeBundles(new)
            try store.save(new)
            try store.writeCaught(new)
            try caddy.apply(new)
            if !caddy.holdsPorts() {    // the launcher goes on without them, so the names must not come here
                throw Failure(caddy.obstacle() ?? "Key Proxy could not open ports 443 and 80. Press Start Again, then try again.")
            }
            try store.redirect(host)
            store.flushNames()
        } catch {
            store.unredirect(host)
            store.flushNames()
            try? store.save(services)    // before Caddy: its launcher reads the list
            try? caddy.apply(services)
            try? store.writeCaught(services)
            store.dropCertificates(for: host)
            try? store.writeBundles(services)
            throw error
        }
        addToKeychain(store.authorityFile(host))
    }

    /// Returns the list as it is now. Does no harm for a service that is not caught.
    @discardableResult
    func release(_ id: String, _ services: [Service]) throws -> [Service] {
        var new = services
        guard let index = new.firstIndex(where: { $0.id == id }) else { throw Failure("There is no such service.") }
        new[index].intercepts = nil
        let host = new[index].host
        if !Rules.isHostName(host) || new.caught.contains(where: { $0.host == host }) { try store.save(new); return new }
        store.unredirect(host)    // the name first: from here on programs reach the service itself again
        store.flushNames()
        try store.writeCaught(new)
        try store.save(new)
        try caddy.apply(new)
        // The certificate stays in the keychain: macOS lists trust only for certificates it has, and the window
        // may still have to take it back.
        store.dropCertificates(for: host)
        try store.writeBundles(new)
        return new
    }
}
