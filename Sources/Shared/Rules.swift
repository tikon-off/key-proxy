import Foundation

private func fits(_ text: String, _ pattern: String) -> Bool {
    text.range(of: "\\A(?:\(pattern))\\z", options: .regularExpression) != nil
}

/// The checks for everything typed. The window uses them for its hints, the helper to decide.
public enum Rules {
    /// "Погода в Париже" becomes "pogoda-v-parizhe".
    public static func address(from title: String) -> String {
        let letters: [Character: String] = [
            "а": "a", "б": "b", "в": "v", "г": "g", "д": "d", "е": "e", "ё": "e", "ж": "zh", "з": "z", "и": "i",
            "й": "y", "к": "k", "л": "l", "м": "m", "н": "n", "о": "o", "п": "p", "р": "r", "с": "s", "т": "t",
            "у": "u", "ф": "f", "х": "kh", "ц": "ts", "ч": "ch", "ш": "sh", "щ": "sch", "ъ": "", "ы": "y",
            "ь": "", "э": "e", "ю": "yu", "я": "ya"]
        let latin = title.lowercased().map { letters[$0] ?? String($0) }.joined()
        let words = latin.split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }
        return words.joined(separator: "-")
    }

    /// "https://openrouter.ai/api/v1/" as it is pasted becomes "openrouter.ai" and "/api/v1".
    public static func address(pasted text: String) -> (host: String, base: String) {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.lowercased().hasPrefix("https://") { text.removeFirst(8) }
        for end in ["/", "/chat/completions", "/responses", "/messages", "/"] where text.hasSuffix(end) { text.removeLast(end.count) }
        let slash = text.firstIndex(of: "/") ?? text.endIndex
        return (text[..<slash].lowercased(), String(text[slash...]))
    }

    /// Why this own service cannot be added, or nil. `old`: it was there before we knew a service of that name.
    public static func problem(with s: Service, among services: [Service], old: Bool = false) -> String? {
        // Letters, digits and a few signs: the name stands in the password window and must not play tricks there.
        guard fits(s.title, #"[\p{L}\p{Nd}][\p{L}\p{Nd} .\-]{0,29}"#) else {
            return String(localized: "Название: до 30 букв и цифр, без знаков.")
        }
        guard fits(s.id, "[a-z][a-z0-9-]*"), s.id != "v1", s.id == address(from: s.title) else {
            return String(localized: "Название должно начинаться с буквы, русской или латинской.")
        }
        if services.contains(where: { $0.id == s.id }) || (known(s.id) != nil && s.vendor != s.id && !old) {
            return String(localized: "Адрес /\(s.id) уже занят. Дай сервису другое название.")
        }
        return problem(withTargetOf: s)
    }

    /// Where the key goes and how, for a known service too.
    public static func problem(withTargetOf s: Service) -> String? {
        let parts = s.host.split(separator: ":", omittingEmptySubsequences: false), port = parts.count == 1 ? 443 : Int(parts[1]) ?? 0
        if s.isLocal {    // over plain http, so nowhere but this Mac, and not to ourselves
            guard fits(s.host, #"127\.0\.0\.1:[1-9][0-9]{0,4}"#), port <= 65535 else {
                return String(localized: "Порт: число от 1 до 65535. Он есть в настройках программы.")
            }
            if s.host == Place.address { return String(localized: "Порт 8091 занимает сама Key Proxy.") }
        } else {
            guard s.host.count <= 60, fits(s.host, #"[a-z0-9-]+(\.[a-z0-9-]+)+(:[0-9]{1,5})?"#), (1...65535).contains(port) else {
                return String(localized: "Адрес нужен такой: api.example.com.")
            }
        }
        let base = s.base ?? ""
        if s.sort != .model, s.sort != .local, !base.isEmpty { return String(localized: "Адрес нужен такой: api.example.com, без пути.") }
        guard base.count <= 40, fits(base, "(/[A-Za-z0-9_-][A-Za-z0-9._-]*)*") else {
            return String(localized: "Адрес нужен такой: https://api.example.com/v1.")
        }
        guard fits(s.header, "[A-Za-z0-9-]{1,40}(: [A-Za-z0-9_-]{1,20})?") else {
            return String(localized: "Как отправлять ключ: X-Api-Key или Authorization: Bearer.")
        }
        guard s.paths.count <= 50, s.paths.allSatisfy({ fits($0, "/[A-Za-z0-9._/-]{0,200}") }) else {
            return String(localized: "Открытые пути нужны такие: /v1/search, через пробел.")
        }
        return nil
    }

    public static func problem(withKey key: String, for service: Service) -> String? { problem(withKey: key, for: service.ours?.id ?? "") }
    static func problem(withKey key: String, for id: String) -> String? {
        guard fits(key, "[!-~]{1,1000}") else {
            return String(localized: "В ключе не бывает пробелов и русских букв. Скопируй его ещё раз.")
        }
        // A key must not go to somebody else's service by mistake.
        let starts = ["anthropic": "sk-ant-", "tavily": "tvly-", "firecrawl": "fc-"]
        let wrong = starts[id].map { !key.hasPrefix($0) } ?? starts.values.contains { key.hasPrefix($0) }
        return wrong ? String(localized: "Похоже, это ключ от другого сервиса.") : nil
    }

    /// A short key would be half shown by its last four characters.
    public static func last4(of key: String) -> String { key.count >= 12 ? String(key.suffix(4)) : "" }

    /// How a key is shown; the space inside does not break, so the four characters stay with the dots.
    public static func dots(_ last4: String?) -> String { (last4 ?? "").isEmpty ? "••••" : "••••\u{a0}\(last4!)" }
}
