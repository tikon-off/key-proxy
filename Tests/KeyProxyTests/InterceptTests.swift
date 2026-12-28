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

/// The text written for these services, by its revision, so that no change of it goes unnoticed. Since 0.3.3
/// only the mode of the log has changed and, in 0.5.0, the part that names the agent.
@Test func withoutCatchingTheConfigurationIsAsBefore() {
    let services = [Service(id: "brave", title: "Brave", host: "api.search.brave.com", header: "X-Subscription-Token", paths: ["/res/v1/web/search"], last4: "4444"),
                    Service(id: "own", title: "Own", host: "api.example.com", last4: "3333")]
    let text = caddyfile(services: services, dir: "/Library/KeyProxy")
    #expect(Caddy(store: Store()).revision(in: text) == "2d7a616fd5c47a03")
    #expect(!text.contains("https://:") && !text.contains("servers") && !text.contains("fd/") && !text.contains("intercepted"))
    #expect(!caddyfile(services: [tavily(caught: false)]).contains("\nhttps://"))
}

@Test func aCaughtHostKeepsTheRulesOfItsService() throws {
    let text = caddyfile(services: [tavily(caught: true)]), plain = caddyfile(services: [tavily(caught: false)])
    let start = try #require(text.range(of: "\nhttps://api.tavily.com {"))
    let site = String(text[start.lowerBound...]), local = String(text[..<start.lowerBound])
    #expect(text.contains("\tservers {\n\t\tprotocols h1 h2\n\t}"))
    for line in ["bind fd/3 fd/4", "tls /Library/KeyProxy/certificates/api.tavily.com.pem /Library/KeyProxy/private/tls-api.tavily.com.key",
                 "log_append <intercepted true", "header Host api.tavily.com\n", "header Host api.tavily.com:443\n", "header !Origin", "header !Sec-Fetch-Site", "caller_not_allowed",
                 "vars {path} /search /extract /usage", "reverse_proxy https://api.tavily.com {", "{file./Library/KeyProxy/private/tavily.key}",
                 "switched_off", "path_not_allowed", "handle_errors 504"] {
        #expect(site.contains(line), "\(line)")
    }
    #expect(!site.contains("/tavily/") && !site.contains("uri strip_prefix") && !site.contains("@_list"))
    let plainHttp = String(site[site.range(of: "\nhttp://api.tavily.com {")!.lowerBound...])
    #expect(plainHttp.contains("bind fd/5 fd/6") && plainHttp.contains("use_https") && !plainHttp.contains("reverse_proxy") && !plainHttp.contains(".key"))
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

private func answered(_ packet: [UInt8], _ names: Set<String>) throws -> [UInt8] {
    guard case let .answer(bytes) = dnsAnswer(packet, names: names) else { throw Failure("no answer of our own") }
    return bytes
}

@Test func theNameServiceAnswersForTheCaughtHostsAsksFurtherForTheirSubdomainsAndRefusesTheRest() throws {
    let names: Set = ["api.tavily.com"]
    let a = try answered(query("api.tavily.com"), names)
    #expect(Array(a[0..<12]) == [0xAB, 0xCD, 0x85, 0, 0, 1, 0, 1, 0, 0, 0, 0])
    #expect(Array(a.suffix(16)) == [0xC0, 12, 0, 1, 0, 1, 0, 0, 0, 30, 0, 4, 127, 0, 0, 1])
    let six = try answered(query("api.tavily.com", type: 28), names)
    #expect(six[7] == 1 && Array(six.suffix(18)) == [0, 16] + [UInt8](repeating: 0, count: 15) + [1])
    let other = try answered(query("api.tavily.com", type: 65), names)
    #expect(other[3] == 0 && other[7] == 0)    // no error, no answers
    for name in ["www.api.tavily.com", "a.b.api.tavily.com", "WWW.API.tavily.com"] {    // subdomains exist as before
        #expect(dnsAnswer(query(name), names: names) == .forward, "\(name)")
    }
    for name in ["api.example.com", "tavily.com", "xapi.tavily.com", "api.tavily.com.evil.com", "invalid"] {    // no way out
        let refused = try answered(query(name), names)
        #expect(refused[3] == 0x85 && refused[7] == 0, "\(name)")
    }
    let upper = try answered(query("API.Tavily.COM"), names)
    #expect(upper[7] == 1 && upper[13..<16].elementsEqual(Array("API".utf8)))    // the question goes back as asked
    // Resolvers add their options after the question.
    var extended = query("api.tavily.com"); extended[11] = 1; extended += [0, 0, 41, 4, 208, 0, 0, 0, 0, 0, 0]
    #expect(try answered(extended, names)[7] == 1)
}

@Test func theNameServiceNeverAsksThisMac() {
    #expect(upstream(in: "# comment\nsearch lan\nnameserver 127.0.0.1\nnameserver ::1\nnameserver\t192.168.1.1\nnameserver 1.1.1.1\n") == "192.168.1.1")
    #expect(upstream(in: "nameserver fe80::1%en0\n") == "fe80::1%en0")
    #expect(upstream(in: "nameserver 127.0.0.1\nnameserver 0.0.0.0\n") == nil && upstream(in: "") == nil)
    let asked = query("www.api.tavily.com"), failed = serverFailure(asked)
    #expect(failed[0..<2] == asked[0..<2] && failed[2] == 0x81 && failed[3] == 0x82 && failed[4...] == asked[4...])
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

@Test func catchingWaitsForItsOwnPortsAndNameService() {
    let ours: [Owner] = [(10, "_keyproxy", "caddy")], theirs: [Owner] = [(10, "_keyproxy", "caddy"), (11, "alex", "nginx")]
    #expect(catchingObstacle(nameService: true, on443: [], on80: []) == nil && catchingObstacle(nameService: true, on443: ours, on80: ours) == nil)
    #expect(catchingObstacle(nameService: true, on443: theirs, on80: []) == "Port 443 is taken by the program “nginx”: quit it first.")
    #expect(catchingObstacle(nameService: true, on443: ours, on80: theirs)?.hasPrefix("Port 80 is taken") == true)
    #expect(catchingObstacle(nameService: false, on443: [], on80: [])?.contains("name service") == true)
    #expect(!isNameService((1, "root", "launchd")) && isNameService((40, "nobody", "helper")))    // launchd holds every account's sockets
    #expect(!isNameService((500, "alex", "launchd")) && !isNameService((40, "alex", "python")) && !isNameService((40, "root", "other")))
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
    let start = "Catch api.tavily.com for every program on this Mac.\nAny program that calls api.tavily.com will reach Key Proxy instead, and its requests will carry key ••••\u{a0}1111 while “Tavily” is on; web pages in browsers are refused. Programs that use their own key there will use this one.\nOther ports of that name also lead to this Mac and are not served."
    #expect(question(for: .intercept(id: "tavily"), among: [tavily(caught: false)]) == start)
    var github = known("github")!; github.last4 = "3333"
    #expect(question(for: .intercept(id: "github"), among: [github]).contains("this one. Everything the key allows is open.\nOther ports"))
    var anthropic = known("anthropic")!; anthropic.last4 = "2222"
    #expect(question(for: .intercept(id: "anthropic"), among: [anthropic])
        .hasSuffix("\nClaude Code signed in with a subscription keeps its own sign-in and is not charged to this key."))

    let dir = try folder()
    var store = Store(dir: dir); store.resolvers = "\(dir)/resolver"
    let changes = Changes(store)
    changes.obstacle = { "Port 443 is taken." }
    #expect(throws: Failure.self) { try changes.checked(.intercept(id: "tavily"), [tavily(caught: false)]) }
    changes.obstacle = { nil }    // the test does not look at this Mac's ports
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

/// A certificate the authority's own key signs for something else, as a thief of that key would.
private func forged(_ store: Store, _ host: String, for name: String) throws -> SecCertificate {
    let dir = "\(store.dir)/forged"
    try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    try """
    [req]
    distinguished_name=dn
    [dn]
    [leaf]
    basicConstraints=critical,CA:false
    keyUsage=critical,digitalSignature
    extendedKeyUsage=serverAuth
    subjectAltName=\(name)
    authorityKeyIdentifier=keyid

    """.write(toFile: "\(dir)/settings", atomically: true, encoding: .utf8)
    for step in [["ecparam", "-name", "prime256v1", "-genkey", "-noout", "-out", "\(dir)/key"],
                 ["req", "-new", "-key", "\(dir)/key", "-out", "\(dir)/csr", "-subj", "/CN=forged", "-config", "\(dir)/settings"],
                 ["x509", "-req", "-sha256", "-in", "\(dir)/csr", "-CA", store.authorityFile(host), "-CAkey", store.authorityKey(host),
                  "-CAcreateserial", "-CAserial", "\(dir)/serial", "-out", "\(dir)/pem", "-days", "800", "-extfile", "\(dir)/settings", "-extensions", "leaf"]] {
        let answer = runAll(["/usr/bin/openssl"] + step)
        if answer.code != 0 { throw Failure(answer.text) }
    }
    return try #require(Trust.certificate(pem: String(contentsOfFile: "\(dir)/pem", encoding: .utf8)))
}

@Test func theAuthorityVouchesForNoOtherNameAndNoAddress() throws {
    let dir = try folder(), store = Store(dir: dir), host = "api.tavily.com"
    try store.makeCertificates(for: host)
    let anchor = try #require(Trust.certificate(pem: String(contentsOfFile: store.authorityFile(host), encoding: .utf8)))
    #expect(try trusts(forged(store, host, for: "DNS:\(host)"), host, anchor: anchor))    // the forging itself works
    #expect(try !trusts(forged(store, host, for: "DNS:evil.example.com"), "evil.example.com", anchor: anchor))
    #expect(try !trusts(forged(store, host, for: "IP:127.0.0.1"), "127.0.0.1", anchor: anchor))
    #expect(try !trusts(forged(store, host, for: "IP:192.168.1.1"), "192.168.1.1", anchor: anchor))
}

/// Without the exclusions, as the builds before this one made them.
@Test func anAuthorityThatDoesNotExcludeAddressesIsMadeAnew() throws {
    let dir = try folder(), store = Store(dir: dir), host = "api.tavily.com", old = "\(dir)/old"
    try "[req]\ndistinguished_name=dn\n[dn]\n[ca]\nbasicConstraints=critical,CA:true\n".write(toFile: old, atomically: true, encoding: .utf8)
    #expect(runAll(["/usr/bin/openssl", "ecparam", "-name", "prime256v1", "-genkey", "-noout", "-out", store.authorityKey(host)]).code == 0)
    #expect(runAll(["/usr/bin/openssl", "req", "-x509", "-new", "-key", store.authorityKey(host), "-out", store.authorityFile(host),
                    "-days", "10", "-subj", "/CN=old", "-config", old, "-extensions", "ca"]).code == 0)
    let before = try String(contentsOfFile: store.authorityFile(host), encoding: .utf8)
    try store.makeCertificates(for: host)
    #expect(try String(contentsOfFile: store.authorityFile(host), encoding: .utf8) != before)
}

@Test func onlyCaddysOwnLogFilesAreLocked() throws {
    let dir = try folder(), log = "\(dir)/log", files = FileManager.default
    for name in ["\(log)/key-proxy.log", "\(log)/key-proxy-2026.log", "\(log)/other", "\(dir)/victim", "\(dir)/linked"] {
        #expect(files.createFile(atPath: name, contents: nil, attributes: [.posixPermissions: 0o600]))
    }
    try files.linkItem(atPath: "\(dir)/linked", toPath: "\(log)/key-proxy-hard.log")
    try files.createSymbolicLink(atPath: "\(log)/key-proxy-soft.log", withDestinationPath: "\(dir)/victim")
    try lockLogs(in: log, owner: getuid(), group: getgid())
    func mode(_ path: String) throws -> Int? { try files.attributesOfItem(atPath: path)[.posixPermissions] as? Int }
    #expect(try mode("\(log)/key-proxy.log") == 0o640 && mode("\(log)/key-proxy-2026.log") == 0o640)
    for path in ["\(log)/other", "\(dir)/victim", "\(dir)/linked"] { #expect(try mode(path) == 0o600, "\(path)") }
}

@Test func removalFindsEveryCertificateOfOurs() {
    func item(_ print: String, _ label: String) -> String {
        "SHA-256 hash: AB\nSHA-1 hash: \(print)\nkeychain: \"/Library/Keychains/System.keychain\"\nattributes:\n    \"alis\"<blob>=\"\(label)\"\n    \"labl\"<blob>=\"\(label)\"\n"
    }
    let found = item("0123", "Key Proxy api.tavily.com") + item("4567", "Monkey Proxy CA") + item("89AB", "key proxy api.x.com")
        + item("CDEF", "Key Proxy Root") + item("1111", "Key Proxy api.exa.ai")
    #expect(fingerprints(in: found) == ["0123", "1111"])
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
    #expect(found.map(\.command) == ["nginx", "caddy"] && found.map(\.user) == ["root", "_keyproxy"] && found.map(\.pid) == [12, 40])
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

/// The real Caddy with sockets handed over as files 3 to 6, as the launcher does. Only refusals are asked for,
/// so nothing leaves this Mac. Run with KP_CADDY=<path of caddy>.
@Test(.enabled(if: ProcessInfo.processInfo.environment["KP_CADDY"] != nil))
func caddyServesACaughtHost() async throws {
    let dir = try folder(), store = Store(dir: dir), config = "\(dir)/Caddyfile", host = "api.tavily.com"
    try store.makeCertificates(for: host)
    try store.setKey("SECRET-tavily", for: "tavily"); try store.setEnd(0, for: "tavily")
    try caddyfile(services: [tavily(caught: true)], agents: [Agent(word: "kea", program: "x")], dir: dir, address: "127.0.0.1:18094").write(toFile: config, atomically: true, encoding: .utf8)
    let sockets = (0..<4).map { _ in socketOnSomePort() }, first = sockets[0], second = sockets[1], third = sockets[2]
    var actions: posix_spawn_file_actions_t?, child = pid_t()
    posix_spawn_file_actions_init(&actions)
    // Out of the way first: one socket may sit where the other goes.
    let away = sockets.map { fcntl($0.file, F_DUPFD, 20) }
    for (index, file) in away.enumerated() { posix_spawn_file_actions_adddup2(&actions, file, Int32(3 + index)) }
    posix_spawn_file_actions_addopen(&actions, 2, "/dev/null", O_WRONLY, 0)
    let program = ProcessInfo.processInfo.environment["KP_CADDY"]!
    var arguments: [UnsafeMutablePointer<CChar>?] = ["caddy", "run", "--config", config].map { (word: String) in strdup(word) }
    arguments.append(nil)
    var environment: [UnsafeMutablePointer<CChar>?] = [strdup("HOME=\(dir)"), nil]
    #expect(posix_spawn(&child, program, &actions, nil, &arguments, &environment) == 0)
    defer { kill(child, SIGTERM); waitpid(child, nil, 0); for file in away + sockets.map(\.file) { close(file) } }

    func get(_ path: String, _ more: [String] = [], as name: String = host, port: UInt16 = first.port) -> (code: Int32, text: String) {
        runAll(["/usr/bin/curl", "-q", "-s", "--noproxy", "*", "--max-time", "5", "--cacert", store.authorityFile(host),
                "--connect-to", "\(name):443:127.0.0.1:\(port)", "-w", " %{http_code}", "https://\(name)\(path)"] + more)
    }
    for _ in 0..<50 { if get("/search").code == 0 { break }; try await Task.sleep(for: .milliseconds(100)) }
    #expect(get("/search").text.contains("switched_off"))
    #expect(get("/search", port: second.port).text.contains("switched_off"))
    #expect(get("/crawl").text.contains("path_not_allowed") && get("/").text.contains("path_not_allowed"))
    #expect(get("/search", ["-H", "Origin: https://web.example"]).text.contains("caller_not_allowed"))
    #expect(get("/search", ["-H", "Host: api.tavily.com:443"]).text.contains("switched_off"))
    #expect(get("/search", as: "api.example.com").code != 0)    // no certificate for another name
    let plainHttp = runAll(["/usr/bin/curl", "-q", "-s", "--noproxy", "*", "--max-time", "5", "-H", "Authorization: Bearer OWN",
                            "--connect-to", "\(host):80:127.0.0.1:\(third.port)", "-w", " %{http_code}", "http://\(host)/search"]).text
    #expect(plainHttp.contains(#""type":"use_https","message":"key-proxy: only https reaches api.tavily.com through Key Proxy.""#) && plainHttp.hasSuffix(" 403"))
    #expect(get("/search", ["-H", "Authorization: Bearer kea"]).text.contains("switched_off"))
    let log = try String(contentsOfFile: "\(dir)/\(Place.log)", encoding: .utf8)
    let events = log.split(separator: "\n").compactMap(Event.init(line:))
    #expect(events.contains { $0.caught && $0.refused == "switched_off" && $0.path == "/search" } && !log.contains("SECRET"))
    #expect(events.contains { $0.caught && $0.agent == "kea" } && events.contains { $0.refused == "use_https" && $0.agent == "unnamed" })
    #expect(!log.contains("Bearer") && !log.contains("OWN"))
    #expect(try FileManager.default.attributesOfItem(atPath: "\(dir)/\(Place.log)")[.posixPermissions] as? Int == 0o640)
}

@Test func aSubscriptionsOwnSignInGoesOnWithoutTheKey() throws {
    var anthropic = known("anthropic")!; anthropic.last4 = "2222"; anthropic.intercepts = true
    let text = caddyfile(services: [anthropic], dir: "/Library/KeyProxy")
    let site = try #require(text.components(separatedBy: "\nhttps://api.anthropic.com {").last)
    let own = try #require(site.range(of: "@own_sign_in header_regexp Authorization (?i)^bearer\\s+sk-ant-oat[0-9]{2}-"))
    let handled = try #require(site.range(of: "handle @own_sign_in {")), keyed = try #require(site.range(of: "handle @anthropic {"))
    #expect(own.lowerBound < handled.lowerBound && handled.lowerBound < keyed.lowerBound)    // before the paths, the switch and the key
    let passed = String(site[handled.lowerBound..<keyed.lowerBound])
    #expect(!passed.contains("private/") && passed.contains("header_up -X-Api-Key\n") && passed.contains("reverse_proxy https://api.anthropic.com"))
    #expect(!caddyfile(services: [tavily(caught: true)]).contains("own_sign_in"))
    if let caddy = ProcessInfo.processInfo.environment["KP_CADDY"] {    // Caddy itself reads it
        let file = "\(try folder())/Caddyfile"
        try text.write(toFile: file, atomically: true, encoding: .utf8)
        let adapted = runAll([caddy, "adapt", "--config", file])
        #expect(adapted.code == 0 && adapted.text.contains(#"sk-ant-oat[0-9]{2}-"#), "\(adapted.text.suffix(300))")
    }
    anthropic.intercepts = nil
    #expect(!caddyfile(services: [anthropic]).contains("own_sign_in"))    // at our own address a program asked for the key
    let line = #"{"ts":"2026-12-28T20:00:00.000+0000","status":200,"duration":1,"service":"anthropic","method":"POST","path":"/v1/messages","intercepted":true,"own_sign_in":true}"#
    let event = try #require(Event(line: line[...]))
    #expect(event.caught && event.ownSignIn)
    var refused = event; refused.status = 401
    #expect(Refusal(refused, title: "Anthropic", own: false)?.whatToDo == "Sign in again in Claude Code.")
}
