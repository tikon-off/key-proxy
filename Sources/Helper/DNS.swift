import Foundation
import Shared

/// The answer of our name service: the caught hosts are this Mac, everything else does not exist. macOS asks it
/// only for the names a file in /etc/resolver points here. nil: not a plain question, so nothing is sent.
func dnsAnswer(_ query: [UInt8], names: Set<String>) -> [UInt8]? {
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
    let listed = names.contains(labels.joined(separator: "."))
    let address: [UInt8]? = !listed ? nil : type == 1 ? [127, 0, 0, 1] : type == 28 ? [UInt8](repeating: 0, count: 15) + [1] : nil
    var answer: [UInt8] = [query[0], query[1], 0x84 | (query[2] & 1), listed ? 0 : 3]    // ours; 3 is "no such name"
    answer += [0, 1, 0, address == nil ? 0 : 1, 0, 0, 0, 0]
    answer += question
    if let address {
        answer += [0xC0, 12, 0, UInt8(type), 0, 1, 0, 0, 0, 30, 0, UInt8(address.count)]    // the name above, 30 seconds
        answer += address
    }
    return answer
}

/// What launchd runs as local.key-proxy.dns, under the account "nobody".
func serveNames(list: String = "\(Place.dir)/\(Place.intercepted)") -> Never {
    let file = socket(AF_INET, SOCK_DGRAM, 0)
    var own = sockaddr_in()
    own.sin_len = UInt8(MemoryLayout<sockaddr_in>.size); own.sin_family = sa_family_t(AF_INET)
    own.sin_port = Place.nameServicePort.bigEndian; own.sin_addr.s_addr = inet_addr("127.0.0.1")
    let bound = withUnsafePointer(to: &own) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(file, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
    guard file >= 0, bound == 0 else { exit(1) }    // launchd tries again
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
        guard let answer = dnsAnswer(Array(query[0..<count]), names: names) else { continue }
        _ = withUnsafePointer(to: &from) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { sendto(file, answer, answer.count, 0, $0, size) } }
    }
}
