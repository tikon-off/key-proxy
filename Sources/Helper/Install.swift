import Foundation
import Shared

private let daemons = "/Library/LaunchDaemons", agents = "/Library/LaunchAgents"
private let helperLabel = Place.helper, appLabel = "local.key-proxy.app"
private let app = "Key Proxy.app"

private func plist(_ label: String, _ program: [String], _ more: [String: Any]) -> Data {
    let all = more.merging(["Label": label, "ProgramArguments": program, "RunAtLoad": true]) { mine, _ in mine }
    return try! PropertyListSerialization.data(fromPropertyList: all, format: .xml, options: 0)
}

private func createAccount() throws {
    if accountIDs() != nil { return }
    var uid = 400
    while getpwuid(uid_t(uid)) != nil { uid += 1 }
    let user = "/Users/\(account)"
    for (name, value) in [("", ""), ("PrimaryGroupID", "-2"), ("UserShell", "/usr/bin/false"), ("NFSHomeDirectory", "/var/empty"),
                          ("Password", "*"), ("IsHidden", "1"), ("UniqueID", String(uid))] {    // the id last: now it exists
        let answer = name.isEmpty ? run("/usr/bin/dscl", ".", "-create", user) : run("/usr/bin/dscl", ".", "-create", user, name, value)
        if answer.code != 0 { throw Failure("could not create the account \(account)") }
    }
    for _ in 0..<50 where accountIDs() == nil { usleep(200_000) }
}

/// Everything that runs must belong to root and be closed for writing, folders above it included.
private func checkPlace(_ next: String) throws {
    for item in ["/", "/Library", daemons, agents, Place.dir, next, "\(next)/helper", "\(next)/caddy", "\(next)/\(app)"] {
        var info = stat()
        guard lstat(item, &info) == 0, info.st_uid == 0, info.st_mode & S_IFMT != S_IFLNK, info.st_mode & 0o002 == 0,
              info.st_mode & 0o020 == 0 || info.st_gid == 0 else { throw Failure("\(item) can be changed by others than root") }
    }
    let lists = run("/bin/ls", "-lde", Place.dir, next, "\(next)/helper", "\(next)/caddy", "\(next)/\(app)").text
    if lists.range(of: "\n [0-9]+: ", options: .regularExpression) != nil { throw Failure("the program's files have an access list (ACL)") }
}

/// The folder is Caddy's, so only what can be its own log is touched: a link put there could lead root to any file.
func lockLogs(in folder: String, owner: uid_t, group: gid_t) throws {
    for name in (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [] where name.hasPrefix("key-proxy") {
        let path = "\(folder)/\(name)", file = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard file >= 0 else { continue }
        defer { close(file) }
        var info = stat()
        guard fstat(file, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1,
              info.st_uid == owner || info.st_uid == 0 else { continue }
        guard fchown(file, owner, group) == 0, fchmod(file, 0o640) == 0 else { throw Failure("could not lock \(path)") }
    }
}

/// The folders a package is unpacked into: a new next.<random> each time, or "next" of the versions before 0.3.1.
private func isUnpacked(_ name: String) -> Bool { name == "next" || name.hasPrefix("next.") }

/// Runs from the unpacked package, a folder in /Library/KeyProxy. Until the new service answers, the old one can come back.
func install() throws {
    let files = FileManager.default, dir = Place.dir, service = "\(daemons)/\(label).plist"
    let next = (CommandLine.arguments[0] as NSString).deletingLastPathComponent
    guard getuid() == 0, let user = ProcessInfo.processInfo.environment["SUDO_UID"], user != "0" else {
        throw Failure("run this command with sudo from your own account")
    }
    guard (next as NSString).deletingLastPathComponent == dir, isUnpacked((next as NSString).lastPathComponent) else {
        throw Failure("run it as the README says: the helper of the package unpacked in \(dir)")
    }
    umask(0o022)
    try checkPlace(next)
    try createAccount()
    guard let ids = accountIDs() else { throw Failure("there is no account \(account)") }
    let admin: gid_t = 80    // the log is for administrators, who read History; other accounts have no business in it
    for (name, mode, owner, group) in [("log", 0o750, ids.0, admin), ("private", 0o700, ids.0, 0), (Place.on, 0o755, 0, 0),
                                       (Place.authority, 0o700, 0, 0), (Place.certificates, 0o755, 0, 0)] {
        let folder = "\(dir)/\(name)"
        if mkdir(folder, mode_t(mode) & 0o700) != 0 && errno != EEXIST { throw Failure("could not create \(folder)") }
        guard lchown(folder, owner, group) == 0, chmod(folder, mode_t(mode)) == 0 else { throw Failure("could not lock \(folder)") }
    }
    try lockLogs(in: "\(dir)/log", owner: ids.0, group: admin)    // written when every account could read them
    run("/usr/bin/tmutil", "addexclusion", "\(dir)/\(Place.authority)")    // destroyed keys should leave no copies; may fail

    let store = Store(owner: ids), caddy = Caddy(store: store)
    let fresh = !files.fileExists(atPath: store.servicesFile)
    try store.takeOverOldFiles()
    let config = caddyfile(services: try store.services(), agents: try store.agents())
    do { try caddy.check(config, with: "\(next)/caddy") } catch {
        if fresh { unlink(store.servicesFile) }
        throw error
    }

    // Keep the old service whole, switch over, and go back if the new one does not answer. The new service is
    // started by the helper, so that moves with it; the script before 0.1.0 had none.
    let parts = ["\(dir)/caddy", "\(dir)/Caddyfile", service], helper = "\(dir)/helper"
    let hadOld = parts.allSatisfy { files.fileExists(atPath: $0) }
    let kept = hadOld ? parts + (files.fileExists(atPath: helper) ? [helper] : []) : []
    for part in kept {
        unlink(part + ".old")
        guard link(part, part + ".old") == 0 else { throw Failure("could not keep the earlier version") }
    }
    for stray in [SIGINT, SIGTERM, SIGHUP] { signal(stray, SIG_IGN) }    // Ctrl-C must not leave the service stopped
    caddy.stop()
    do {
        guard rename("\(next)/caddy", "\(dir)/caddy") == 0 else { throw Failure("Could not install Caddy.") }
        guard rename("\(next)/helper", helper) == 0 else { throw Failure("Could not install the helper.") }
        try store.write(Data(config.utf8), to: "\(dir)/Caddyfile", mode: 0o644)
        try store.write(plist(label, [helper, "serve"], ["KeepAlive": true]), to: service, mode: 0o644)    // root: see serve()
        if !caddy.start(expecting: caddy.revision(in: config)) {
            throw Failure(caddy.health().reason ?? "The new service did not start.")
        }
    } catch {
        let reason = (error as? Failure)?.text ?? error.localizedDescription
        guard hadOld else { throw Failure("\(reason) The service is not running. Install again later: the keys are kept.") }
        caddy.stop()
        for part in kept { rename(part + ".old", part) }
        if !kept.contains(helper) { unlink(helper) }
        if fresh { unlink(store.servicesFile) }
        let back = caddy.start(expecting: nil)
        throw Failure("\(reason) The earlier version is back, " + (back ? "and it is running." : "but it is STOPPED.") + " Install again later: the keys are kept.")
    }

    for part in kept { unlink(part + ".old") }
    for old in ["\(dir)/private/key", "\(dir)/services", "\(dir)/key-proxy"] { unlink(old) }

    // The window and the two other services. The old window is moved away whole, never written into.
    run("/bin/launchctl", "bootout", "gui/\(user)/\(appLabel)")
    run("/bin/launchctl", "bootout", "system/\(helperLabel)")
    run("/bin/launchctl", "bootout", "system/\(dnsLabel)")
    try? files.removeItem(atPath: "\(dir)/\(app)")
    guard rename("\(next)/\(app)", "\(dir)/\(app)") == 0 else { throw Failure("could not install the app") }
    try store.write(plist(helperLabel, ["\(dir)/helper"], ["MachServices": [helperLabel: true], "RunAtLoad": false]),
                    to: "\(daemons)/\(helperLabel).plist", mode: 0o644)
    // launchd opens the port, as root: a program that waits on it for every address cannot take it first.
    let listen = ["SockNodeName": "127.0.0.1", "SockServiceName": String(Place.nameServicePort), "SockType": "dgram", "SockFamily": "IPv4"]
    try store.write(plist(dnsLabel, ["\(dir)/helper", "dns"], ["UserName": "nobody", "KeepAlive": true, "Sockets": ["Listeners": listen]]),
                    to: "\(daemons)/\(dnsLabel).plist", mode: 0o644)
    try store.write(plist(appLabel, ["\(dir)/\(app)/Contents/MacOS/Key Proxy"], ["KeepAlive": true, "ProcessType": "Interactive"]),
                    to: "\(agents)/\(appLabel).plist", mode: 0o644)
    for (domain, folder, name) in [("system", daemons, helperLabel), ("system", daemons, dnsLabel), ("gui/\(user)", agents, appLabel)] {
        var code: Int32 = -1    // launchd may still be putting the old one away
        for _ in 0..<25 where code != 0 {
            code = run("/bin/launchctl", "bootstrap", domain, "\(folder)/\(name).plist").code
            if code != 0 { usleep(400_000) }
        }
        if code != 0 { throw Failure("the key service is running, but \(name) did not start: restart the Mac") }
    }
    // This package and any left by an installation that stopped half-way, such as one with a wrong sum.
    for name in (try? files.contentsOfDirectory(atPath: dir)) ?? [] where isUnpacked(name) { try? files.removeItem(atPath: "\(dir)/\(name)") }
    let keys = try store.services().map { "\($0.title) \($0.last4 == nil ? "(no key)" : $0.dots)" }.joined(separator: ", ")
    print("Done: a key icon is in the menu bar. " + (keys.isEmpty ? "No keys yet." : "Keys kept: \(keys)."))
}

/// Gives every name back and tries to take our certificates out of the keychain. True if macOS still knows any.
private func stopCatching(_ store: Store) -> Bool {
    for host in (try? FileManager.default.contentsOfDirectory(atPath: store.resolvers)) ?? [] { store.unredirect(host) }
    store.flushNames()
    removeFromKeychain()
    return run("/usr/bin/security", "find-certificate", "-c", "Key Proxy ", "/Library/Keychains/System.keychain").code == 0
        || run("/usr/bin/security", "dump-trust-settings", "-d").text.contains("Key Proxy ")
}

func uninstall() throws {
    guard getuid() == 0 else { throw Failure("run this command with sudo") }
    for user in run("/usr/bin/stat", "-f", "%u", "/dev/console").text.split(separator: "\n") {
        run("/bin/launchctl", "bootout", "gui/\(user)/\(appLabel)")
    }
    run("/bin/launchctl", "bootout", "system/\(helperLabel)")
    run("/bin/launchctl", "bootout", "system/\(dnsLabel)")
    let inKeychain = stopCatching(Store())
    Caddy(store: Store()).stop()
    run("/usr/bin/security", "authorizationdb", "remove", "local.key-proxy.change")
    let left = ["\(agents)/\(appLabel).plist", "\(daemons)/\(helperLabel).plist", "\(daemons)/\(dnsLabel).plist",
                "\(daemons)/\(label).plist", Place.dir].filter { item in
        (try? FileManager.default.removeItem(atPath: item)) == nil && FileManager.default.fileExists(atPath: item)
    }
    guard left.isEmpty else { throw Failure("could not remove \(left.joined(separator: ", ")). Run this command again; if it is gone, install Key Proxy again and then remove it.") }
    print("The program and the keys are removed. The keys still work at the services: delete them there too.")
    if inKeychain {
        print("macOS may still list certificates named “Key Proxy …” in Keychain Access. Their keys are destroyed, so they can sign nothing; you may delete them there.")
    }
    print("If your shell settings have lines with NODE_EXTRA_CA_CERTS, SSL_CERT_FILE, REQUESTS_CA_BUNDLE or CURL_CA_BUNDLE "
        + "pointing into \(Place.dir), remove them: the files are gone, and a program pointed at a missing one trusts nothing.")
    // Last, because macOS may ask the owner in its own window, and that may take any time or end with a no.
    guard accountIDs() != nil else { return }
    print("An empty service account, \(account), is left. If macOS asks whether Terminal may administer the computer, that is its removal. You may refuse.")
    fflush(stdout)
    print(run("/usr/bin/dscl", ".", "-delete", "/Users/\(account)").code == 0 ? "The account is removed."
        : "The account is left: macOS did not allow its removal. It is harmless: it has no password, files or keys.")
}
