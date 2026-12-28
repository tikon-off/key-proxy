import Foundation
import Shared

enum Verdict { case accepted, refused, unknown, noFreeRequest }

/// A key goes only to the service itself: no redirects, no web proxy, nothing kept.
private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? { nil }
}

/// Asks the service with a request that costs nothing. `caught`: this Mac itself would answer for its host.
func tryKey(_ key: String, for service: Service, caught: Bool = false) -> Verdict {
    let free = ["anthropic": "/v1/messages/count_tokens", "openai": "/v1/models", "mistral": "/v1/models",
                "gemini": "/v1beta/openai/models", "deepseek": "/user/balance", "kimi-api": "/v1/models", "kimi-api-china": "/v1/models",
                "kimi-code": "/coding/v1/models", "kimi-code-china": "/coding/v1/models", "openrouter": "/api/v1/key",
                "opencode-go": "/inference/go/v1/models", "tavily": "/usage", "firecrawl": "/v2/team/credit-usage",
                "exa": "/search",    // without a question: a good key is told that one is missing
                "github": "/rate_limit"]
    let vendor = service.isElsewhere ? "" : service.ours?.id ?? ""    // at another address the answer would prove nothing
    guard let path = service.isLocal ? "/v1/models" : free[vendor],
          let url = URL(string: "\(service.scheme)\(service.host)\(path)") else { return .noFreeRequest }
    var request = URLRequest(url: url, timeoutInterval: 20)
    let header = service.header.components(separatedBy: ": ")
    if !key.isEmpty { request.setValue(header.count > 1 ? "\(header[1]) \(key)" : key, forHTTPHeaderField: header[0]) }
    request.setValue("KeyProxy", forHTTPHeaderField: "User-Agent")
    if let body = ["anthropic": #"{"model":"claude-haiku-5-5","messages":[{"role":"user","content":"Hi"}]}"#, "exa": "{}"][vendor] {
        request.httpMethod = "POST"
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = Data(body.utf8)
    }
    return verdict(caught ? directStatus(of: request) : status(of: request), vendor: vendor, local: service.isLocal)
}

private func status(of request: URLRequest) -> Int {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.connectionProxyDictionary = [:]
    let session = URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
    defer { session.invalidateAndCancel() }
    let done = DispatchSemaphore(value: 0)
    var status = 0
    session.dataTask(with: request) { _, response, _ in
        status = (response as? HTTPURLResponse)?.statusCode ?? 0
        done.signal()
    }.resume()
    done.wait()
    return status
}

/// The same request to the address the name servers give, past /etc/resolver. curl checks the certificate
/// against the name; the key goes to it on its input, not as an argument.
private func directStatus(of request: URLRequest) -> Int {
    guard let host = request.url?.host else { return 0 }
    let found = run("/usr/bin/dig", "+short", "+time=5", "+tries=2", host, "A", host, "AAAA").text
    let addresses = publicAddresses(in: found)
    if addresses.isEmpty { return 0 }
    let answer = run("/usr/bin/curl", "-q", "-K", "-", input: curlSettings(for: request, at: addresses))
    return Int(answer.text.suffix(3)) ?? 0
}

/// The addresses among the lines of `dig +short`, which has names of aliases too. None of this Mac itself.
func publicAddresses(in dig: String) -> [String] {
    dig.split(separator: "\n").map(String.init).filter { line in
        var four = in_addr(), six = in6_addr()
        if inet_pton(AF_INET, line, &four) == 1 { return !line.hasPrefix("127.") && line != "0.0.0.0" }
        return inet_pton(AF_INET6, line, &six) == 1 && line != "::1" && line != "::"
    }
}

/// curl's config file: no redirects are followed unless asked, and no web proxy is used.
func curlSettings(for request: URLRequest, at addresses: [String]) -> String {
    func quoted(_ text: String) -> String { "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\"" }
    let list = addresses.map { $0.contains(":") ? "[\($0)]" : $0 }.joined(separator: ",")
    var lines = ["url = \(quoted(request.url?.absoluteString ?? ""))", "resolve = \(quoted("\(request.url?.host ?? ""):443:\(list)"))",
                 "noproxy = \"*\"", "proto = \"=https\"", "silent", "max-time = 20", "output = \"/dev/null\"", "write-out = \"%{http_code}\""]
    for (name, value) in (request.allHTTPHeaderFields ?? [:]).sorted(by: { $0.key < $1.key }) { lines.append("header = \(quoted("\(name): \(value)"))") }
    if let body = request.httpBody { lines.append("data = \(quoted(String(decoding: body, as: UTF8.self)))") }
    return lines.joined(separator: "\n") + "\n"
}

/// What the answer to the free request says about the key. Only an answer that needs a good key counts as acceptance.
func verdict(_ status: Int, vendor: String, local: Bool) -> Verdict {
    switch status {
    case 401, 403: return .refused
    case 400 where vendor == "gemini": return .refused    // so Google calls a wrong key
    case let code where local: return 200..<300 ~= code ? .accepted : .noFreeRequest    // it may not be running now
    case 200..<300: return .accepted
    // Out of credit, or a question left out on purpose; for Claude a retired model: the key itself is good.
    case 400, 402, 422: return .accepted
    case 404 where vendor == "anthropic": return .accepted
    default: return .unknown    // too many requests, a moved address, anything else: says nothing about the key
    }
}
