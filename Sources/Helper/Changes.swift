import Foundation
import Shared

/// Makes the changes. Everything is checked before the password is asked, so the window shows what will happen.
final class Changes {
    let store: Store
    let caddy: Caddy
    private let lock = NSLock()    // one change at a time, or an agent could slip its own window over the owner's
    var obstacle: () -> String?    // why nothing can be caught now; tests put their own here
    init(_ store: Store) {
        let caddy = Caddy(store: store)
        self.store = store; self.caddy = caddy
        obstacle = { caddy.obstacle() }
    }

    /// "Start Again": under the same lock, or it could restart Caddy in the middle of a change.
    func restart() -> Health {
        guard lock.try() else { return caddy.health() }
        defer { lock.unlock() }
        return (try? caddy.restart()) ?? Health(running: false, reason: "The settings are damaged: install the program again.")
    }

    /// Without a password, like switching off: it only takes away what is reachable.
    func stopIntercepting(_ id: String) -> Bool {
        guard lock.try() else { return false }
        defer { lock.unlock() }
        guard let services = try? store.services(), services.contains(where: { $0.id == id }) else { return false }
        return (try? release(id, services)) != nil
    }

    /// Without a password, see AgentChange. Under the lock, as everything that writes Caddy's configuration.
    func agent(_ asked: AgentChange) -> Answer {
        guard lock.try() else { return Answer(error: "Finish the change that is waiting for the password first.") }
        defer { lock.unlock() }
        do {
            let services = try store.services(), old = store.agents()
            let (new, word) = try changed(old, asked, services)
            try store.save(new)
            do { try caddy.apply(services) } catch {
                try? store.save(old)
                try? caddy.apply(services)
                throw error
            }
            return Answer(word: word)
        } catch {
            return Answer(error: (error as? Failure)?.text ?? "Failed: \(error.localizedDescription)")
        }
    }

    /// The list after the change, and the word of the agent added or renamed. Everything asked is checked here.
    func changed(_ agents: [Agent], _ asked: AgentChange, _ services: [Service]) throws -> ([Agent], String?) {
        var agents = agents
        func index(of word: String) throws -> Int {
            guard let index = agents.firstIndex(where: { $0.word == word }) else { throw Failure("There is no such program.") }
            return index
        }
        switch asked {
        case let .add(program, given, closed):
            if let problem = Rules.problem(withProgram: program) { throw Failure(problem) }
            if agents.count >= 200 { throw Failure("There are 200 programs already: delete one first.") }
            let word = given ?? Rules.newWord(among: agents)
            if let problem = Rules.problem(withWord: word, among: agents) { throw Failure(problem) }
            var shut: [String] = []
            let closed = closed ?? [], ids = Set(services.map(\.id))
            if closed.count > services.count { throw Failure("Malformed request.") }    // the lock is held: no long lists
            for id in closed {
                guard ids.contains(id) else { throw Failure("There is no such service.") }
                if !shut.contains(id) { shut.append(id) }
            }
            agents.append(Agent(word: word, program: program, closed: shut))
            return (agents, word)
        case let .rename(word, new):
            let index = try index(of: word)
            var others = agents
            others.remove(at: index)
            if let problem = Rules.problem(withWord: new, among: others) { throw Failure(problem) }
            agents[index].word = new
            return (agents, new)
        case let .delete(word):
            agents.remove(at: try index(of: word))
        case let .allow(word, service, open):
            let index = try index(of: word)
            guard services.contains(where: { $0.id == service }) else { throw Failure("There is no such service.") }
            agents[index].closed.removeAll { $0 == service }
            if !open { agents[index].closed.append(service) }
        }
        return (agents, nil)
    }

    /// A deleted service is closed to no one, so one added later under its name is open again.
    func forgetClosed(_ id: String) throws {
        var agents = store.agents()
        guard agents.contains(where: { $0.closed.contains(id) }) else { return }
        for index in agents.indices { agents[index].closed.removeAll { $0 == id } }
        try store.save(agents)
    }

    func perform(_ asked: Change, authorization: Data) -> Answer {
        guard lock.try() else { return Answer(error: "The Mac is already asking for the password for another change.") }
        defer { lock.unlock() }
        do {
            let services = try store.services()
            let calendar = Calendar.ofThisMac()    // one for the check, the question and the file, or they could differ
            let change = try checked(asked, services, calendar: calendar)
            switch ask(question(for: change, among: services, calendar: calendar), authorization: authorization) {
            case .yes: return Answer(checked: try make(change, services, calendar: calendar))
            case .cancelled: return Answer(cancelled: true)
            case .no: return Answer(error: "The password was not accepted. Nothing changed.")
            }
        } catch {
            return Answer(error: (error as? Failure)?.text ?? "Failed: \(error.localizedDescription)")
        }
    }

    func checked(_ change: Change, _ services: [Service], now: Date = Date(), calendar: Calendar = .ofThisMac()) throws -> Change {
        func need(_ id: String) throws -> Service {
            guard let service = services.first(where: { $0.id == id }) else { throw Failure("There is no such service.") }
            return service
        }
        func check(_ term: Term) throws {
            if let problem = term.problem(now: now, calendar: calendar) { throw Failure(problem) }
        }
        func check(_ key: String, _ service: Service) throws {
            if let problem = Rules.problem(withKey: key, for: service) { throw Failure(problem) }
        }
        switch change {
        case let .add(given, key, term):
            try check(term)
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
            service.last4 = nil; service.added = nil; service.intercepts = nil    // only its own password window sets that
            return .add(service, key: key, term)
        case let .replace(id, key):
            let service = try need(id)
            if key.isEmpty && service.isLocal && service.last4 != nil { break }
            try check(key, service)
        case let .delete(id): _ = try need(id)
        case let .switchOn(id, term):
            if try !need(id).isReady { throw Failure("The service has no key.") }
            try check(term)
        case let .intercept(id):
            let service = try need(id)
            if let problem = Rules.problem(catching: service, among: services) { throw Failure(problem) }
            if service.intercepts == true { throw Failure("\(service.host) is already caught.") }
            if store.isForeignResolver(service.host) { throw Failure("Another program already sets how this Mac finds \(service.host).") }
            if let obstacle = obstacle() { throw Failure(obstacle) }    // before the password is asked
        }
        return change
    }

    /// Returns whether the service itself accepted the new key.
    func make(_ change: Change, _ services: [Service], calendar: Calendar) throws -> Bool {
        // The password window may have stood open past midnight: a day that has ended is not switched on.
        func end(_ term: Term) throws -> Int {
            let now = Date(), end = term.end(from: now, calendar: calendar)
            if end <= Int(now.timeIntervalSince1970) { throw Failure("That day has already ended. Choose the term again.") }
            return end
        }
        switch change {
        case let .switchOn(id, term):
            try store.setEnd(end(term), for: id)
            return false

        case let .intercept(id):
            try startIntercepting(id, services)
            return false

        case .add(var service, let key, let term):
            _ = try end(term)    // before the key goes anywhere
            let checked = try accept(key, for: service, among: services)
            service.last4 = key.isEmpty ? nil : Rules.last4(of: key); service.added = Date()
            do {
                if !key.isEmpty { try store.setKey(key, for: service.id) }
                try store.setEnd(end(term), for: service.id)    // again: the check of the key takes a while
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
            let checked = try accept(key, for: services[index], among: services)    // the old key stays until the service takes the new one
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
            var services = services
            let rest: [Service]
            do {
                if services.contains(where: { $0.id == id && $0.intercepts == true }) { services = try release(id, services) }
                rest = services.filter { $0.id != id }
                try caddy.apply(rest)
            } catch {
                throw Failure("The service is off, but its key could not be deleted. Try again.")
            }
            try store.save(rest)
            try? forgetClosed(id)    // the configuration just written does not name it; a failure here closes too much only
            if !forget(id) { throw Failure("The service is deleted, but its key file could not be removed.") }
            return false
        }
    }

    private func accept(_ key: String, for service: Service, among services: [Service]) throws -> Bool {
        // A caught host leads this Mac to us, so the check must find the service's real address by itself.
        switch tryKey(key, for: service, caught: services.caught.contains { $0.host == service.host }) {
        case .accepted: return true
        case .noFreeRequest: return false
        case .refused where key.isEmpty: throw Failure("\(service.title) wants a key. Enter the one set in the model's app. Nothing changed.")
        case .refused: throw Failure("\(service.title) did not accept this key. Nothing changed.")
        case .unknown: throw Failure("Could not check the key: \(service.title) gave no clear answer. Nothing changed. Try again later.")
        }
    }

    /// Whether the key file is gone.
    @discardableResult
    private func forget(_ id: String) -> Bool {
        let gone = unlink(store.keyFile(id)) == 0 || errno == ENOENT
        unlink(store.onFile(id))
        return gone
    }

    /// Without a password, and also while a password window is open.
    func switchOff(_ id: String) -> Bool {
        guard let services = try? store.services(), services.contains(where: { $0.id == id }) else { return false }
        return (try? store.setEnd(0, for: id)) != nil
    }
}
