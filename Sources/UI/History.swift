import Foundation
import Shared

/// One line of Caddy's log. There is no text of the request in it, no key, and no name of the agent.
public struct Event: Identifiable, Equatable, Sendable {
    public var id: Int = 0
    public var time: Date
    public var service: String?     // nil: a request to something that is not here
    public var method: String
    public var path: String
    public var status: Int
    public var seconds: Double
    public var refused: String?     // key-proxy itself refused, and why

    public init(time: Date, service: String?, method: String = "GET", path: String, status: Int = 200,
                seconds: Double = 1, refused: String? = nil) {
        self.time = time; self.service = service; self.method = method; self.path = path
        self.status = status; self.seconds = seconds; self.refused = refused
    }

    public var isRefusal: Bool { refused != nil || status >= 400 }

    init?(line: Substring) {
        struct Line: Decodable {
            var ts: String, status: Int?, duration: Double?, service: String?, method: String?, path: String?, refused: String?
        }
        guard let line = try? JSONDecoder().decode(Line.self, from: Data(line.utf8)), let status = line.status,
              let path = line.path, let time = Self.time.date(from: line.ts), line.service != nil || line.refused != nil
        else { return nil }
        self.init(time: time, service: line.service, method: line.method ?? "", path: path, status: status,
                  seconds: line.duration ?? 0, refused: line.refused)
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
            if ends("chat/completions", "responses", "messages", "api/chat", "api/generate") { return String(localized: "Запрос к модели") }
            if ends("count_tokens") { return String(localized: "Подсчёт токенов") }
            if ends("models", "api/tags") { return String(localized: "Список моделей") }
            if ends("embeddings", "api/embed") { return String(localized: "Разбор текста") }
        case .search:
            if ends("extract", "scrape", "contents") { return String(localized: "Чтение страницы") }
            if ends("usage", "credit-usage") { return String(localized: "Проверка лимита") }
            return String(localized: "Поиск")
        case .other:
            if service == "github", method == "GET", ends("issues") { return String(localized: "Список задач") }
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
        let own = own || local, title = own ? String(localized: "Сервис") : title    // an own name can be of any gender
        if let refused = event.refused {
            who = String(localized: "Отказала Key Proxy")
            switch refused {
            case "switched_off": (why, whatToDo, offersToOpen) = (String(localized: "\(title) выключен."), String(localized: "Включи его, если агенту он нужен."), true)
            case "no_key": (why, whatToDo) = (String(localized: "Для этого сервиса нет ключа."), String(localized: "Добавь ключ, если агенту он нужен."))
            case "path_not_allowed": (why, whatToDo) = (String(localized: "Этот адрес сервиса не открыт."), String(localized: "Агенту нужен другой адрес."))
            case "caller_not_allowed": (why, whatToDo) = (String(localized: "Обратилась веб-страница, а не агент."), String(localized: "Делать ничего не нужно."))
            case "unknown_service": (why, whatToDo) = (String(localized: "Такого сервиса здесь нет."), String(localized: "Добавь его, если агенту он нужен."))
            case "local_not_running": (why, whatToDo) = (String(localized: "Программа с моделью не отвечает."), String(localized: "Запусти её и её сервер."))
            case "timeout": (why, whatToDo) = (String(localized: "Сервис не ответил вовремя."), String(localized: "Попробуй позже."))
            default: (why, whatToDo) = (String(localized: "До сервиса не достучаться."), String(localized: "Проверь интернет."))
            }
            return
        }
        who = own ? String(localized: "Отказал сам сервис") : String(localized: "Отказал сам \(title)")
        switch event.status {
        case 401: (why, whatToDo) = (String(localized: "Ключ не подошёл."), local ? String(localized: "Введи тот, что задан в программе.") : own
            ? String(localized: "Замени ключ. Если он верный, удали сервис и добавь заново, проверив, как отправлять ключ.")
            : String(localized: "Замени ключ."))
        case 402, 432, 433: (why, whatToDo) = (String(localized: "Закончился лимит."), String(localized: "Пополни лимит на сайте сервиса."))
        case 403: (why, whatToDo) = (String(localized: "Ключу это не разрешено."), String(localized: "Проверь права ключа на сайте сервиса."))
        case 404: (why, whatToDo) = (String(localized: "Сервис не нашёл, что просили."), String(localized: "Агенту нужен другой запрос."))
        case 429: (why, whatToDo) = (String(localized: "Слишком много запросов."), String(localized: "Подожди или проверь лимит на сайте сервиса."))
        case 500...: (why, whatToDo) = (String(localized: "У сервиса сбой."), String(localized: "Попробуй позже."))
        default: (why, whatToDo) = (String(localized: "Сервис не принял запрос (код \(event.status))."), String(localized: "Агенту нужен другой запрос."))
        }
    }
}

/// The newest events first, from the end of the log and of the part put away before it.
func readHistory(dir: String) -> [Event] {
    let folder = "\(dir)/log"
    let names = ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).filter { $0.hasSuffix(".log") }
    let older = names.filter { $0 != "key-proxy.log" }.max()
    var events: [Event] = []
    for name in [older, "key-proxy.log"].compactMap({ $0 }) {
        guard let file = FileHandle(forReadingAtPath: "\(folder)/\(name)") else { continue }
        let size = (try? file.seekToEnd()) ?? 0
        try? file.seek(toOffset: size > 1_000_000 ? size - 1_000_000 : 0)
        let text = String(decoding: (try? file.readToEnd()) ?? Data(), as: UTF8.self)
        events += text.split(separator: "\n").compactMap(Event.init(line:))
    }
    return events.suffix(500).enumerated().map { var event = $1; event.id = $0; return event }.reversed()
}
