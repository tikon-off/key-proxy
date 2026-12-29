import CoreGraphics
import Foundation
import Testing
@testable import Shared
@testable import UI

@Test func ownServicesGetALatinAddress() {
    #expect(Rules.address(from: "Weather in Paris") == "weather-in-paris")
    func problem(_ title: String, host: String = "api.weather.example", header: String = "X-Key", paths: [String] = []) -> String? {
        Rules.problem(with: Service(id: Rules.address(from: title), title: title, host: host, header: header, paths: paths),
                      among: [Service(id: "weather", title: "Weather", host: "a.example")])
    }
    #expect(problem("Map") == nil)
    #expect(problem("weather")?.contains("/weather is taken") == true)
    #expect(problem("OpenAI")?.contains("/openai is taken") == true)
    for bad in ["", "Map\nSwitch on", "Map “x”", "v1", "123", String(repeating: "k", count: 31), "Карта", "Mаp", "Café"] { #expect(problem(bad) != nil, "\(bad)") }
    for bad in ["a", "http://a.example", "a.example/x", "a.example:99999", "a.example {", "аpi.example"] { #expect(problem("Map", host: bad) != nil, "\(bad)") }
    #expect(problem("Map", header: "X-Key\nHost") != nil && problem("Map", paths: ["/a b"]) != nil)
    for (text, host, base) in [(" https://API.weather.example/ ", "api.weather.example", ""), ("https://openrouter.ai/api/v1", "openrouter.ai", "/api/v1"),
                               ("https://a.example/v1/chat/completions", "a.example", "/v1")] {
        #expect(Rules.address(pasted: text) == (host, base))
    }
}

@Test func aKeyForAnotherServiceIsStopped() {
    #expect(Rules.problem(withKey: "fc-1234567890", for: "firecrawl") == nil)
    #expect(Rules.problem(withKey: "sk-ant-1234567890", for: "openai") != nil)
    #expect(Rules.problem(withKey: "1234567890", for: "tavily") != nil)
    #expect(Rules.problem(withKey: "with space", for: "brave") != nil)
    #expect(Rules.last4(of: "short") == "")
}

@Test func historySaysWhoRefusedAndWhy() throws {
    let line = #"{"level":"info","ts":"2026-12-26T14:20:05.123+0100","msg":"handled request","duration":2.41,"status":STATUS,"method":"POST","path":"/firecrawl/v2/scrape","service":"firecrawl"REST}"#
    func event(_ status: String, _ rest: String = "") -> Event? {
        Event(line: Substring(line.replacingOccurrences(of: "STATUS", with: status).replacingOccurrences(of: "REST", with: rest)))
    }
    let done = try #require(event("200"))
    #expect(done.action(.search) == "Page read" && !done.isRefusal && done.seconds == 2.41)
    let limit = try #require(event("402").flatMap { Refusal($0, title: "Firecrawl", own: false) })
    #expect(limit.who == "Refused by Firecrawl" && limit.why == "Out of credit.")
    let off = try #require(event("403", #","refused":"switched_off""#).flatMap { Refusal($0, title: "Firecrawl", own: false) })
    #expect(off.who == "Refused by Key Proxy" && off.why == "Firecrawl is switched off." && off.offersToOpen)
    #expect(Refusal(try #require(event("401")), title: "Weather", own: true)?.whatToDo.contains("how to send the key") == true)
    #expect(Event(line: #"{"level":"info","ts":"2026-12-26T14:20:05.123+0100","msg":"started"}"#) == nil)
}

@Test @MainActor func theMarkGoesAwayWhenSeenOrMended() {
    let model = Model(dir: "/nowhere", helper: nil)
    model.services = [known("brave")!]
    model.seen = Date(timeIntervalSince1970: 0)
    model.history = [Event(time: Date(), service: "brave", path: "/brave/x", status: 429)]
    #expect(model.unseen != nil && model.isMarked("brave"))
    model.history.insert(Event(time: Date(), service: "brave", path: "/brave/x"), at: 0)
    #expect(!model.isMarked("brave"))
    model.seen = Date().addingTimeInterval(1)
    #expect(model.unseen == nil)
}

@Test func aModelOpensOnlyWhatAModelNeeds() {
    let groq = Service.model(id: "groq", title: "Groq", host: "api.groq.com", base: "/openai/v1")
    #expect(groq.paths.contains("/openai/v1/chat/completions") && groq.paths.contains("/openai/v1/messages") && groq.claude == "/openai")
    #expect(Rules.problem(with: groq, among: []) == nil)
    for base in ["/a/../b", "/a b", "/{file.x}", "v1", "/v1?x=1"] {
        #expect(Rules.problem(with: .model(id: "groq", title: "Groq", host: "api.groq.com", base: base), among: []) != nil, "\(base)")
    }
    #expect(Service.model(id: "x", title: "X", host: "x.example", base: "/anthropic").paths.contains("/anthropic/v1/messages"))
}

@Test func aLocalModelStaysOnThisMac() {
    func problem(_ host: String) -> String? { Rules.problem(with: .model(id: "own", title: "Own", host: host, base: "/v1", kind: .local), among: []) }
    #expect(problem("127.0.0.1:8080") == nil)
    for bad in ["127.0.0.1:8091", "127.0.0.1:0", "127.0.0.1:70000", "127.0.0.1", "127.0.0.1:08091", "192.168.1.2:8080", "example.com:80", "127.0.0.1:80 "] { #expect(problem(bad) != nil, "\(bad)") }
    for service in catalog { #expect(Rules.problem(withTargetOf: service) == nil && !(service.sort == .model && service.paths.isEmpty), "\(service.id)") }
}

@Test func theKindNamesTheRequest() {
    func action(_ path: String, _ kind: Kind) -> String { Event(time: Date(), service: "x", method: "POST", path: "/x" + path).action(kind) }
    #expect(action("/openai/v1/chat/completions", .model) == "Model request" && action("/api/tags", .local) == "Model list")
    #expect(action("/anything", .search) == "Search" && action("/v1/messages", .other) == "POST /v1/messages")
}

@Test func theFormFillsInWhatIsKnown() {
    for service in catalog {
        let draft = Draft(kind: service.sort, choice: service.id)
        #expect(draft.service.id == service.id && draft.service.host == service.host && draft.service.header == service.header, "\(service.id)")
        #expect(draft.service.paths == service.paths && !draft.service.isElsewhere && !draft.service.opensMore, "\(service.id)")
        #expect(Rules.problem(with: draft.service, among: []) == nil, "\(service.id)")
    }
    var draft = Draft(choice: "openai")
    draft.address(typed: "https://api.example.com/openai/v1")
    #expect(draft.service.isElsewhere && !draft.service.opensMore && draft.service.paths.contains("/openai/v1/chat/completions"))    // the paths follow
    draft.paths += " /openai/v1/files"
    draft.address(typed: "api.example.com/v2")
    #expect(draft.service.opensMore && draft.paths.hasSuffix("/openai/v1/files"))    // the owner's own do not
    draft.usual()
    #expect(!draft.service.isElsewhere && !draft.service.opensMore && draft.address == "api.openai.com/v1")
    draft.paths = ""
    #expect(draft.service.opensMore)
    var ollama = Draft(kind: .local, choice: "ollama")
    ollama.address(typed: "example.com:80"); #expect(ollama.address == "127.0.0.1:11434")
    ollama.address(typed: "127.0.0.1:8080"); #expect(ollama.service.host == "127.0.0.1:8080")
}

/// Two recordings from the Mac of the owner, where a click on the icon did not close the window.
@Test func aClickClosesTheWindowTheOwnerSees() {
    func window(_ number: Int, _ x: Double, _ y: Double, _ w: Double, _ h: Double, pid: Int? = nil, alpha: Double = 1, layer: Int = 0) -> [String: Any] {
        [kCGWindowNumber as String: number, kCGWindowOwnerPID as String: pid ?? number, kCGWindowAlpha as String: alpha, kCGWindowLayer as String: layer,
         kCGWindowBounds as String: CGRect(x: x, y: y, width: w, height: h).dictionaryRepresentation]
    }
    func closes(_ all: [[String: Any]], _ sinceKeyboard: TimeInterval = 60) -> Bool { clickCloses(1, in: all, sinceKeyboard: sinceKeyboard) }
    let ours = window(1, 835, 231, 890, 608), iTerm = window(2, 2560, -251, 1920, 1050), electron = window(3, 0, 30, 2560, 1410)
    #expect(closes([iTerm, ours, electron]))      // in front, but on the other display
    #expect(!closes([iTerm, electron, ours]))
    let monitor = window(4, 560, 310, 1302, 640)
    #expect(closes([monitor, ours], 0.05))        // the click itself has raised it over ours
    #expect(!closes([monitor, ours]))             // it was there before
    #expect(closes([window(5, 900, 300, 300, 200, pid: 1), window(6, 0, 0, 2560, 1440, alpha: 0), window(7, 0, 0, 2560, 1440, layer: 101), ours]))
    #expect(!closes([iTerm, electron]))           // not on the screen at all
}

@Test func aRenamedEntryIsStillKnown() {
    let old = Service(id: "kimi-api-kitay", title: "Kimi API Китай", host: "api.moonshot.cn", kind: .model, base: "/v1", claude: "/anthropic")
    var added = old; added.vendor = "kimi-api-kitay"
    #expect(old.ours?.id == "kimi-api-china" && added.ours?.id == "kimi-api-china" && !added.isElsewhere)
    #expect(known("kimi-code-kitay")?.id == "kimi-code-china" && known("kimi-api-china")?.id == "kimi-api-china")
}

@Test func theRowSaysHowLongAKeyStaysOn() {
    let now = Date(timeIntervalSince1970: 1_798_000_000)
    func text(_ seconds: Int) -> String { Words.stays(until: 1_798_000_000 + seconds, now: now).text }
    #expect(text(30) == "1 min left" && text(42 * 60) == "42 min left" && text(3600) == "1 h left" && text(5 * 3600) == "5 h left")
    #expect(text(2 * 86400 - 3600) == "47 h left" && text(2 * 86400) == "2 days left" && text(6 * 86400 - 600) == "6 days left")
    #expect(text(14 * 86400) == "14 days left" && text(15 * 86400).hasPrefix("Until ") && Words.stays(until: forever, now: now).text == "Until switched off")
    #expect(Words.stays(until: 1_798_000_060, now: now).limited && !Words.stays(until: forever, now: now).limited)
}

@Test @MainActor func theListSaysWhenTheLastRequestCame() {
    let model = Model(dir: "/nowhere", helper: nil)
    model.now = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 14, minute: 30))!
    func event(_ ago: Double, _ status: Int = 200) -> Event { Event(time: model.now.addingTimeInterval(-ago), service: "brave", path: "/brave/x", status: status) }
    func last() -> (text: String, refused: Bool) { model.lastRequest { $0.service == "brave" } }
    #expect(last() == ("Not yet", false))
    model.history = [event(86400)]
    #expect(last() == ("Dec 25", false))
    model.history.insert(event(60, 429), at: 0)
    #expect(last() == ("Refused 14:29", true))
    var own = event(30); own.ownSignIn = true    // not our key: the refusal before it stands
    model.history.insert(own, at: 0)
    #expect(last() == ("Refused 14:29", true))
}

/// A folder as the window reads it.
private func written(_ services: [Service], _ agents: [Agent] = [], log: [String] = []) throws -> String {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("kp-\(UUID().uuidString)").path
    try FileManager.default.createDirectory(atPath: "\(dir)/log", withIntermediateDirectories: true)
    try JSONEncoder().encode(services).write(to: URL(fileURLWithPath: "\(dir)/\(Place.services)"))
    try JSONEncoder().encode(agents).write(to: URL(fileURLWithPath: "\(dir)/\(Place.agents)"))
    try log.joined(separator: "\n").write(toFile: "\(dir)/\(Place.log)", atomically: true, encoding: .utf8)
    return dir
}
private func line(_ service: String, _ status: Int) -> String {
    #"{"ts":"2026-12-26T14:20:05.123+0000","status":\#(status),"service":"\#(service)","path":"/\#(service)/x"}"#
}

@Test @MainActor func theWindowOpensTheKeyThatRefused() throws {
    let model = Model(dir: try written([known("brave")!, known("tavily")!], log: [line("tavily", 429), line("brave", 200)]), helper: nil)
    model.seen = Date(timeIntervalSince1970: 0)
    model.page = .about; model.sheet = .add(Draft())
    model.opened()
    #expect(model.page == .keys && model.expandedKey == "tavily" && model.sheet == nil)
    model.page = .about; model.expandedKey = nil
    model.opened()    // seen now: the window stays where it was
    #expect(model.page == .about && model.expandedKey == nil)
}

@Test @MainActor func whatIsDeletedIsNeitherOpenNorUnderASheet() throws {
    let services = [known("brave")!, known("tavily")!], agents = [Agent(word: "kea", program: "x"), Agent(word: "tui", program: "x")]
    let dir = try written(services, agents), model = Model(dir: dir, helper: nil)
    model.refresh()
    model.expandedKey = "brave"; model.expandedProgram = "kea"
    let about: [Model.Sheet] = [.replace("brave"), .delete("brave"), .renameAgent("kea"), .deleteAgent("kea"), .programReady("kea")]
    for sheet in about { model.sheet = sheet; model.refresh(); #expect(model.sheet == sheet) }
    try JSONEncoder().encode([services[1]]).write(to: URL(fileURLWithPath: "\(dir)/\(Place.services)"))
    try JSONEncoder().encode([agents[1]]).write(to: URL(fileURLWithPath: "\(dir)/\(Place.agents)"))
    model.busy = true; model.sheet = about[0]; model.refresh()    // its own change still runs
    #expect(model.sheet == about[0] && model.expandedKey == nil && model.expandedProgram == nil)
    model.busy = false
    for sheet in about { model.sheet = sheet; model.refresh(); #expect(model.sheet == nil, "\(sheet)") }
}

@Test @MainActor func aCutHistoryDoesNotSayThereWasNoRequest() throws {
    let short = try written([], log: [line("tavily", 200)])
    #expect(!readHistory(dir: short).cut)
    let long = try written([], log: Array(repeating: line("tavily", 200), count: 501))
    #expect(readHistory(dir: long).cut && readHistory(dir: long).events.count == 500)
    let model = Model(dir: long, helper: nil)
    model.refresh()
    #expect(model.lastRequest { $0.service == "brave" }.text == "—")
    for name in ["key-proxy-1.log", "key-proxy-2.log"] { try "".write(toFile: "\(short)/log/\(name)", atomically: true, encoding: .utf8) }
    #expect(readHistory(dir: short).cut)    // only one of the older parts is read
}

@Test @MainActor func aProgramsRowSaysHowManyKeysItCanUse() {
    func keyed(_ id: String) -> Service { var service = known(id)!; service.last4 = "1111"; return service }
    let agent = Agent(word: "kea", program: "x", closed: ["brave", "exa"]), two = [keyed("brave"), keyed("tavily")]
    #expect(AgentsPage.count(agent, two) == "1 of 2 keys" && AgentsPage.count(agent, [keyed("tavily"), keyed("github")]) == "All 2 keys")
    #expect(AgentsPage.count(agent, [keyed("brave")]) == "0 of 1 key" && AgentsPage.count(agent, []) == "No keys yet")
}

@Test @MainActor func aWordTheHelperDidNotTakeIsAnError() {
    let asked = AgentChange.add(program: "x", word: "weka", closed: ["brave"])
    #expect(Model.lost(asked, Answer(word: "weka")) == nil && Model.lost(asked, Answer(word: "kea")) != nil && Model.lost(asked, Answer()) != nil)
    #expect(Model.lost(.add(program: "x"), Answer(word: "kea")) == nil && Model.lost(.delete("kea"), Answer()) == nil)
}
