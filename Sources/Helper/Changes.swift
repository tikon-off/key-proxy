import Foundation
import Shared

/// Makes the changes. Everything is checked before the password is asked, so the window shows what will happen.
final class Changes {
    let store: Store
    let caddy: Caddy
    private let lock = NSLock()    // one change at a time, or an agent could slip its own window over the owner's
    init(_ store: Store) { self.store = store; caddy = Caddy(store: store) }

    func perform(_ asked: Change, authorization: Data) -> Answer {
        guard lock.try() else { return Answer(error: "The Mac is already asking for the password for another change.") }
        defer { lock.unlock() }
        do {
            let services = try store.services()
            let change = try checked(asked, services)
            switch ask(question(for: change, among: services), authorization: authorization) {
            case .yes: return Answer(checked: try make(change, services))
            case .cancelled: return Answer(cancelled: true)
            case .no: return Answer(error: "The password was not accepted. Nothing changed.")
            }
        } catch {
            return Answer(error: (error as? Failure)?.text ?? "Failed: \(error.localizedDescription)")
        }
    }

    func checked(_ change: Change, _ services: [Service]) throws -> Change {
        func need(_ id: String) throws -> Service {
            guard let service = services.first(where: { $0.id == id }) else { throw Failure("There is no such service.") }
            return service
        }
        func check(_ key: String, _ service: Service) throws {
            if let problem = Rules.problem(withKey: key, for: service) { throw Failure(problem) }
        }
        switch change {
        case let .add(given, key, term):
            var service = given    // the owner may have changed what our list says, so all of it is checked like an own one
            if let vendor = given.vendor {
                guard let ours = known(vendor) else { throw Failure("Malformed request.") }
                service.kind = ours.kind
            }
            if service.isLocal { service.base = "/v1" }
            if service.paths.isEmpty && (service.sort == .model || service.isLocal) { service.paths = service.usualPaths }    // never open whole
            service.claude = service.sort != .model && !service.isLocal ? nil
                : service.isElsewhere || service.ours == nil ? Service.model(id: "", title: "", host: "", base: service.base ?? "").claude : service.ours?.claude
            if let problem = Rules.problem(with: service, among: services) { throw Failure(problem) }
            if !(key.isEmpty && service.isLocal) { try check(key, service) }
            service.last4 = nil; service.added = nil
            return .add(service, key: key, term)
        case let .replace(id, key):
            let service = try need(id)
            if key.isEmpty && service.isLocal && service.last4 != nil { break }
            try check(key, service)
        case let .delete(id): _ = try need(id)
        case let .switchOn(id, _):
            if try !need(id).isReady { throw Failure("The service has no key.") }
        }
        return change
    }

    /// Returns whether the service itself accepted the new key.
    private func make(_ change: Change, _ services: [Service]) throws -> Bool {
        switch change {
        case let .switchOn(id, term):
            try store.setEnd(term.end(from: Date()), for: id)
            return false

        case .add(var service, let key, let term):
            let checked = try accept(key, for: service)
            service.last4 = key.isEmpty ? nil : Rules.last4(of: key); service.added = Date()
            do {
                if !key.isEmpty { try store.setKey(key, for: service.id) }
                try store.setEnd(term.end(from: Date()), for: service.id)
                try store.save(services + [service])    // listed before Caddy uses it, so whatever stops the helper, the window shows it
                try caddy.apply(services + [service])
            } catch {
                try? store.save(services)
                try? caddy.apply(services)
                forget(service.id)
                throw error
            }
            return checked

        case let .replace(id, key):
            guard let index = services.firstIndex(where: { $0.id == id }) else { throw Failure("There is no such service.") }
            let checked = try accept(key, for: services[index])    // the old key stays until the service takes the new one
            var new = services
            new[index].last4 = key.isEmpty ? nil : Rules.last4(of: key); new[index].added = Date()
            let first = (services[index].last4 == nil) != key.isEmpty    // then Caddy has to learn that there is a key, or none
            do {
                try store.save(new)
                if first { try caddy.apply(new) }
                if key.isEmpty { unlink(store.keyFile(id)) } else { try store.setKey(key, for: id) }    // last: until here the old key is in use
            } catch {
                try? store.save(services)
                if first { try? caddy.apply(services) }
                throw error
            }
            return checked

        case let .delete(id):
            try store.setEnd(0, for: id)    // off first: from here on nothing goes out, whatever fails below
            let rest = services.filter { $0.id != id }
            do { try caddy.apply(rest) } catch {
                throw Failure("The service is off, but its key could not be deleted. Try again.")
            }
            try store.save(rest)
            forget(id)
            return false
        }
    }

    private func accept(_ key: String, for service: Service) throws -> Bool {
        switch tryKey(key, for: service) {
        case .accepted: return true
        case .noFreeRequest: return false
        case .refused where key.isEmpty: throw Failure("\(service.title) wants a key. Enter the one set in the model's app. Nothing changed.")
        case .refused: throw Failure("\(service.title) did not accept this key. Nothing changed.")
        case .unknown: throw Failure("Could not check the key: \(service.title) gave no clear answer. Nothing changed. Try again later.")
        }
    }

    private func forget(_ id: String) {
        unlink(store.keyFile(id))
        unlink(store.onFile(id))
    }

    /// Without a password, and also while a password window is open.
    func switchOff(_ id: String) -> Bool {
        guard let services = try? store.services(), services.contains(where: { $0.id == id }) else { return false }
        return (try? store.setEnd(0, for: id)) != nil
    }
}
