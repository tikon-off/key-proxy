import Foundation

/// The days History counts: today and the days before it, whole by this Mac's calendar.
public enum Period: Int, CaseIterable, Sendable {
    case today = 1, week = 7, month = 30

    func start(now: Date, calendar: Calendar) -> Date {
        calendar.startOfDay(for: calendar.date(byAdding: .day, value: 1 - rawValue, to: now)!)
    }
}

/// What History shows of the events of a period. A row is a key or a program; "" stands for a request to nothing
/// that is here, and for a line that names no program.
struct Count {
    struct Row: Identifiable, Equatable { var id: String, count = 0, refused = 0 }

    var keys: [Row] = [], programs: [Row] = []
    var requests: [Event] = []      // of the chosen key and program

    /// Each list is counted with what is chosen in the other one. A row stays, with a zero, while it has
    /// requests in the period, and the chosen one stays always.
    init(_ events: [Event], since: Date, key: String? = nil, program: String? = nil) {
        var keys: [String: Row] = [:], programs: [String: Row] = [:]
        var all: [String: Int] = [:], whose: [String: Int] = [:]    // without any choice, to order the zeros
        if let key { keys[key] = Row(id: key) }
        if let program { programs[program] = Row(id: program) }
        for event in events where event.time >= since {
            let k = event.service ?? "", p = event.agent ?? ""
            let ofKey = key == nil || key == k, ofProgram = program == nil || program == p
            let refused = event.isRefusal ? 1 : 0
            all[k, default: 0] += 1; whose[p, default: 0] += 1
            keys[k, default: Row(id: k)].count += ofProgram ? 1 : 0
            keys[k]!.refused += ofProgram ? refused : 0
            programs[p, default: Row(id: p)].count += ofKey ? 1 : 0
            programs[p]!.refused += ofKey ? refused : 0
            if ofKey && ofProgram { requests.append(event) }
        }
        func ordered(_ rows: [String: Row], _ total: [String: Int]) -> [Row] {
            rows.values.sorted { ($0.count, total[$0.id] ?? 0, $1.id) > ($1.count, total[$1.id] ?? 0, $0.id) }
        }
        self.keys = ordered(keys, all)
        self.programs = ordered(programs, whose)
    }

    /// The number over the lists. One that is not of the whole period says what it is of: `kept` is where the log
    /// begins.
    static func headline(_ count: Int, _ period: Period, since: Date, kept: Date?, today: Date, reading: Bool, unreadable: Bool) -> String {
        if reading { return String(localized: "Reading the history…") }
        if unreadable { return String(localized: "The history cannot be read in full") }
        let requests = count == 1 ? String(localized: "1 request") : String(localized: "\(count.formatted(.number.locale(Words.locale))) requests")
        if let kept, kept > since {
            let format = Calendar.current.isDate(kept, inSameDayAs: today) ? "HH:mm" : "MMMM d"
            return String(localized: "\(requests) since \(Words.date(kept, format))")
        }
        switch period {
        case .today: return String(localized: "\(requests) today")
        case .week: return String(localized: "\(requests) in 7 days")
        case .month: return String(localized: "\(requests) in 30 days")
        }
    }
}

/// A line of History's list: a request, or the day the following ones belong to.
enum Line: Identifiable {
    case day(Date), request(Event)
    var id: Int { switch self { case let .day(day): -Int(day.timeIntervalSince1970); case let .request(event): event.id } }

    /// Over more than one day, each day is named before its requests.
    static func list(_ events: [Event], _ period: Period, _ calendar: Calendar) -> [Line] {
        if period == .today { return events.map(Line.request) }
        var lines: [Line] = [], day = Date.distantFuture
        lines.reserveCapacity(events.count + period.rawValue)
        for event in events {
            if event.time < day { day = calendar.startOfDay(for: event.time); lines.append(.day(day)) }
            lines.append(.request(event))
        }
        return lines
    }
}

/// What the History page shows, worked out once for each log and choice: a full log has 58,000 requests.
struct Shown {
    struct Of: Equatable {
        var version: Int, period: Period, today: Date, key: String?, program: String?, refusedOnly: Bool
    }
    var of: Of, since: Date, count: Count, lines: [Line]

    init(_ events: [Event], _ of: Of, calendar: Calendar) {
        self.of = of
        since = of.period.start(now: of.today, calendar: calendar)
        count = Count(events, since: since, key: of.key, program: of.program)
        lines = Line.list(of.refusedOnly ? count.requests.filter(\.isRefusal) : count.requests, of.period, calendar)
    }
}
