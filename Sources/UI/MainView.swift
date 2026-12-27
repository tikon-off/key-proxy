import Shared
import SwiftUI

public struct MainView: View {
    @Bindable var model: Model
    public init(model: Model) { self.model = model }

    public var body: some View {
        HStack(spacing: 0) {
            Sidebar(model: model).frame(width: 245).background(Color.side, in: RoundedRectangle(cornerRadius: 18)).padding(8)
            Group {
                if model.page == .history { HistoryPage(model: model) }
                else if !model.health.running { StoppedPage(model: model) }
                else if case let .service(id) = model.page, let service = model.services.first(where: { $0.id == id }) {
                    ServicePage(model: model, service: service)
                } else {
                    Centered(red: false, title: "Добавь первый ключ",
                             text: String(localized: "Когда агенту понадобится сервис, Key Proxy сама подставит ключ и вернёт ответ. Самого ключа агент не увидит."),
                             button: "Добавить ключ", below: nil) { model.show(.add(Draft())) }
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .background(Color.paper)
        .disabled(model.sheet != nil).environment(\.isCovered, model.sheet != nil).accessibilityHidden(model.sheet != nil)    // or Tab would leave the form
        .overlay {
            if let sheet = model.sheet {
                Color.black.opacity(0.25)
                SheetView(model: model, sheet: sheet)
                    .background { RoundedRectangle(cornerRadius: 20).fill(Color.sheetPaper).shadow(color: .black.opacity(0.3), radius: 30, y: 12) }
                    .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(Color.line))
            }
        }
        .frame(width: 890, height: 608)
        .ignoresSafeArea()
        .focusEffectDisabled(!model.byKeyboard)    // macOS gives the keyboard to something as soon as the window opens, and would frame it
        .environment(\.locale, Words.locale)
    }
}

private struct Sidebar: View {
    @FocusState private var inList: Bool
    let model: Model

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Ключи").text(12, .semibold, .faint).padding(.leading, 20).padding(.top, 48).padding(.bottom, 10)
            if model.services.isEmpty { Text("Пока ни одного").text(13, .regular, .faint).padding(.leading, 20).padding(.vertical, 8) }
            if !model.services.isEmpty { list }
            Button { model.show(.add(Draft())) } label: {
                HStack(spacing: 8) { Image(systemName: "plus").font(.system(size: 12, weight: .semibold)); Text("Добавить ключ").font(.system(size: 13, weight: .medium)) }
                    .foregroundStyle(Color.blueInk).padding(.horizontal, 8).padding(.vertical, 12).contentShape(Rectangle())
                    .contentShape(.focusEffect, RoundedRectangle(cornerRadius: 7).inset(by: 6))
            }.buttonStyle(Bare()).padding(.leading, 12).accessibilityIdentifier("add").disabled(!model.health.running)
            Rectangle().fill(Color.line).frame(height: 1).padding(.horizontal, 20).padding(.vertical, 6)
            Button { model.page = .history } label: {
                let chosen = model.page == .history
                HStack(spacing: 10) { Image(systemName: "clock").font(.system(size: 14)); Text("История").font(.system(size: 13, weight: .medium)); Spacer() }
                    .foregroundStyle(chosen ? .white : Color.ink).padding(.horizontal, 10).frame(height: 36)
                    .background(chosen ? Color.blue : .clear, in: RoundedRectangle(cornerRadius: 9)).contentShape(Rectangle())
                    .contentShape(.focusEffect, RoundedRectangle(cornerRadius: 9))
            }.buttonStyle(Bare()).padding(.horizontal, 10).padding(.top, 5)
            Spacer()
            HStack(spacing: 9) {
                Circle().fill(model.health.running ? Color.green : .redInk).frame(width: 9, height: 9)
                Text(model.health.running ? "Key Proxy работает" : "Key Proxy не работает").text(13, .regular, model.health.running ? .faint : .redInk)
            }.padding(.leading, 20).padding(.bottom, 18)
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    /// One stop for the keyboard: the arrows move the choice, and the blue row shows where it is.
    private var list: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(spacing: 2) { ForEach(model.services) { row($0).id($0.id) } }.padding(.horizontal, 10)
            }.scrollBounceBehavior(.basedOnSize).frame(maxHeight: min(330, Double(model.services.count) * 49)).fixedSize(horizontal: false, vertical: true)
                .focusable(interactions: .edit).focused($inList).focusEffectDisabled()
                .overlay { Color.clear.padding(.horizontal, 10).ring(inList && model.byKeyboard && model.page == .history, 9) }    // no blue row then
                .onKeyPress(keys: [.upArrow, .downArrow]) { press in
                    let ids = model.services.map(\.id), now = ids.firstIndex { model.page == .service($0) } ?? -1
                    let next = now + (press.key == .upArrow ? -1 : 1)
                    if ids.indices.contains(next) { model.page = .service(ids[next]); reader.scrollTo(ids[next]) }
                    return .handled
                }
        }
    }

    private func row(_ service: Service) -> some View {
        let chosen = model.page == .service(service.id) && model.health.running, on = model.isOn(service.id)
        let state: String = !model.health.running ? "" : !on ? String(localized: "Выключен")
            : model.minutesLeft(service.id).map { String(localized: "Ещё \($0) мин") } ?? String(localized: "Включён")
        return Button { model.page = .service(service.id) } label: {
            HStack(spacing: 10) {
                Circle().fill(on ? (chosen ? .white : Color.green) : .clear)
                    .overlay(Circle().strokeBorder(on ? .clear : (chosen ? .white : Color.faint))).frame(width: 9, height: 9)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        Text(service.title).text(13, .medium, chosen ? .white : .ink).lineLimit(1)
                        if model.isMarked(service.id) {
                            Image(systemName: "exclamationmark.circle").font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(chosen ? .white : Color.redInk).accessibilityLabel("Есть отказ")
                        }
                    }
                    Text(service.last4 == nil ? (service.isLocal ? String(localized: "без ключа") : String(localized: "нет ключа")) : service.dots).text(12, .regular, chosen ? .white.opacity(0.85) : .faint)
                }
                Spacer(minLength: 4)
                Text(state).text(12, .regular, chosen ? .white : .faint).fixedSize()
            }
            .padding(.horizontal, 10).frame(height: 47)
            .background(chosen ? Color.blue : .clear, in: RoundedRectangle(cornerRadius: 9)).contentShape(Rectangle())
        }.buttonStyle(Bare()).focusable(false)
    }
}

private struct ServicePage: View {
    let model: Model, service: Service

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                Image(systemName: symbol(for: service)).font(.system(size: 20, weight: .medium)).foregroundStyle(Color.blueInk)
                    .frame(width: 47, height: 47).background(Color.blueSoft, in: RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 1) {
                    Text(service.title).text(22, .bold)
                    Text(service.target).text(13, .regular, .faint)
                    let base = service.base ?? service.ours?.base ?? "", claude = service.claude ?? (service.isElsewhere ? nil : service.ours?.claude)
                    address(base).help("По этому адресу к сервису обращаются агенты")
                    if let claude, claude != base { address(claude, "  для Claude Code") }
                }
            }.padding(.top, 24).padding(.bottom, 18)
            term.padding(18).background(Color.card, in: RoundedRectangle(cornerRadius: 13))
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(service.ours?.id == "ollama" ? "Ключ не нужен" : service.last4 == nil ? (service.isLocal ? "Ключ не задан" : "Ключа нет") : "Ключ \(service.dots)").text(14, .semibold)
                    if service.isLocal && service.last4 == nil {
                        Text("Агенты могут обратиться к программе и напрямую, мимо Key Proxy: выключение закрывает только этот путь.").text(13, .regular, .faint)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if let added = service.added { Text("Добавлен \(Words.date(added, "d MMMM"))").text(13, .regular, .faint) }
                }
                Spacer()
                if !(service.ours?.id == "ollama") {
                    Button(service.last4 == nil ? "Ввести…" : "Заменить…") { model.show(.replace(service.id)) }.buttonStyle(Pill()).accessibilityIdentifier("replace")
                }
                Button("Удалить…") { model.show(.delete(service.id)) }.buttonStyle(Pill(kind: .dangerText)).accessibilityIdentifier("delete")
            }.padding(.horizontal, 18).padding(.vertical, 12).frame(minHeight: 65).background(Color.card, in: RoundedRectangle(cornerRadius: 13)).padding(.top, 12)
            if model.sheet == nil, let error = model.error { Text(error).text(13, .regular, .redInk).padding(.top, 8) }
            HStack {
                Text("Последние обращения").text(15, .semibold)
                Spacer()
                Button { model.page = .history } label: { Text("Вся история").text(13, .medium, .blueInk).contentShape(.focusEffect, RoundedRectangle(cornerRadius: 6).inset(by: -4)) }.buttonStyle(Bare())
            }.padding(.top, 22).padding(.bottom, 6)
            recent
        }.padding(.leading, 24).padding(.trailing, 34).disabled(model.busy)
    }

    private func address(_ base: String, _ note: LocalizedStringKey = "") -> some View {
        (Text(verbatim: "http://\(Place.address)/\(service.id)\(base)") + Text(note)).text(11, .regular, .faint).textSelection(.enabled)
    }

    private var term: some View {
        let on = model.isOn(service.id), left = model.minutesLeft(service.id)
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(!on ? "Выключен" : left.map { "Включён ещё \(Words.minutes($0))" } ?? "Включён").text(17, .semibold)
                    Text(!on ? (service.isLocal ? "Через Key Proxy к модели не обратиться" : "Агенты не могут обращаться к сервису")
                         : left == nil ? "Работает, пока не выключишь"
                         : "Выключится сам в \(Words.date(Date(timeIntervalSince1970: Double(model.spans[service.id]?.end ?? 0)), "HH:mm"))")
                        .text(13, .regular, .faint)
                }
                Spacer()
                if on { Button("Выключить") { Task { await model.switchOff(service.id) } }.buttonStyle(Pill()).accessibilityIdentifier("off") }
            }
            if on, left != nil {
                Capsule().fill(Color.amberSoft).frame(height: 6)
                    .overlay(alignment: .leading) { GeometryReader { g in Capsule().fill(Color.amber).frame(width: g.size.width * model.partLeft(service.id)) } }
                    .padding(.top, 14)
            }
            HStack(spacing: 7) {
                Text(on ? "Включить заново" : "Включить").text(13, .regular, .faint).padding(.trailing, 6)
                ForEach(Term.allCases, id: \.self) { term in
                    Button(term.title) { Task { await model.make(.switchOn(id: service.id, term)) } }.buttonStyle(Pill(wide: true, height: 31))
                }
            }.padding(.top, 16).disabled(!service.isReady)
        }
    }

    @ViewBuilder private var recent: some View {
        let events = model.history.filter { $0.service == service.id }.prefix(3)
        if events.isEmpty { Text("Агенты ещё не обращались").text(13, .regular, .faint).padding(.top, 6) }
        ForEach(Array(events.enumerated()), id: \.element.id) { index, event in
            let refusal = model.refusal(event)
            HStack(alignment: .top, spacing: 18) {
                Text(Words.date(event.time, "HH:mm")).text(13, .regular, refusal == nil ? .faint : .ink).monospacedDigit()
                VStack(alignment: .leading, spacing: 3) {
                    Text(model.action(event)).text(13, refusal == nil ? .regular : .semibold).lineLimit(1).truncationMode(.middle)
                    if let refusal {
                        Text("\(refusal.who): \(Words.small(refusal.why))").text(13)
                        Text("Что делать: \(Words.small(refusal.whatToDo))").text(13).lineLimit(2)
                    }
                }
                Spacer()
                Text(refusal == nil ? "Готово" : "Отказ").text(13, refusal == nil ? .regular : .semibold, refusal == nil ? .faint : .redInk)
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            .background(refusal == nil ? .clear : Color.redSoft, in: RoundedRectangle(cornerRadius: 13))
            if index < events.count - 1, refusal == nil { Rectangle().fill(Color.line).frame(height: 1) }
        }
    }
}

private struct HistoryPage: View {
    @Bindable var model: Model

    var body: some View {
        let events = model.onlyRefusals ? model.history.filter(\.isRefusal) : model.history
        let days = Dictionary(grouping: events) { Calendar.current.startOfDay(for: $0.time) }.sorted { $0.key > $1.key }
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("История").text(22, .bold)
                Spacer()
                HStack(spacing: 0) { choice("Все", false); choice("Только отказы", true) }.padding(3).background(Color.pill, in: Capsule())
            }.padding(.top, 26).padding(.bottom, 14)
            if events.isEmpty {
                Text(model.onlyRefusals ? "Отказов нет" : "Агенты ещё не обращались").text(13, .regular, .faint)
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(days, id: \.key) { day, events in
                            Text(Words.day(day, now: model.now)).text(13, .semibold).padding(.bottom, 12)
                            columns(Text("Время"), Text("Сервис"), Text("Что делали")) { Text("Что вышло") }.text(12, .regular, .faint).padding(.bottom, 8)
                            ForEach(events) { event in
                                Rectangle().fill(Color.line).frame(height: 1)
                                row(event).padding(.vertical, 10)
                            }
                            Spacer().frame(height: 14)
                        }
                    }
                }
            }
            Rectangle().fill(Color.line).frame(height: 1)
            Text("Здесь нет текста запросов и ключей. Какой агент обратился, неизвестно.").text(13, .regular, .faint).padding(.vertical, 14).padding(.bottom, 8)
        }.padding(.leading, 24).padding(.trailing, 34)
    }

    private func choice(_ title: LocalizedStringKey, _ value: Bool) -> some View {
        Button { model.onlyRefusals = value } label: {
            Text(title).text(13, .medium).padding(.horizontal, 17).frame(height: 27)
                .background(model.onlyRefusals == value ? Color.sheetPaper : .clear, in: Capsule()).contentShape(Capsule())
        }.buttonStyle(Bare()).accessibilityAddTraits(model.onlyRefusals == value ? .isSelected : [])
    }

    private func columns(_ time: Text, _ service: Text, _ action: Text, @ViewBuilder _ result: () -> some View) -> some View {
        HStack(alignment: .top, spacing: 0) {
            time.frame(width: 63, alignment: .leading)
            service.lineLimit(1).padding(.trailing, 8).frame(width: 99, alignment: .leading)
            action.lineLimit(2).truncationMode(.middle).padding(.trailing, 10).frame(width: 141, alignment: .leading)
            VStack(alignment: .leading, spacing: 3) { result() }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func row(_ event: Event) -> some View {
        columns(Text(Words.date(event.time, "HH:mm")).foregroundStyle(Color.faint).monospacedDigit(),
                Text(model.title(event.service)).fontWeight(.semibold), Text(model.action(event))) {
            if let refusal = model.refusal(event) {
                Text(refusal.who).fontWeight(.semibold).foregroundStyle(Color.redInk)
                Text(refusal.why)
                Text(refusal.whatToDo).foregroundStyle(Color.faint)
                if refusal.offersToOpen, let id = event.service, model.services.contains(where: { $0.id == id }) {
                    Button { model.page = .service(id) } label: { Text("Открыть \(model.title(id))").fontWeight(.medium).foregroundStyle(Color.blueInk) }.buttonStyle(Bare())
                }
            } else if event.status == 0 { Text("Агент не дождался ответа").foregroundStyle(Color.faint) }
            else { Text("Готово за \(Words.seconds(event.seconds)) с").foregroundStyle(Color.faint) }
        }.text(13)
    }
}

/// The two pages with one picture, a few words and one button.
struct Centered: View {
    let red: Bool, title: LocalizedStringKey, text: String, button: LocalizedStringKey, below: LocalizedStringKey?
    let action: () -> Void
    var body: some View {
        VStack(spacing: 0) {
            KeyMark(size: 34, width: 3).opacity(red ? 0.55 : 1)
                .overlay { if red { Path { $0.move(to: CGPoint(x: 2, y: 2)); $0.addLine(to: CGPoint(x: 32, y: 32)) }.stroke(style: StrokeStyle(lineWidth: 3, lineCap: .round)) } }
                .foregroundStyle(red ? Color.redInk : .blueInk)
                .frame(width: 71, height: 71).background(red ? Color.redSoft : .blueSoft, in: RoundedRectangle(cornerRadius: 17)).padding(.bottom, 20)
            Text(title).text(21, .bold).padding(.bottom, 9)
            Text(text).text(14, .regular, .faint).multilineTextAlignment(.center).lineSpacing(3).frame(width: 365).padding(.bottom, 21)
            Button(button, action: action).buttonStyle(Pill(kind: .main, height: 37))
            if let below { Text(below).text(13, .regular, .faint).multilineTextAlignment(.center).frame(width: 330).padding(.top, 18) }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct StoppedPage: View {
    let model: Model
    var body: some View {
        let when = model.stopped.map { Words.date($0, "HH:mm") }, known = model.health.reason
        let first = when.map { known == nil ? String(localized: "Она остановилась в \($0) и не смогла запуститься сама.") : String(localized: "Она остановилась в \($0).") }
            ?? (known == nil ? String(localized: "Она не смогла запуститься сама.") : nil)
        Centered(red: true, title: "Key Proxy не работает",
                 text: [first, known, String(localized: "Пока она стоит, агенты не могут обращаться к сервисам. Ключи на месте.")].compactMap { $0 }.joined(separator: " "),
                 button: model.busy ? "Запускаю…" : "Запустить снова", below: "Не помогло? Перезагрузи Mac: Key Proxy откроется сама.") {
            Task { await model.restart() }
        }.disabled(model.busy)
    }
}
