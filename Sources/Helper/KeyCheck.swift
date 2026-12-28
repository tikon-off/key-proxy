import Foundation
import Shared

enum Verdict { case accepted, refused, unknown, noFreeRequest }

/// A key goes only to the service itself: no redirects, no web proxy, nothing kept.
private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? { nil }
}

/// Asks the service with a request that costs nothing.
func tryKey(_ key: String, for service: Service) -> Verdict {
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
    return verdict(status, vendor: vendor, local: service.isLocal)
}

/// What the answer to the free request says about the key. Only an answer that needs a good key counts as acceptance.
func verdict(_ status: Int, vendor: String, local: Bool) -> Verdict {
    switch status {
    case 401, 403: return .refused
    case 400 where vendor == "gemini": return .refused    // so Google calls a wrong key
    case let code where local: return 200..<300 ~= code ? .accepted : .noFreeRequest    // it may not be running now
    case 200..<300: return .accepted
    case 429: return .unknown    // too many requests: says nothing about the key
    case 404 where vendor != "anthropic": return .unknown    // the free address has moved; Claude's 404 is a retired model
    case 400..<500: return .accepted    // out of credit, a retired model, or a question left out on purpose: the key itself is good
    default: return .unknown
    }
}
