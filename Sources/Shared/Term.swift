import Foundation

/// A day of the calendar. The window names a day, never a moment: the helper says when that day ends.
public struct Day: Codable, Equatable, Comparable, Sendable {
    public var year, month, day: Int
    public init(_ year: Int, _ month: Int, _ day: Int) { self.year = year; self.month = month; self.day = day }
    public init(_ date: Date, in calendar: Calendar) {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        self.init(parts.year!, parts.month!, parts.day!)
    }
    public static func < (a: Day, b: Day) -> Bool { (a.year, a.month, a.day) < (b.year, b.month, b.day) }

    /// Noon of this day, which every day has; nil when the calendar has no such day.
    public func noon(in calendar: Calendar) -> Date? {
        guard (1...9999).contains(year), (1...12).contains(month), (1...31).contains(day),    // no sums with huge numbers
              let date = calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12)),
              Day(date, in: calendar) == self else { return nil }
        return date
    }
}

public extension Calendar {
    /// Days as the helper and the window count them: Gregorian whatever the owner reads, in this Mac's time zone.
    static func ofThisMac() -> Calendar {
        NSTimeZone.resetSystemTimeZone()    // the helper runs for weeks, and the Mac travels
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }
}

/// "Until switched off" is a date nobody reaches; 0 is off.
public let forever = 99_999_999_999

/// How long a service stays on.
public enum Term: Codable, Equatable, Sendable {
    case quarter, hour, day, week, month, until(Day), untilOff

    /// All that need no date, in the order of the menus. "Until a date…" stands before the last one.
    public static let listed: [Term] = [.quarter, .hour, .day, .week, .month, .untilOff]

    /// The first and the last day that may be chosen: today, and the same day a year later.
    public static func days(from now: Date, in calendar: Calendar) -> ClosedRange<Day> {
        Day(now, in: calendar)...Day(calendar.date(byAdding: .year, value: 1, to: now)!, in: calendar)
    }

    /// What is wrong with the chosen day; nil for a term that may be set.
    public func problem(now: Date, calendar: Calendar) -> String? {
        guard case let .until(day) = self else { return nil }
        if day.noon(in: calendar) == nil { return "There is no such date." }
        let days = Term.days(from: now, in: calendar)
        if day < days.lowerBound { return "This date has passed." }
        return day > days.upperBound ? "A date may be at most a year ahead." : nil
    }

    /// When it switches off, in Unix time. A date stays on to the end of its day; a day, a week and a month end
    /// at the same time of day as they began, also across a change of the clocks.
    public func end(from now: Date, calendar: Calendar) -> Int {
        func later(_ part: Calendar.Component, _ value: Int) -> Int { Int(calendar.date(byAdding: part, value: value, to: now)!.timeIntervalSince1970) }
        switch self {
        case .quarter: return Int(now.timeIntervalSince1970) + 15 * 60
        case .hour: return Int(now.timeIntervalSince1970) + 3600
        case .day: return later(.day, 1)
        case .week: return later(.day, 7)
        case .month: return later(.month, 1)
        case let .until(day):    // a day that is not there is off
            return day.noon(in: calendar).flatMap { calendar.dateInterval(of: .day, for: $0) }.map { Int($0.end.timeIntervalSince1970) } ?? 0
        case .untilOff: return forever
        }
    }

    /// The term that was set at `start` and ends at `end`, for the tick in the menu.
    public static func set(at start: Date, end: Int, calendar: Calendar) -> Term? {
        if end >= forever { return .untilOff }
        // The file is written a moment after the time is taken.
        if let term = listed.dropLast().first(where: { abs($0.end(from: start, calendar: calendar) - end) <= 5 }) { return term }
        let day = Term.until(Day(Date(timeIntervalSince1970: Double(end - 1)), in: calendar))
        return day.end(from: start, calendar: calendar) == end ? day : nil
    }

    /// The minutes stand for the fixed terms, as in requests from before there were dates.
    private static let codes: [(Int, Term)] = [(15, .quarter), (60, .hour), (1440, .day), (10080, .week), (43200, .month), (0, .untilOff)]

    public init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        if let code = try? value.decode(Int.self) {
            guard let term = Term.codes.first(where: { $0.0 == code })?.1 else {
                throw DecodingError.dataCorruptedError(in: value, debugDescription: "no such term")
            }
            self = term
        } else {
            self = .until(try value.decode(Day.self))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var value = encoder.singleValueContainer()
        if case let .until(day) = self { try value.encode(day) } else { try value.encode(Term.codes.first { $0.1 == self }!.0) }
    }
}
