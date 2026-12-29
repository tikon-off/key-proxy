import AppKit
import Shared
import SwiftUI
@testable import UI

// Draws every screen into image files. No window is ever shown. Usage: Render <folder> | Render icon <file.png>
_ = NSApplication.shared
NSApp.setActivationPolicy(.prohibited)

@MainActor func save(_ view: NSView, _ path: String) {
    view.layoutSubtreeIfNeeded()
    let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
    view.cacheDisplay(in: view.bounds, to: bitmap)
    try! bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}

if CommandLine.arguments[1] == "icon" {
    let renderer = ImageRenderer(content: AppIcon())
    try! NSBitmapImageRep(cgImage: renderer.cgImage!).representation(using: .png, properties: [:])!
        .write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
    exit(0)
}

let folder = CommandLine.arguments[1]
let zone = Calendar.current
let now = zone.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 14, minute: 32))!
func at(_ h: Int, _ m: Int) -> Date { zone.date(bySettingHour: h, minute: m, second: 0, of: now)! }

/// The owner's own set of services, with made-up keys and requests.
@MainActor func sample() -> Model {
    let model = Model(dir: "/nowhere", helper: nil)
    model.now = now
    model.version = (try? String(contentsOfFile: "package/version", encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
    func listed(_ id: String, _ last: String) -> Service { var s = known(id)!; s.last4 = last; s.added = now; return s }
    var omlx = local(id: "omlx", title: "omlx", port: 8000)
    omlx.last4 = ""; omlx.added = now
    model.services = [listed("brave", "Br4v"), listed("anthropic", "x7Qa"), listed("tavily", "m2Lp"), listed("firecrawl", "9dRt"), omlx, listed("opencode-go", "Gg47")]
    let seconds = Int(now.timeIntervalSince1970)
    model.spans = ["brave": .init(start: now, end: 0), "anthropic": .init(start: now, end: forever),
                   "tavily": .init(start: now, end: seconds + 6 * 86400 - 600), "firecrawl": .init(start: at(14, 14), end: seconds + 42 * 60),
                   "omlx": .init(start: now, end: seconds + 20 * 86400), "opencode-go": .init(start: now, end: forever)]
    func event(_ time: Date, _ service: String, _ path: String, _ agent: String, status: Int = 200, refused: String? = nil) -> Event {
        var e = Event(time: time, service: service, method: "POST", path: path, status: status, seconds: 1.4, refused: refused)
        e.agent = agent
        return e
    }
    model.history = [
        event(at(14, 31), "firecrawl", "/firecrawl/v2/scrape", "karoro"),
        event(at(14, 30), "anthropic", "/v1/messages", "karoro"),
        event(at(14, 28), "firecrawl", "/firecrawl/v2/scrape", "tui"),
        event(at(14, 20), "firecrawl", "/firecrawl/v2/scrape", "karoro", status: 402),
        event(at(14, 12), "tavily", "/tavily/search", "tui"),
        event(at(14, 11), "brave", "/brave/res/v1/web/search", "unnamed", status: 403, refused: "switched_off"),
        event(at(14, 2), "opencode-go", "/opencode-go/inference/go/openai/v1/chat/completions", "kea", status: 429),
        event(at(13, 5), "omlx", "/omlx/v1/chat/completions", "unnamed"),
    ]
    // The rest of the day, to the numbers of the mockups.
    let paths = ["anthropic": "/v1/messages", "omlx": "/omlx/v1/chat/completions", "tavily": "/tavily/search",
                 "firecrawl": "/firecrawl/v2/scrape", "opencode-go": "/opencode-go/inference/go/openai/v1/chat/completions"]
    var rest = [("karoro", "anthropic", 63), ("karoro", "firecrawl", 9), ("karoro", "tavily", 9), ("kea", "omlx", 20), ("kea", "anthropic", 15),
                ("kea", "opencode-go", 7), ("tui", "tavily", 7), ("tui", "firecrawl", 2), ("unnamed", "firecrawl", 2)]
    var time = at(13, 58)
    while !rest.isEmpty {
        for index in rest.indices {
            model.history.append(event(time, rest[index].1, paths[rest[index].1]!, rest[index].0))
            time -= 190; rest[index].2 -= 1
        }
        rest.removeAll { $0.2 == 0 }
    }
    model.history = model.history.sorted { $0.time > $1.time }.enumerated().map { var e = $1; e.id = 1000 - $0; return e }
    model.agents = [Agent(word: "karoro", program: "Claude Code"), Agent(word: "kea", program: "opencode", closed: ["brave", "tavily"]),
                    Agent(word: "tui", program: "Codex", closed: ["brave", "anthropic", "omlx", "opencode-go"])]
    return model
}

@MainActor func draw(_ name: String, _ change: (Model) -> Void = { _ in }) {
    for (suffix, look) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
        let model = sample()
        change(model)
        let window = makeWindow(model)
        window.appearance = NSAppearance(named: look)
        window.setContentSize(NSSize(width: 890, height: 680))
        window.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.25))
        save(window.contentView!.superview!, "\(folder)/\(name)-\(suffix).png")
    }
}
/// A key added to the sample, open in the list.
@MainActor func withKey(_ m: Model, _ service: Service, last4: String? = nil) {
    var s = service; s.last4 = last4; s.added = now
    m.services.append(s); m.spans[s.id] = .init(start: now, end: forever); m.expandedKey = s.id
}
@MainActor func manyKeys(_ m: Model) {
    for id in ["openai", "deepseek", "mistral", "github"] { var s = known(id)!; s.last4 = "Zz11"; s.added = now; m.services.append(s); m.spans[id] = .init(start: now, end: forever) }
}
@MainActor func longNames(_ m: Model) {
    let long = Service(id: "wwwwwwwwwwwwwwwwwwwwwwwwwwwwww", title: "WWWWWWWWWWWWWWWWWWWWWWWWWWWWWW", host: "a-very-long-name-of-service.of-some-company.example.com:8443",
                       last4: "Yy88", added: now, kind: .search)
    m.services.insert(long, at: 0); m.spans[long.id] = .init(start: now, end: forever)
    m.history.insert({ var e = Event(time: at(14, 31).addingTimeInterval(-3 * 86400), service: long.id, path: "/x", status: 401); e.id = 90; return e }(), at: 0)
    m.agents.insert(Agent(word: String(repeating: "w", count: 32), program: String(repeating: "W", count: 30)), at: 0)
}

draw("Keys")
draw("KeysDate") { $0.sheet = .until("tavily", Day(2027, 1, 15)) }
draw("KeysDate-last-row") { $0.sheet = .until("opencode-go", Day(2026, 12, 31)) }
draw("KeyOpen") { $0.expandedKey = "firecrawl" }
draw("KeyOpen-refused") { $0.expandedKey = "brave" }
draw("KeyOpen-two-addresses-caught") { m in
    withKey(m, known("deepseek")!, last4: "Zz11")
    m.services[m.services.count - 1].intercepts = true
    for n in (0..<3).reversed() { var e = Event(time: at(14, 30 - n), service: "deepseek", path: "/chat/completions", status: 402, caught: true); e.id = 200 + n; m.history.insert(e, at: 0) }
}
draw("KeyOpen-local") { $0.expandedKey = "omlx" }
draw("KeyOpen-local-no-key") { withKey($0, known("lm-studio")!) }
draw("KeyOpen-ollama") { withKey($0, known("ollama")!) }
draw("KeyOpen-no-key") { withKey($0, known("exa")!) }
draw("KeyOpen-error") { $0.expandedKey = "brave"; $0.error = "The password was not accepted. Nothing changed." }
draw("Keys-many") { manyKeys($0) }
draw("Keys-many-last-open") { manyKeys($0); $0.expandedKey = "github" }
draw("Keys-long-names") { longNames($0) }
draw("Keys-history-cut") { $0.logStart = at(9, 0).addingTimeInterval(-9 * 86400); $0.history.removeAll { ["omlx", "brave"].contains($0.service) }; $0.expandedKey = "omlx" }
draw("Empty") { $0.services = []; $0.history = []; $0.agents = [] }
draw("Stopped") { $0.health = Health(running: false); $0.stopped = at(14, 31) }
draw("Stopped-reason") { $0.health = Health(running: false, reason: "Its port is taken by the program “python3”: quit it."); $0.stopped = at(14, 31) }
draw("Stopped-unsure") { $0.health = Health(running: false, unsure: true) }
draw("Stopped-empty") { $0.health = Health(running: false); $0.services = [] }
draw("Stopped-programs") { $0.health = Health(running: false); $0.page = .programs; $0.expandedProgram = "karoro" }
draw("Stopped-about") { $0.health = Health(running: false, unsure: true); $0.page = .about }
let dots = String(repeating: "0", count: 19)
/// The sheet with something typed over what the choice has filled in.
@MainActor func add(_ name: String, _ kind: Kind = .model, _ choice: String? = nil, key: String = "", _ type: (inout Draft) -> Void = { _ in }, _ change: (Model) -> Void = { _ in }) {
    var draft = Draft(kind: kind, choice: choice, key: key)
    type(&draft)
    draw(name) { change($0); $0.sheet = .add(draft) }
}
add("2-add")
add("2a-add-first", .model, nil, { _ in }) { $0.services = [] }
add("2b-add-openai", .model, "openai", key: dots)
add("2c-add-already-there", .model, "anthropic")
add("2d-add-second-key", .model, "anthropic", key: dots) { $0.name = "Anthropic work" }
add("2e-add-other-address", .model, "openai", key: dots) { $0.address(typed: "api.example.com/v1") }
add("2f-add-more-open", .search, "exa", key: dots) { $0.paths += " /answer" }
add("2g-add-kimi-code", .model, "kimi-code-china", key: dots)
add("2h-add-opencode-go", .model, "opencode-go", key: dots)
add("2i-add-other-model", .model, "")
add("2j-add-other-model-filled", .model, "", key: dots) { $0.name = "Groq"; $0.address(typed: "https://api.groq.com/openai/v1") }
add("2k-add-until-date", .model, "openai", key: dots) { $0.term = .until(Day(2027, 1, 15)) }
add("2l-add-calendar", .model, "openai", key: dots) { $0.picking = true }
add("3a-add-ollama", .local, "ollama")
add("3b-add-lm-studio", .local, "lm-studio")
add("3c-add-other-local", .local, "") { $0.name = "My model"; $0.address(typed: "127.0.0.1:8080") }
add("3d-add-other-search", .search, "")
add("3e-add-github", .other, "github", key: dots)
add("3f-add-own-service", .other, "", key: dots) { $0.name = "Weather"; $0.address(typed: "api.weather.example") }
add("3g-add-failed", .other, "", key: dots, { $0.name = "Weather"; $0.address(typed: "api.weather.example") }) {
    $0.error = "Could not check the key: Weather did not answer. Nothing changed."
}
draw("Replace") { $0.expandedKey = "firecrawl"; $0.sheet = .replace("firecrawl") }
draw("Replace-local") { $0.expandedKey = "omlx"; $0.sheet = .replace("omlx") }
draw("Replaced") { $0.sheet = .note(title: "Key saved", text: "Firecrawl accepted the new key. The old key •••• 9dRt still works at the service: delete it there.") }
draw("Delete") { $0.expandedKey = "firecrawl"; $0.sheet = .delete("firecrawl") }
draw("Delete-local") { $0.expandedKey = "omlx"; $0.sheet = .delete("omlx") }
/// One request on each of `days` before today.
@MainActor func earlier(_ m: Model, _ days: [Int], _ change: (inout Event) -> Void = { _ in }) {
    for day in days {
        var e = Event(time: at(11, 5).addingTimeInterval(Double(-86400 * day)), service: "tavily", path: "/tavily/search", status: 200)
        e.id = -day; e.agent = "tui"; change(&e); m.history.append(e)
    }
}
draw("History") { $0.page = .history }
draw("HistoryOne") { $0.page = .history; $0.pickedProgram = "karoro" }
draw("History-both") { $0.page = .history; $0.pickedProgram = "karoro"; $0.pickedKey = "firecrawl" }
draw("History-refused") { $0.page = .history; $0.onlyRefusals = true }
draw("History-nothing-chosen-has") { $0.page = .history; $0.pickedProgram = "kea"; $0.pickedKey = "brave" }
draw("History-caught-and-closed") { m in m.history[0].caught = true; m.history[1].caught = true; m.history[1].ownSignIn = true; m.history[2].refused = "closed_for_agent"; m.page = .history }
draw("History-week") { earlier($0, [1, 2, 6]); $0.history.removeFirst(132); $0.period = .week; $0.page = .history }
draw("History-since") { m in
    m.period = .month; m.logStart = at(9, 0).addingTimeInterval(-9 * 86400); m.page = .history
}
draw("History-since-today") { $0.logStart = at(10, 12); $0.page = .history }
draw("History-old-events") { m in
    for index in m.history.indices where index % 3 == 0 { m.history[index].agent = nil }
    m.page = .history
}
draw("History-old-events-picked") { m in
    for index in m.history.indices where index % 3 == 0 { m.history[index].agent = nil }
    m.pickedProgram = ""; m.page = .history
}
draw("History-gone") { m in
    for (index, id) in ["weather", "exa", nil].enumerated() {
        var e = Event(time: at(14, 32), service: id, path: "/x", status: 404, refused: id == nil ? "unknown_service" : id == "exa" ? "no_key" : nil)
        e.id = 2000 + index; e.agent = index == 0 ? "weka" : "unnamed"; m.history.insert(e, at: 0)
    }
    m.page = .history
}
draw("History-gone-picked") { m in
    var e = Event(time: at(14, 32), service: "weather", path: "/weather/x"); e.id = 2000; e.agent = "karoro"; m.history.insert(e, at: 0)
    m.pickedKey = "weather"; m.page = .history
}
draw("History-many") { m in
    manyKeys(m)
    for (index, id) in ["openai", "deepseek", "mistral", "github"].enumerated() {
        var e = Event(time: at(14, 32), service: id, path: "/x"); e.id = 2000 + index; e.agent = ["weka", "tui", "moa", "ruru"][index]; m.history.insert(e, at: 0)
    }
    m.page = .history
}
draw("History-many-last-chosen") { m in
    manyKeys(m)
    for (index, id) in ["openai", "deepseek", "mistral", "github"].enumerated() {
        var e = Event(time: at(14, 32), service: id, path: "/x"); e.id = 2000 + index; e.agent = "weka"; m.history.insert(e, at: 0)
    }
    m.pickedKey = "github"; m.page = .history
}
draw("History-long-names") { longNames($0); $0.period = .week; $0.pickedKey = String(repeating: "w", count: 30); $0.page = .history }
draw("History-none") { $0.history = []; $0.page = .history }
draw("History-damaged") { $0.logDamaged = 3; $0.page = .history }
draw("History-reading") { $0.history = []; $0.logPending = true; $0.page = .history }
draw("History-unreadable") { $0.history = []; $0.logUnreadable = true; $0.page = .history }
draw("Stopped-history") { $0.health = Health(running: false); $0.stopped = at(14, 31); $0.page = .history }
draw("Interception") { m in
    m.services[0].intercepts = true; m.services[1].intercepts = true
    m.health = Health(running: true, catching: true, dns: true)
    m.page = .interception
}
draw("Interception-trusted-and-trouble") { m in
    m.services[1].intercepts = true; m.trusted = [m.services[1].host]
    m.health = Health(running: true, catching: false, portTaken: "python3", takenPort: 443, dns: false)
    m.error = "Could not stop catching it. Try again."
    m.page = .interception
}
draw("Programs") { $0.page = .programs; $0.expandedProgram = "karoro" }
draw("Programs-closed") { $0.page = .programs }
draw("Programs-codex") { $0.page = .programs; $0.expandedProgram = "tui" }
draw("Programs-opencode") { $0.page = .programs; $0.expandedProgram = "kea" }
draw("Programs-none") { $0.page = .programs; $0.agents = [] }
draw("Programs-many-keys") { manyKeys($0); $0.page = .programs; $0.expandedProgram = "karoro" }
draw("Programs-long-names") { longNames($0); $0.page = .programs }
draw("ProgramAdd") { $0.page = .programs; $0.expandedProgram = "karoro"; $0.sheet = .addAgent("weka") }
draw("ProgramAdd-many-keys") { manyKeys($0); $0.page = .programs; $0.sheet = .addAgent("weka") }
draw("ProgramAdd-error") { $0.page = .programs; $0.sheet = .addAgent("kea"); $0.error = "Another program has this word." }
for (name, program) in [("", "Claude Code"), ("-codex", "Codex"), ("-opencode", "opencode"), ("-cursor", "Cursor")] {
    draw("ProgramReady\(name)") { $0.page = .programs; $0.expandedProgram = "karoro"; $0.agents.append(Agent(word: "weka", program: program)); $0.sheet = .programReady("weka") }
}
draw("Program-rename") { $0.page = .programs; $0.sheet = .renameAgent("kea") }
draw("Program-delete") { $0.page = .programs; $0.sheet = .deleteAgent("kea") }
draw("About") { $0.page = .about }
for (suffix, look) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
    let icons = HStack(spacing: 24) { ForEach([false, true], id: \.self) { Image(nsImage: menuIcon(marked: $0)).foregroundStyle(Color.ink) } }.padding(14)
    let view = NSHostingView(rootView: icons.background(Color.card))
    view.appearance = NSAppearance(named: look)
    view.setFrameSize(view.fittingSize)
    save(view, "\(folder)/10-menu-icon-\(suffix).png")
}
