import Foundation
import Testing
@testable import Helper
import Shared
@testable import UI

private func folder() throws -> String {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("kp-\(UUID().uuidString)").path
    for name in ["private", "on", "log"] {
        try FileManager.default.createDirectory(atPath: "\(dir)/\(name)", withIntermediateDirectories: true)
    }
    return dir
}

private func keyed(_ id: String) -> Service { var service = known(id)!; service.last4 = "1111"; return service }

@Test func onlyAPlainWordIsAccepted() {
    for good in ["kea", "tui", "kea-2", "claude-01", String(repeating: "k", count: 32), "a1"] + birds { #expect(Rules.isWord(good), "\(good)") }
    for bad in ["", "k", String(repeating: "k", count: 33), "none", "unnamed", "sk-ant-oat01-x", "sk-x", "Kea", "kea\"", "kea\n", "kea ", "ke a",
                "{", "{vars.local}", "kea|tui", "kea)", "kea$", "`", "kea.tui", "kea_tui", "k\u{435}a", "kéa"] {
        #expect(!Rules.isWord(bad), "\(bad)")
    }
    let others = [Agent(word: "tui", program: "Codex")]
    #expect(Rules.problem(withWord: "kea", among: others) == nil && Rules.problem(withWord: "tui", among: others) == "Another program has this word.")
    #expect(Set(birds).count == 50 && birds.count == 50)
    for program in programs + ["My tool (v2)", "x"] { #expect(Rules.problem(withProgram: program) == nil, "\(program)") }
    for bad in ["", " ", "a\nb", " a", "a ", "Prográm", String(repeating: "p", count: 31)] { #expect(Rules.problem(withProgram: bad) != nil, "\(bad)") }
}

@Test func aNewWordIsNeverOneThatIsUsed() {
    var agents: [Agent] = []
    for _ in 0..<150 { agents.append(Agent(word: Rules.newWord(among: agents), program: "x")) }
    let words = agents.map(\.word)
    #expect(Set(words).count == 150 && words.allSatisfy(Rules.isWord))
    #expect(Set(words[0..<50]) == Set(birds))
    #expect(Set(words[50..<100]) == Set(birds.map { "\($0)-2" }) && Set(words[100...]) == Set(birds.map { "\($0)-3" }))
    agents.removeAll { $0.word == "moa" }
    #expect(Rules.newWord(among: agents) == "moa")    // free again
}

@Test func theHelperChecksEveryChangeOfAgents() throws {
    let changes = Changes(Store(dir: try folder())), services = [keyed("tavily")]
    let (added, word) = try changes.changed([], .add(program: "Claude Code"), services)
    let kea = try #require(word)
    #expect(added == [Agent(word: kea, program: "Claude Code")] && birds.contains(kea))
    let (renamed, new) = try changes.changed(added, .rename(kea, to: "claude-01"), services)
    #expect(new == "claude-01" && renamed.map(\.word) == ["claude-01"])
    #expect(try changes.changed(renamed, .rename("claude-01", to: "claude-01"), services).0 == renamed)    // its own word is not taken
    let shut = try changes.changed(renamed, .allow("claude-01", service: "tavily", false), services).0
    #expect(shut[0].closed == ["tavily"])
    #expect(try changes.changed(shut, .allow("claude-01", service: "tavily", false), services).0 == shut)
    #expect(try changes.changed(shut, .allow("claude-01", service: "tavily", true), services).0 == renamed)
    #expect(try changes.changed(shut, .delete("claude-01"), services).0.isEmpty)
    let two = renamed + [Agent(word: "tui", program: "Codex")]
    for bad: AgentChange in [.add(program: ""), .add(program: "a\nb"), .rename("tui", to: "claude-01"), .rename("tui", to: "a\"b"),
                             .rename("moa", to: "ruru"), .delete("moa"), .allow("moa", service: "tavily", false),
                             .allow("tui", service: "brave", false), .allow("tui", service: "a\"b", false)] {
        #expect(throws: Failure.self, "\(bad)") { try changes.changed(two, bad, services) }
    }
    let full = (0..<200).map { Agent(word: "a-\($0)", program: "x") }
    #expect(throws: Failure.self) { try changes.changed(full, .add(program: "x"), services) }
}

@Test func aProgramIsAddedWithItsWordAndWhatIsClosedToIt() throws {
    let changes = Changes(Store(dir: try folder())), services = [keyed("tavily"), keyed("brave")]
    let others = [Agent(word: "kea", program: "Codex")]
    let (added, word) = try changes.changed(others, .add(program: "x", word: "weka", closed: ["brave", "brave"]), services)
    #expect(word == "weka" && added == others + [Agent(word: "weka", program: "x", closed: ["brave"])])
    let (picked, bird) = try changes.changed(others, .add(program: "x", closed: ["tavily"]), services)
    let new = try #require(bird)
    #expect(picked.last?.closed == ["tavily"] && new != "kea" && birds.contains(new))
    for bad in ["kea", "none", "unnamed", "sk-x", "", "K", "a b", "a\"b", "{vars.x}"] {
        #expect(throws: Failure.self, "\(bad)") { try changes.changed(others, .add(program: "x", word: bad), services) }
    }
    #expect(throws: Failure.self) { try changes.changed(others, .add(program: "x", word: "weka", closed: ["brave", "exa"]), services) }
    let sent = try JSONDecoder().decode(AgentChange.self, from: JSONEncoder().encode(AgentChange.add(program: "x", word: "weka", closed: ["brave"])))
    #expect(try changes.changed(others, sent, services).0 == added.map { $0.word == "weka" ? Agent(word: "weka", program: "x", closed: ["brave"]) : $0 })
}

@Test func aRequestWithoutWordOrClosuresStillReads() throws {
    let changes = Changes(Store(dir: try folder())), services = [keyed("tavily"), keyed("brave")]
    for old in [#"{"add":{"program":"x"}}"#, #"{"add":{"program":"x","word":null,"closed":null}}"#] {
        let asked = try JSONDecoder().decode(AgentChange.self, from: Data(old.utf8))
        guard case .add("x", nil, nil) = asked else { Issue.record("\(old)"); continue }
        #expect(try changes.changed([], asked, services).0.map(\.closed) == [[]])
    }
    #expect(throws: Failure.self) { try changes.changed([], .add(program: "x", closed: ["brave", "brave", "brave"]), services) }
}

@Test func theListOfAgentsIsKeptAndADeletedServiceLeavesIt() throws {
    let store = Store(dir: try folder()), changes = Changes(store)
    #expect(store.agents().isEmpty)
    try store.save([Agent(word: "kea", program: "Codex", closed: ["tavily", "brave"]), Agent(word: "tui", program: "x", closed: ["tavily"])])
    #expect(try FileManager.default.attributesOfItem(atPath: store.agentsFile)[.posixPermissions] as? Int == 0o644)
    try changes.forgetClosed("tavily")
    #expect(store.agents().map(\.closed) == [["brave"], []])
    try "{".write(toFile: store.agentsFile, atomically: true, encoding: .utf8)
    #expect(store.agents().isEmpty)    // damaged counts as none: it must not stop other changes
}

@Test func theConfigurationNamesAgentsAndClosesServices() throws {
    var anthropic = keyed("anthropic"); anthropic.intercepts = true
    let services = [anthropic, keyed("tavily")]
    let agents = [Agent(word: "kea", program: "Codex", closed: ["tavily", "brave"]), Agent(word: "tui", program: "x"),
                  Agent(word: "a\"} respond", program: "x", closed: ["anthropic"])]    // as if somebody else wrote the list
    let text = caddyfile(services: services, agents: agents, dir: "/Library/KeyProxy")
    for line in ["(who) {", "header_regexp kp_bearer Authorization ^(?i:bearer|token)\\s+(kea|tui)$", "header_regexp kp_key X-Api-Key ^(kea|tui)$",
                 "header_regexp kp_token X-Subscription-Token ^(kea|tui)$", "log_append <agent {vars.kp_agent}"] {
        #expect(text.contains(line), "\(line)")
    }
    #expect(!text.contains("respond\n") && !text.contains("a\"}"))
    #expect(text.components(separatedBy: "\timport who\n").count == 4)    // our address, the caught host, its plain http
    #expect(text.contains("@tavily_closed vars {vars.kp_agent} kea\n") && !text.contains("@anthropic_closed"))
    #expect(!text.contains("@brave_closed"))    // not added: closed to nobody
    let tavily = try #require(text.components(separatedBy: "handle @tavily {").dropFirst().first)
    #expect(tavily.range(of: "closed_for_agent")!.lowerBound < tavily.range(of: "tavily.key")!.lowerBound)
    #expect(tavily.range(of: "closed_for_agent")!.lowerBound < tavily.range(of: "switched_off")!.lowerBound)
    #expect(!text.contains("log_append <agent {http") && !text.contains("log_append <agent {header"))
    let none = caddyfile(services: services)
    #expect(none.contains("vars kp_agent unnamed") && !none.contains("header_regexp kp_") && !none.contains("closed_for_agent"))
}

@Test func historyNamesTheAgent() throws {
    let line = #"{"ts":"2026-12-28T20:00:00.000+0000","status":403,"service":"tavily","method":"POST","path":"/search","refused":"closed_for_agent","agent":"kea"}"#
    let event = try #require(Event(line: line[...]))
    #expect(event.agent == "kea" && event.mark == "kea")
    let refusal = try #require(Refusal(event, title: "Tavily", own: false))
    #expect(refusal.why == "Tavily is closed for kea." && refusal.whatToDo == "Open it on the Programs page if the agent needs it." && !refusal.offersToOpen)
    var caught = event; caught.caught = true
    #expect(caught.mark == "kea, caught")
    caught.ownSignIn = true; caught.agent = "unnamed"
    #expect(caught.mark == "unnamed, caught, own sign-in")
    let old = try #require(Event(line: #"{"ts":"2026-12-28T20:00:00.000+0000","status":200,"service":"tavily","path":"/search"}"#))
    #expect(old.agent == nil && old.mark == nil)
}

/// The real Caddy, with a stand-in for the service on this Mac that writes down what reaches it.
@Test(.enabled(if: ProcessInfo.processInfo.environment["KP_CADDY"] != nil))
func caddyTellsAgentsApart() async throws {
    let dir = try folder(), store = Store(dir: dir), address = "127.0.0.1:18095", config = "\(dir)/Caddyfile"
    // The stand-in is a second site of the same Caddy: it answers with the headers it was given.
    let mine = Service(id: "mine", title: "Mine", host: "127.0.0.1:18096", paths: [], last4: "3333", kind: .local)
    let other = Service(id: "other", title: "Other", host: "127.0.0.1:18096", last4: "3333", kind: .local)
    try store.setKey("SECRET-mine", for: "mine"); try store.setEnd(forever, for: "mine")
    try store.setKey("SECRET-other", for: "other"); try store.setEnd(forever, for: "other")
    let agents = [Agent(word: "kea", program: "x"), Agent(word: "tui", program: "x", closed: ["mine"]), Agent(word: "moa", program: "x", closed: ["mine"])]
    try (caddyfile(services: [mine, other], agents: agents, dir: dir, address: address)
        + "http://:18096 {\n\tbind 127.0.0.1\n\trespond \"got {header.Authorization}|{header.X-Api-Key}\"\n}\n")
        .write(toFile: config, atomically: true, encoding: .utf8)
    let caddy = Process()
    caddy.executableURL = URL(fileURLWithPath: ProcessInfo.processInfo.environment["KP_CADDY"]!)
    caddy.arguments = ["run", "--config", config]
    caddy.standardError = FileHandle.nullDevice
    try caddy.run()
    defer { caddy.terminate() }
    func get(_ path: String, _ headers: [String] = []) -> String {
        runAll(["/usr/bin/curl", "-q", "-s", "--noproxy", "*", "--max-time", "5", "-w", " %{http_code}", "http://\(address)\(path)"]
            + headers.flatMap { ["-H", $0] }).text
    }
    for _ in 0..<50 { if get("/").hasSuffix(" 200") { break }; try await Task.sleep(for: .milliseconds(100)) }

    let through = "got Bearer SECRET-mine| 200"
    let cases: [(headers: [String], agent: String)] = [
        (["Authorization: Bearer kea"], "kea"), (["Authorization: bEaReR kea"], "kea"), (["Authorization: token kea"], "kea"), (["X-Api-Key: kea"], "kea"),
        (["X-Subscription-Token: kea"], "kea"), (["Authorization: Bearer kea", "X-Api-Key: tui"], "kea"),
        ([], "unnamed"), (["Authorization: Bearer none"], "unnamed"), (["Authorization: Bearer KEA"], "unnamed"),
        (["Authorization: Bearer kea2"], "unnamed"), (["Authorization: Bearer xkea"], "unnamed"), (["Authorization: kea"], "unnamed"),
        (["X-Api-Key: sk-real-SOMEBODYS"], "unnamed"),
    ]
    for (headers, _) in cases { #expect(get("/mine/x", headers) == through, "\(headers)") }
    let shut = get("/mine/x", ["Authorization: Bearer tui"])
    #expect(shut == #"{"error":{"from":"key-proxy","type":"closed_for_agent","message":"key-proxy: mine is closed for tui.","what_to_do":"Open it for tui on the Programs page of the Key Proxy app."}} 403"#)
    #expect(get("/mine/x", ["X-Api-Key: moa"]).contains("mine is closed for moa."))
    #expect(get("/other/x", ["Authorization: Bearer tui"]) == "got Bearer SECRET-other| 200")    // only the closed one
    #expect(get("/nobody/x", ["X-Api-Key: kea"]).contains("unknown_service"))

    let log = try String(contentsOfFile: "\(dir)/\(Place.log)", encoding: .utf8)
    let events = log.split(separator: "\n").compactMap(Event.init(line:))
    #expect(events.prefix(cases.count).map(\.agent) == cases.map { Optional($0.agent) })
    #expect(events.dropFirst(cases.count).map(\.agent) == ["tui", "moa", "tui", "kea"])
    #expect(events.contains { $0.agent == "tui" && $0.refused == "closed_for_agent" })
    for value in ["SECRET", "SOMEBODYS", "Bearer", "bEaReR", "KEA", "xkea", "kea2", "headers"] { #expect(!log.contains(value), "\(value)") }
}
