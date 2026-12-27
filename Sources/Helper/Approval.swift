import Foundation
import Security
import Shared

/// What the password window says: the change first, then the key and where it goes.
/// Names stand in «», which a name cannot contain, so a name cannot pass for a part of the sentence.
func question(for change: Change, among services: [Service]) -> String {
    func term(_ t: Term) -> String {
        switch t { case .quarter: "на 15 минут"; case .hour: "на час"; case .untilOff: "до выключения" }
    }
    func service(_ id: String) -> Service? { services.first { $0.id == id } }
    func goes(_ last4: String?, _ s: Service?) -> String {
        last4.map { "Ключ \(Rules.dots($0)) будет уходить на \(s?.target ?? "")." } ?? "Запросы будут уходить на \(s?.target ?? ""), без ключа."
    }
    // First and plainly: an agent may have changed the address in our window a moment ago.
    func elsewhere(_ s: Service?) -> String {
        guard let s, let ours = s.ours, s.isElsewhere else { return "" }
        return "Адрес не обычный для \(ours.title): ключ будет уходить на \(s.target).\n"
    }
    switch change {
    case let .add(s, key, t):
        let open = s.paths.isEmpty ? " Открыто всё, что он разрешает." : s.opensMore ? " Открыто больше обычного." : ""
        return elsewhere(s) + "Добавить «\(s.title)» и включить \(term(t)).\n\(goes(key.isEmpty ? nil : Rules.last4(of: key), s))\(open)"
    case let .replace(id, key) where key.isEmpty:
        return "Убрать ключ «\(service(id)?.title ?? id)» \(service(id)?.dots ?? "").\n\(goes(nil, service(id)))"
    case let .replace(id, key):
        let s = service(id)
        return elsewhere(s) + "Заменить ключ «\(s?.title ?? id)».\nБыл \(s?.dots ?? ""), станет \(Rules.dots(Rules.last4(of: key))). Он будет уходить на \(s?.target ?? "")."
    case let .delete(id):
        if let s = service(id), s.last4 == nil || s.isLocal { return "Удалить «\(s.title)»\(s.last4 == nil ? "" : " и его ключ \(s.dots)").\nАгенты сразу потеряют доступ к нему через Key Proxy." }
        return "Удалить ключ «\(service(id)?.title ?? id)» \(service(id)?.dots ?? "").\nАгенты сразу потеряют доступ к сервису."
    case let .switchOn(id, t):
        let s = service(id)
        return "Включить «\(s?.title ?? id)» \(term(t)).\n\(goes(s?.last4, s))"
    }
}

enum Approval { case yes, cancelled, no }

/// macOS asks for the password in its own window, in the session the authorization came from.
func ask(_ text: String, authorization: Data) -> Approval {
    let right = "local.key-proxy.change"
    // Any program may add a right nobody has defined yet, so ours is written again before each question.
    // timeout 0, not shared: a password typed a moment ago, here or elsewhere, does not count.
    let rule: [String: Any] = ["class": "user", "group": "admin", "timeout": 0, "shared": false,
                               "allow-root": false, "authenticate-user": true, "tries": 3]
    var own: AuthorizationRef?
    guard AuthorizationCreate(nil, nil, [], &own) == errAuthorizationSuccess, let own else { return .no }
    defer { AuthorizationFree(own, []) }
    guard AuthorizationRightSet(own, right, rule as CFDictionary, nil, nil, nil) == errAuthorizationSuccess else { return .no }

    var form = AuthorizationExternalForm()
    guard authorization.count == MemoryLayout.size(ofValue: form) else { return .no }
    withUnsafeMutableBytes(of: &form) { _ = authorization.copyBytes(to: $0) }
    var caller: AuthorizationRef?
    guard AuthorizationCreateFromExternalForm(&form, &caller) == errAuthorizationSuccess, let caller else { return .no }
    defer { AuthorizationFree(caller, []) }

    let status = right.withCString { name in
        kAuthorizationEnvironmentPrompt.withCString { promptName in
            text.withCString { prompt in
                var item = AuthorizationItem(name: name, valueLength: 0, value: nil, flags: 0)
                var line = AuthorizationItem(name: promptName, valueLength: strlen(prompt),
                                             value: UnsafeMutableRawPointer(mutating: prompt), flags: 0)
                return withUnsafeMutablePointer(to: &item) { item in
                    withUnsafeMutablePointer(to: &line) { line in
                        var rights = AuthorizationRights(count: 1, items: item)
                        var environment = AuthorizationEnvironment(count: 1, items: line)
                        // destroyRights: without it the program that asked keeps the password's power and can
                        // become administrator with it, with no window at all.
                        return AuthorizationCopyRights(caller, &rights, &environment,
                                                       [.interactionAllowed, .extendRights, .destroyRights], nil)
                    }
                }
            }
        }
    }
    switch status {
    case errAuthorizationSuccess: return .yes
    case errAuthorizationCanceled: return .cancelled
    default: return .no
    }
}
