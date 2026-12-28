import Foundation
import Security
import Testing
@testable import Helper
import Shared
@testable import UI

private func folder() throws -> String {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("kp-\(UUID().uuidString)").path
    for name in ["private", "on", "log", Place.authority, Place.certificates] {
        try FileManager.default.createDirectory(atPath: "\(dir)/\(name)", withIntermediateDirectories: true)
    }
    return dir
}

private func tavily(caught: Bool) -> Service {
    var service = known("tavily")!; service.last4 = "1111"; service.intercepts = caught ? true : nil
    return service
}

/// The text 0.3.3 wrote for these services, by its revision; only the mode of the log has changed since.
@Test func withoutCatchingTheConfigurationIsAsBefore() {
    let services = [Service(id: "brave", title: "Brave", host: "api.search.brave.com", header: "X-Subscription-Token", paths: ["/res/v1/web/search"], last4: "4444"),
                    Service(id: "own", title: "Own", host: "api.example.com", last4: "3333")]
    let text = caddyfile(services: services, dir: "/Library/KeyProxy")
    #expect(Caddy(store: Store()).revision(in: text) == "61738b303ec1f5e0")
    #expect(!text.contains("https://:") && !text.contains("servers") && !text.contains("fd/") && !text.contains("intercepted"))
    #expect(!caddyfile(services: [tavily(caught: false)]).contains("\nhttps://"))
}

@Test func aCaughtHostKeepsTheRulesOfItsService() throws {
    let text = caddyfile(services: [tavily(caught: true)]), plain = caddyfile(services: [tavily(caught: false)])
    let start = try #require(text.range(of: "\nhttps://api.tavily.com {"))
    let site = String(text[start.lowerBound...]), local = String(text[..<start.lowerBound])
    #expect(text.contains("\tservers {\n\t\tprotocols h1 h2\n\t}"))
    for line in ["bind fd/3 fd/4", "tls /Library/KeyProxy/certificates/api.tavily.com.pem /Library/KeyProxy/private/tls-api.tavily.com.key",
                 "log_append <intercepted true", "header Host api.tavily.com\n", "header !Origin", "header !Sec-Fetch-Site", "caller_not_allowed",
                 "vars {path} /search /extract /usage", "reverse_proxy https://api.tavily.com {", "{file./Library/KeyProxy/private/tavily.key}",
                 "switched_off", "path_not_allowed", "handle_errors 504"] {
        #expect(site.contains(line), "\(line)")
    }
    #expect(!site.contains("/tavily/") && !site.contains("uri strip_prefix") && !site.contains("@_list"))
    // The part for 8091 is the same, but for the global option and the revision.
    func rules(_ text: String) -> Substring { text[text.range(of: "http://:8091")!.lowerBound...].replacing(#/"revision":"[0-9a-f]+"/#, with: "") }
    #expect(rules(local) == rules(plain))
    var anthropic = known("anthropic")!; anthropic.last4 = "2222"; anthropic.intercepts = true
    let both = caddyfile(services: [tavily(caught: true), anthropic])
    let claude = String(both[both.range(of: "\nhttps://api.anthropic.com {")!.lowerBound...])
    #expect(claude.contains("vars {path} /v1/messages /v1/messages/count_tokens\n") && claude.contains("header_up -Authorization"))
    var github = known("github")!; github.intercepts = true    // no key: it says so there too
    #expect(caddyfile(services: [github]).contains("\nhttps://api.github.com {"))
    #expect(caddyfile(services: [github]).components(separatedBy: "\nhttps://api.github.com {")[1].contains("no_key"))
}

private func query(_ name: String, type: UInt8 = 1, flags: UInt8 = 1, questions: UInt8 = 1) -> [UInt8] {
    var bytes: [UInt8] = [0xAB, 0xCD, flags, 0, 0, questions, 0, 0, 0, 0, 0, 0]
    for label in name.split(separator: ".") { bytes.append(UInt8(label.utf8.count)); bytes += Array(label.utf8) }
    return bytes + [0, 0, type, 0, 1]
}

@Test func theNameServiceAnswersOnlyForTheCaughtHosts() throws {
    let names: Set = ["api.tavily.com"]
    let a = try #require(dnsAnswer(query("api.tavily.com"), names: names))
    #expect(Array(a[0..<12]) == [0xAB, 0xCD, 0x85, 0, 0, 1, 0, 1, 0, 0, 0, 0])
    #expect(Array(a.suffix(16)) == [0xC0, 12, 0, 1, 0, 1, 0, 0, 0, 30, 0, 4, 127, 0, 0, 1])
    let six = try #require(dnsAnswer(query("api.tavily.com", type: 28), names: names))
    #expect(six[7] == 1 && Array(six.suffix(18)) == [0, 16] + [UInt8](repeating: 0, count: 15) + [1])
    let other = try #require(dnsAnswer(query("api.tavily.com", type: 65), names: names))
    #expect(other[3] == 0 && other[7] == 0)    // no error, no answers
    for name in ["api.example.com", "www.api.tavily.com", "tavily.com"] {
        let none = try #require(dnsAnswer(query(name), names: names))
        #expect(none[3] == 3 && none[7] == 0, "\(name)")
    }
    let upper = try #require(dnsAnswer(query("API.Tavily.COM"), names: names))
    #expect(upper[7] == 1 && upper[13..<16].elementsEqual(Array("API".utf8)))    // the question goes back as asked
    // Resolvers add their options after the question.
    var extended = query("api.tavily.com"); extended[11] = 1; extended += [0, 0, 41, 4, 208, 0, 0, 0, 0, 0, 0]
    #expect(dnsAnswer(extended, names: names)?[7] == 1)
}

@Test func theNameServiceIgnoresWhatIsNotAPlainQuestion() {
    let names: Set = ["api.tavily.com"], good = query("api.tavily.com")
    var pointer = Array(good[0..<12]); pointer += [0xC0, 12, 0, 1, 0, 1, 0, 0]
    var chaos = good; chaos[chaos.count - 1] = 3
    let bad: [[UInt8]] = [[], Array(good[0..<11]), Array(good.dropLast()), query("api.tavily.com", flags: 0x81), query("api.tavily.com", flags: 0x29),
                          query("api.tavily.com", questions: 2), pointer, chaos, good + [UInt8](repeating: 0, count: 500),
                          Array(good[0..<12]) + [63, 1, 2, 3, 4]]
    for (index, packet) in bad.enumerated() { #expect(dnsAnswer(packet, names: names) == nil, "\(index)") }
}

@Test func whatCannotBeCaught() {
    let others = [tavily(caught: true)]
    func problem(_ s: Service) -> String? { Rules.problem(catching: s, among: others) }
    #expect(problem(tavily(caught: true)) == nil)    // itself
    var twin = tavily(caught: false); twin.id = "work"; twin.title = "Work"
    #expect(problem(twin) == "“Tavily” already catches api.tavily.com.")
    var ollama = known("ollama")!; ollama.added = Date()
    #expect(problem(ollama)?.contains("on this Mac") == true)
    #expect(problem(Service(id: "a", title: "A", host: "api.example.com:8443", last4: "1"))?.contains("port") == true)
    #expect(problem(Service(id: "a", title: "A", host: "api.example.com")) == "The service has no key.")
    for host in ["10.0.0.1", "a..b", "a/b.c", "localhost"] {
        #expect(problem(Service(id: "a", title: "A", host: host, last4: "1")) != nil, "\(host)")
    }
    var evil = Service(id: "a", title: "A", host: "../x.y", last4: "1"); evil.intercepts = true
    #expect([evil, twin, tavily(caught: true)].caught.map(\.id) == ["tavily"])
}

@Test func theWindowAsksBeforeCatching() throws {
    let start = "Catch api.tavily.com for every program on this Mac.\nAny program that calls api.tavily.com, browsers included, will reach Key Proxy instead, and its requests will carry key ••••\u{a0}1111 while “Tavily” is on. Programs that use their own key there will use this one."
    #expect(question(for: .intercept(id: "tavily"), among: [tavily(caught: false)]) == start)
    var anthropic = known("anthropic")!; anthropic.last4 = "2222"
    #expect(question(for: .intercept(id: "anthropic"), among: [anthropic])
        .hasSuffix("\nClaude Code signed in with a subscription stops working, and its requests are charged to this key."))

    let dir = try folder()
    var store = Store(dir: dir); store.resolvers = "\(dir)/resolver"
    let changes = Changes(store)
    #expect(throws: Never.self) { try changes.checked(.intercept(id: "tavily"), [tavily(caught: false)]) }
    #expect(throws: Failure.self) { try changes.checked(.intercept(id: "tavily"), [tavily(caught: true)]) }
    #expect(throws: Failure.self) { try changes.checked(.intercept(id: "none"), []) }
    var asked = tavily(caught: true); asked.vendor = "tavily"
    guard case let .add(added, _, _) = try changes.checked(.add(asked, key: "tvly-0000000Ab12", .untilOff), []) else { throw Failure("") }
    #expect(added.intercepts == nil)    // adding does not catch
}

@Test func anotherProgramsResolverFileStays() throws {
    let dir = try folder()
    var store = Store(dir: dir); store.resolvers = "\(dir)/resolver"
    try store.redirect("api.tavily.com")
    #expect(try String(contentsOfFile: store.resolverFile("api.tavily.com"), encoding: .utf8) == "# Key Proxy\nnameserver 127.0.0.1\nport 5354\n")
    store.unredirect("api.tavily.com")
    #expect(!FileManager.default.fileExists(atPath: store.resolverFile("api.tavily.com")))
    let theirs = "nameserver 10.0.0.1\n# Key Proxy\n"
    try theirs.write(toFile: store.resolverFile("api.tavily.com"), atomically: true, encoding: .utf8)
    #expect(throws: Failure.self) { try store.redirect("api.tavily.com") }
    #expect(throws: Failure.self) { try Changes(store).checked(.intercept(id: "tavily"), [tavily(caught: false)]) }
    store.unredirect("api.tavily.com")
    #expect(try String(contentsOfFile: store.resolverFile("api.tavily.com"), encoding: .utf8) == theirs)
}

private func trusts(_ leaf: SecCertificate, _ host: String, anchor: SecCertificate) -> Bool {
    var trust: SecTrust?
    SecTrustCreateWithCertificates(leaf, SecPolicyCreateSSL(true, host as CFString), &trust)
    SecTrustSetAnchorCertificates(trust!, [anchor] as CFArray)
    SecTrustSetAnchorCertificatesOnly(trust!, true)
    return SecTrustEvaluateWithError(trust!, nil)
}

/// The real openssl, and Apple's own check of what it made.
@Test func theCertificatesServeTheirOneHost() throws {
    let dir = try folder(), store = Store(dir: dir), host = "api.tavily.com"
    func certificate(_ path: String) throws -> SecCertificate { try #require(Trust.certificate(pem: String(contentsOfFile: path, encoding: .utf8))) }
    func text(_ path: String) throws -> String { try String(contentsOfFile: path, encoding: .utf8) }
    try store.makeCertificates(for: host)
    #expect(try trusts(certificate(store.certificateFile(host)), host, anchor: certificate(store.authorityFile(host))))
    #expect(try !trusts(certificate(store.certificateFile(host)), "api.example.com", anchor: certificate(store.authorityFile(host))))
    #expect(store.fingerprint(of: host)?.count == 40)
    for (path, mode) in [(store.authorityKey(host), 0o400), (store.certificateKey(host), 0o400), (store.certificateFile(host), 0o644)] {
        #expect(try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int == mode, "\(path)")
    }
    #expect(try FileManager.default.contentsOfDirectory(atPath: "\(dir)/\(Place.authority)") == ["\(host).key"])    // nothing left over

    let authority = try text(store.authorityFile(host)), leaf = try text(store.certificateFile(host))
    try store.makeCertificates(for: host)
    try store.renewCertificate(for: host)    // 800 days left: not yet
    #expect(try text(store.certificateFile(host)) == leaf)
    unlink(store.certificateFile(host))
    try store.makeCertificates(for: host)    // the same authority, so nothing has to be trusted again
    #expect(try text(store.authorityFile(host)) == authority && text(store.certificateFile(host)) != leaf)

    try store.writeBundles([tavily(caught: true)])
    #expect(try text("\(dir)/\(Place.bundle)") == authority)
    #expect(try text("\(dir)/\(Place.fullBundle)") == text("/etc/ssl/cert.pem") + "\n" + authority)
    try store.writeCaught([tavily(caught: true)])
    #expect(try text("\(dir)/\(Place.intercepted)") == "api.tavily.com\n")
    store.dropCertificates(for: host)
    try store.writeBundles([])
    #expect(try text("\(dir)/\(Place.bundle)").isEmpty && !FileManager.default.fileExists(atPath: store.authorityKey(host)))
}

@Test func theCheckOfACaughtHostGoesPastThisMac() {
    #expect(publicAddresses(in: "edge.example.net.\n93.184.216.34\n127.0.0.1\n::1\n2606:2800:220:1::248\n;; no servers\n")
        == ["93.184.216.34", "2606:2800:220:1::248"])
    var request = URLRequest(url: URL(string: "https://api.tavily.com/usage")!)
    request.setValue(#"Bearer a"b\c"#, forHTTPHeaderField: "Authorization")
    let settings = curlSettings(for: request, at: ["93.184.216.34", "2606:2800:220:1::248"])
    #expect(settings.contains(#"resolve = "api.tavily.com:443:93.184.216.34,[2606:2800:220:1::248]""#))
    #expect(settings.contains(#"header = "Authorization: Bearer a\"b\\c""#) && settings.contains(#"noproxy = "*""#))
    #expect(!settings.contains("data =") && !settings.contains("location"))
}

@Test func whoHasThePort() {
    let found = owners(in: "p12\ncnginx\nLroot\nf6\np40\nccaddy\nL_keyproxy\nf3\n")
    #expect(found.map(\.command) == ["nginx", "caddy"] && found.map(\.user) == ["root", "_keyproxy"])
}

@Test func historyMarksCaughtRequestsAndSkipsWarnings() throws {
    let line = #"{"level":"info","ts":"2026-12-26T14:20:05.123+0100","msg":"handled request","status":200,"method":"POST","path":"/search","service":"tavily","intercepted":"true"}"#
    let event = try #require(Event(line: Substring(line)))
    #expect(event.caught && event.action(.search) == "Search")
    #expect(Event(line: #"{"level":"warn","ts":"2026-12-26T14:20:05.123+0100","logger":"tls","msg":"unable to clean storage","error":"x"}"#) == nil)
}

/// A listening socket on a port macOS picks.
private func socketOnSomePort() -> (file: Int32, port: UInt16) {
    var address = sockaddr_in(), size = socklen_t(MemoryLayout<sockaddr_in>.size)
    address.sin_family = sa_family_t(AF_INET); address.sin_addr.s_addr = inet_addr("127.0.0.1")
    let file = socket(AF_INET, SOCK_STREAM, 0)
    withUnsafeMutablePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { _ = bind(file, $0, size); _ = getsockname(file, $0, &size) } }
    listen(file, 16)
    return (file, UInt16(bigEndian: address.sin_port))
}

/// The real Caddy with sockets handed over as files 3 and 4, as the launcher does. Only refusals are asked for,
/// so nothing leaves this Mac. Run with KP_CADDY=<path of caddy>.
@Test(.enabled(if: ProcessInfo.processInfo.environment["KP_CADDY"] != nil))
func caddyServesACaughtHost() async throws {
    let dir = try folder(), store = Store(dir: dir), config = "\(dir)/Caddyfile", host = "api.tavily.com"
    try store.makeCertificates(for: host)
    try store.setKey("SECRET-tavily", for: "tavily"); try store.setEnd(0, for: "tavily")
    try caddyfile(services: [tavily(caught: true)], dir: dir, address: "127.0.0.1:18094").write(toFile: config, atomically: true, encoding: .utf8)
    let first = socketOnSomePort(), second = socketOnSomePort()
    var actions: posix_spawn_file_actions_t?, child = pid_t()
    posix_spawn_file_actions_init(&actions)
    // Out of the way first: one socket may sit where the other goes.
    let away = [fcntl(first.file, F_DUPFD, 20), fcntl(second.file, F_DUPFD, 20)]
    for (index, file) in away.enumerated() { posix_spawn_file_actions_adddup2(&actions, file, Int32(3 + index)) }
    posix_spawn_file_actions_addopen(&actions, 2, "/dev/null", O_WRONLY, 0)
    let program = ProcessInfo.processInfo.environment["KP_CADDY"]!
    var arguments: [UnsafeMutablePointer<CChar>?] = ["caddy", "run", "--config", config].map { (word: String) in strdup(word) }
    arguments.append(nil)
    var environment: [UnsafeMutablePointer<CChar>?] = [strdup("HOME=\(dir)"), nil]
    #expect(posix_spawn(&child, program, &actions, nil, &arguments, &environment) == 0)
    defer { kill(child, SIGTERM); waitpid(child, nil, 0); for file in away + [first.file, second.file] { close(file) } }

    func get(_ path: String, _ more: [String] = [], as name: String = host, port: UInt16 = first.port) -> (code: Int32, text: String) {
        runAll(["/usr/bin/curl", "-q", "-s", "--noproxy", "*", "--max-time", "5", "--cacert", store.authorityFile(host),
                "--connect-to", "\(name):443:127.0.0.1:\(port)", "-w", " %{http_code}", "https://\(name)\(path)"] + more)
    }
    for _ in 0..<50 { if get("/search").code == 0 { break }; try await Task.sleep(for: .milliseconds(100)) }
    #expect(get("/search").text.contains("switched_off"))
    #expect(get("/search", port: second.port).text.contains("switched_off"))
    #expect(get("/crawl").text.contains("path_not_allowed") && get("/").text.contains("path_not_allowed"))
    #expect(get("/search", ["-H", "Origin: https://web.example"]).text.contains("caller_not_allowed"))
    #expect(get("/search", as: "api.example.com").code != 0)    // no certificate for another name
    let log = try String(contentsOfFile: "\(dir)/\(Place.log)", encoding: .utf8)
    let events = log.split(separator: "\n").compactMap(Event.init(line:))
    #expect(events.contains { $0.caught && $0.refused == "switched_off" && $0.path == "/search" } && !log.contains("SECRET"))
    #expect(try FileManager.default.attributesOfItem(atPath: "\(dir)/\(Place.log)")[.posixPermissions] as? Int == 0o640)
}
