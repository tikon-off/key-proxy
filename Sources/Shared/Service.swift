import Foundation

/// What a service is for. A model's open paths and the words in the history follow from it.
public enum Kind: String, Codable, CaseIterable, Sendable {
    case model, local, search, other

    public var title: String {
        switch self {
        case .model: "Model"
        case .local: "Local model"
        case .search: "Search"
        case .other: "Other"
        }
    }
}

/// One service, as it stands in services.json. The key itself is never here, only its last characters.
public struct Service: Codable, Equatable, Identifiable, Sendable {
    public var id: String          // its local address: http://127.0.0.1:8091/<id>/...
    public var title: String
    public var host: String        // api.example.com, always reached over https; a local model is 127.0.0.1:<port>, over http
    public var header: String      // "X-Api-Key", or "Authorization: Bearer" with what stands before the key
    public var paths: [String]     // exact paths; empty means everything the key allows
    public var last4: String?      // nil: no key is set
    public var added: Date?
    public var kind: Kind?         // nil in a list written before there were kinds
    public var vendor: String?     // the entry of our own list it was made from, whatever its name and address are now
    public var base: String?       // what stands after the host in the address programs are given: "/api/v1"
    public var claude: String?     // the same for programs that speak Anthropic's format, when they need another one
    public var intercepts: Bool?   // its host is caught for every program on this Mac; nil means no

    public init(id: String, title: String, host: String, header: String = "Authorization: Bearer", paths: [String] = [],
                last4: String? = nil, added: Date? = nil, kind: Kind? = nil, base: String? = nil, claude: String? = nil) {
        self.id = id; self.title = title; self.host = host; self.header = header; self.paths = paths
        self.last4 = last4; self.added = added; self.kind = kind; self.base = base; self.claude = claude
    }

    public var dots: String { Rules.dots(last4) }
    /// The entry of our own list this service is; nil for an own one, even if it took a name we use now.
    public var ours: Service? { vendor.flatMap(known) ?? known(id).flatMap { $0.host == host ? $0 : nil } }
    /// A known company at another address: the owner must be told before a key goes there.
    public var isElsewhere: Bool {
        guard let ours, vendor != nil, !ours.isLocal else { return false }
        return host != ours.host || (base ?? "") != (ours.base ?? "")
    }
    /// The paths that go with the address; empty when it is open whole.
    public var usualPaths: [String] {
        if let ours, !isElsewhere { return ours.paths }
        return sort == .model || isLocal ? Service.model(id: id, title: title, host: host, base: base ?? "").paths : ours?.paths ?? []
    }
    public var opensMore: Bool { !usualPaths.isEmpty && (paths.isEmpty || !Set(paths).isSubset(of: usualPaths)) }
    public var sort: Kind { kind ?? ours?.kind ?? .other }
    public var isLocal: Bool { kind == .local }
    public var scheme: String { isLocal ? "http://" : "https://" }
    /// Requests can go through: there is a key, or an added local model that needs none.
    public var isReady: Bool { last4 != nil || (isLocal && added != nil) }
    /// Where the key goes, whole unless it is the usual address of a known company.
    public var target: String { ours == nil || isElsewhere ? host + (base ?? "") : host }

    /// A service whose open paths follow from its address, as every vendor of models documents it.
    public static func model(id: String, title: String, host: String, header: String = "Authorization: Bearer", base: String, kind: Kind = .model) -> Service {
        let root = base.hasSuffix("/v1") ? String(base.dropLast(3)) : base
        let roots = base.hasSuffix("/v1") ? [base] : [base, base + "/v1"]
        return Service(id: id, title: title, host: host, header: header, paths: roots.flatMap { root in modelPaths.map { root + $0 } },
                       kind: kind, base: base, claude: root)
    }
}

/// Asking a model in the formats of OpenAI and Anthropic, embeddings, and the list of models.
private let modelPaths = ["/chat/completions", "/responses", "/messages", "/messages/count_tokens", "/embeddings", "/models"]

/// Services the program knows, in the order of the menu. The addresses and paths are from their own documents.
public let catalog: [Service] = [
    Service(id: "anthropic", title: "Anthropic", host: "api.anthropic.com", header: "X-Api-Key",
            paths: ["/v1/messages", "/v1/messages/count_tokens"], kind: .model),
    Service(id: "openai", title: "OpenAI", host: "api.openai.com",
            paths: ["/v1/responses", "/v1/chat/completions", "/v1/embeddings", "/v1/models"], kind: .model, base: "/v1"),
    Service(id: "gemini", title: "Gemini", host: "generativelanguage.googleapis.com",    // its address in OpenAI's format
            paths: ["/chat/completions", "/embeddings", "/models"].map { "/v1beta/openai" + $0 }, kind: .model, base: "/v1beta/openai"),
    Service(id: "deepseek", title: "DeepSeek", host: "api.deepseek.com",
            paths: ["/chat/completions", "/responses", "/models", "/anthropic/v1/messages"], kind: .model, claude: "/anthropic"),
    // Four kinds of keys, none of which is good at the address of another.
    Service(id: "kimi-api", title: "Kimi API", host: "api.moonshot.ai", paths: kimi, kind: .model, base: "/v1", claude: "/anthropic"),
    Service(id: "kimi-api-china", title: "Kimi API China", host: "api.moonshot.cn", paths: kimi, kind: .model, base: "/v1", claude: "/anthropic"),
    Service(id: "kimi-code", title: "Kimi Code", host: "api.kimi.ai", paths: kimiCode, kind: .model, base: "/coding/v1", claude: "/coding"),
    Service(id: "kimi-code-china", title: "Kimi Code China", host: "api.kimi.com", paths: kimiCode, kind: .model, base: "/coding/v1", claude: "/coding"),
    Service(id: "mistral", title: "Mistral", host: "api.mistral.ai",
            paths: ["/v1/chat/completions", "/v1/embeddings", "/v1/models"], kind: .model, base: "/v1"),
    Service(id: "openrouter", title: "OpenRouter", host: "openrouter.ai",
            paths: ["/chat/completions", "/responses", "/messages", "/embeddings", "/models"].map { "/api/v1" + $0 },
            kind: .model, base: "/api/v1", claude: "/api"),
    Service(id: "opencode-go", title: "OpenCode Go", host: "opencode.ai",
            paths: ["/openai/v1/chat/completions", "/openai/v1/responses", "/openai/v1/embeddings", "/anthropic/v1/messages",
                    "/v1/models"].map { "/inference/go" + $0 }, kind: .model, base: "/inference/go/openai/v1", claude: "/inference/go/anthropic"),

    // Ollama's own format too, but nothing that downloads, makes or deletes a model.
    local(id: "ollama", title: "Ollama", port: 11434, more: ["/api/chat", "/api/generate", "/api/embed", "/api/tags"]),
    local(id: "lm-studio", title: "LM Studio", port: 1234),

    Service(id: "tavily", title: "Tavily", host: "api.tavily.com", paths: ["/search", "/extract", "/usage"], kind: .search),
    Service(id: "firecrawl", title: "Firecrawl", host: "api.firecrawl.dev",
            paths: ["/v2/search", "/v2/scrape", "/v2/team/credit-usage"], kind: .search),
    Service(id: "brave", title: "Brave", host: "api.search.brave.com", header: "X-Subscription-Token",
            paths: ["/res/v1/web/search"], kind: .search),
    Service(id: "exa", title: "Exa", host: "api.exa.ai", header: "X-Api-Key", paths: ["/search", "/contents"], kind: .search),

    Service(id: "github", title: "GitHub", host: "api.github.com", kind: .other),    // its paths hold repository names
]
private let kimi = ["/v1/chat/completions", "/v1/responses", "/v1/models", "/anthropic/v1/messages"]
private let kimiCode = ["/chat/completions", "/responses", "/messages", "/models"].map { "/coding/v1" + $0 }

public func local(id: String, title: String, port: Int, more: [String] = []) -> Service {
    var service = Service.model(id: id, title: title, host: "127.0.0.1:\(port)", base: "/v1", kind: .local)
    service.paths += more
    return service
}

/// Entries made before an id was renamed keep their address and are still recognised.
private let renamed = ["kimi-api-kitay": "kimi-api-china", "kimi-code-kitay": "kimi-code-china"]

public func known(_ id: String) -> Service? { catalog.first { $0.id == (renamed[id] ?? id) } }

/// One program that was given a word of its own to send where a key goes, as it stands in agents.json.
/// The word says who asked. It is no secret and no proof: any program on this Mac can read it and use it.
public struct Agent: Codable, Equatable, Identifiable, Sendable {
    public var word: String
    public var program: String     // shown beside the word, nothing else
    public var closed: [String]    // services with a key that it may not use
    public var id: String { word }
    public init(word: String, program: String, closed: [String] = []) {
        self.word = word; self.program = program; self.closed = closed
    }
}

/// The programs "Add Program" knows the launch lines of; any other is typed.
public let programs = ["Claude Code", "Codex", "opencode", "Cursor"]

/// New words: New Zealand birds by their Maori names, written without macrons.
public let birds = """
    kea tui kiwi weka ruru moa huia hihi kahu whio titi kaka toroa hoiho mohua torea kuaka kawau tieke poaka pukeko takahe kereru \
    kokako kotuku matuku korora tawaki pateke kotare karoro tauhou pipipi kakapo parera papango koekoea miromiro riroriro korimako \
    karearea kakariki pihoihoi toutouwai popokotea tarapunga piwakawaka titipounamu putangitangi kaki
    """.split(separator: " ").map(String.init)

/// What the owner does to agents. None of it asks for the password: an unknown program passes as "unnamed" with
/// everything a service allows, so no setting of an agent can grant more than a program has without one.
public enum AgentChange: Codable, Sendable {
    /// `word`: nil leaves the choice to the helper. `closed`: the services it starts without. Both are optional so
    /// that a request without them, as before there were such fields, still reads: a default value would not do that.
    case add(program: String, word: String? = nil, closed: [String]? = nil)
    case rename(String, to: String)
    case delete(String)
    case allow(String, service: String, Bool)    // false closes the service for the agent
}

public enum Place {
    public static let dir = "/Library/KeyProxy"
    public static let address = "127.0.0.1:8091"
    public static let helper = "local.key-proxy.helper"   // the name of its system channel
    public static let services = "services.json"
    public static let agents = "agents.json"
    public static let on = "on"                           // on/<id>: when the service switches off, in Unix time
    public static let log = "log/key-proxy.log"
    public static let authority = "authority"             // keys of our certificate authorities, one per caught host
    public static let certificates = "certificates"       // <host>-ca.pem and <host>.pem
    public static let bundle = "certificates.pem"         // our authorities alone, for Node
    public static let fullBundle = "certificates-all.pem" // the system's and ours, for Python and curl
    public static let intercepted = "intercepted"         // the caught hosts, which the name service answers for
    public static let resolvers = "/etc/resolver"
    public static let nameServicePort: UInt16 = 5354
}

/// "Until switched off" is a date nobody reaches; 0 is off.
public let forever = 99_999_999_999

public enum Term: Int, Codable, CaseIterable, Sendable {
    case quarter = 15, hour = 60, untilOff = 0

    public var title: String {
        switch self {
        case .quarter: "15 minutes"
        case .hour: "1 hour"
        case .untilOff: "Until I switch it off"
        }
    }
    public func end(from now: Date) -> Int {
        self == .untilOff ? forever : Int(now.timeIntervalSince1970) + rawValue * 60
    }
}

/// What the owner is asked to approve.
public enum Change: Codable, Sendable {
    case add(Service, key: String, Term)
    case replace(id: String, key: String)    // "" takes the key of a local model away
    case delete(id: String)
    case switchOn(id: String, Term)
    case intercept(id: String)    // catch its host for every program on this Mac
}

public struct Answer: Codable, Sendable {
    public var word: String?        // of the agent that was added or renamed
    public var error: String?       // nothing was changed, and why
    public var checked: Bool        // the service itself accepted the new key
    public var cancelled: Bool      // the owner closed the password window
    public init(error: String? = nil, checked: Bool = false, cancelled: Bool = false, word: String? = nil) {
        self.error = error; self.checked = checked; self.cancelled = cancelled; self.word = word
    }
}

public struct Health: Codable, Equatable, Sendable {
    public var running: Bool
    public var reason: String?
    /// The helper did not answer, but something answers at Key Proxy's address: services that are on may still be used.
    public var unsure: Bool?
    // For the Interception page; nil when nobody looked.
    public var catching: Bool?      // Key Proxy listens on ports 443 and 80
    public var portTaken: String?   // the name of another program that listens on one of them
    public var takenPort: Int?      // which one
    public var dns: Bool?           // the name service of Key Proxy runs
    public init(running: Bool, reason: String? = nil, unsure: Bool? = nil, catching: Bool? = nil, portTaken: String? = nil, takenPort: Int? = nil, dns: Bool? = nil) {
        self.running = running; self.reason = reason; self.unsure = unsure
        self.catching = catching; self.portTaken = portTaken; self.takenPort = takenPort; self.dns = dns
    }
}

@objc public protocol HelperProtocol {
    /// `change` is a Change and the answer an Answer, both JSON; `authorization` is where to show the password window.
    func change(_ change: Data, authorization: Data, reply: @escaping (Data) -> Void)
    func switchOff(_ id: String, reply: @escaping (Bool) -> Void)
    func stopIntercepting(_ id: String, reply: @escaping (Bool) -> Void)    // no password: it only takes away
    /// `change` is an AgentChange and the answer an Answer, both JSON. No password, see AgentChange.
    func agent(_ change: Data, reply: @escaping (Data) -> Void)
    func health(reply: @escaping (Data) -> Void)
    func restart(reply: @escaping (Data) -> Void)
}
