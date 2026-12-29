import Shared
import SwiftUI

/// Who asked for what: a period, the keys and the programs counted, and the requests themselves.
struct HistoryPage: View {
    @Bindable var model: Model

    /// A line of the list: a request, or the day the following ones belong to.
    private enum Line: Identifiable {
        case day(Date), request(Event)
        var id: Int { switch self { case let .day(day): -Int(day.timeIntervalSince1970); case let .request(event): event.id } }
    }

    var body: some View {
        let calendar = Calendar.current, since = model.period.start(now: model.today, calendar: calendar)
        let count = Count(model.history, since: since, key: model.pickedKey, program: model.pickedProgram)
        let requests = model.onlyRefusals ? count.requests.filter(\.isRefusal) : count.requests
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(Count.headline(count.requests.count, model.period, since: since, kept: model.logStart, today: model.today,
                                    reading: model.logPending, unreadable: model.logUnreadable)).text(17, .bold).monospacedDigit().accessibilityIdentifier("requests")
                Spacer()
                Segments(choices: [("Today", Period.today, "today"), ("7 days", .week, "week"), ("30 days", .month, "month")], chosen: $model.period)
            }.padding(.bottom, 10)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    cards(count)
                    HStack(spacing: 10) {
                        Text("Requests").text(15, .semibold)
                        if let key = model.pickedKey { chip(keyName(key).name, "clear-key") { model.pickedKey = nil } }
                        if let program = model.pickedProgram { chip(programName(program).name, "clear-program") { model.pickedProgram = nil } }
                        Spacer()
                        Segments(choices: [("All", false, "all"), ("Refused", true, "refused")], chosen: $model.onlyRefusals)
                    }.padding(.top, 14).padding(.bottom, 4)
                    if requests.isEmpty {
                        Text(nothing(count.requests.isEmpty)).text(13, .regular, .faint).padding(.vertical, 8)
                    } else {
                        columns(Text("Time"), Text("Key"), Text("Program"), Text("What")) { Text("Result") }
                            .text(12, .regular, .faint).padding(.top, 3).padding(.bottom, 5)
                        separator
                        ForEach(lines(requests, calendar)) { line in
                            switch line {
                            case let .day(day):
                                Text(Words.day(day, now: model.today)).text(13, .semibold).padding(.top, 14).padding(.bottom, 6)
                                separator
                            case let .request(event):
                                row(event).padding(.vertical, 8)
                                separator
                            }
                        }
                    }
                }
            }
            separator
            Text("No text of requests and no keys are kept here. A program without a word of its own is “unnamed”.").text(12, .regular, .faint).padding(.vertical, 10)
        }.padding(.horizontal, 42).padding(.top, 4)
    }

    private var separator: some View { Rectangle().fill(Color.line).frame(height: 1) }

    // MARK: the head

    private func nothing(_ none: Bool) -> String {
        if model.logPending { return String(localized: "Reading the history…") }
        if !none { return String(localized: "No refusals") }
        if model.logUnreadable && model.history.isEmpty { return String(localized: "Nothing could be read") }
        return model.history.isEmpty ? String(localized: "No requests from agents yet") : String(localized: "No requests here")
    }

    // MARK: the two lists

    private func keyName(_ id: String) -> (name: String, note: String?) {
        if id.isEmpty { return (String(localized: "No such service"), nil) }
        let here = model.services.contains { $0.id == id }
        return (model.title(id), here ? nil : known(id) == nil ? String(localized: "removed") : String(localized: "not added"))
    }

    private func programName(_ word: String) -> (name: String, note: String?) {
        if word.isEmpty { return (String(localized: "not recorded"), nil) }
        return (word, model.agents.first { $0.word == word }?.program)
    }

    private func cards(_ count: Count) -> some View {
        let rows = min(6, max(1, count.keys.count, count.programs.count))
        return HStack(spacing: 12) {
            TallyCard(model: model, title: "Keys", name: "history-key", rows: count.keys, lines: rows, label: keyName, chosen: $model.pickedKey)
            TallyCard(model: model, title: "Programs", name: "history-program", rows: count.programs, lines: rows, label: programName,
                      chosen: $model.pickedProgram)
        }
    }

    private func chip(_ title: String, _ id: String, _ clear: @escaping () -> Void) -> some View {
        Button(action: clear) {
            HStack(spacing: 6) {
                Text(verbatim: title).lineLimit(1).truncationMode(.middle)
                Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
            }.text(13, .semibold, .blueInk).padding(.horizontal, 11).frame(height: 26).frame(maxWidth: 200)
                .fixedSize(horizontal: true, vertical: false).background(Color.blueSoft, in: Capsule()).contentShape(Capsule())
        }.buttonStyle(Bare()).accessibilityLabel("Show all, not only \(title)").accessibilityIdentifier(id)
    }

    // MARK: the requests

    /// Over more than one day, each day is named before its requests.
    private func lines(_ events: [Event], _ calendar: Calendar) -> [Line] {
        if model.period == .today { return events.map(Line.request) }
        var lines: [Line] = [], day = Date.distantFuture
        lines.reserveCapacity(events.count + model.period.rawValue)
        for event in events {
            if event.time < day { day = calendar.startOfDay(for: event.time); lines.append(.day(day)) }
            lines.append(.request(event))
        }
        return lines
    }

    private func columns(_ time: Text, _ key: Text, _ program: Text, _ what: Text, @ViewBuilder _ result: () -> some View) -> some View {
        HStack(alignment: .top, spacing: 0) {
            time.frame(width: 64, alignment: .leading)
            key.lineLimit(2).padding(.trailing, 10).frame(width: 121, alignment: .leading)
            program.lineLimit(3).truncationMode(.middle).padding(.trailing, 10).frame(width: 97, alignment: .leading)
            what.lineLimit(2).truncationMode(.middle).padding(.trailing, 10).frame(width: 137, alignment: .leading)
            VStack(alignment: .leading, spacing: 3) { result() }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func row(_ event: Event) -> some View {
        let word = Text(verbatim: programName(event.agent ?? "").name).foregroundStyle(event.agent == nil ? Color.faint : .ink)
        let mark = event.mark.map { Text(verbatim: $0).font(.system(size: 12)).foregroundStyle(Color.faint) }
        return columns(Text(Words.date(event.time, "HH:mm")).foregroundStyle(Color.faint).monospacedDigit(),
                       Text(verbatim: keyName(event.service ?? "").name).fontWeight(.semibold),
                       mark.map { Text("\(word)\n\($0)") } ?? word, Text(model.action(event))) {
            if let refusal = model.refusal(event) {
                Text("\(Text(verbatim: "\(refusal.who):").fontWeight(.semibold).foregroundStyle(Color.redInk)) \(Text(verbatim: "\(refusal.why) \(refusal.whatToDo)"))")
                    .fixedSize(horizontal: false, vertical: true)
                if refusal.offersToOpen, let id = event.service, model.services.contains(where: { $0.id == id }) {
                    Button { model.openKey(id) } label: { Text("Open \(model.title(id))").fontWeight(.medium).foregroundStyle(Color.blueInk) }.buttonStyle(Bare())
                }
            } else if event.status == 0 { Text("The agent did not wait for the answer").foregroundStyle(Color.faint) }
            else { Text("Done in \(Words.seconds(event.seconds)) s").foregroundStyle(Color.faint) }
        }.text(13)
    }
}

/// A row of choices, one of them taken.
private struct Segments<Value: Equatable>: View {
    let choices: [(title: LocalizedStringKey, value: Value, id: String)]
    @Binding var chosen: Value

    var body: some View {
        HStack(spacing: 0) {
            ForEach(choices, id: \.id) { choice in
                let on = chosen == choice.value
                Button { chosen = choice.value } label: {
                    Text(choice.title).text(13, .medium).padding(.horizontal, 14).frame(height: 26)
                        .background(on ? Color.seg : .clear, in: Capsule()).contentShape(Capsule()).contentShape(.focusEffect, Capsule())
                }.buttonStyle(Bare()).accessibilityAddTraits(on ? .isSelected : []).accessibilityIdentifier("history-\(choice.id)")
            }
        }.padding(3).background(Color.pill, in: Capsule())
    }
}

/// Keys or programs with their requests. A click keeps only that one, a second click lets it go. One stop for
/// the keyboard, as the other lists.
private struct TallyCard: View {
    let model: Model, title: LocalizedStringKey, name: String, rows: [Count.Row], lines: Int
    let label: (String) -> (name: String, note: String?)
    @Binding var chosen: String?
    @State private var choice: String?
    @FocusState private var inList: Bool

    var body: some View {
        let most = max(1, rows.map(\.count).max() ?? 1)
        let here = choice.flatMap { id in rows.contains { $0.id == id } ? id : nil } ?? chosen ?? rows.first?.id
        VStack(alignment: .leading, spacing: 0) {
            Text(title).text(13, .semibold).padding(.leading, 10).padding(.bottom, 6)
            ScrollViewReader { reader in
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(rows) { row in
                            line(row, most: most).ring(inList && model.byKeyboard && here == row.id, 9).id(row.id)
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(height: 28 * Double(lines), alignment: .top)
                .focusable(interactions: .edit).focused($inList).focusEffectDisabled()
                .onKeyPress(keys: [.upArrow, .downArrow]) { press in
                    let ids = rows.map(\.id), now = here.flatMap(ids.firstIndex(of:)) ?? 0
                    let next = now + (press.key == .upArrow ? -1 : 1)
                    if ids.indices.contains(next) { choice = ids[next]; reader.scrollTo(ids[next]) }
                    return .handled
                }
                .onKeyPress(.return) {
                    guard let here else { return .ignored }
                    choice = here; toggle(here)
                    return .handled
                }
                // Chosen from elsewhere, the row may be below the edge.
                .onAppear { if let chosen { Task { reader.scrollTo(chosen) } } }
            }
        }
        .padding(EdgeInsets(top: 12, leading: 8, bottom: 8, trailing: 8))
        .frame(maxWidth: .infinity, alignment: .leading)    // also with no rows
        .background(Color.card, in: RoundedRectangle(cornerRadius: 16))
    }

    private func toggle(_ id: String) { chosen = chosen == id ? nil : id }

    private func line(_ row: Count.Row, most: Int) -> some View {
        let on = chosen == row.id, said = label(row.id)
        let ink: Color = on ? .white : .ink, faint: Color = on ? .white : .faint
        let number = row.count.formatted(.number.locale(Words.locale))
        let note = said.note.map { Text(verbatim: " \($0)").foregroundStyle(faint) }
        let title = Text(verbatim: said.name).fontWeight(.semibold)
        return Button { choice = row.id; toggle(row.id) } label: {
            HStack(spacing: 10) {
                (note.map { Text("\(title)\($0)") } ?? title).text(13, .regular, ink).lineLimit(1).frame(width: 140, alignment: .leading)
                GeometryReader { box in
                    Capsule().fill(on ? Color.white : .blueInk).frame(width: row.count == 0 ? 0 : max(3, box.size.width * Double(row.count) / Double(most)))
                }.frame(height: 6)
                Text(row.refused > 0 ? String(localized: "\(row.refused) refused") : "").text(12, .regular, on ? .white : .redInk)
                    .lineLimit(1).fixedSize().frame(minWidth: 62, alignment: .trailing)
                Text(verbatim: number).text(13, .regular, ink).monospacedDigit().fixedSize().frame(minWidth: 26, alignment: .trailing)
            }
            .padding(.horizontal, 10).frame(height: 28).opacity(row.count == 0 && !on ? 0.55 : 1)
            .background(on ? Color.blue : .clear, in: RoundedRectangle(cornerRadius: 9)).contentShape(Rectangle())
        }
        .buttonStyle(Bare()).focusable(false).help(said.note.map { "\(said.name) \($0)" } ?? said.name)
        .accessibilityLabel("\(said.name) \(said.note ?? ""): \(number) requests, \(row.refused) refused")
        .accessibilityAddTraits(on ? .isSelected : []).accessibilityIdentifier("\(name)-\(row.id)")
    }
}
