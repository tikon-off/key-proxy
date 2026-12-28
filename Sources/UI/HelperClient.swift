import Foundation
import Security
import Shared

/// Talks to root's helper. "privileged" takes the system's own channel: on the ordinary one a program of the
/// same user can answer under the helper's name and would be handed the key.
public final class HelperClient: Sendable {
    public init() {}

    private func call<T: Sendable>(_ otherwise: T, _ body: @escaping (HelperProtocol, @escaping (T) -> Void) -> Void) async -> T {
        let connection = NSXPCConnection(machServiceName: Place.helper, options: .privileged)
        connection.remoteObjectInterface = NSXPCInterface(with: HelperProtocol.self)
        connection.resume()
        defer { connection.invalidate() }
        return await withCheckedContinuation { done in
            let proxy = connection.remoteObjectProxyWithErrorHandler { _ in done.resume(returning: otherwise) }
            guard let helper = proxy as? HelperProtocol else { return done.resume(returning: otherwise) }
            body(helper) { done.resume(returning: $0) }
        }
    }

    /// Returns when the owner has answered the password window and the change is made or refused.
    public func change(_ change: Change) async -> Answer { await self.change(change) { _ in } }

    func change(_ change: Change, afterwards: (AuthorizationRef) -> Void) async -> Answer {
        var own: AuthorizationRef?, form = AuthorizationExternalForm()
        guard AuthorizationCreate(nil, nil, [], &own) == errAuthorizationSuccess, let own,
              AuthorizationMakeExternalForm(own, &form) == errAuthorizationSuccess,
              let request = try? JSONEncoder().encode(change) else {
            return Answer(error: String(localized: "The Mac could not ask for the password."))
        }
        defer { AuthorizationFree(own, [.destroyRights]) }
        let window = withUnsafeBytes(of: form) { Data($0) }
        let data = await call(Data()) { $0.change(request, authorization: window, reply: $1) }
        afterwards(own)
        return (try? JSONDecoder().decode(Answer.self, from: data))
            ?? Answer(error: String(localized: "Key Proxy's helper did not answer. Look at what changed and try again."))
    }

    public func switchOff(_ id: String) async -> Bool { await call(false) { $0.switchOff(id, reply: $1) } }

    public func stopIntercepting(_ id: String) async -> Bool { await call(false) { $0.stopIntercepting(id, reply: $1) } }

    public func agent(_ change: AgentChange) async -> Answer {
        let request = (try? JSONEncoder().encode(change)) ?? Data()
        let data = await call(Data()) { $0.agent(request, reply: $1) }
        return (try? JSONDecoder().decode(Answer.self, from: data))
            ?? Answer(error: String(localized: "Key Proxy's helper did not answer. Look at what changed and try again."))
    }

    public func health() async -> Health { await health { $0.health(reply: $1) } }
    public func restart() async -> Health { await health { $0.restart(reply: $1) } }

    /// Without the helper the window cannot know what runs, so it does not say "stopped" while the address still answers.
    private func health(_ body: @escaping (HelperProtocol, @escaping (Data) -> Void) -> Void) async -> Health {
        if let health = try? JSONDecoder().decode(Health.self, from: await call(Data(), body)) { return health }
        return await addressAnswers() ? Health(running: false, reason: String(localized: "Its helper does not answer."), unsure: true)
            : Health(running: false, reason: String(localized: "Its helper does not answer."))
    }

    /// Any answer at all, within 3 seconds in total, even from a program that sends one byte at a time.
    private func addressAnswers() async -> Bool {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.connectionProxyDictionary = [:]
        configuration.timeoutIntervalForResource = 3
        let session = URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        guard let url = URL(string: "http://\(Place.address)/") else { return false }
        return (try? await session.data(for: URLRequest(url: url, timeoutInterval: 2)).1) != nil
    }
}

private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? { nil }
}
