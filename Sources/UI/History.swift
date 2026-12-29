import Foundation
import Shared

/// One line of Caddy's log. There is no text of the request in it and no key; the agent is named by its word.
public struct Event: Identifiable, Equatable, Sendable {
    public var id: Int = 0
    public var time: Date
    public var service: String?     // nil: a request to something that is not here
    public var method: String
    public var path: String
    public var status: Int
    public var seconds: Double
    public var refused: String?     // key-proxy itself refused, and why
    public var caught: Bool         // it came to the service's own address, not to ours
    public var ownSignIn = false    // it carried a subscription's sign-in of its own, and went on without our key
    public var agent: String?       // the word it sent, or "unnamed"; nil in lines written before there were words

    public init(time: Date, service: String?, method: String = "GET", path: String, status: Int = 200,
                seconds: Double = 1, refused: String? = nil, caught: Bool = false) {
        self.time = time; self.service = service; self.method = method; self.path = path
        self.status = status; self.seconds = seconds; self.refused = refused; self.caught = caught
    }

    public var isRefusal: Bool { refused != nil || status >= 400 }

    init?(line: Substring) {
        struct Present: Decodable { init(from decoder: Decoder) {} }    // the field is there, whatever it holds
        struct Line: Decodable {
            var ts: String, status: Int?, duration: Double?, service: String?, method: String?, path: String?, refused: String?
            var agent: String?
            var intercepted: Present?, own_sign_in: Present?
        }
        guard let line = try? JSONDecoder().decode(Line.self, from: Data(line.utf8)), let status = line.status,
              let path = line.path, let time = Self.time.date(from: line.ts), line.service != nil || line.refused != nil
        else { return nil }
        self.init(time: time, service: line.service, method: line.method ?? "", path: path, status: status,
                  seconds: line.duration ?? 0, refused: line.refused, caught: line.intercepted != nil)
        ownSignIn = line.own_sign_in != nil
        agent = line.agent
    }

    /// The line under the service's name in the history; nil when there is nothing to say.
    public var mark: String? {
        let how = caught ? (ownSignIn ? "caught, own sign-in" : "caught") : nil
        let all = [agent, how].compactMap { $0 }
        return all.isEmpty ? nil : all.joined(separator: ", ")
    }

    private static let time: DateFormatter = {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSSZ"
        return format
    }()

    /// What the agent did, as far as the address and the kind of the service tell.
    public func action(_ kind: Kind) -> String {
        var rest = path
        if let service, rest.hasPrefix("/\(service)/") { rest.removeFirst(service.count + 1) }
        func ends(_ words: String...) -> Bool { words.contains { rest.hasSuffix("/" + $0) } }
        switch kind {
        case .model, .local:
            if ends("chat/completions", "responses", "messages", "api/chat", "api/generate") { return String(localized: "Model request") }
            if ends("count_tokens") { return String(localized: "Token count") }
            if ends("models", "api/tags") { return String(localized: "Model list") }
            if ends("embeddings", "api/embed") { return String(localized: "Embeddings") }
        case .search:
            if ends("extract", "scrape", "contents") { return String(localized: "Page read") }
            if ends("usage", "credit-usage") { return String(localized: "Usage check") }
            return String(localized: "Search")
        case .other:
            if service == "github", method == "GET", ends("issues") { return String(localized: "Issue list") }
        }
        return "\(method) \(rest)".trimmingCharacters(in: .whitespaces)
    }
}

/// Who refused, why, and what to do. Only from the code of the answer: its text is never recorded.
public struct Refusal: Equatable {
    public var who: String, why: String, whatToDo: String
    public var offersToOpen = false

    public init?(_ event: Event, title: String, own: Bool, local: Bool = false) {
        guard event.isRefusal else { return nil }
        let own = own || local, title = own ? String(localized: "The service") : title
        if let refused = event.refused {
            who = String(localized: "Refused by Key Proxy")
            switch refused {
            case "switched_off": (why, whatToDo, offersToOpen) = (String(localized: "\(title) is switched off."), String(localized: "Switch it on if the agent needs it."), true)
            case "closed_for_agent": (why, whatToDo) = (String(localized: "\(title) is closed for \(event.agent ?? "this agent")."), String(localized: "Open it on the Programs page if the agent needs it."))
            case "no_key": (why, whatToDo) = (String(localized: "This service has no key."), String(localized: "Add a key if the agent needs it."))
            case "path_not_allowed": (why, whatToDo) = (String(localized: "This path of the service is not open."), String(localized: "The agent needs another path."))
            case "caller_not_allowed": (why, whatToDo) = (String(localized: "A web page asked, not an agent."), String(localized: "Nothing to do."))
            case "unknown_service": (why, whatToDo) = (String(localized: "There is no such service here."), String(localized: "Add it if the agent needs it."))
            case "use_https": (why, whatToDo) = (String(localized: "Only https reaches this address through Key Proxy."), String(localized: "The agent must use https."))
            case "local_not_running": (why, whatToDo) = (String(localized: "The model's app does not answer."), String(localized: "Start it and its server."))
            case "timeout": (why, whatToDo) = (String(localized: "The service did not answer in time."), String(localized: "Try later."))
            default: (why, whatToDo) = (String(localized: "The service cannot be reached."), String(localized: "Check the internet connection."))
            }
            return
        }
        who = own ? String(localized: "Refused by the service") : String(localized: "Refused by \(title)")
        if event.ownSignIn, [401, 403].contains(event.status) {    // the subscription's sign-in, not our key
            (why, whatToDo) = (String(localized: "Its own sign-in was not accepted."), String(localized: "Sign in again in Claude Code."))
            return
        }
        switch event.status {
        case 401: (why, whatToDo) = (String(localized: "The key did not work."), local ? String(localized: "Enter the one set in the model's app.") : own
            ? String(localized: "Replace the key. If it is right, delete the service and add it again, checking how to send the key.")
            : String(localized: "Replace the key."))
        case 402, 432, 433: (why, whatToDo) = (String(localized: "Out of credit."), String(localized: "Top up at the service's website."))
        case 403: (why, whatToDo) = (String(localized: "The key is not allowed to do this."), String(localized: "Check the key's rights at the service's website."))
        case 404: (why, whatToDo) = (String(localized: "The service did not find what was asked for."), String(localized: "The agent needs another request."))
        case 429: (why, whatToDo) = (String(localized: "Too many requests."), String(localized: "Wait, or check the limit at the service's website."))
        case 500...: (why, whatToDo) = (String(localized: "The service has a failure."), String(localized: "Try later."))
        default: (why, whatToDo) = (String(localized: "The service did not accept the request (code \(event.status))."), String(localized: "The agent needs another request."))
        }
    }
}

/// The newest events first, from the end of the log and of the part put away before it. `cut`: there are more
/// than were read, so what is not found here may still have happened.
func readHistory(dir: String) -> (events: [Event], cut: Bool) {
    let folder = "\(dir)/log"
    let names = ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).filter { $0.hasSuffix(".log") }
    let older = names.filter { $0 != "key-proxy.log" }
    var events: [Event] = [], cut = older.count > 1
    for name in [older.max(), "key-proxy.log"].compactMap({ $0 }) {
        guard let file = FileHandle(forReadingAtPath: "\(folder)/\(name)") else { continue }
        let size = (try? file.seekToEnd()) ?? 0
        if size > 1_000_000 { cut = true }
        try? file.seek(toOffset: size > 1_000_000 ? size - 1_000_000 : 0)
        let text = String(decoding: (try? file.readToEnd()) ?? Data(), as: UTF8.self)
        events += text.split(separator: "\n").compactMap(Event.init(line:))
    }
    return (events.suffix(500).enumerated().map { var event = $1; event.id = $0; return event }.reversed(), cut || events.count > 500)
}
