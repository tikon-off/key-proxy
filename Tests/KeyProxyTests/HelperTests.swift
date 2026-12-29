import Foundation
import Testing
@testable import Helper
import Shared

private func folder() throws -> String {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("kp-\(UUID().uuidString)").path
    for name in ["private", "on", "log"] {
        try FileManager.default.createDirectory(atPath: "\(dir)/\(name)", withIntermediateDirectories: true)
    }
    return dir
}

@Test func oldKeysAndServicesSurvive() throws {
    let dir = try folder(), store = Store(dir: dir)
    try "sk-ant-old-0000".write(toFile: "\(dir)/private/key", atomically: true, encoding: .utf8)
    try "sk-ant-new-1111".write(toFile: "\(dir)/private/anthropic.key", atomically: true, encoding: .utf8)
    try "ghp_abcdefgh2222".write(toFile: "\(dir)/private/github.key", atomically: true, encoding: .utf8)
    try "github|https://api.github.com|Authorization: Bearer|/user /rate_limit\nempty|https://e.example|X-Key|all\n"
        .write(toFile: "\(dir)/services", atomically: true, encoding: .utf8)
    try store.takeOverOldFiles()
    let services = try store.services()
    #expect(services.map(\.id) == ["anthropic", "github", "empty"])
    #expect(services.map(\.last4) == ["1111", "2222", nil])      // the older Claude key did not come back
    #expect(services[1].paths == ["/user", "/rate_limit"])       // an added service keeps its own limits
    #expect(try String(contentsOfFile: store.onFile("github"), encoding: .utf8) == String(forever))
    #expect(try String(contentsOfFile: store.onFile("empty"), encoding: .utf8) == "0")
}

@Test(arguments: [
    "anthropic|https://evil.example|X-Api-Key|all",               // a known service must keep its address
    "github|https://api.github.com|Authorization: Bearer|/user?x", // and its line is checked like any other
    "own|https://api.example.com/path|X-Key|all",
    "own|https://api.example.com|X-Key: a b|all",
    "own|https://api.example.com|X-Key| ",                         // no paths must not come to mean all of them
    "Own|https://api.example.com|X-Key|all",
    "own|https://a.example|X-Key|all\nown|https://b.example|X-Key|all",
    "github|https://api.github.com|X-Key|all\ngithub|https://api.github.com|X-Key|all",
])
func aBadOldLineStopsTheTakeover(lines: String) throws {
    let dir = try folder(), store = Store(dir: dir)
    try "sk-ant-old-0000".write(toFile: "\(dir)/private/key", atomically: true, encoding: .utf8)
    try "good|https://API.example.com|X-Key|all\n\(lines)\n".write(toFile: "\(dir)/services", atomically: true, encoding: .utf8)
    #expect(throws: Failure.self) { try store.takeOverOldFiles() }
    #expect(!FileManager.default.fileExists(atPath: store.servicesFile))
    #expect(!FileManager.default.fileExists(atPath: store.keyFile("anthropic")))    // nothing was changed
}

@Test func aLinkInPlaceOfAFileIsNotFollowed() throws {
    let dir = try folder(), store = Store(dir: dir), victim = "\(dir)/victim"
    try "safe".write(toFile: victim, atomically: true, encoding: .utf8)
    try FileManager.default.createSymbolicLink(atPath: store.keyFile("brave"), withDestinationPath: victim)
    try FileManager.default.createSymbolicLink(atPath: store.keyFile("brave") + ".new", withDestinationPath: victim)
    try store.setKey("new-key", for: "brave")
    #expect(try String(contentsOfFile: victim, encoding: .utf8) == "safe")
    #expect(try String(contentsOfFile: store.keyFile("brave"), encoding: .utf8) == "new-key")
}

/// A name we use only now may already belong to a service of the owner, in the script's list or in our own.
@Test func anOwnServiceKeepsANameWeUseNow() throws {
    let dir = try folder(), store = Store(dir: dir)
    try "gemini|https://gemini.example|X-Key|all\nexa|https://api.exa.ai|X-Api-Key|/search\n".write(toFile: "\(dir)/services", atomically: true, encoding: .utf8)
    try "own-key-1234567".write(toFile: "\(dir)/private/gemini.key", atomically: true, encoding: .utf8)
    try store.takeOverOldFiles()
    let services = try store.services()
    #expect(services.map(\.host) == ["gemini.example", "api.exa.ai"] && services.map { $0.ours?.id } == [nil, "exa"])
    #expect(caddyfile(services: services).contains("reverse_proxy https://gemini.example {"))
    #expect(!caddyfile(services: services).contains("generativelanguage"))
}

@Test func theListOfTheFirstVersionIsRead() throws {
    let old = #"[{"added":0,"header":"X-Api-Key","host":"api.anthropic.com","id":"anthropic","last4":"x7Qa","paths":["/v1/messages"],"title":"Anthropic"}]"#
    let service = try JSONDecoder().decode([Service].self, from: Data(old.utf8))[0]
    #expect(service.sort == .model && service.isReady && !service.isLocal && service.paths == ["/v1/messages"])
}

@Test func theWindowNamesTheWholeAddress() {
    let groq = Service.model(id: "groq", title: "Groq", host: "api.groq.com", base: "/openai/v1")
    #expect(question(for: .add(groq, key: "gsk_0000000Ab12", .untilOff), among: [])
        == "Add “Groq” and switch it on until switched off.\nKey ••••\u{a0}Ab12 will be sent to api.groq.com/openai/v1.")
    var ollama = known("ollama")!; ollama.added = Date()
    #expect(question(for: .add(ollama, key: "", .hour), among: [])
        == "Add “Ollama” and switch it on for 1 hour.\nRequests will go to 127.0.0.1:11434, without a key.")
}

/// The owner may correct what we know about a company, and add its second key; the helper checks it all like an own service.
@Test func aKnownCompanyMayBeCorrected() throws {
    let changes = Changes(Store(dir: try folder())), key = "sk-0000000Ab12"
    func added(_ title: String, vendor: String?, host: String = "api.openai.com", base: String = "/v1", paths: [String] = []) throws -> Service {
        var service = Service.model(id: Rules.address(from: title), title: title, host: host, base: base)
        service.vendor = vendor; service.paths = paths; service.kind = .other
        guard case let .add(result, _, _) = try changes.checked(.add(service, key: key, .untilOff), [known("openai")!]) else { throw Failure("") }
        return result
    }
    let second = try added("OpenAI work", vendor: "openai")
    #expect(second.id == "openai-work" && second.ours?.id == "openai" && second.paths == known("openai")!.paths && second.sort == .model)
    #expect(question(for: .add(second, key: key, .untilOff), among: [])
        == "Add “OpenAI work” and switch it on until switched off.\nKey ••••\u{a0}Ab12 will be sent to api.openai.com.")
    let away = try added("OpenAI work", vendor: "openai", host: "api.example.com", paths: ["/v1/files"])
    #expect(question(for: .add(away, key: key, .untilOff), among: []) == """
        Not the usual address of OpenAI: the key will be sent to api.example.com/v1.
        Add “OpenAI work” and switch it on until switched off.
        Key ••••\u{a0}Ab12 will be sent to api.example.com/v1. More is open than usual.
        """)
    #expect(throws: Failure.self) { try added("OpenAI", vendor: "openai") }                             // taken
    #expect(throws: Failure.self) { try added("DeepSeek", vendor: nil, host: "api.example.com") }        // the name of a known one
    #expect(throws: Failure.self) { try added("DeepSeek", vendor: "openai") }
    #expect(throws: Failure.self) { try added("Mine", vendor: "nobody") }
    for host in ["http://api.example.com", "localhost"] { #expect(throws: Failure.self) { try added("Mine", vendor: "openai", host: host) } }
}

@Test func theWindowNamesTheChange() {
    let s = Service(id: "firecrawl", title: "Firecrawl", host: "api.firecrawl.dev", last4: "9dRt")
    #expect(question(for: .switchOn(id: "firecrawl", .quarter), among: [s])
        == "Switch on “Firecrawl” for 15 minutes.\nKey ••••\u{a0}9dRt will be sent to api.firecrawl.dev. Everything the key allows is open.")
    #expect(question(for: .replace(id: "firecrawl", key: "fc-000000Ab12"), among: [s]).contains("Was ••••\u{a0}9dRt, will be ••••\u{a0}Ab12"))
    var local = known("lm-studio")!; local.last4 = "0012"    // more than its key goes
    #expect(question(for: .delete(id: "lm-studio"), among: [local])
        == "Delete “LM Studio” and its key ••••\u{a0}0012.\nAgents lose access to it through Key Proxy at once.")
}

/// The real Caddy with the real configuration, on another port. Run with KP_CADDY=<path of caddy>.
@Test(.enabled(if: ProcessInfo.processInfo.environment["KP_CADDY"] != nil))
func caddyKeepsTheRules() async throws {
    let dir = try folder(), store = Store(dir: dir), address = "127.0.0.1:18093"
    // Nothing listens there: 502 means the request was let through.
    let own = Service(id: "own", title: "Own", host: "127.0.0.1:1", last4: "3333")
    let brave = Service(id: "brave", title: "Brave", host: "127.0.0.1:1", header: "X-Subscription-Token",
                        paths: ["/res/v1/web/search"], last4: "4444")
    var ollama = known("ollama")!; ollama.host = "127.0.0.1:1"; ollama.added = Date()
    try store.setEnd(forever, for: "ollama")
    for id in ["own", "brave"] { try store.setKey("SECRET-\(id)", for: id); try store.setEnd(0, for: id) }
    let config = "\(dir)/Caddyfile"
    try caddyfile(services: [own, brave, ollama], dir: dir, address: address).write(toFile: config, atomically: true, encoding: .utf8)
    let caddy = Process()
    caddy.executableURL = URL(fileURLWithPath: ProcessInfo.processInfo.environment["KP_CADDY"]!)
    caddy.arguments = ["run", "--config", config]
    caddy.standardError = FileHandle.nullDevice
    try caddy.run()
    defer { caddy.terminate() }
    func get(_ path: String, _ headers: [String: String] = [:]) async throws -> (Int, String) {
        var request = URLRequest(url: URL(string: "http://\(address)\(path)")!)
        headers.forEach { request.setValue($1, forHTTPHeaderField: $0) }
        let (data, response) = try await URLSession.shared.data(for: request)
        return ((response as! HTTPURLResponse).statusCode, String(decoding: data, as: UTF8.self))
    }
    for _ in 0..<50 { if (try? await get("/")) != nil { break }; try await Task.sleep(for: .milliseconds(100)) }

    #expect(try await get("/").1.contains(#""own":true,"brave":true,"ollama":true,"anthropic":false,"openai":false"#))
    #expect(try await get("/ollama/api/tags").1.contains(#""type":"local_not_running","message":"key-proxy: the program with the local model does not answer at 127.0.0.1:1.""#))
    #expect(try await get("/ollama/api/pull").1.contains("path_not_allowed"))
    #expect(try await get("/own/x").1.contains("switched_off"))
    #expect(try await get("/openai/v1/models").1.contains("no_key"))
    #expect(try await get("/nobody/x").1.contains("unknown_service"))
    try store.setEnd(Int(Date().timeIntervalSince1970) + 2, for: "own")
    let answer = try await get("/own/x?token=QUERY")
    #expect(answer.0 == 502 && answer.1.contains(#""type":"unreachable""#))
    try await Task.sleep(for: .seconds(2.1))
    #expect(try await get("/own/x").1.contains("switched_off"))          // it ran out by itself
    try store.setEnd(forever, for: "brave")
    #expect(try await get("/brave/res/v1/web/search").0 == 502)
    for path in ["/brave/res/v1/web/Search", "/brave/res/v1/web/search/", "/brave/res/v1/web/%73earch/..%2fx", "/brave"] {
        #expect(try await get(path).1.contains("path_not_allowed"), "\(path)")
    }
    #expect(try await get("/own/x", ["Origin": "https://web.example"]).1.contains("caller_not_allowed"))
    // A date as the helper writes it: Caddy compares the same number, to the end of the day and no further.
    let calendar = Calendar.ofThisMac(), today = Day(Date(), in: calendar)
    let yesterday = Day(calendar.date(byAdding: .day, value: -1, to: Date())!, in: calendar)
    for term in [Term.until(today), .week, .month] {
        try store.setEnd(term.end(from: Date(), calendar: calendar), for: "own")
        #expect(try await get("/own/x").0 == 502, "\(term)")
    }
    try store.setEnd(Term.until(yesterday).end(from: Date(), calendar: calendar), for: "own")
    #expect(try await get("/own/x").1.contains("switched_off"))
    unlink(store.onFile("own"))
    #expect(try await get("/own/x").1.contains("switched_off"))          // no file: off
    let log = try String(contentsOfFile: "\(dir)/\(Place.log)", encoding: .utf8)
    #expect(log.contains(#""method":"GET""#) && !log.contains("QUERY") && !log.contains("SECRET"))
}

@Test func onlyAnAnswerThatNeedsAGoodKeyAcceptsIt() {
    #expect(verdict(200, vendor: "openai", local: false) == .accepted)
    #expect(verdict(401, vendor: "openai", local: false) == .refused && verdict(400, vendor: "gemini", local: false) == .refused)
    #expect(verdict(429, vendor: "openai", local: false) == .unknown)       // busy
    #expect(verdict(404, vendor: "tavily", local: false) == .unknown && verdict(410, vendor: "tavily", local: false) == .unknown)    // moved
    #expect(verdict(404, vendor: "anthropic", local: false) == .accepted)   // a retired model
    #expect(verdict(400, vendor: "exa", local: false) == .accepted && verdict(402, vendor: "deepseek", local: false) == .accepted)
    #expect(verdict(500, vendor: "openai", local: false) == .unknown && verdict(0, vendor: "openai", local: false) == .unknown)
    #expect(verdict(404, vendor: "", local: true) == .noFreeRequest)
}

@Test func aPathMayContainTheRevisionMarker() {
    let own = Service(id: "mine", title: "Mine", host: "api.example.com", paths: ["/REVISION/v1"])
    let text = caddyfile(services: [own])
    #expect(text.contains("/mine/REVISION/v1") && !text.contains(#""revision":"REVISION""#))
}
