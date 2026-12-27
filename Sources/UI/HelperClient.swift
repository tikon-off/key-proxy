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
            return Answer(error: String(localized: "Mac не смог спросить пароль."))
        }
        defer { AuthorizationFree(own, [.destroyRights]) }
        let window = withUnsafeBytes(of: form) { Data($0) }
        let data = await call(Data()) { $0.change(request, authorization: window, reply: $1) }
        afterwards(own)
        return (try? JSONDecoder().decode(Answer.self, from: data))
            ?? Answer(error: String(localized: "Служебная часть Key Proxy не ответила. Посмотри, что изменилось, и попробуй ещё раз."))
    }

    public func switchOff(_ id: String) async -> Bool { await call(false) { $0.switchOff(id, reply: $1) } }

    public func health() async -> Health { await health { $0.health(reply: $1) } }
    public func restart() async -> Health { await health { $0.restart(reply: $1) } }

    private func health(_ body: @escaping (HelperProtocol, @escaping (Data) -> Void) -> Void) async -> Health {
        (try? JSONDecoder().decode(Health.self, from: await call(Data(), body)))
            ?? Health(running: false, reason: String(localized: "Её служебная часть не отвечает."))
    }
}
