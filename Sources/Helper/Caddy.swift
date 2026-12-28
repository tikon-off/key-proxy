import Foundation
import Shared

let label = "local.key-proxy"
let account = "_keyproxy"

/// Runs a system program and returns its exit code and everything it printed.
@discardableResult
func run(_ command: String...) -> (code: Int32, text: String) {
    let process = Process(), pipe = Pipe()
    process.executableURL = URL(fileURLWithPath: command[0])
    process.arguments = Array(command.dropFirst())
    process.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": "/var/empty", "LC_ALL": "C"]
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = pipe
    process.standardError = pipe
    guard (try? process.run()) != nil else { return (-1, "") }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return (process.terminationStatus, String(decoding: data, as: UTF8.self))
}

func accountIDs() -> (uid_t, gid_t)? { getpwnam(account).map { ($0.pointee.pw_uid, $0.pointee.pw_gid) } }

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

    /// Puts the services into force without stopping anything. If that fails, the old configuration stays.
    func apply(_ services: [Service]) throws {
        let text = caddyfile(services: services, dir: store.dir)
        let old = FileManager.default.contents(atPath: config)
        if old == Data(text.utf8) { return }
        try check(text)
        try store.write(Data(text.utf8), to: config, mode: 0o644)
        run("/bin/launchctl", "kill", "SIGUSR1", "system/\(label)")
        if wait(for: revision(in: text), seconds: 10) { return }
        if let old { try store.write(old, to: config, mode: 0o644) }
        run("/bin/launchctl", "kill", "SIGUSR1", "system/\(label)")
        throw Failure("The new settings did not work; the earlier ones are kept.")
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
