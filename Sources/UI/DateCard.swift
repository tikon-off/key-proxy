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

/// The calendar of "Until a date…". The arrows move the chosen day, Return takes it, Esc closes.
struct DateCard: View {
    let model: Model, asks: Bool
    let cancel: () -> Void, set: (Day) -> Void
    @State private var day: Day
    @State private var month: Day    // its first day: the month shown
    @FocusState private var inGrid: Bool
    private let calendar = Calendar.ofThisMac()

    init(model: Model, day: Day, asks: Bool, cancel: @escaping () -> Void, set: @escaping (Day) -> Void) {
        self.model = model; self.asks = asks; self.cancel = cancel; self.set = set
        _day = State(initialValue: day); _month = State(initialValue: Day(day.year, day.month, 1))
    }

    private var days: ClosedRange<Day> { Term.days(from: model.now, in: calendar) }

    var body: some View {
        let first = month.noon(in: calendar)!, days = days
        let before = (calendar.component(.weekday, from: first) + 5) % 7    // the week starts on Monday
        let count = calendar.range(of: .day, in: .month, for: first)!.count
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                Text(Words.date(first, "MMMM yyyy")).text(14, .semibold).padding(.leading, 8)
                Spacer()
                arrow("chevron.left", "Previous month", -1, Day(days.lowerBound.year, days.lowerBound.month, 1) < month)
                arrow("chevron.right", "Next month", 1, month < Day(days.upperBound.year, days.upperBound.month, 1))
            }.padding(.bottom, 8)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 0) {
                ForEach(["Mo", "Tu", "We", "Th", "Fr", "Sa", "Su"], id: \.self) { Text(verbatim: $0).text(12, .regular, .faint).frame(height: 22, alignment: .top) }
                ForEach(-before..<0, id: \.self) { _ in Color.clear.frame(height: 30) }    // ids apart from the days'
                ForEach(1...count, id: \.self) { n in cell(Day(month.year, month.month, n), days) }
            }
            .focusable(interactions: .edit).focused($inGrid).focusEffectDisabled().ring(inGrid && model.byKeyboard, 8)
            .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
                switch press.key { case .leftArrow: move(-1); case .rightArrow: move(1); case .upArrow: move(-7); default: move(7) }
                return .handled
            }
            Rectangle().fill(Color.line).frame(height: 1).padding(.top, 10)
            VStack(alignment: .leading, spacing: 0) {
                Text("On through \(Words.date(day.noon(in: calendar) ?? first, format(days.lowerBound)))").text(13)
                if asks { Text("Needs your password").text(13, .regular, .faint) }
            }.padding(.top, 10).padding(.leading, 8)
            HStack(spacing: 6) {
                Spacer()
                Button("Cancel", action: cancel).buttonStyle(Pill()).keyboardShortcut(.cancelAction).accessibilityIdentifier("date-cancel")
                Button("Set") { set(day) }.buttonStyle(Pill(kind: .main)).keyboardShortcut(.defaultAction).accessibilityIdentifier("date-set")
                    .disabled(!days.contains(day) || !model.health.running)
            }.padding(.top, 10)
        }
        .padding(14).frame(width: 272)
        .background { RoundedRectangle(cornerRadius: 18).fill(Color.sheetPaper).shadow(color: .black.opacity(0.26), radius: 17, y: 12) }
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(Color.line))
        .accessibilityElement(children: .contain).accessibilityLabel("Until a date")
        .onAppear { inGrid = true }
    }

    /// With the year only when the month alone could be taken for this one.
    private func format(_ today: Day) -> String { day.year != today.year && day.month == today.month ? "MMMM d, yyyy" : "MMMM d" }

    private func cell(_ cell: Day, _ days: ClosedRange<Day>) -> some View {
        let chosen = cell == day, open = days.contains(cell)
        return Button { day = cell } label: {
            Text(verbatim: "\(cell.day)").text(13, chosen ? .semibold : .regular, chosen ? .white : open ? .ink : .faint).monospacedDigit()
                .opacity(open ? 1 : 0.4).frame(maxWidth: .infinity).frame(height: 30)
                .background { if chosen { Capsule().fill(Color.blue) } }.contentShape(Capsule())
        }.buttonStyle(.plain).focusable(false).disabled(!open).accessibilityAddTraits(chosen ? .isSelected : [])
            .accessibilityIdentifier("day-\(cell.year)-\(cell.month)-\(cell.day)")
    }

    private func arrow(_ symbol: String, _ label: LocalizedStringKey, _ step: Int, _ open: Bool) -> some View {
        Button { month = Day(calendar.date(byAdding: .month, value: step, to: month.noon(in: calendar)!)!, in: calendar) } label: {
            Image(systemName: symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.ink)
                .frame(width: 30, height: 30).contentShape(Rectangle())
        }.buttonStyle(Bare()).disabled(!open).accessibilityLabel(label)
    }

    private func move(_ by: Int) {
        guard let now = day.noon(in: calendar), let date = calendar.date(byAdding: .day, value: by, to: now) else { return }
        let next = Day(date, in: calendar)
        guard days.contains(next) else { return }
        day = next; month = Day(next.year, next.month, 1)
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
