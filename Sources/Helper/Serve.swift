import Foundation
import Shared

/// What launchd runs as local.key-proxy. Ports 443 and 80 of this Mac's own address are root's to open, so they are
/// opened here and handed to Caddy as its files 3 to 6; then this process becomes Caddy under Caddy's own account.
func serve() -> Never {
    guard let ids = accountIDs() else { die("there is no account \(account)") }
    let store = Store(owner: ids), services = (try? store.services()) ?? []
    for service in services.caught { try? store.renewCertificate(for: service.host) }
    try? store.writeBundles(services)
    // The configuration counts too: Caddy does not start with one that names sockets it was not given.
    let config = (try? String(contentsOfFile: "\(store.dir)/Caddyfile", encoding: .utf8)) ?? ""
    let catching = !services.caught.isEmpty || config.contains(caughtBind)
    if catching {
        // With the port taken Caddy still starts, on ports nobody calls, and 8091 keeps working.
        let sockets = [UInt16(443), 80].flatMap { listeners(port: $0) ?? listeners(port: 0) ?? [] }
        if sockets.count != 4 { die("could not open a socket") }
        hand(sockets)
    } else {
        closeFrom(3)
    }
    become(ids)
    setenv("PATH", "/usr/bin:/bin", 1)
    setenv("HOME", "/var/empty", 1)
    for name in ["USER", "LOGNAME"] { setenv(name, account, 1) }
    // Caddy's own lookups must pass /etc/resolver, or a caught host would lead it to itself. Without catching
    // nothing changes, so the entries a VPN puts there keep working.
    if catching { setenv("GODEBUG", "netdns=go", 1) }
    let caddy = "\(store.dir)/caddy"
    var arguments: [UnsafeMutablePointer<CChar>?] = ["caddy", "run", "--config", "\(store.dir)/Caddyfile"].map { (word: String) in strdup(word) }
    arguments.append(nil)
    execv(caddy, &arguments)
    die("could not start \(caddy)")
}

private func die(_ why: String) -> Never {
    FileHandle.standardError.write(Data("Key Proxy: \(why)\n".utf8))
    exit(1)
}

/// Listens on 127.0.0.1 and ::1, both or neither.
private func listeners(port: UInt16) -> [Int32]? {
    var v4 = sockaddr_in()
    v4.sin_len = UInt8(MemoryLayout<sockaddr_in>.size); v4.sin_family = sa_family_t(AF_INET)
    v4.sin_port = port.bigEndian; v4.sin_addr.s_addr = inet_addr("127.0.0.1")
    var v6 = sockaddr_in6()
    v6.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size); v6.sin6_family = sa_family_t(AF_INET6)
    v6.sin6_port = port.bigEndian; v6.sin6_addr = in6addr_loopback
    func listener<Address>(_ family: Int32, _ address: inout Address) -> Int32? {
        let file = socket(family, SOCK_STREAM, 0)
        guard file >= 0 else { return nil }
        var yes: Int32 = 1
        setsockopt(file, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        let size = socklen_t(MemoryLayout<Address>.size)
        let bound = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(file, $0, size) } }
        if bound == 0 && listen(file, 128) == 0 { return file }
        close(file)
        return nil
    }
    guard let first = listener(AF_INET, &v4) else { return nil }
    guard let second = listener(AF_INET6, &v6) else { close(first); return nil }
    return [first, second]
}

/// Makes the sockets files 3 and onwards, open across exec, and closes all else above them.
private func hand(_ sockets: [Int32]) {
    let away = sockets.map { fcntl($0, F_DUPFD, 10) }    // out of the way first: one may sit where another goes
    sockets.forEach { close($0) }
    for (index, file) in away.enumerated() where dup2(file, Int32(3 + index)) < 0 { die("could not hand over a socket") }
    closeFrom(Int32(3 + sockets.count))
}

private func closeFrom(_ first: Int32) {
    for file in first..<getdtablesize() { close(file) }
}

/// Gives up root for good, and makes sure of it before anything of the network runs.
private func become(_ ids: (uid_t, gid_t)) {
    var group = ids.1
    guard setgroups(1, &group) == 0, setgid(ids.1) == 0, setuid(ids.0) == 0,
          setuid(0) != 0, getuid() != 0, geteuid() != 0, getgid() != 0, getegid() != 0 else { die("could not leave root") }
}
