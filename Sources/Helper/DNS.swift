import Foundation
import Shared

enum NameDecision: Equatable {
    case answer([UInt8])
    case forward    // not ours: the Mac's own name server knows
}

/// What our name service does with a question: the caught hosts are this Mac, their subdomains are asked further,
/// and any other name is refused: macOS asks us only for the names a file in /etc/resolver points here, so another
/// name comes from a program that would use us as a way out, past a sandbox that leaves it only this Mac.
/// nil: not a plain question, so nothing is sent.
func dnsAnswer(_ query: [UInt8], names: Set<String>) -> NameDecision? {
    // Header: two bytes of id, two of flags, then the counts of questions, answers, authorities and additions.
    guard query.count >= 17, query.count <= 512,
          query[2] & 0xF8 == 0,                                     // a question, of the ordinary kind
          query[4] == 0, query[5] == 1, query[6...9].allSatisfy({ $0 == 0 }) else { return nil }
    var at = 12, labels: [String] = []
    while at < query.count, query[at] != 0 {
        let length = Int(query[at])
        guard length < 64, at + length < query.count else { return nil }    // 64 and up is a pointer or unknown
        let label = query[(at + 1)...(at + length)]
        guard !label.contains(UInt8(ascii: ".")) else { return nil }
        labels.append(String(decoding: label, as: UTF8.self).lowercased())
        at += length + 1
    }
    guard at + 5 <= query.count, at - 12 < 255, query[at + 3] == 0, query[at + 4] == 1 else { return nil }    // class IN
    let question = query[12...(at + 4)], type = Int(query[at + 1]) << 8 | Int(query[at + 2])
    let name = labels.joined(separator: ".")
    if !names.contains(name) {
        return names.contains(where: { name.hasSuffix(".\($0)") }) ? .forward : .answer(failure(query, code: 5))
    }
    let address: [UInt8]? = type == 1 ? [127, 0, 0, 1] : type == 28 ? [UInt8](repeating: 0, count: 15) + [1] : nil
    var answer: [UInt8] = [query[0], query[1], 0x84 | (query[2] & 1), 0]    // ours, no error
    answer += [0, 1, 0, address == nil ? 0 : 1, 0, 0, 0, 0]
    answer += question
    if let address {
        answer += [0xC0, 12, 0, UInt8(type), 0, 1, 0, 0, 0, 30, 0, UInt8(address.count)]    // the name above, 30 seconds
        answer += address
    }
    return .answer(answer)
}

/// "The server failed": the question itself, marked as an answer.
func serverFailure(_ query: [UInt8]) -> [UInt8] { failure(query, code: 2) }

/// The question itself, marked as an answer with that error: 2 the server failed, 5 refused.
func failure(_ query: [UInt8], code: UInt8) -> [UInt8] {
    var answer = query
    answer[2] = 0x80 | (query[2] & 1); answer[3] = 0x80 | code
    return answer
}

/// The first name server of resolv.conf that is not this Mac: we must never ask ourselves.
func upstream(in resolvConf: String) -> String? {
    resolvConf.split(separator: "\n").lazy.map { $0.split(whereSeparator: \.isWhitespace).map(String.init) }
        .first { $0.count >= 2 && $0[0] == "nameserver" && !["127.0.0.1", "::1", "0.0.0.0", "::"].contains($0[1]) }?[1]
}

/// Asks that server and returns what it says, as it is; nil after 2 seconds.
func ask(_ server: String, _ query: [UInt8], port: String = "53") -> [UInt8]? {
    var hints = addrinfo(), found: UnsafeMutablePointer<addrinfo>?
    hints.ai_flags = AI_NUMERICHOST; hints.ai_socktype = SOCK_DGRAM
    guard getaddrinfo(server, port, &hints, &found) == 0, let found else { return nil }
    defer { freeaddrinfo(found) }
    let file = socket(found.pointee.ai_family, SOCK_DGRAM, 0)
    guard file >= 0 else { return nil }
    defer { close(file) }
    var wait = timeval(tv_sec: 2, tv_usec: 0)
    setsockopt(file, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
    // Connected, so only that server's datagrams come in.
    guard connect(file, found.pointee.ai_addr, found.pointee.ai_addrlen) == 0, send(file, query, query.count, 0) == query.count else { return nil }
    var answer = [UInt8](repeating: 0, count: 65_535)
    let count = recv(file, &answer, answer.count, 0)
    guard count >= 12, answer[0] == query[0], answer[1] == query[1], answer[2] & 0x80 != 0 else { return nil }
    return Array(answer[0..<count])
}

/// The socket launchd holds for us: no program can take the port while we are away.
private func socketFromLaunchd() -> Int32? {
    var files: UnsafeMutablePointer<Int32>?, count = 0
    let status = withUnsafeMutablePointer(to: &files) {    // C says the pointer filled in is never null
        $0.withMemoryRebound(to: UnsafeMutablePointer<Int32>.self, capacity: 1) { launch_activate_socket("Listeners", $0, &count) }
    }
    guard status == 0, let files else { return nil }
    defer { free(files) }
    guard count > 0 else { return nil }
    _ = fcntl(files[0], F_SETFL, fcntl(files[0], F_GETFL) & ~O_NONBLOCK)    // or the loop below would spin
    return files[0]
}

/// What launchd runs as local.key-proxy.dns, under the account "nobody".
func serveNames(list: String = "\(Place.dir)/\(Place.intercepted)") -> Never {
    guard let file = socketFromLaunchd() else { exit(1) }
    let forwards = DispatchSemaphore(value: 32)    // so a slow server cannot pile up threads
    var names: Set<String> = [], read: timespec?
    var query = [UInt8](repeating: 0, count: 513)    // one more than allowed, to tell a longer one
    while true {
        var from = sockaddr_storage(), size = socklen_t(MemoryLayout<sockaddr_storage>.size)
        let count = withUnsafeMutablePointer(to: &from) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { recvfrom(file, &query, query.count, 0, $0, &size) } }
        guard count > 0 else { continue }
        var info = stat()
        let changed = stat(list, &info) == 0 ? info.st_mtimespec : timespec()
        if changed.tv_sec != read?.tv_sec || changed.tv_nsec != read?.tv_nsec {
            read = changed
            let text = (try? String(contentsOfFile: list, encoding: .utf8)) ?? ""
            names = Set(text.split(separator: "\n").prefix(50).map { $0.lowercased() })
        }
        let question = Array(query[0..<count]), asker = from, length = size
        func reply(_ answer: [UInt8]) {
            var asker = asker
            _ = withUnsafePointer(to: &asker) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { sendto(file, answer, answer.count, 0, $0, length) } }
        }
        switch dnsAnswer(question, names: names) {
        case nil: continue
        case let .answer(answer): reply(answer)
        case .forward:    // beside the loop: the caught names must not wait for another server
            if forwards.wait(timeout: .now()) != .success { reply(serverFailure(question)); continue }
            DispatchQueue.global().async {
                let server = (try? String(contentsOfFile: "/etc/resolv.conf", encoding: .utf8)).flatMap(upstream(in:))
                reply(server.flatMap { ask($0, question) } ?? serverFailure(question))
                forwards.signal()
            }
        }
    }
}
