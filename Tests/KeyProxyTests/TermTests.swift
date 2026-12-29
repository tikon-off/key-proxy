import Foundation
import Testing
@testable import Helper
@testable import Shared
@testable import UI

private let berlin: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
    return calendar
}()
private func moment(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
    berlin.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
}
private func end(_ term: Term, _ now: Date) -> Int { term.end(from: now, calendar: berlin) }
private func unix(_ date: Date) -> Int { Int(date.timeIntervalSince1970) }

@Test func everyTermHasItsEnd() {
    let now = moment(2027, 1, 31, 14, 30)
    #expect(end(.quarter, now) == unix(now) + 900 && end(.hour, now) == unix(now) + 3600 && end(.untilOff, now) == forever)
    #expect(end(.day, now) == unix(moment(2027, 2, 1, 14, 30)) && end(.week, now) == unix(moment(2027, 2, 7, 14, 30)))
    #expect(end(.month, now) == unix(moment(2027, 2, 28, 14, 30)))                              // the shorter month ends it
    #expect(end(.month, moment(2028, 1, 31, 9)) == unix(moment(2028, 2, 29, 9)))                // a leap year
    #expect(end(.month, moment(2027, 12, 15, 9)) == unix(moment(2028, 1, 15, 9)))
    #expect(end(.until(Day(2027, 1, 31)), now) == unix(moment(2027, 2, 1)))                     // today: to midnight
    #expect(end(.until(Day(2027, 12, 31)), now) == unix(moment(2028, 1, 1)))
    #expect(end(.until(Day(2027, 2, 30)), now) == 0)                                            // no such day: off
}

/// The clocks of Berlin go forward on March 28, 2027 and back on October 31.
@Test func aChangeOfTheClocksKeepsTheTimeOfDay() {
    let spring = moment(2027, 3, 27, 12), autumn = moment(2027, 10, 30, 12)
    #expect(end(.day, spring) - unix(spring) == 23 * 3600 && end(.day, autumn) - unix(autumn) == 25 * 3600)
    #expect(end(.week, spring) == unix(moment(2027, 4, 3, 12)) && end(.month, autumn) == unix(moment(2027, 11, 30, 12)))
    #expect(end(.until(Day(2027, 3, 28)), spring) == unix(moment(2027, 3, 29)))
    #expect(end(.until(Day(2027, 10, 31)), autumn) == unix(moment(2027, 11, 1)))
    #expect(end(.until(Day(2027, 10, 31)), autumn) - unix(moment(2027, 10, 31)) == 25 * 3600)
}

@Test func theHelperChecksTheDate() throws {
    let now = moment(2026, 12, 26, 23, 59)
    func problem(_ year: Int, _ month: Int, _ day: Int) -> String? { Term.until(Day(year, month, day)).problem(now: now, calendar: berlin) }
    #expect(problem(2026, 12, 26) == nil && problem(2027, 12, 26) == nil)
    #expect(problem(2026, 12, 25) == "This date has passed." && problem(2000, 1, 1) == "This date has passed.")
    #expect(problem(2027, 12, 27) == "A date may be at most a year ahead." && problem(9999, 1, 1) != nil)
    for day in [(2027, 2, 29), (2027, 13, 1), (2027, 0, 1), (2027, 1, 0), (-1, 1, 1), (Int.max, 1, 1), (2027, Int.max, 1), (2027, 1, Int.min)] {
        #expect(problem(day.0, day.1, day.2) == "There is no such date.", "\(day)")
    }
    let service = Service(id: "firecrawl", title: "Firecrawl", host: "api.firecrawl.dev", last4: "9dRt")
    let changes = Changes(Store(dir: "/nowhere"))
    func checked(_ change: Change) throws { _ = try changes.checked(change, [service], now: now, calendar: berlin) }
    try checked(.switchOn(id: "firecrawl", .until(Day(2027, 1, 15))))
    #expect(throws: Failure.self) { try checked(.switchOn(id: "firecrawl", .until(Day(2026, 12, 25)))) }
    #expect(throws: Failure.self) { try checked(.switchOn(id: "firecrawl", .until(Day(2028, 1, 15)))) }
    let new = Service.model(id: "groq", title: "Groq", host: "api.groq.com", base: "/openai/v1")
    #expect(throws: Failure.self) { try checked(.add(new, key: "gsk_0000000Ab12", .until(Day(2026, 1, 1)))) }
}

@Test func thePasswordWindowNamesTheWholeTerm() {
    let service = Service(id: "firecrawl", title: "Firecrawl", host: "api.firecrawl.dev", paths: ["/v2/search"], last4: "9dRt")
    let said: [(Term, String)] = [(.quarter, "for 15 minutes"), (.hour, "for 1 hour"), (.day, "for 1 day"), (.week, "for 1 week"),
        (.month, "for 1 month"), (.until(Day(2027, 1, 15)), "through January 15, 2027"), (.untilOff, "until switched off")]
    for (term, words) in said {
        #expect(question(for: .switchOn(id: "firecrawl", term), among: [service], calendar: berlin)
            .hasPrefix("Switch on “Firecrawl” \(words).\n"))
    }
    #expect(question(for: .add(service, key: "fc-000000Ab12", .until(Day(2027, 3, 28))), among: [], calendar: berlin)
        .hasPrefix("Add “Firecrawl” and switch it on through March 28, 2027.\n"))
}

/// The fixed terms are written as the minutes they always were; a date is its three numbers and nothing else.
@Test func aTermIsReadAndWritten() throws {
    func read(_ text: String) throws -> Term { try JSONDecoder().decode(Term.self, from: Data(text.utf8)) }
    #expect(try read("15") == .quarter && read("60") == .hour && read("0") == .untilOff && read("10080") == .week)
    for term in Term.listed + [.until(Day(2027, 1, 15))] {
        #expect(try JSONDecoder().decode(Term.self, from: JSONEncoder().encode(term)) == term)
    }
    for text in ["1", "99999999999", "-15", "\"week\"", "{}", "{\"year\":2027,\"month\":1}", "null", "1.5"] {
        #expect(throws: (any Error).self, "\(text)") { try read(text) }
    }
    // A request of the form before dates.
    let old = #"{"switchOn":{"id":"firecrawl","_1":15}}"#
    guard case .switchOn("firecrawl", .quarter) = try JSONDecoder().decode(Change.self, from: Data(old.utf8)) else { Issue.record("not read"); return }
}

@Test func theMenuTicksTheTermThatWasSet() {
    let start = moment(2027, 3, 27, 12)
    for term in Term.listed + [.until(Day(2027, 4, 20))] {
        #expect(Term.set(at: start.addingTimeInterval(1), end: end(term, start), calendar: berlin) == term)
    }
    #expect(Term.set(at: start, end: end(.hour, start) + 500, calendar: berlin) == nil)
}

/// A date ends at a midnight: the row still names the day that was chosen.
@Test func theRowNamesTheChosenDay() {
    let calendar = Calendar.ofThisMac(), now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 14))!
    let chosen = Term.until(Day(2027, 1, 15)).end(from: now, calendar: calendar)
    #expect(Words.stays(until: chosen, now: now).text == "Until Jan 15")
}

/// Midnight may pass while the password window is open: then nothing is written and the key is not sent to be checked.
@Test func aDayThatHasEndedIsNotSwitchedOn() throws {
    let store = Store(dir: NSTemporaryDirectory() + "kp-" + UUID().uuidString), changes = Changes(store)
    for name in ["private", "on"] { try FileManager.default.createDirectory(atPath: "\(store.dir)/\(name)", withIntermediateDirectories: true) }
    let service = Service.model(id: "groq", title: "Groq", host: "api.groq.com", base: "/openai/v1")
    let ended = Term.until(Day(2000, 1, 1))
    for change in [Change.switchOn(id: "groq", ended), .add(service, key: "gsk_0000000Ab12", ended)] {
        #expect { try changes.make(change, [service], calendar: berlin) } throws: {
            ($0 as? Failure)?.text == "That day has already ended. Choose the term again."
        }
    }
    #expect(!FileManager.default.fileExists(atPath: store.onFile("groq")) && !FileManager.default.fileExists(atPath: store.keyFile("groq")))
}
