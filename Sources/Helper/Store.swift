import Foundation
import Shared

struct Failure: Error { let text: String; init(_ text: String) { self.text = text } }

/// The files in /Library/KeyProxy. Only root writes them; the key folder is closed to everyone but root and Caddy.
struct Store {
    var dir = Place.dir
    var owner: (uid_t, gid_t)?    // Caddy's account, which reads the keys; nil in tests
    var resolvers = Place.resolvers
    var systemRoots = "/etc/ssl/cert.pem"

    var servicesFile: String { "\(dir)/\(Place.services)" }
    func keyFile(_ id: String) -> String { "\(dir)/private/\(id).key" }
    func onFile(_ id: String) -> String { "\(dir)/\(Place.on)/\(id)" }

    func services() throws -> [Service] {
        guard let data = FileManager.default.contents(atPath: servicesFile) else { throw Failure("no list of services") }
        return try JSONDecoder().decode([Service].self, from: data)
    }

    func save(_ services: [Service]) throws {
        let coder = JSONEncoder(); coder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try write(coder.encode(services), to: servicesFile, mode: 0o644)
    }

    var agentsFile: String { "\(dir)/\(Place.agents)" }

    /// No file: no agent was added yet. A damaged one counts as none: what was closed opens, which gives no agent more
    /// than a program without a word has anyway, while a damaged list must never stop a change such as turning off a catch.
    func agents() -> [Agent] {
        guard let data = FileManager.default.contents(atPath: agentsFile) else { return [] }
        return (try? JSONDecoder().decode([Agent].self, from: data)) ?? []
    }

    func save(_ agents: [Agent]) throws {
        let coder = JSONEncoder(); coder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try write(coder.encode(agents), to: agentsFile, mode: 0o644)
    }

    /// Always a new file, closed before the first byte is in it, then renamed over the old one: Caddy, which
    /// reads the file for each request, sees either the old text or the new, and no link is ever followed.
    func write(_ data: Data, to path: String, mode: mode_t, owner: (uid_t, gid_t)? = nil) throws {
        let new = path + ".new"
        unlink(new)
        let file = open(new, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o400)
        guard file >= 0 else { throw Failure("could not write \(path)") }
        defer { close(file) }
        let written = data.withUnsafeBytes { Darwin.write(file, $0.baseAddress, $0.count) }
        guard written == data.count, fchmod(file, mode) == 0,
              owner == nil || fchown(file, owner!.0, owner!.1) == 0,
              fsync(file) == 0, rename(new, path) == 0 else {
            unlink(new)
            throw Failure("could not write \(path)")
        }
    }

    func setKey(_ key: String, for id: String) throws {
        try write(Data(key.utf8), to: keyFile(id), mode: 0o400, owner: owner)
    }

    func setEnd(_ end: Int, for id: String) throws {
        try write(Data(String(end).utf8), to: onFile(id), mode: 0o644)
    }

    /// The text of a key file and the day it was written.
    private func key(at path: String) -> (String, Date)? {
        let file = open(path, O_RDONLY | O_NOFOLLOW)
        guard file >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: file, closeOnDealloc: true)
        var info = stat()
        guard fstat(file, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              let data = try? handle.readToEnd(), let text = String(data: data, encoding: .utf8) else { return nil }
        return (text.trimmingCharacters(in: .newlines), Date(timeIntervalSince1970: Double(info.st_mtimespec.tv_sec)))
    }

    /// Takes over what the key-proxy script kept: its key files, and the services added to its list, which has lines
    /// like "name|https://host|header|paths or all". What was usable stays switched on. Does nothing the second time.
    func takeOverOldFiles() throws {
        if FileManager.default.fileExists(atPath: servicesFile) { return }
        let list = "\(dir)/services", inScript = ["anthropic", "tavily", "firecrawl", "brave", "openai", "mistral", "github"]
        var own: [Service] = []
        for line in FileManager.default.fileExists(atPath: list) ? try String(contentsOfFile: list, encoding: .utf8).split(separator: "\n") : [] {
            let part = line.components(separatedBy: "|")
            guard part.count == 4, part[1].hasPrefix("https://"), part[3].contains(where: { $0 != " " }) else { throw Failure("unclear line in \(list): \(line)") }
            let paths = part[3] == "all" ? [] : part[3].split(separator: " ").map(String.init), host = String(part[1].dropFirst(8)).lowercased()
            var service = Service(id: part[0], title: part[0], host: host, header: part[2], paths: paths), problem: String?
            if let ours = known(part[0]), ours.host == host || inScript.contains(ours.id) {
                service.title = ours.title    // it may have its own limits there, but its key goes nowhere else
                problem = ours.host != host ? "Its usual address is \(ours.host)."
                    : own.contains { $0.id == service.id } ? "It is there twice." : Rules.problem(withTargetOf: service)
            } else { problem = Rules.problem(with: service, among: own, old: true) }
            if let problem {
                throw Failure("the service “\(part[0])” of the earlier list does not fit. \(problem) Nothing changed. "
                    + "Remove it with the earlier program (sudo \(dir)/key-proxy remove <name>), install again and add it in the window.")
            }
            own.append(service)
        }
        // The very first version had one key, for Claude, in "key". A newer one is never overwritten.
        if key(at: keyFile("anthropic")) == nil, let (old, _) = key(at: "\(dir)/private/key"), !old.isEmpty {
            try setKey(old, for: "anthropic")
        }
        let ownIDs = Set(own.map(\.id))
        var found = catalog.filter { !ownIDs.contains($0.id) } + own
        found = found.compactMap { service in
            var service = service
            if let (text, date) = key(at: keyFile(service.id)), !text.isEmpty {
                service.last4 = Rules.last4(of: text); service.added = date
            }
            return service.last4 != nil || ownIDs.contains(service.id) ? service : nil
        }
        for service in found { try setEnd(service.last4 == nil ? 0 : forever, for: service.id) }
        try save(found)
    }
}
