import AppKit
import Observation
import Shared

@MainActor @Observable
public final class Model {
    public struct Span: Equatable { public var start: Date, end: Int }
    public enum Page: Equatable { case keys, history, interception, programs, about }
    public enum Sheet: Equatable { case add(Draft), until(String, Day), replace(String), delete(String), note(title: String, text: String), addAgent(String), programReady(String), renameAgent(String), deleteAgent(String) }

    public var services: [Service] = []
    public var agents: [Agent] = []
    public var spans: [String: Span] = [:]
    public var history: [Event] {
        get { requests.events }
        set { requests = Requests(events: newValue, latest: Latest(newValue)) }
    }
    private var requests = Requests() { didSet { logVersion += 1 } }
    private var logVersion = 0
    private struct Requests { var events: [Event] = [], latest = Latest() }
    @ObservationIgnored private var lastShown: Shown?
    var logStart: Date?                  // the first line of the log that is still kept
    var logDamaged = 0                   // lines of the log that could not be read
    var logUnreadable = false            // what is in `history` is not all of it
    var logPending = false               // the first reading of the log is not over
    public var period = Period.today     // of History, as what follows
    public var pickedKey: String?        // "": requests to nothing that is here
    public var pickedProgram: String?    // "": lines that name no program
    public var health = Health(running: true)
    public var stopped: Date?            // seen by us, so it can be missing
    public var now = Date() { didSet { let day = Calendar.current.startOfDay(for: now); if day != today { today = day } } }
    public private(set) var today = Calendar.current.startOfDay(for: Date())    // for what must not be redrawn each second
    public var page: Page = .keys
    public var expandedKey: String?      // at most one row of a list is open
    public var expandedProgram: String?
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
    let log: LogReader
    private var logStamp: LogReader.Stamp?
    private var reading = false
    @ObservationIgnored weak var window: NSWindow?    // our one window, to bring back after macOS's dialog

    public init(dir: String = Place.dir, helper: HelperClient? = HelperClient()) {
        self.dir = dir; self.helper = helper; log = LogReader(dir: dir)
        seen = UserDefaults.standard.object(forKey: "seen") as? Date ?? Date()
    }

    // MARK: what is shown

    public func isOn(_ id: String) -> Bool { health.running && (spans[id]?.end ?? 0) > Int(now.timeIntervalSince1970) }
    private func service(_ id: String?) -> Service? { services.first { $0.id == id } }
    public func action(_ event: Event) -> String { event.action((service(event.service) ?? event.service.flatMap(known))?.sort ?? .other) }
    public func title(_ id: String?) -> String { services.first { $0.id == id }?.title ?? id.flatMap(known)?.title ?? id ?? "—" }

    /// What stands under "Last request": the time of the latest one, or of a refusal by the rule of the mark.
    func lastRequest(key: String) -> (text: String, refused: Bool) { last(requests.latest.keys[key]) }
    func lastRequest(program: String) -> (text: String, refused: Bool) { last(requests.latest.programs[program]) }
    private func last(_ of: Latest.Of?) -> (text: String, refused: Bool) {
        func when(_ time: Date) -> String { Words.date(time, Calendar.current.isDate(time, inSameDayAs: now) ? "HH:mm" : "MMM d") }
        if let judged = of?.judged, judged.isRefusal { return (String(localized: "Refused \(when(judged.time))"), true) }
        if let last = of?.recent.first { return (when(last.time), false) }
        if logPending { return ("…", false) }
        if logUnreadable { return ("—", false) }
        // Caddy deletes old parts of the log by number and by age: before its first line nothing is known.
        if let logStart { return (String(localized: "Not since \(Words.date(logStart, "MMM d"))"), false) }
        return (String(localized: "Not yet"), false)
    }
    /// The newest three requests of a key.
    func recent(key: String) -> [Event] { requests.latest.keys[key]?.recent ?? [] }

    /// What History shows now.
    func shown() -> Shown {
        let of = Shown.Of(version: logVersion, period: period, today: today, key: pickedKey, program: pickedProgram, refusedOnly: onlyRefusals)
        if let lastShown, lastShown.of == of { return lastShown }
        let shown = Shown(requests.events, of, calendar: .current)
        lastShown = shown
        return shown
    }
    /// Set to be on, whether or not Key Proxy runs now.
    func isSet(_ id: String) -> Bool { (spans[id]?.end ?? 0) > Int(now.timeIntervalSince1970) }

    /// A service carries the mark while its latest request with our key is a refusal: a subscription's own sign-in is not ours.
    public func isMarked(_ id: String) -> Bool { requests.latest.keys[id]?.judged?.isRefusal ?? false }
    /// The icon carries it until the window is opened.
    public var unseen: Event? {
        services.compactMap { requests.latest.keys[$0.id]?.refused }.filter { $0.time > seen }.max { $0.time < $1.time }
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
        readLog()
        if let id = expandedKey, !services.contains(where: { $0.id == id }) { expandedKey = nil }
        if let word = expandedProgram, !agents.contains(where: { $0.word == word }) { expandedProgram = nil }
        // A sheet about what is gone would cover the window and show nothing. While busy, the sheet's own change runs.
        if !busy, let sheet, !stands(sheet) { self.sheet = nil }
        if page == .interception && helper != nil { readTrust() }    // pictures of the window set their own
    }

    /// Only when a file of the log has changed. A little that was appended is read at once; much, as at the start,
    /// is read aside, and the window goes on meanwhile.
    private func readLog() {
        guard !reading else { return }
        let stamp = log.stamp()
        guard stamp != logStamp else { return }
        if log.backlog(stamp) <= 256_000 { return take(log.read(stamp), of: stamp) }
        reading = true
        if logStamp == nil { logPending = true }
        let log = log
        Task {
            let read = await Task.detached { log.read(stamp) }.value
            take(read, of: stamp)
            reading = false
        }
    }

    /// A reading under which the files moved changes nothing: its stamp is not kept, so the next look reads again.
    private func take(_ read: Log, of stamp: LogReader.Stamp) {
        if read.incomplete {
            if logStamp == nil { logPending = true }
            return
        }
        logStamp = stamp; logPending = false
        requests = Requests(events: read.events, latest: read.latest)
        logStart = read.start; logDamaged = read.damaged; logUnreadable = read.unreadable
    }

    private func stands(_ sheet: Sheet) -> Bool {
        switch sheet {
        case let .replace(id), let .delete(id): service(id) != nil
        case let .until(id, _): service(id)?.isReady == true
        case let .programReady(word), let .renameAgent(word), let .deleteAgent(word): agents.contains { $0.word == word }
        case .add, .addAgent, .note: true
        }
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

    /// The window opens on the key that refused.
    public func opened() {
        refresh()
        if let id = unseen?.service { openKey(id); sheet = nil }
        markSeen()
    }
    public func markSeen() {
        seen = history.first?.time ?? seen
        UserDefaults.standard.set(seen, forKey: "seen")
    }
    public func openKey(_ id: String) { page = .keys; expandedKey = id; error = nil }
    /// "All history" of one key or one program: everything that is counted, of that one only.
    func allHistory(key: String? = nil, program: String? = nil) {
        pickedKey = key; pickedProgram = program; period = .month; onlyRefusals = false
        go(.history)
    }
    public func go(_ page: Page) { self.page = page; error = nil; refresh() }

    // MARK: changing

    public func show(_ sheet: Sheet?) { error = nil; self.sheet = sheet }
    public func copy(_ text: String) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string) }

    /// Asks the helper, which asks the owner. True when it is done.
    @discardableResult
    public func make(_ change: Change) async -> Answer? {
        guard let helper, !busy else { return nil }
        let answer = await whileMacOSAsks { await helper.change(change) }
        error = answer.error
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
        error = answer.error ?? Self.lost(change, answer)
        return error == nil
    }

    /// A helper that does not know of a chosen word picks its own and closes nothing: that must not pass for done.
    static func lost(_ change: AgentChange, _ answer: Answer) -> String? {
        guard case let .add(_, word?, _) = change, answer.word != word else { return nil }
        return String(localized: "Key Proxy's helper did not take this word, or what is closed to it. Look at the list of programs.")
    }

    /// Around anything for which macOS shows its own dialog.
    private func whileMacOSAsks<T: Sendable>(_ work: () async -> T) async -> T {
        busy = true; error = nil
        let answer = await asking(work)
        busy = false
        refresh()
        return answer
    }

    /// The part of it that leaves `busy` alone, for two dialogs in a row.
    private func asking<T: Sendable>(_ work: () async -> T) async -> T {
        // Or the window of macOS would open without the keyboard, and the password would be typed into ours.
        for window in NSApp?.windows ?? [] { window.makeFirstResponder(nil) }
        NSApp?.yieldActivation(toApplicationWithBundleIdentifier: "com.apple.SecurityAgent")
        var shown = false    // a change refused before macOS asked anything moves no window
        let watch = Task {
            while !Task.isCancelled {
                if Self.macOSIsAsking { shown = true }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
        let answer = await work()
        watch.cancel()
        if shown || Self.macOSIsAsking { await comeBack() }
        return answer
    }

    private static var macOSIsAsking: Bool { NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.SecurityAgent" }

    /// macOS brings back another program, not ours, and does so after the answer has reached us: a window ordered
    /// forward at once ends up behind that program, and with no Dock icon it looks closed. So wait until macOS's
    /// dialog is gone, two seconds at most, come forward, and once more shortly after unless it is asking again.
    private func comeBack() async {
        for _ in 0..<20 where Self.macOSIsAsking { try? await Task.sleep(for: .milliseconds(100)) }
        forward()
        Task {
            try? await Task.sleep(for: .milliseconds(400))
            if !busy { forward() }
        }
    }

    /// Never a window the owner has closed meanwhile.
    private func forward() {
        guard let window, window.isVisible else { return }
        window.orderFrontRegardless()
        NSApp?.activate(ignoringOtherApps: true)
    }

    /// Catching needs the certificate to be trusted, and the owner, left to find "Trust…", forgets: so macOS
    /// asks right after. Busy from the first dialog to the end of the second, so nothing gets in between.
    func intercept(_ id: String) async {
        guard let helper, !busy else { return }
        busy = true; error = nil
        let answer = await asking { await helper.change(.intercept(id: id)) }
        error = answer.error
        show(await helper.health())
        refresh()
        if answer.error == nil, !answer.cancelled, let service = service(id), service.intercepts == true,    // still so
           !Trust.isTrusted(service.host, dir: dir) {
            let host = service.host, dir = dir
            error = await asking { await Task.detached { Trust.add(host, dir: dir) }.value }
        }
        busy = false
        refresh()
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

    /// The term the key that is on was set for, when it can still be told.
    func term(of id: String) -> Term? {
        guard isSet(id), let span = spans[id] else { return nil }
        return Term.set(at: span.start, end: span.end, calendar: .ofThisMac())
    }
    /// The day the calendar opens on: the one chosen before, or a week ahead.
    func firstChoice(_ term: Term?) -> Day {
        let calendar = Calendar.ofThisMac()
        if case let .until(day) = term, Term.days(from: now, in: calendar).contains(day) { return day }
        return Day(calendar.date(byAdding: .day, value: 7, to: now)!, in: calendar)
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
    public var picking = false      // the calendar of "Until a date…" is open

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
