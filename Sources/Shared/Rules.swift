import Foundation

private func fits(_ text: String, _ pattern: String) -> Bool {
    text.range(of: "\\A(?:\(pattern))\\z", options: .regularExpression) != nil
}

extension [Service] {
    /// The services whose host is caught, one for each host. The host becomes a file name, so it is checked again.
    public var caught: [Service] {
        var hosts = Set<String>()
        return filter { $0.intercepts == true && !$0.isLocal && Rules.isHostName($0.host) && hosts.insert($0.host).inserted }
    }
}

/// The checks for everything typed. The window uses them for its hints, the helper to decide.
public enum Rules {
    /// "Weather in Paris" becomes "weather-in-paris".
    public static func address(from title: String) -> String {
        title.lowercased().split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }.joined(separator: "-")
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
        // Latin letters, digits and a few signs: the name stands in the password window and must not play tricks there,
        // not even with a letter of another alphabet that looks like a Latin one.
        guard fits(s.title, #"[A-Za-z0-9][A-Za-z0-9 .\-]{0,29}"#) else {
            return String(localized: "Name: up to 30 Latin letters, digits, spaces, dots and hyphens.")
        }
        guard fits(s.id, "[a-z][a-z0-9-]*"), s.id != "v1", s.id == address(from: s.title) else {
            return String(localized: "The name must start with a Latin letter.")
        }
        if services.contains(where: { $0.id == s.id }) || (known(s.id) != nil && s.vendor != s.id && !old) {
            return String(localized: "The address /\(s.id) is taken. Give the service another name.")
        }
        return problem(withTargetOf: s)
    }

    /// Where the key goes and how, for a known service too.
    public static func problem(withTargetOf s: Service) -> String? {
        let parts = s.host.split(separator: ":", omittingEmptySubsequences: false), port = parts.count == 1 ? 443 : Int(parts[1]) ?? 0
        if s.isLocal {    // over plain http, so nowhere but this Mac, and not to ourselves
            guard fits(s.host, #"127\.0\.0\.1:[1-9][0-9]{0,4}"#), port <= 65535 else {
                return String(localized: "Port: a number from 1 to 65535. The model's app shows it in its settings.")
            }
            if s.host == Place.address { return String(localized: "Port 8091 is Key Proxy's own.") }
        } else {
            guard s.host.count <= 60, fits(s.host, #"[a-z0-9-]+(\.[a-z0-9-]+)+(:[0-9]{1,5})?"#), (1...65535).contains(port) else {
                return String(localized: "The address must look like api.example.com.")
            }
        }
        let base = s.base ?? ""
        if s.sort != .model, s.sort != .local, !base.isEmpty { return String(localized: "The address must look like api.example.com, without a path.") }
        guard base.count <= 40, fits(base, "(/[A-Za-z0-9_-][A-Za-z0-9._-]*)*") else {
            return String(localized: "The address must look like https://api.example.com/v1.")
        }
        guard fits(s.header, "[A-Za-z0-9-]{1,40}(: [A-Za-z0-9_-]{1,20})?") else {
            return String(localized: "How to send the key: X-Api-Key or Authorization: Bearer.")
        }
        guard s.paths.count <= 50, s.paths.allSatisfy({ fits($0, "/[A-Za-z0-9._/-]{0,200}") }) else {
            return String(localized: "Open paths must look like /v1/search, separated by spaces.")
        }
        return nil
    }

    /// A name with dots, safe as a file name; not an address in numbers, which no certificate name covers.
    public static func isHostName(_ host: String) -> Bool {
        host.count <= 60 && fits(host, #"[a-z0-9-]+(\.[a-z0-9-]+)+"#) && !fits(host, "[0-9.]+")
    }

    /// Why this service cannot be caught for every program on this Mac, or nil.
    public static func problem(catching s: Service, among services: [Service]) -> String? {
        if s.isLocal { return String(localized: "A model on this Mac cannot be caught.") }
        if s.host.contains(":") { return String(localized: "An address with a port cannot be caught.") }
        if !isHostName(s.host) { return String(localized: "Only an address like api.example.com can be caught.") }
        if !s.isReady { return String(localized: "The service has no key.") }
        if let other = services.first(where: { $0.id != s.id && $0.intercepts == true && $0.host == s.host }) {
            return String(localized: "“\(other.title)” already catches \(s.host).")
        }
        return nil
    }

    public static func problem(withKey key: String, for service: Service) -> String? { problem(withKey: key, for: service.ours?.id ?? "") }
    static func problem(withKey key: String, for id: String) -> String? {
        guard fits(key, "[!-~]{1,1000}") else {
            return String(localized: "A key has no spaces and no letters outside Latin. Copy it again.")
        }
        // A key must not go to somebody else's service by mistake.
        let starts = ["anthropic": "sk-ant-", "tavily": "tvly-", "firecrawl": "fc-"]
        let wrong = starts[id].map { !key.hasPrefix($0) } ?? starts.values.contains { key.hasPrefix($0) }
        return wrong ? String(localized: "This looks like a key of another service.") : nil
    }

    /// A word goes into Caddy's configuration as it is, so nothing but small Latin letters, digits and hyphens.
    public static func isWord(_ word: String) -> Bool {
        fits(word, "[a-z0-9-]{2,32}") && word != "none" && word != "unnamed" && !word.hasPrefix("sk-")
    }

    /// Why a program cannot have this word, or nil. `agents`: all the others.
    public static func problem(withWord word: String, among agents: [Agent]) -> String? {
        if !isWord(word) {
            return String(localized: "Word: 2 to 32 small Latin letters, digits and hyphens; not “none” or “unnamed”, and not like a key (sk-).")
        }
        if agents.contains(where: { $0.word == word }) { return String(localized: "Another program has this word.") }
        return nil
    }

    public static func problem(withProgram program: String) -> String? {
        fits(program, "[!-~]([ -~]{0,28}[!-~])?") ? nil : String(localized: "Program: up to 30 Latin letters, digits, spaces and signs.")
    }

    /// A random bird that no agent has; when all are taken, one with "-2", then "-3".
    public static func newWord(among agents: [Agent]) -> String {
        let used = Set(agents.map(\.word))
        var round = 1
        while true {
            let free = birds.map { round == 1 ? $0 : "\($0)-\(round)" }.filter { !used.contains($0) }
            if let word = free.randomElement() { return word }
            round += 1
        }
    }

    /// A short key would be half shown by its last four characters.
    public static func last4(of key: String) -> String { key.count >= 12 ? String(key.suffix(4)) : "" }

    /// How a key is shown; the space inside does not break, so the four characters stay with the dots.
    public static func dots(_ last4: String?) -> String { (last4 ?? "").isEmpty ? "••••" : "••••\u{a0}\(last4!)" }
}
