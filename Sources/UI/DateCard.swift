import Shared
import SwiftUI

extension Term {
    /// As the menus and "Add Key" name it.
    var title: String {
        switch self {
        case .quarter: String(localized: "15 minutes")
        case .hour: String(localized: "1 hour")
        case .day: String(localized: "1 day")
        case .week: String(localized: "1 week")
        case .month: String(localized: "1 month")
        case let .until(day): String(localized: "Until \(day.noon(in: .ofThisMac()).map { Words.date($0, "MMMM d, yyyy") } ?? "—")")
        case .untilOff: String(localized: "Until I switch it off")
        }
    }
}

/// What the calendar counts, apart from its look. The month shown is that of the chosen day, so what "Set"
/// takes is always in sight.
struct Picking {
    let calendar: Calendar, days: ClosedRange<Day>
    init(now: Date, calendar: Calendar = .ofThisMac()) { self.calendar = calendar; days = Term.days(from: now, in: calendar) }

    /// The empty places before the first of the month: the week starts on Monday.
    func blanks(_ day: Day) -> Int { (calendar.component(.weekday, from: first(day)) + 5) % 7 }
    func length(_ day: Day) -> Int { calendar.range(of: .day, in: .month, for: first(day))!.count }
    func first(_ day: Day) -> Date { Day(day.year, day.month, 1).noon(in: calendar)! }

    /// The nearest day that may be chosen.
    func within(_ day: Day) -> Day { min(max(day, days.lowerBound), days.upperBound) }
    /// Whether a month with a day to choose lies before (-1) or after (1).
    func canTurn(_ day: Day, _ step: Int) -> Bool {
        let month = Day(day.year, day.month, 1)
        return step < 0 ? Day(days.lowerBound.year, days.lowerBound.month, 1) < month : month < Day(days.upperBound.year, days.upperBound.month, 1)
    }
    /// The same day of another month, or the nearest there is.
    func turned(_ day: Day, _ step: Int) -> Day { moved(day, .month, step) }
    /// The day an arrow goes to; the same one at either end.
    func moved(_ day: Day, _ part: Calendar.Component, _ by: Int) -> Day {
        day.noon(in: calendar).flatMap { calendar.date(byAdding: part, value: by, to: $0) }.map { within(Day($0, in: calendar)) } ?? days.lowerBound
    }

    func onThrough(_ day: Day) -> String {
        let format = Words.dayFormat("MMMM d", day, today: days.lowerBound)
        return String(localized: "On through \(Words.date(day.noon(in: calendar) ?? first(day), format))")
    }
}

/// The calendar of "Until a date…". The arrows move the chosen day, Return takes it, Esc closes.
struct DateCard: View {
    let model: Model, asks: Bool
    let cancel: () -> Void, set: (Day) -> Void
    @State private var day: Day
    @FocusState private var inGrid: Bool

    init(model: Model, day: Day, asks: Bool, cancel: @escaping () -> Void, set: @escaping (Day) -> Void) {
        self.model = model; self.asks = asks; self.cancel = cancel; self.set = set
        _day = State(initialValue: day)
    }

    var body: some View {
        let picking = Picking(now: model.now), shown = picking.within(day)    // midnight may pass with the card open
        let first = picking.first(shown)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                Text(Words.date(first, "MMMM yyyy")).text(14, .semibold).padding(.leading, 8)
                Spacer()
                arrow("chevron.left", "Previous month", picking.canTurn(shown, -1)) { day = picking.turned(shown, -1) }
                arrow("chevron.right", "Next month", picking.canTurn(shown, 1)) { day = picking.turned(shown, 1) }
            }.padding(.bottom, 8)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 0) {
                ForEach(["Mo", "Tu", "We", "Th", "Fr", "Sa", "Su"], id: \.self) { Text(verbatim: $0).text(12, .regular, .faint).frame(height: 22, alignment: .top) }
                ForEach(-picking.blanks(shown)..<0, id: \.self) { _ in Color.clear.frame(height: 30) }    // ids apart from the days'
                ForEach(1...picking.length(shown), id: \.self) { n in cell(Day(shown.year, shown.month, n), chosen: n == shown.day, picking) }
            }
            .focusable(interactions: .edit).focused($inGrid).focusEffectDisabled().ring(inGrid && model.byKeyboard, 8)
            .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
                let by = switch press.key { case .leftArrow: -1; case .rightArrow: 1; case .upArrow: -7; default: 7 }
                day = picking.moved(shown, .day, by)
                return .handled
            }
            Rectangle().fill(Color.line).frame(height: 1).padding(.top, 10)
            VStack(alignment: .leading, spacing: 0) {
                Text(picking.onThrough(shown)).text(13)
                if asks { Text("Needs your password").text(13, .regular, .faint) }
            }.padding(.top, 10).padding(.leading, 8)
            HStack(spacing: 6) {
                Spacer()
                Button("Cancel", action: cancel).buttonStyle(Pill()).keyboardShortcut(.cancelAction).accessibilityIdentifier("date-cancel")
                Button("Set") { set(shown) }.buttonStyle(Pill(kind: .main)).keyboardShortcut(.defaultAction).accessibilityIdentifier("date-set")
                    .disabled(!model.health.running)
            }.padding(.top, 10)
        }
        .padding(14).frame(width: 272)
        .background { RoundedRectangle(cornerRadius: 18).fill(Color.sheetPaper).shadow(color: .black.opacity(0.26), radius: 17, y: 12) }
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(Color.line))
        .accessibilityElement(children: .contain).accessibilityLabel("Until a date")
        .onAppear { inGrid = true }
        // Kept, not only shown: the choice that was moved to today does not jump back.
        .onChange(of: picking.days.lowerBound) { day = picking.within(day) }
    }

    private func cell(_ cell: Day, chosen: Bool, _ picking: Picking) -> some View {
        let open = picking.days.contains(cell)
        return Button { day = cell } label: {
            Text(verbatim: "\(cell.day)").text(13, chosen ? .semibold : .regular, chosen ? .white : open ? .ink : .faint).monospacedDigit()
                .opacity(open ? 1 : 0.4).frame(maxWidth: .infinity).frame(height: 30)
                .background { if chosen { Capsule().fill(Color.blue) } }.contentShape(Capsule())
        }.buttonStyle(.plain).focusable(false).disabled(!open).accessibilityAddTraits(chosen ? .isSelected : [])
            .accessibilityLabel(cell.noon(in: picking.calendar).map { Words.date($0, "MMMM d, yyyy") } ?? "")
            .accessibilityIdentifier("day-\(cell.year)-\(cell.month)-\(cell.day)")
    }

    private func arrow(_ symbol: String, _ label: LocalizedStringKey, _ open: Bool, _ turn: @escaping () -> Void) -> some View {
        Button(action: turn) {
            Image(systemName: symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.ink)
                .frame(width: 30, height: 30).contentShape(Rectangle())
        }.buttonStyle(Bare()).disabled(!open).accessibilityLabel(label)
    }
}

/// The calendar under the list of terms of a key's row, or against the bottom when it would not fit there.
struct DateUnderRow: View {
    let model: Model, id: String, day: Day
    let place: Anchor<CGRect>?

    var body: some View {
        GeometryReader { window in
            let row = place.map { window[$0] } ?? CGRect(x: window.size.width / 2, y: 100, width: 0, height: 0)
            let below = row.maxY + 6, fits = below + 400 <= window.size.height    // as tall as a month of six weeks
            ZStack(alignment: fits ? .topTrailing : .bottomTrailing) {
                Color.clear.contentShape(Rectangle()).onTapGesture { model.show(nil) }
                DateCard(model: model, day: day, asks: true) { model.show(nil) } set: { day in
                    model.show(nil)
                    Task { await model.make(.switchOn(id: id, .until(day))) }
                }
                .padding(.top, fits ? below : 0).padding(.bottom, fits ? 0 : 8)
                .padding(.trailing, max(8, window.size.width - row.maxX - 58))
            }
        }
    }
}
