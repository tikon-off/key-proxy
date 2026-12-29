import Foundation

/// What was read of the whole log Caddy keeps: the current file and the ones put away before it.
struct Log: Sendable {
    var events: [Event] = []      // the newest first
    var latest = Latest()         // of each key and program, so that nobody has to look through `events` for it
    var start: Date?              // the first line that is still kept
    var damaged = 0               // lines that are not what Caddy writes: not counted
    var unreadable = false        // there is a log and this account cannot read it: what is here is not all
    var incomplete = false        // the files moved under the reading: nothing here is to be shown, but read again
}

/// The last requests of each key and of each program, "" standing for none, as in History.
struct Latest: Sendable {
    struct Of: Sendable {
        var recent: [Event] = []    // the newest first, three at most
        var judged: Event?          // the newest with our key: a subscription's own sign-in is not ours
        var refused: Event?         // the newest refusal with our key

        mutating func take(_ event: Event) {
            if recent.count < 3 { recent.append(event) }
            if event.ownSignIn { return }
            if judged == nil { judged = event }
            if refused == nil && event.isRefusal { refused = event }
        }
    }
    var keys: [String: Of] = [:], programs: [String: Of] = [:]

    init() {}
    /// `events`: the newest first.
    init(_ events: [Event]) {
        for event in events {
            keys[event.service ?? "", default: Of()].take(event)
            programs[event.agent ?? "", default: Of()].take(event)
        }
    }
}

/// Reads the log and remembers what it has read: after that only what was appended is parsed. Not thread-safe:
/// one reading at a time.
final class LogReader: @unchecked Sendable {
    struct File: Equatable, Sendable { var name: String, inode: Int, size: Int, written: Date, readable: Bool }
    struct Stamp: Equatable, Sendable {
        var files: [File] = [], unreadable = false
        var unsettled = false    // the folder changed each time we looked
    }

    private struct Part { var read = 0, events: [Event] = [], start: Date?, damaged = 0 }
    private enum Outcome { case read, denied, moved }
    private var parts: [Int: Part] = [:]    // by inode: a file keeps it when it is put away under another name
    private var count = 0                   // ids given out so far
    private let folder: String
    var listed: () -> Void = {}             // for the tests: between the names of the folder and the look at each

    init(dir: String) { folder = "\(dir)/log" }

    /// The log's files, the oldest first, as two looks in a row found them: Caddy renames and deletes while we
    /// look, and a single look can miss the file just put away. Cheap: nothing is opened.
    func stamp() -> Stamp {
        var before = look()
        for _ in 0..<4 {
            let now = look()
            if !before.unsettled && !now.unsettled && before.files.map(\.name) == now.files.map(\.name)
                && before.files.map(\.inode) == now.files.map(\.inode) { return now }    // they may have grown
            before = now
        }
        before.unsettled = true
        return before
    }

    private func look() -> Stamp {
        let manager = FileManager.default
        let names: [String]
        do { names = try manager.contentsOfDirectory(atPath: folder) }
        catch { return Stamp(unreadable: (error as NSError).code != NSFileReadNoSuchFileError) }
        listed()
        var stamp = Stamp()
        // A file put away is named after the time, "key-proxy-<time>.log", which sorts before "key-proxy.log".
        for name in names.filter({ $0.hasSuffix(".log") }).sorted() {
            let path = "\(folder)/\(name)"
            guard let of = try? manager.attributesOfItem(atPath: path), let inode = of[.systemFileNumber] as? Int,
                  let size = of[.size] as? Int, let written = of[.modificationDate] as? Date else { stamp.unsettled = true; continue }
            // A change of rights changes neither size nor time.
            stamp.files.append(File(name: name, inode: inode, size: size, written: written, readable: access(path, R_OK) == 0))
        }
        return stamp
    }

    /// How many bytes of these files are still to be parsed.
    func backlog(_ stamp: Stamp) -> Int {
        stamp.files.reduce(0) { sum, file in
            let read = parts[file.inode]?.read ?? 0
            return sum + (file.size < read ? file.size : file.size - read)
        }
    }

    func read(_ stamp: Stamp) -> Log {
        var log = Log(unreadable: stamp.unreadable, incomplete: stamp.unsettled)
        var next: [Int: Part] = [:]
        for file in stamp.files {
            var part = parts[file.inode] ?? Part()
            if file.size < part.read { part = Part() }    // shorter than it was: not the same text
            if file.size > part.read {
                switch append(to: &part, from: file) {
                case .read: break
                case .denied: log.unreadable = true
                case .moved: log.incomplete = true
                }
            }
            next[file.inode] = part
        }
        // After a reading that failed, what was read before is still wanted.
        if log.incomplete { parts.merge(next) { $1 }; return log }
        parts = next
        let ordered = stamp.files.compactMap { next[$0.inode] }
        log.start = ordered.lazy.compactMap(\.start).first
        log.damaged = ordered.reduce(0) { $0 + $1.damaged }
        log.events.reserveCapacity(ordered.reduce(0) { $0 + $1.events.count })
        for part in ordered.reversed() { log.events += part.events.reversed() }
        log.latest = Latest(log.events)
        return log
    }

    /// Takes the whole lines written since the last time: the last one may still be on its way.
    private func append(to part: inout Part, from listed: File) -> Outcome {
        let descriptor = open("\(folder)/\(listed.name)", O_RDONLY)
        if descriptor < 0 { return errno == ENOENT ? .moved : .denied }
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        // Put away since it was listed, its name is another file's now.
        var found = stat()
        guard fstat(descriptor, &found) == 0, Int(found.st_ino) == listed.inode else { return .moved }
        guard (try? file.seek(toOffset: UInt64(part.read))) != nil, let data = try? file.readToEnd() else { return .denied }
        guard let end = data.lastIndex(of: 10) else { return .read }
        let lines = data[...end].split(separator: 10)
        if part.start == nil { part.start = lines.lazy.compactMap { Event.time(of: $0) }.first }
        part.read += end - data.startIndex + 1
        // Several cores: 15 MB are some fifty thousand lines.
        let size = 2000, chunks = (lines.count + size - 1) / size
        var parsed = [(events: [Event], damaged: Int)](repeating: ([], 0), count: chunks)
        parsed.withUnsafeMutableBufferPointer { into in
            nonisolated(unsafe) let into = into
            DispatchQueue.concurrentPerform(iterations: chunks) { chunk in
                for line in lines[chunk * size ..< min(lines.count, (chunk + 1) * size)] {
                    if let event = Event(json: line) { into[chunk].events.append(event) }
                    else if Event.time(of: line) == nil { into[chunk].damaged += 1 }    // not one of Caddy's other lines
                }
            }
        }
        for chunk in parsed {
            part.damaged += chunk.damaged
            for var event in chunk.events {
                event.id = count; count += 1
                part.events.append(event)
            }
        }
        return .read
    }
}
