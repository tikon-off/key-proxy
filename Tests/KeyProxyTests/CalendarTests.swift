import Foundation
import Testing
@testable import Shared
@testable import UI

private let calendar = Calendar.ofThisMac()
private func noon(_ year: Int, _ month: Int, _ day: Int) -> Date { Day(year, month, day).noon(in: calendar)! }
private let picking = Picking(now: noon(2026, 12, 26), calendar: calendar)

@Test func theMonthIsLaidOutFromMonday() {
    #expect(picking.blanks(Day(2027, 1, 15)) == 4 && picking.blanks(Day(2027, 2, 1)) == 0 && picking.blanks(Day(2027, 8, 31)) == 6)
    #expect(picking.length(Day(2027, 1, 1)) == 31 && picking.length(Day(2027, 2, 1)) == 28 && picking.length(Day(2028, 2, 1)) == 29)
}

@Test func theMonthsEndWhereTheDaysDo() {
    #expect(picking.days == Day(2026, 12, 26)...Day(2027, 12, 26))
    #expect(!picking.canTurn(Day(2026, 12, 31), -1) && picking.canTurn(Day(2026, 12, 31), 1))
    #expect(picking.canTurn(Day(2027, 12, 1), -1) && !picking.canTurn(Day(2027, 12, 1), 1))
    // The chosen day goes along into the month that is turned to.
    #expect(picking.turned(Day(2027, 1, 31), 1) == Day(2027, 2, 28))
    #expect(picking.turned(Day(2027, 1, 2), -1) == Day(2026, 12, 26) && picking.turned(Day(2027, 11, 30), 1) == Day(2027, 12, 26))
    #expect(picking.moved(Day(2026, 12, 26), .day, -1) == Day(2026, 12, 26) && picking.moved(Day(2026, 12, 31), .day, 7) == Day(2027, 1, 7))
    // Chosen yesterday, with the card open since before midnight.
    #expect(Picking(now: noon(2026, 12, 27), calendar: calendar).within(Day(2026, 12, 26)) == Day(2026, 12, 27))
}

@Test @MainActor func theCalendarOpensOnTheChosenDayOrAWeekAhead() {
    let model = Model(dir: "/nowhere", helper: nil)
    model.now = noon(2026, 12, 26)
    #expect(model.firstChoice(nil) == Day(2027, 1, 2) && model.firstChoice(.week) == Day(2027, 1, 2))
    #expect(model.firstChoice(.until(Day(2027, 3, 1))) == Day(2027, 3, 1))
    #expect(model.firstChoice(.until(Day(2026, 12, 25))) == Day(2027, 1, 2))
}

@Test func theCardAndTheRowNameTheYearOnlyWhenTheMonthMightBeThisOne() {
    #expect(picking.onThrough(Day(2027, 1, 15)) == "On through January 15")
    #expect(picking.onThrough(Day(2026, 12, 31)) == "On through December 31")
    #expect(picking.onThrough(Day(2027, 12, 26)) == "On through December 26, 2027")
    func row(_ day: Day) -> String { Words.stays(until: Term.until(day).end(from: noon(2026, 12, 26), calendar: calendar), now: noon(2026, 12, 26)).text }
    #expect(row(Day(2027, 1, 15)) == "Until Jan 15" && row(Day(2027, 12, 26)) == "Until Dec 26, 2027")
}

/// The hour the clocks add in autumn must not count as one more day or one more hour.
@Test func anHourOfTheClocksIsNotOneMoreDay() {
    let now = Date(timeIntervalSince1970: 1_798_000_000)
    func text(_ seconds: Int) -> String { Words.stays(until: 1_798_000_000 + seconds, now: now).text }
    #expect(text(86400 + 3600) == "24 h left" && text(86400 + 3601) == "26 h left" && text(86400) == "24 h left")
    #expect(text(7 * 86400 + 3600) == "7 days left" && text(7 * 86400 - 3600) == "7 days left" && text(14 * 86400 + 3600) == "14 days left")
}
