import AppKit
import Observation
import Shared

@MainActor @Observable
public final class Model {
    public struct Span: Equatable { public var start: Date, end: Int }
    public enum Page: Equatable { case service(String), history, interception, agents }
    public enum Sheet: Equatable { case add(Draft), replace(String), delete(String), note(title: String, text: String), addAgent, renameAgent(String), deleteAgent(String) }

    public var services: [Service] = []
    public var agents: [Agent] = []
    public var spans: [String: Span] = [:]
    public var history: [Event] = []
    public var health = Health(running: true)
    public var stopped: Date?            // seen by us, so it can be missing
    public var now = Date()
    public var page: Page = .service("")     // no such service: the page for an empty list
    public var sheet: Sheet?
    public var onlyRefusals = false
    public var busy = false
    public var byKeyboard = false        // the owner last moved with Tab or an arrow, not with the mouse: only then frames are drawn
    public var error: String?
    public var trusted: Set<String> = []    // caught hosts whose certificate macOS accepts
    var leftovers: [Trust.Leftover] = []    // trusted certificates of ours that no host uses
    public var seen = Date()             // refusals up to here have been shown
    public var version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String    // none outside the app

    private let helper: HelperClient?
    private let dir: String
    private var logStamp: [Date?] = []

    public init(dir: String = Place.dir, helper: HelperClient? = HelperClient()) {
        self.dir = dir; self.helper = helper
        seen = UserDefaults.standard.object(forKey: "seen") as? Date ?? Date()
    }

    // MARK: what is shown

    public func isOn(_ id: String) -> Bool { health.running && (spans[id]?.end ?? 0) > Int(now.timeIntervalSince1970) }
    private func service(_ id: String?) -> Service? { services.first { $0.id == id } }
    public func action(_ event: Event) -> String { event.action((service(event.service) ?? event.service.flatMap(known))?.sort ?? .other) }
    public func title(_ id: String?) -> String { services.first { $0.id == id }?.title ?? id.flatMap(known)?.title ?? id ?? "—" }

    /// Minutes left, rounded up; nil when there is no limit.
    public func minutesLeft(_ id: String) -> Int? {
        guard let end = spans[id]?.end, end < forever else { return nil }
        return max(0, Int((Double(end) - now.timeIntervalSince1970) / 60 + 0.999))
    }
    public func partLeft(_ id: String) -> Double {
        guard let span = spans[id] else { return 0 }
        let whole = Double(span.end) - span.start.timeIntervalSince1970
        return whole > 0 ? min(1, max(0, (Double(span.end) - now.timeIntervalSince1970) / whole)) : 0
    }

    /// A service carries the mark while its latest request with our key is a refusal: a subscription's own sign-in is not ours.
    public func isMarked(_ id: String) -> Bool { history.first { $0.service == id && !$0.ownSignIn }?.isRefusal ?? false }
    /// The icon carries it until the window is opened.
    public var unseen: Event? {
        history.first { event in event.isRefusal && !event.ownSignIn && event.time > seen && services.contains { $0.id == event.service } }
    }
    public func refusal(_ event: Event) -> Refusal? {
        let service = service(event.service)
        return Refusal(event, title: title(event.service), own: event.service != nil && (service ?? event.service.flatMap(known))?.ours == nil, local: service?.isLocal ?? false)
    }

    // MARK: reading

    public func refresh() {
        now = Date()
        let files = FileManager.default
        if let data = files.contents(atPath: "\(dir)/\(Place.services)"),
           let read = try? JSONDecoder().decode([Service].self, from: data), read != services { services = read }
        // As the helper reads it: missing or damaged is none, or the window would show closed what is open.
        let listed = files.contents(atPath: "\(dir)/\(Place.agents)").flatMap { try? JSONDecoder().decode([Agent].self, from: $0) } ?? []
        if listed != agents { agents = listed }
        var read: [String: Span] = [:]
        for service in services {
            let path = "\(dir)/\(Place.on)/\(service.id)"
            guard let text = try? String(contentsOfFile: path, encoding: .utf8), let end = Int(text) else { continue }
            let written = (try? files.attributesOfItem(atPath: path))?[.modificationDate] as? Date
            read[service.id] = Span(start: written ?? now, end: end)
        }
        if read != spans { spans = read }
        let stamp = ["log", Place.log].map { (try? files.attributesOfItem(atPath: "\(dir)/\($0)"))?[.modificationDate] as? Date }
        if stamp != logStamp { logStamp = stamp; history = readHistory(dir: dir) }
        if case let .service(id) = page, !services.contains(where: { $0.id == id }) { selectFirst() }
        if page == .interception && helper != nil { readTrust() }    // pictures of the window set their own
    }

    private func readTrust() {
        let hosts = services.caught.map(\.host), now = Set(hosts.filter { Trust.isTrusted($0, dir: dir) })
        if now != trusted { trusted = now }
        let left = Trust.leftovers(caught: hosts, dir: dir)
        if left.map(\.id) != leftovers.map(\.id) { leftovers = left }
    }

    public func checkHealth() async {
        guard let helper, !busy else { return }
        show(await helper.health())
    }
    private func show(_ new: Health) {
        if health.running && !new.running && new.unsure != true { stopped = Date() }    // unsure is not a stop
        if new.running { stopped = nil }
        if new != health { health = new }
    }

    /// The window opens on the service that refused.
    public func opened() {
        refresh()
        if let id = unseen?.service { page = .service(id); sheet = nil }
        markSeen()
    }
    public func markSeen() {
        seen = history.first?.time ?? seen
        UserDefaults.standard.set(seen, forKey: "seen")
    }
    public func selectFirst() { page = services.first.map { .service($0.id) } ?? .service("") }

    // MARK: changing

    public func show(_ sheet: Sheet?) { error = nil; self.sheet = sheet }
    public func copy(_ text: String) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string) }

    /// Asks the helper, which asks the owner. True when it is done.
    @discardableResult
    public func make(_ change: Change) async -> Answer? {
        guard let helper, !busy else { return nil }
        let answer = await whileMacOSAsks { await helper.change(change) }
        error = answer.error
        if case .intercept = change { await checkHealth() }
        return answer.error == nil && !answer.cancelled ? answer : nil
    }

    /// A change of agents: no password, see AgentChange. True when it is done.
    @discardableResult
    public func edit(_ change: AgentChange) async -> Bool {
        guard let helper, !busy else { return false }
        busy = true; error = nil
        let answer = await helper.agent(change)
        busy = false
        refresh()
        error = answer.error
        return answer.error == nil
    }

    /// Around anything for which macOS shows its own dialog.
    private func whileMacOSAsks<T: Sendable>(_ work: () async -> T) async -> T {
        busy = true; error = nil
        // Or the window of macOS would open without the keyboard, and the password would be typed into ours.
        let asked = NSApp?.keyWindow.map { $0.sheetParent ?? $0 }
        for window in NSApp?.windows ?? [] { window.makeFirstResponder(nil) }
        NSApp?.yieldActivation(toApplicationWithBundleIdentifier: "com.apple.SecurityAgent")
        let answer = await work()
        asked?.orderFrontRegardless()    // macOS brings back another program, not ours
        NSApp?.activate(ignoringOtherApps: true)
        busy = false
        refresh()
        return answer
    }

    public func trust(_ host: String) async {
        guard !busy else { return }
        let dir = dir    // off the main thread: the call returns only when the owner has answered
        error = await whileMacOSAsks { await Task.detached { Trust.add(host, dir: dir) }.value }
    }

    func remove(_ leftover: Trust.Leftover) async {
        guard !busy else { return }
        let certificate = leftover.id, host = leftover.host
        error = await whileMacOSAsks {
            await Task.detached {
                SecCertificateCreateWithData(nil, certificate as CFData).flatMap { Trust.remove(Trust.Leftover(host: host, certificate: $0)) }
            }.value
        }
    }

    public func stopIntercepting(_ id: String) async {
        guard let helper, !busy else { return }
        // Trust is taken back first, while the certificate is still where it was. If the owner closes macOS's
        // dialog, catching stops all the same, and the page lists the certificate with "Remove".
        var kept: String?
        let dir = dir
        if let host = service(id)?.host, Trust.isSet(host, dir: dir) {
            kept = await whileMacOSAsks { await Task.detached { Trust.take(back: host, dir: dir) }.value }
        }
        busy = true; error = nil
        let done = await helper.stopIntercepting(id)
        busy = false
        refresh()
        error = done ? kept : String(localized: "Could not stop catching it. Try again.")
        await checkHealth()
    }

    public func switchOff(_ id: String) async {
        guard let helper else { return }
        error = await helper.switchOff(id) ? nil : String(localized: "Could not switch it off. Try again.")
        refresh()
    }

    public func restart() async {
        guard let helper, !busy else { return }
        busy = true
        let health = await helper.restart()
        busy = false
        show(health)
    }
}

/// What stands in "Add Key".
public struct Draft: Equatable {
    public var kind: Kind
    public let choice: String?      // a known service; "" is an own one, nil nothing yet
    public var name = "", key = "", header = "", paths = ""
    public private(set) var address = ""
    public var term = Term.untilOff

    /// With everything we know about the choice filled in.
    public init(kind: Kind = .model, choice: String? = nil, key: String = "") {
        self.kind = kind; self.choice = choice; self.key = key
        name = choice.flatMap(known)?.title ?? ""
        usual()
    }

    /// Puts the address, the header and the paths back.
    public mutating func usual() {
        guard let choice else { return }
        let ours = known(choice)
        address = ours.map { $0.host + ($0.isLocal ? "" : $0.base ?? "") } ?? (kind == .local ? "127.0.0.1:" : "")
        header = ours?.header ?? "Authorization: Bearer"
        paths = service.usualPaths.joined(separator: " ")
    }

    /// The paths follow the address until the owner writes his own. On this Mac only the port can be changed.
    public mutating func address(typed: String) {
        if kind == .local && !(typed.hasPrefix("127.0.0.1:") && typed.dropFirst(10).allSatisfy { $0.isASCII && $0.isNumber }) { return }
        let follow = paths == service.usualPaths.joined(separator: " ")
        address = typed
        if follow { paths = service.usualPaths.joined(separator: " ") }
    }

    public var service: Service {
        let title = name.trimmingCharacters(in: .whitespaces), (host, base) = Rules.address(pasted: address)
        var service = Service(id: Rules.address(from: title), title: title, host: host, header: header.trimmingCharacters(in: .whitespaces),
                              paths: paths.split { $0 == " " || $0 == "," || $0.isNewline }.map(String.init), kind: kind, base: kind == .local ? "/v1" : base)
        service.vendor = choice == "" ? nil : choice
        return service
    }
}

/// The clipboard is wiped after a key is saved, but only if nothing else was copied since the paste. It is
/// never read: that would make macOS ask the owner, and its number of changes says enough.
@MainActor
struct Clipboard {
    private var pasted: Int?
    /// A key is pasted, not typed, when several characters come at once.
    mutating func fieldChanged(from old: String, to new: String) {
        if new.count > old.count + 1 { pasted = NSPasteboard.general.changeCount }
    }
    func wipe() {
        if pasted == NSPasteboard.general.changeCount { NSPasteboard.general.clearContents() }
    }
}
