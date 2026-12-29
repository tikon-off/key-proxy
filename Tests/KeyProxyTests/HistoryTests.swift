import Foundation
import Testing
@testable import Shared
@testable import UI

private let now = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 14, minute: 30))!

private func event(_ ago: Double, _ service: String?, _ agent: String?, status: Int = 200) -> Event {
    var event = Event(time: now.addingTimeInterval(-ago), service: service, path: "/x", status: status)
    event.agent = agent
    return event
}

private func row(_ id: String, _ count: Int, _ refused: Int = 0) -> Count.Row { Count.Row(id: id, count: count, refused: refused) }

private let requests = [event(1, "brave", "kea", status: 429), event(2, "brave", "tui"), event(3, "tavily", "kea"),
                        event(4, "tavily", "kea"), event(5, "exa", "tui", status: 403)]

@Test func eachListIsCountedWithTheChoiceInTheOther() {
    let since = now.addingTimeInterval(-100)
    let all = Count(requests, since: since)
    #expect(all.keys == [row("brave", 2, 1), row("tavily", 2), row("exa", 1, 1)] && all.requests.count == 5)
    #expect(all.programs == [row("kea", 3, 1), row("tui", 2, 1)])
    let kea = Count(requests, since: since, program: "kea")
    #expect(kea.keys == [row("tavily", 2), row("brave", 1, 1), row("exa", 0)])
    #expect(kea.programs == all.programs && kea.requests.count == 3)
    let both = Count(requests, since: since, key: "brave", program: "tui")
    #expect(both.keys == [row("brave", 1), row("exa", 1, 1), row("tavily", 0)])
    #expect(both.programs == [row("kea", 1, 1), row("tui", 1)])
    #expect(both.requests == [requests[1]])
    // A choice with no request in the period stays in its list, or it could not be seen nor let go.
    let absent = Count(requests, since: since, key: "github", program: "weka")
    #expect(absent.keys.contains(row("github", 0)) && absent.programs.contains(row("weka", 0)) && absent.requests.isEmpty)
}

@Test func linesWithoutAnAgentAndServicesThatAreGoneHaveRowsOfTheirOwn() throws {
    let old = #"{"ts":"2026-12-26T14:20:05.123+0000","status":200,"service":"weather","path":"/weather/x"}"#
    let unknown = #"{"ts":"2026-12-26T14:21:05.123+0000","status":404,"refused":"unknown_service","path":"/nothing","agent":"unnamed"}"#
    let events = try [unknown, old].map { try #require(Event(line: $0[...])) }
    let count = Count(events, since: .distantPast)
    #expect(Set(count.programs.map(\.id)) == ["", "unnamed"] && Set(count.keys.map(\.id)) == ["", "weather"])
    #expect(Count(events, since: .distantPast, program: "").requests.map(\.service) == ["weather"])
    #expect(Count(events, since: .distantPast, key: "").requests.map(\.agent) == ["unnamed"])
}

@Test func aPeriodIsWholeDays() {
    let calendar = Calendar.current
    func day(_ month: Int, _ day: Int) -> Date { calendar.date(from: DateComponents(year: 2026, month: month, day: day))! }
    #expect(Period.today.start(now: now, calendar: calendar) == day(12, 26))
    #expect(Period.week.start(now: now, calendar: calendar) == day(12, 20))
    #expect(Period.month.start(now: now, calendar: calendar) == day(11, 27))
}

@Test func aNumberFromALogCutShortSaysSinceWhen() {
    let calendar = Calendar.current, today = calendar.startOfDay(for: now)
    func headline(_ period: Period, kept: Date?, _ count: Int = 42, reading: Bool = false, unreadable: Bool = false) -> String {
        Count.headline(count, period, since: period.start(now: now, calendar: calendar), kept: kept, today: today, reading: reading, unreadable: unreadable)
    }
    let december17 = calendar.date(byAdding: .day, value: -9, to: now)!, morning = calendar.date(bySettingHour: 10, minute: 12, second: 0, of: now)!
    #expect(headline(.month, kept: december17) == "42 requests since December 17")
    #expect(headline(.week, kept: december17) == "42 requests in 7 days")
    #expect(headline(.today, kept: morning, 1) == "1 request since 10:12")
    #expect(headline(.today, kept: nil, 0) == "0 requests today")
    #expect(headline(.month, kept: nil, reading: true) == "Reading the history…")
    #expect(headline(.month, kept: nil, unreadable: true) == "The history cannot be read in full")
}

private func line(_ second: Int, _ service: String = "tavily") -> String {
    #"{"level":"info","ts":"2026-12-26T14:20:\#(String(format: "%02d", second)).000+0000","msg":"handled request","status":200,"service":"\#(service)","path":"/x"}"# + "\n"
}
private func folder() throws -> String {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("kp-\(UUID().uuidString)").path
    try FileManager.default.createDirectory(atPath: "\(dir)/log", withIntermediateDirectories: true)
    return dir
}
private func write(_ text: String, _ path: String) throws { try text.write(toFile: path, atomically: true, encoding: .utf8) }
private func append(_ text: String, _ path: String, at offset: UInt64? = nil) throws {
    let file = try #require(FileHandle(forWritingAtPath: path))
    if let offset { try file.seek(toOffset: offset) } else { try file.seekToEnd() }
    try file.write(contentsOf: Data(text.utf8))
    try file.close()
}
private func seconds(_ log: Log) -> [Int] { log.events.map { Calendar.current.component(.second, from: $0.time) } }

@Test func theFilesPutAwayAreReadWithTheCurrentOne() throws {
    let dir = try folder()
    try write(#"{"ts":"2026-12-26T14:20:00.000+0000","msg":"started"}"# + "\n" + line(1), "\(dir)/log/key-proxy-2026-12-20T10-00-00.000.log")
    try write(line(2), "\(dir)/log/key-proxy-2026-12-23T10-00-00.000.log")
    try write(line(3) + line(4), "\(dir)/\(Place.log)")
    let reader = LogReader(dir: dir), log = reader.read(reader.stamp())
    #expect(seconds(log) == [4, 3, 2, 1] && !log.unreadable && !log.incomplete && log.damaged == 0)
    #expect(log.start.map { Calendar.current.component(.second, from: $0) } == 0)    // the first line, a request or not
    #expect(Set(log.events.map(\.id)).count == 4)
    let none = LogReader(dir: "/nowhere")
    #expect(none.stamp() == LogReader.Stamp() && none.read(none.stamp()).events.isEmpty)
}

@Test func onlyWhatWasAppendedIsReadAgain() throws {
    let dir = try folder(), current = "\(dir)/\(Place.log)"
    try write(line(1) + line(2), current)
    let reader = LogReader(dir: dir)
    let first = reader.read(reader.stamp())
    #expect(seconds(first) == [2, 1] && reader.backlog(reader.stamp()) == 0)
    // Spoiled in place: were the line read again, it would be lost.
    try append("#", current, at: 0)
    let half = line(4)
    try append(line(3) + half.prefix(20), current)
    let second = reader.read(reader.stamp())
    #expect(seconds(second) == [3, 2, 1] && Array(second.events.dropFirst()) == first.events)
    try append(String(half.dropFirst(20)), current)
    #expect(seconds(reader.read(reader.stamp())) == [4, 3, 2, 1])
    // Put away, as Caddy does it: nothing of it is parsed again, and a new file begins.
    try FileManager.default.moveItem(atPath: current, toPath: "\(dir)/log/key-proxy-2026-12-26T14-21-00.000.log")
    try write(line(5), current)
    #expect(reader.backlog(reader.stamp()) == line(5).utf8.count)
    let third = reader.read(reader.stamp())
    #expect(seconds(third) == [5, 4, 3, 2, 1] && third.start == first.start)
    // Put away between the look at the folder and the reading: nothing is taken twice.
    try append(line(6), current)
    let before = reader.stamp()
    try FileManager.default.moveItem(atPath: current, toPath: "\(dir)/log/key-proxy-2026-12-26T14-22-00.000.log")
    try write(line(7) + line(8), current)
    let moved = reader.read(before)
    #expect(moved.incomplete && moved.events.isEmpty)    // nothing of it is to be shown
    #expect(seconds(reader.read(reader.stamp())) == [8, 7, 6, 5, 4, 3, 2, 1])
    try FileManager.default.removeItem(atPath: "\(dir)/log/key-proxy-2026-12-26T14-22-00.000.log")
    try write(line(5), current)
    // The oldest is deleted: its requests go with it.
    try FileManager.default.removeItem(atPath: "\(dir)/log/key-proxy-2026-12-26T14-21-00.000.log")
    #expect(seconds(reader.read(reader.stamp())) == [5])
}

@Test @MainActor func noRequestIsSaidOnlySinceTheFirstKeptLine() throws {
    let dir = try folder()
    try write(line(1), "\(dir)/\(Place.log)")
    let model = Model(dir: dir, helper: nil)
    model.refresh()
    // Also with a single file: Caddy deletes the old ones by their age too.
    let since = "Not since \(Words.date(try #require(Event.time("2026-12-26T14:20:01.000+0000")), "MMM d"))"
    #expect(model.lastRequest(key: "brave").text == since && model.lastRequest(program: "kea").text == since)
    #expect(model.lastRequest(key: "tavily").text != since)
    let none = Model(dir: "/nowhere", helper: nil)
    none.refresh()
    #expect(none.lastRequest(key: "brave").text == "Not yet")
}

@Test @MainActor func aLongLogIsReadAsideAndWhole() async throws {
    let dir = try folder()
    try write(line(1, "brave") + String(repeating: line(2), count: 3000), "\(dir)/\(Place.log)")
    let model = Model(dir: dir, helper: nil)
    model.refresh()
    #expect(model.logPending && model.history.isEmpty && model.lastRequest(key: "brave").text == "…")
    for _ in 0..<500 where model.logPending { try await Task.sleep(for: .milliseconds(10)) }
    #expect(!model.logPending && model.history.count == 3001)    // the one request of a key, however far back
    #expect(!model.lastRequest(key: "brave").text.hasPrefix("Not "))
}

@Test @MainActor func allHistoryOfOneKeyShowsItAlone() {
    let model = Model(dir: "/nowhere", helper: nil)
    model.pickedProgram = "kea"; model.onlyRefusals = true
    model.allHistory(key: "brave")
    #expect(model.page == .history && model.pickedKey == "brave" && model.pickedProgram == nil && model.period == .month && !model.onlyRefusals)
}

/// Puts the current file away under `name` and begins a new one, as Caddy does.
private func rotate(_ dir: String, _ name: String, then second: Int) {
    try? FileManager.default.moveItem(atPath: "\(dir)/\(Place.log)", toPath: "\(dir)/log/\(name)")
    try? line(second).write(toFile: "\(dir)/\(Place.log)", atomically: true, encoding: .utf8)
}

@Test func aFilePutAwayWhileTheFolderIsLookedAtIsNotMissed() throws {
    let dir = try folder()
    try write(line(1), "\(dir)/\(Place.log)")
    let reader = LogReader(dir: dir)
    var looks = 0
    // After the names were listed, before the files were looked at: the first look has no name for the old file.
    reader.listed = {
        looks += 1
        if looks == 1 { rotate(dir, "key-proxy-2026-12-26T14-20-02.000.log", then: 2) }
    }
    let log = reader.read(reader.stamp())
    #expect(seconds(log) == [2, 1] && !log.incomplete && looks == 3)
}

@Test @MainActor func aReadingUnderWhichTheFilesMovedIsNotShown() throws {
    let dir = try folder()
    try write(line(1), "\(dir)/\(Place.log)")
    let model = Model(dir: dir, helper: nil)
    model.refresh()
    var second = 1
    model.log.listed = { second += 1; rotate(dir, "key-proxy-2026-12-26T14-20-\(second + 10).000.log", then: second) }    // never at rest
    model.refresh()
    #expect(model.log.stamp().unsettled && model.log.read(model.log.stamp()).incomplete)
    #expect(model.history.count == 1)    // what was shown stays
    model.log.listed = {}
    model.refresh()
    #expect(model.history.count == second)
}

@Test func aFileCutShorterIsReadFromItsStart() throws {
    let dir = try folder(), current = "\(dir)/\(Place.log)"
    try write(line(1) + line(2), current)
    let reader = LogReader(dir: dir)
    _ = reader.read(reader.stamp())
    let file = try #require(FileHandle(forWritingAtPath: current))
    try file.truncate(atOffset: 0); try file.write(contentsOf: Data(line(3).utf8)); try file.close()
    #expect(seconds(reader.read(reader.stamp())) == [3])
}

@Test func aFileThisAccountCannotReadIsNotPassedOverInSilence() throws {
    let dir = try folder(), current = "\(dir)/\(Place.log)"
    try write(line(1), current)
    func rights(_ mode: Int) throws { try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: current) }
    try rights(0o000)
    let reader = LogReader(dir: dir), shut = reader.stamp()
    let log = reader.read(shut)
    #expect(log.unreadable && !log.incomplete && log.events.isEmpty)
    try rights(0o600)    // neither size nor time changes, the stamp does
    #expect(reader.stamp() != shut && seconds(reader.read(reader.stamp())) == [1])
}

@Test func damagedLinesAreCountedAndDoNotHideTheStart() throws {
    let dir = try folder()
    try write("\u{0}\u{0}\n{\"ts\":\"yesterday\"}\n" + #"{"ts":"2026-12-26T14:20:07.000+0000","msg":"started"}"# + "\n" + line(9), "\(dir)/\(Place.log)")
    let reader = LogReader(dir: dir), log = reader.read(reader.stamp())
    #expect(log.damaged == 2 && seconds(log) == [9])
    #expect(log.start == Event.time("2026-12-26T14:20:07.000+0000"))
}

private func calendar(_ zone: String) -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: zone)!
    return calendar
}

@Test func sevenDaysAreSevenDatesWhenTheClocksChange() {
    let berlin = calendar("Europe/Berlin")
    func at(_ month: Int, _ day: Int, _ hour: Int = 0) -> Date { berlin.date(from: DateComponents(year: 2027, month: month, day: day, hour: hour))! }
    // March 28 has 23 hours, October 31 has 25.
    #expect(Period.week.start(now: at(3, 30, 12), calendar: berlin) == at(3, 24))
    #expect(at(3, 30).timeIntervalSince(at(3, 24)) == 6 * 86400 - 3600)
    #expect(Period.week.start(now: at(11, 2, 12), calendar: berlin) == at(10, 27))
    #expect(at(11, 2).timeIntervalSince(at(10, 27)) == 6 * 86400 + 3600)
}

@Test func todayEndsAtMidnight() {
    let utc = calendar("UTC")
    func at(_ day: Int, _ hour: Int, _ minute: Int) -> Date { utc.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))! }
    var event = Event(time: at(26, 23, 59), service: "brave", path: "/x")
    event.id = 1
    func shown(_ today: Date) -> Shown {
        Shown([event], Shown.Of(version: 1, period: .today, today: today, key: nil, program: nil, refusedOnly: false), calendar: utc)
    }
    #expect(shown(at(26, 23, 59)).count.requests.count == 1 && shown(at(27, 0, 1)).count.requests.isEmpty)
}

@Test @MainActor func whatIsShownFollowsTheLogTheChoiceAndTheDay() {
    let model = Model(dir: "/nowhere", helper: nil)
    let noon = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 12))!
    model.now = noon
    model.history = [Event(time: noon, service: "brave", path: "/x")]
    #expect(model.shown().count.requests.count == 1)
    model.history.append(Event(time: noon, service: "tavily", path: "/x", status: 429))
    #expect(model.shown().count.requests.count == 2)
    model.onlyRefusals = true
    #expect(model.shown().lines.count == 1)
    model.now = noon.addingTimeInterval(86400)    // past midnight
    #expect(model.shown().count.requests.isEmpty)
    model.period = .week
    #expect(model.shown().count.requests.count == 2 && model.shown().lines.count == 2)    // the day, then the refusal
}

/// Caddy keeps at most three files of 5 MiB. Prints how long they take to read, and then to show.
@Test @MainActor func aFullLogIsReadInTime() throws {
    let dir = try folder()
    let names = ["key-proxy-2026-12-01T00-00-00.000.log", "key-proxy-2026-12-02T00-00-00.000.log", "key-proxy.log"]
    defer { for name in names { try? FileManager.default.removeItem(atPath: "\(dir)/log/\(name)") } }
    var total = 0, lines = 0
    for name in names {
        var text = ""
        while text.utf8.count < 5 * 1_048_576 {
            text += #"{"level":"info","ts":"2026-12-26T14:20:05.123+0100","logger":"http.log.access.log0","msg":"handled request","bytes_read":1532,"user_id":"","duration":1.402311,"size":5120,"status":200,"path":"/firecrawl/v2/scrape","method":"POST","agent":"karoro","service":"firecrawl"}"# + "\n"
            lines += 1
        }
        total += text.utf8.count
        try write(text, "\(dir)/log/\(name)")
    }
    let reader = LogReader(dir: dir), clock = ContinuousClock()
    var log = Log()
    let read = clock.measure { log = reader.read(reader.stamp()) }
    #expect(log.events.count == lines && read < .seconds(2))
    var count = 0
    let counted = clock.measure { count = Count(log.events, since: .distantPast).requests.count }
    #expect(count == lines)
    var rows = 0
    let listed = clock.measure { rows = Line.list(log.events, .month, .current).count }
    #expect(rows == lines + 1)
    let model = Model(dir: "/nowhere", helper: nil)
    model.history = log.events
    model.services = [known("brave")!, known("firecrawl")!, known("tavily")!, known("exa")!, known("openai")!, known("github")!]
    // What the Keys page and the icon ask for each second.
    let second = clock.measure {
        for service in model.services { _ = model.lastRequest(key: service.id); _ = model.recent(key: service.id); _ = model.isMarked(service.id) }
        _ = model.unseen; _ = model.log.stamp()
    }
    try append(line(1), "\(dir)/\(Place.log)")
    let again = clock.measure { log = reader.read(reader.stamp()) }
    #expect(log.events.count == lines + 1)
    print("LOG \(total) bytes, \(lines) lines: read \(read), counted \(counted), rows of 30 days \(listed), Keys each second \(second), read again after one line \(again)")
}

@Test func theTimeOfALineIsReadAsCaddyWritesIt() {
    let format = DateFormatter()
    format.locale = Locale(identifier: "en_US_POSIX"); format.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSSZ"
    for text in ["2026-12-26T14:20:05.123+0100", "2026-01-01T00:00:00.000-0730", "2028-02-29T23:59:59.999+0000", "2027-03-01T12:00:00.500Z"] {
        let expected = format.date(from: text)!
        #expect(abs(Event.time(text)!.timeIntervalSince(expected)) < 0.002, "\(text)")
    }
    for text in ["", "yesterday", "2026-12-26T14:20:05+0100", "2026-12-26T14:2x:05.123+0100", "2026-12-26T14:20:05.123"] { #expect(Event.time(text) == nil, "\(text)") }
}
