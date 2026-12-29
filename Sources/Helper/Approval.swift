import Foundation
import Security
import Shared

/// What the password window says: the change first, then the key and where it goes.
/// Names stand in “”, which a name cannot contain, so a name cannot pass for a part of the sentence.
func question(for change: Change, among services: [Service], calendar: Calendar = .ofThisMac()) -> String {
    func term(_ t: Term) -> String {
        switch t {
        case .quarter: return "for 15 minutes"
        case .hour: return "for 1 hour"
        case .day: return "for 1 day"
        case .week: return "for 1 week"
        case .month: return "for 1 month"
        case .untilOff: return "until switched off"
        case .until:    // the day is read back from the very time the file will hold
            let format = DateFormatter(); format.locale = Locale(identifier: "en_US_POSIX")
            format.calendar = calendar; format.timeZone = calendar.timeZone; format.dateFormat = "MMMM d, yyyy"
            return "through " + format.string(from: Date(timeIntervalSince1970: Double(t.end(from: Date(), calendar: calendar) - 1)))
        }
    }
    func service(_ id: String) -> Service? { services.first { $0.id == id } }
    func goes(_ last4: String?, _ s: Service?) -> String {
        last4.map { "Key \(Rules.dots($0)) will be sent to \(s?.target ?? "")." } ?? "Requests will go to \(s?.target ?? ""), without a key."
    }
    // First and plainly: an agent may have changed the address in our window a moment ago.
    func elsewhere(_ s: Service?) -> String {
        guard let s, let ours = s.ours, s.isElsewhere else { return "" }
        return "Not the usual address of \(ours.title): the key will be sent to \(s.target).\n"
    }
    func open(_ s: Service?) -> String {
        guard let s else { return "" }
        return s.paths.isEmpty ? " Everything the key allows is open." : s.opensMore ? " More is open than usual." : ""
    }
    switch change {
    case let .add(s, key, t):
        return elsewhere(s) + "Add “\(s.title)” and switch it on \(term(t)).\n\(goes(key.isEmpty ? nil : Rules.last4(of: key), s))\(open(s))"
    case let .replace(id, key) where key.isEmpty:
        return "Remove the key of “\(service(id)?.title ?? id)” \(service(id)?.dots ?? "").\n\(goes(nil, service(id)))"
    case let .replace(id, key):
        let s = service(id)
        return elsewhere(s) + "Replace the key of “\(s?.title ?? id)”.\nWas \(s?.dots ?? ""), will be \(Rules.dots(Rules.last4(of: key))). It will be sent to \(s?.target ?? "")."
    case let .delete(id):
        if let s = service(id), s.last4 == nil || s.isLocal { return "Delete “\(s.title)”\(s.last4 == nil ? "" : " and its key \(s.dots)").\nAgents lose access to it through Key Proxy at once." }
        return "Delete the key of “\(service(id)?.title ?? id)” \(service(id)?.dots ?? "").\nAgents lose access to the service at once."
    case let .intercept(id):
        let s = service(id), host = s?.host ?? id
        let claude = host == anthropicHost    // only there is a subscription's sign-in let through
        return elsewhere(s) + "Catch \(host) for every program on this Mac.\nAny program that calls \(host) will reach Key Proxy instead, and its requests will carry key \(s?.dots ?? "") while “\(s?.title ?? id)” is on; web pages in browsers are refused. Programs that use their own key there will use this one.\(open(s))\nOther ports of that name also lead to this Mac and are not served."
            + (claude ? "\nClaude Code signed in with a subscription keeps its own sign-in and is not charged to this key." : "")
    case let .switchOn(id, t):
        let s = service(id)
        return elsewhere(s) + "Switch on “\(s?.title ?? id)” \(term(t)).\n\(goes(s?.last4, s))\(open(s))"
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
