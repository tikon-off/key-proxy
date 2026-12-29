import Foundation

/// What was read of the whole log Caddy keeps: the current file and the ones put away before it.
struct Log: Sendable {
    var events: [Event] = []      // the newest first
    var start: Date?              // the first line that is still kept
    var trimmed = false           // older files may have been deleted
    var unreadable = false        // there is a log and this account cannot read it: what is here is not all
}

/// Reads the log and remembers what it has read: after that only what was appended is parsed. Not thread-safe:
/// one reading at a time.
final class LogReader: @unchecked Sendable {
    struct File: Equatable, Sendable { var name: String, inode: Int, size: Int, written: Date }
    struct Stamp: Equatable, Sendable { var files: [File] = [], unreadable = false }

    /// Caddy keeps this many files besides the current one (`roll_keep` in the Caddyfile).
    static let kept = 2

    private struct Part { var read = 0, events: [Event] = [], start: Date? }
    private var parts: [Int: Part] = [:]    // by inode: a file keeps it when it is put away under another name
    private var count = 0                   // ids given out so far
    private let folder: String

    init(dir: String) { folder = "\(dir)/log" }

    /// The log's files, the oldest first. Cheap: nothing is opened.
    func stamp() -> Stamp {
        let manager = FileManager.default
        let names: [String]
        do { names = try manager.contentsOfDirectory(atPath: folder) }
        catch { return Stamp(unreadable: (error as NSError).code != NSFileReadNoSuchFileError) }
        // A file put away is named after the time, "key-proxy-<time>.log", which sorts before "key-proxy.log".
        return Stamp(files: names.filter { $0.hasSuffix(".log") }.sorted().compactMap { name in
            guard let of = try? manager.attributesOfItem(atPath: "\(folder)/\(name)"), let inode = of[.systemFileNumber] as? Int,
                  let size = of[.size] as? Int, let written = of[.modificationDate] as? Date else { return nil }
            return File(name: name, inode: inode, size: size, written: written)
        })
    }

    /// How many bytes of these files are still to be parsed.
    func backlog(_ stamp: Stamp) -> Int {
        stamp.files.reduce(0) { sum, file in
            let read = parts[file.inode]?.read ?? 0
            return sum + (file.size < read ? file.size : file.size - read)
        }
    }

    func read(_ stamp: Stamp) -> Log {
        var log = Log(trimmed: stamp.files.count > Self.kept, unreadable: stamp.unreadable)
        var next: [Int: Part] = [:]
        for file in stamp.files {
            var part = parts[file.inode] ?? Part()
            if file.size < part.read { part = Part() }    // shorter than it was: not the same text
            if file.size > part.read && !append(to: &part, from: file) { log.unreadable = true }
            next[file.inode] = part
        }
        parts = next
        let ordered = stamp.files.compactMap { next[$0.inode] }
        log.start = ordered.lazy.compactMap(\.start).first
        log.events.reserveCapacity(ordered.reduce(0) { $0 + $1.events.count })
        for part in ordered.reversed() { log.events += part.events.reversed() }
        return log
    }

    /// Takes the whole lines written since the last time: the last one may still be on its way.
    private func append(to part: inout Part, from listed: File) -> Bool {
        guard let file = FileHandle(forReadingAtPath: "\(folder)/\(listed.name)") else { return false }
        defer { try? file.close() }
        // Put away since it was listed, its name is another file's now: the next look at the folder finds both.
        var found = stat()
        guard fstat(file.fileDescriptor, &found) == 0, Int(found.st_ino) == listed.inode else { return true }
        guard (try? file.seek(toOffset: UInt64(part.read))) != nil, let data = try? file.readToEnd() else { return false }
        guard let end = data.lastIndex(of: 10) else { return true }
        let lines = data[...end].split(separator: 10)
        if part.read == 0 { part.start = lines.first.flatMap { Event.time(of: $0) } }
        part.read += end - data.startIndex + 1
        // Several cores: 15 MB are some fifty thousand lines.
        let size = 2000, chunks = (lines.count + size - 1) / size
        var parsed = [[Event]](repeating: [], count: chunks)
        parsed.withUnsafeMutableBufferPointer { into in
            nonisolated(unsafe) let into = into
            DispatchQueue.concurrentPerform(iterations: chunks) { chunk in
                into[chunk] = lines[chunk * size ..< min(lines.count, (chunk + 1) * size)].compactMap { Event(json: $0) }
            }
        }
        for var event in parsed.joined() {
            event.id = count; count += 1
            part.events.append(event)
        }
        return true
    }
}
