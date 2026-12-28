import Foundation
import Shared

let label = "local.key-proxy"
let account = "_keyproxy"

/// Runs a system program and returns its exit code and everything it printed. `input` is what it reads:
/// a secret goes that way, because every account can read the arguments of a running program.
@discardableResult
func run(_ command: String..., input: String? = nil) -> (code: Int32, text: String) { runAll(command, input: input) }

@discardableResult
func runAll(_ command: [String], input: String? = nil) -> (code: Int32, text: String) {
    let process = Process(), pipe = Pipe(), typed = Pipe()
    process.executableURL = URL(fileURLWithPath: command[0])
    process.arguments = Array(command.dropFirst())
    process.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": "/var/empty", "LC_ALL": "C"]
    process.standardInput = input == nil ? FileHandle.nullDevice : typed
    process.standardOutput = pipe
    process.standardError = pipe
    guard (try? process.run()) != nil else { return (-1, "") }
    if let input {
        try? typed.fileHandleForWriting.write(contentsOf: Data(input.utf8))
        try? typed.fileHandleForWriting.close()
    }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return (process.terminationStatus, String(decoding: data, as: UTF8.self))
}

func accountIDs() -> (uid_t, gid_t)? { getpwnam(account).map { ($0.pointee.pw_uid, $0.pointee.pw_gid) } }

/// Who has a socket open, from what `lsof -FcL` prints: one program after another, a letter before each field.
func owners(in lsof: String) -> [(user: String, command: String)] {
    var found: [(user: String, command: String)] = []
    for field in lsof.split(separator: "\n") {
        switch field.first {
        case "p": found.append(("", ""))
        case "c" where !found.isEmpty: found[found.count - 1].command = String(field.dropFirst())
        case "L" where !found.isEmpty: found[found.count - 1].user = String(field.dropFirst())
        default: break
        }
    }
    return found
}

private func listening(_ which: String...) -> [(user: String, command: String)] {
    let tcp = which[0].hasPrefix("TCP") ? ["-sTCP:LISTEN"] : []
    let process = ["/usr/sbin/lsof", "-nP", "-i\(which[0])", "-FcL"] + tcp
    return owners(in: runAll(process).text)
}

/// The Caddy that runs as local.key-proxy.
struct Caddy {
    let store: Store
    private var config: String { "\(store.dir)/Caddyfile" }

    /// Lets Caddy itself check the text, under its own account.
    func check(_ text: String, with program: String? = nil) throws {
        let trial = config + ".check"
        try store.write(Data(text.utf8), to: trial, mode: 0o644)
        defer { unlink(trial) }
        let answer = run("/usr/bin/sudo", "-u", account, program ?? "\(store.dir)/caddy",
                         "adapt", "--adapter", "caddyfile", "--config", trial)
        if answer.code != 0 { throw Failure("Caddy did not accept the new settings: \(answer.text.suffix(300))") }
    }

    /// Puts the services into force. If that fails, the old configuration stays.
    func apply(_ services: [Service]) throws {
        let text = caddyfile(services: services, dir: store.dir)
        let old = FileManager.default.contents(atPath: config)
        if old == Data(text.utf8) { return }
        try check(text)
        // The sockets of port 443 come from the launcher, so catching begins and ends only with a start.
        let restart = (old.map { String(decoding: $0, as: UTF8.self).contains(caughtBind) } ?? false) != text.contains(caughtBind)
        try store.write(Data(text.utf8), to: config, mode: 0o644)
        if load(expecting: revision(in: text), restart: restart) { return }
        if let old { try store.write(old, to: config, mode: 0o644) }
        _ = load(expecting: nil, restart: restart)
        throw Failure("The new settings did not work; the earlier ones are kept.")
    }

    /// Without a restart nothing stops. A revision of nil: nobody waits to see it in force.
    private func load(expecting revision: String?, restart: Bool) -> Bool {
        if restart { stop(); return start(expecting: revision) }
        run("/bin/launchctl", "kill", "SIGUSR1", "system/\(label)")
        return revision.map { wait(for: $0, seconds: 10) } ?? true
    }

    func revision(in text: String) -> String {
        text.components(separatedBy: "\"revision\":\"").dropFirst().first?.components(separatedBy: "\"").first ?? ""
    }

    /// Waits until the Caddy of our account answers with this revision.
    func wait(for revision: String, seconds: Int) -> Bool {
        let end = Date() + Double(seconds)
        while Date() < end {
            if health().running, answer().contains("\"revision\":\"\(revision)\"") { return true }
            usleep(200_000)
        }
        return false
    }

    private func answer() -> String {
        run("/usr/bin/curl", "-q", "--noproxy", "*", "-s", "--max-time", "2", "http://\(Place.address)/").text
    }

    /// Who listens on our port? Only Caddy's own account counts as running.
    func health() -> Health {
        let port = Place.address.components(separatedBy: ":")[1]
        let fields = run("/usr/sbin/lsof", "-nP", "-a", "-iTCP:\(port)", "-sTCP:LISTEN", "-Fcu").text.split(separator: "\n")
        let users = fields.filter { $0.hasPrefix("u") }.map { $0.dropFirst() }
        if let ours = accountIDs()?.0, users.contains(where: { $0 == String(ours) }) { return Health(running: true) }
        if let other = fields.first(where: { $0.hasPrefix("c") }) {
            return Health(running: false, reason: "Its port is taken by the program “\(other.dropFirst().prefix(40))”: quit it.")
        }
        return Health(running: false)
    }

    /// health() and what the Interception page needs besides.
    func fullHealth() -> Health {
        var now = health()
        let ours = listening("TCP@127.0.0.1:443").contains { $0.user == account }
        now.catching = ours
        if !ours { now.portTaken = listening("TCP:443").first { $0.user != account }.map { String($0.command.prefix(40)) } }
        now.dns = listening("UDP@127.0.0.1:\(Place.nameServicePort)").contains { $0.user == "nobody" }
        return now
    }

    func stop() {
        run("/bin/launchctl", "bootout", "system/\(label)")
        for _ in 0..<150 where run("/bin/launchctl", "print", "system/\(label)").code == 0 { usleep(200_000) }
    }

    func start(expecting revision: String?) -> Bool {    // launchd may hold a start back for 10 seconds
        run("/bin/launchctl", "bootstrap", "system", "/Library/LaunchDaemons/\(label).plist")
        if let revision { return wait(for: revision, seconds: 20) }
        let end = Date() + 20
        while Date() < end { if health().running { return true }; usleep(200_000) }
        return false
    }

    /// "Start Again": writes the configuration afresh, in case it was the reason.
    func restart() throws -> Health {
        let text = caddyfile(services: try store.services(), dir: store.dir)
        try check(text)
        try store.write(Data(text.utf8), to: config, mode: 0o644)
        stop()
        let now = health()
        // Started in any case: launchd goes on trying, so the service comes back when the port is free.
        if now.reason != nil { _ = run("/bin/launchctl", "bootstrap", "system", "/Library/LaunchDaemons/\(label).plist"); return now }
        return start(expecting: revision(in: text)) ? Health(running: true) : health()
    }
}
