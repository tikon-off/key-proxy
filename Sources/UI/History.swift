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

    init?(line: Substring) { self.init(json: Data(line.utf8)) }

    init?(json: Data) {
        struct Present: Decodable { init(from decoder: Decoder) {} }    // the field is there, whatever it holds
        struct Line: Decodable {
            var ts: String, status: Int?, duration: Double?, service: String?, method: String?, path: String?, refused: String?
            var agent: String?
            var intercepted: Present?, own_sign_in: Present?
        }
        guard let line = try? JSONDecoder().decode(Line.self, from: json), let status = line.status,
              let path = line.path, let time = Self.time(line.ts), line.service != nil || line.refused != nil
        else { return nil }
        self.init(time: time, service: line.service, method: line.method ?? "", path: path, status: status,
                  seconds: line.duration ?? 0, refused: line.refused, caught: line.intercepted != nil)
        ownSignIn = line.own_sign_in != nil
        agent = line.agent
    }

    /// When any line of the log was written, a request or not.
    static func time(of json: Data) -> Date? {
        struct Line: Decodable { var ts: String }
        return (try? JSONDecoder().decode(Line.self, from: json)).flatMap { time($0.ts) }
    }

    /// The line under the program's name in the history; nil when there is nothing to say.
    public var mark: String? { caught ? (ownSignIn ? "caught, own sign-in" : "caught") : nil }

    /// "2026-12-26T14:20:05.123+0100", as Caddy writes it. By hand: a DateFormatter took most of the time of
    /// reading a full log, and one core after another, as it locks.
    static func time(_ text: String) -> Date? {
        var text = text
        return text.withUTF8 { b -> Date? in
            guard b.count >= 24, b[4] == 45, b[7] == 45, b[10] == 84, b[13] == 58, b[16] == 58, b[19] == 46 else { return nil }
            func number(_ from: Int, _ length: Int) -> Int? {
                var value = 0
                for index in from ..< from + length {
                    guard b[index] >= 48, b[index] <= 57 else { return nil }
                    value = value * 10 + Int(b[index] - 48)
                }
                return value
            }
            let zulu = b[23] == 90, west = b[23] == 45    // "Z", "-"
            guard let year = number(0, 4), let month = number(5, 2), let day = number(8, 2), let hour = number(11, 2),
                  let minute = number(14, 2), let second = number(17, 2), let milli = number(20, 3),
                  zulu || (b.count >= 28 && (west || b[23] == 43)) else { return nil }
            var away = 0
            if !zulu {
                guard let hours = number(24, 2), let minutes = number(b[26] == 58 ? 27 : 26, 2) else { return nil }
                away = (west ? -60 : 60) * (hours * 60 + minutes)
            }
            // Days since 1970 of a date of the Gregorian calendar, the year counted from March.
            let y = month > 2 ? year : year - 1, era = y / 400, inEra = y - era * 400
            let inYear = (153 * (month > 2 ? month - 3 : month + 9) + 2) / 5 + day - 1
            let days = era * 146_097 + inEra * 365 + inEra / 4 - inEra / 100 + inYear - 719_468
            return Date(timeIntervalSince1970: Double(days * 86400 + hour * 3600 + minute * 60 + second - away) + Double(milli) / 1000)
        }
    }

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
