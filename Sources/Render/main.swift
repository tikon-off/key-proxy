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

@MainActor func sample() -> Model {
    let model = Model(dir: "/nowhere", helper: nil)
    model.now = now
    model.version = (try? String(contentsOfFile: "package/version", encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
    model.services = [("anthropic", "x7Qa"), ("tavily", "m2Lp"), ("firecrawl", "9dRt"), ("github", "Kw41")].map { id, last in
        var s = known(id)!; s.last4 = last; s.added = now; return s
    }
    let end = Int(at(15, 14).timeIntervalSince1970)
    model.spans = ["anthropic": .init(start: now, end: forever), "tavily": .init(start: now, end: forever),
                   "firecrawl": .init(start: at(14, 14), end: end), "github": .init(start: now, end: 0)]
    model.history = [
        Event(time: at(14, 31), service: "anthropic", method: "POST", path: "/v1/messages", seconds: 1.9),
        Event(time: at(14, 28), service: "tavily", method: "POST", path: "/tavily/search", seconds: 0.8),
        Event(time: at(14, 20), service: "firecrawl", method: "POST", path: "/firecrawl/v2/scrape", status: 402),
        Event(time: at(14, 18), service: "firecrawl", method: "POST", path: "/firecrawl/v2/scrape", seconds: 2.4),
        Event(time: at(14, 16), service: "firecrawl", method: "POST", path: "/firecrawl/v2/scrape", seconds: 2.1),
        Event(time: at(14, 11), service: "github", path: "/github/repos/a/b/issues", status: 403, refused: "switched_off"),
        Event(time: at(13, 58), service: "anthropic", method: "POST", path: "/v1/messages", status: 404),
        Event(time: at(13, 57), service: "tavily", method: "POST", path: "/tavily/search", seconds: 1.1),
    ].enumerated().map { var e = $1; e.id = $0; return e }
    model.page = .service("firecrawl")
    return model
}

@MainActor func draw(_ name: String, _ change: (Model) -> Void = { _ in }) {
    for (suffix, look) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
        let model = sample()
        change(model)
        let window = makeWindow(model)
        window.appearance = NSAppearance(named: look)
        window.setContentSize(NSSize(width: 890, height: 608))
        window.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        save(window.contentView!.superview!, "\(folder)/\(name)-\(suffix).png")
    }
}
draw("1-service-with-refusal")
draw("1b-service-off") { $0.page = .service("github") }
draw("1c-service-own") { m in
    m.services.append(Service(id: "weather", title: "Weather", host: "api.weather.example", last4: "t5Yu", added: now))
    m.spans["weather"] = .init(start: now, end: forever)
    m.history.insert({ var e = Event(time: at(14, 30), service: "weather", path: "/weather/v1/forecast", status: 401); e.id = 99; return e }(), at: 0)
    m.page = .service("weather")
}
let dots = String(repeating: "0", count: 19)
/// The sheet with something typed over what the choice has filled in.
@MainActor func add(_ name: String, _ kind: Kind = .model, _ choice: String? = nil, key: String = "", _ type: (inout Draft) -> Void = { _ in }, _ change: (Model) -> Void = { _ in }) {
    var draft = Draft(kind: kind, choice: choice, key: key)
    type(&draft)
    draw(name) { change($0); $0.sheet = .add(draft) }
}
add("2-add")
add("2a-add-first", .model, nil, { _ in }) { $0.services = []; $0.page = .service("") }
add("2b-add-openai", .model, "openai", key: dots)
add("2c-add-already-there", .model, "anthropic")
add("2d-add-second-key", .model, "anthropic", key: dots) { $0.name = "Anthropic work" }
add("2e-add-other-address", .model, "openai", key: dots) { $0.address(typed: "api.example.com/v1") }
add("2f-add-more-open", .search, "exa", key: dots) { $0.paths += " /answer" }
add("2g-add-kimi-code", .model, "kimi-code-china", key: dots)
add("2h-add-opencode-go", .model, "opencode-go", key: dots)
add("2i-add-other-model", .model, "")
add("2j-add-other-model-filled", .model, "", key: dots) { $0.name = "Groq"; $0.address(typed: "https://api.groq.com/openai/v1") }
add("3a-add-ollama", .local, "ollama")
add("3b-add-lm-studio", .local, "lm-studio")
add("3c-add-other-local", .local, "") { $0.name = "My model"; $0.address(typed: "127.0.0.1:8080") }
add("3d-add-other-search", .search, "")
add("3e-add-github", .other, "github", key: dots, { _ in }) { $0.services.removeLast() }
add("3f-add-own-service", .other, "", key: dots) { $0.name = "Weather"; $0.address(typed: "api.weather.example") }
add("3g-add-failed", .other, "", key: dots, { $0.name = "Weather"; $0.address(typed: "api.weather.example") }) {
    $0.error = "Could not check the key: Weather did not answer. Nothing changed."
}
@MainActor func withLocal(_ m: Model, _ id: String, last4: String? = nil) {
    var s = known(id)!; s.last4 = last4; s.added = now
    m.services.append(s); m.spans[id] = .init(start: now, end: forever); m.page = .service(id)
}
draw("4a-ollama") { m in
    withLocal(m, "ollama")
    m.history.insert({ var e = Event(time: at(14, 30), service: "ollama", method: "POST", path: "/ollama/api/chat", status: 502, refused: "local_not_running"); e.id = 98; return e }(), at: 0)
}
draw("4b-lm-studio-with-key") { withLocal($0, "lm-studio", last4: "Tq83") }
draw("4c-lm-studio-replace") { withLocal($0, "lm-studio", last4: "Tq83"); $0.sheet = .replace("lm-studio") }
draw("4d-opencode-go") { withLocal($0, "opencode-go", last4: "Gg47") }
draw("5-delete") { $0.sheet = .delete("firecrawl") }
draw("5b-delete-lm-studio") { withLocal($0, "lm-studio", last4: "Tq83"); $0.sheet = .delete("lm-studio") }
draw("6-replace") { $0.sheet = .replace("firecrawl") }
draw("6b-replaced") { $0.sheet = .note(title: "Key saved", text: "Firecrawl accepted the new key. The old key •••• 9dRt still works at the service: delete it there.") }
draw("7-history") { $0.page = .history }
draw("11-interception") { m in
    m.services[0].intercepts = true; m.services[1].intercepts = true
    m.trusted = [m.services[1].host]
    m.health = Health(running: true, catching: true, dns: true)
    m.page = .interception
}
draw("8-empty") { $0.services = []; $0.page = .service("") }
draw("9-not-running") { $0.health = Health(running: false); $0.stopped = at(14, 31) }
draw("9b-port-taken") { $0.health = Health(running: false, reason: "Its port is taken by the program “python3”: quit it.") }
draw("1d-service-caught") { m in
    var s = known("deepseek")!; s.last4 = "Zz11"; s.added = now; s.intercepts = true
    m.services.append(s); m.spans["deepseek"] = .init(start: at(14, 14), end: Int(at(15, 14).timeIntervalSince1970)); m.page = .service("deepseek")
    for n in 0..<3 { var e = Event(time: at(14, 30 - n), service: "deepseek", path: "/chat/completions", status: 402, caught: true); e.id = 200 + n; m.history.insert(e, at: 0) }
}
draw("7b-history-caught") { m in m.history[0].caught = true; m.history[1].caught = true; m.page = .history }
@MainActor func withAgents(_ m: Model) {
    m.agents = [Agent(word: "kea", program: "Claude Code", closed: ["github"]), Agent(word: "tui", program: "Codex"),
                Agent(word: "weka", program: "opencode", closed: ["anthropic"]), Agent(word: "ruru", program: "Cursor")]
    m.page = .agents
}
draw("12-agents", withAgents)
draw("12b-agents-none") { $0.page = .agents }
draw("12c-agent-add") { withAgents($0); $0.sheet = .addAgent }
draw("12d-agent-rename") { withAgents($0); $0.sheet = .renameAgent("kea") }
draw("12e-agent-delete") { withAgents($0); $0.sheet = .deleteAgent("kea") }
draw("7c-history-agents") { m in
    for n in m.history.indices { m.history[n].agent = ["kea", "tui", "unnamed", "piwakawaka"][n % 4] }
    m.history[0].caught = true; m.history[2].caught = true; m.history[3].caught = true; m.history[3].ownSignIn = true
    m.history[5].refused = "closed_for_agent"; m.page = .history
}
for (suffix, look) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
    let icons = HStack(spacing: 24) { ForEach([false, true], id: \.self) { Image(nsImage: menuIcon(marked: $0)).foregroundStyle(Color.ink) } }.padding(14)
    let view = NSHostingView(rootView: icons.background(Color.side))
    view.appearance = NSAppearance(named: look)
    view.setFrameSize(view.fittingSize)
    save(view, "\(folder)/10-menu-icon-\(suffix).png")
}
