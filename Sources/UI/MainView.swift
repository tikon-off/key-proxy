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
                else if model.page == .interception { InterceptionPage(model: model) }    // also while stopped: turning off works
                else if model.page == .agents { AgentsPage(model: model) }    // also while stopped: the words can be copied
                else if !model.health.running { StoppedPage(model: model) }
                else if case let .service(id) = model.page, let service = model.services.first(where: { $0.id == id }) {
                    ServicePage(model: model, service: service)
                } else {
                    Centered(red: false, title: "Add your first key",
                             text: String(localized: "When an agent needs a service, Key Proxy adds the key on the way and passes the answer back. The agent never sees the key."),
                             button: "Add Key", below: nil) { model.show(.add(Draft())) }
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
            Text("Keys").text(12, .semibold, .faint).padding(.leading, 20).padding(.top, 48).padding(.bottom, 10)
            if model.services.isEmpty { Text("None yet").text(13, .regular, .faint).padding(.leading, 20).padding(.vertical, 8) }
            if !model.services.isEmpty { list }
            Button { model.show(.add(Draft())) } label: {
                HStack(spacing: 8) { Image(systemName: "plus").font(.system(size: 12, weight: .semibold)); Text("Add Key").font(.system(size: 13, weight: .medium)) }
                    .foregroundStyle(Color.blueInk).padding(.horizontal, 8).padding(.vertical, 12).contentShape(Rectangle())
                    .contentShape(.focusEffect, RoundedRectangle(cornerRadius: 7).inset(by: 6))
            }.buttonStyle(Bare()).padding(.leading, 12).accessibilityIdentifier("add").disabled(!model.health.running)
            Rectangle().fill(Color.line).frame(height: 1).padding(.horizontal, 20).padding(.vertical, 6)
            navigation("History", "clock", .history).padding(.top, 5)
            navigation("Interception", "arrow.triangle.branch", .interception).padding(.top, 2)
            navigation("Agents", "person.2", .agents).padding(.top, 2)
            Spacer()
            HStack(spacing: 9) {
                let unsure = model.health.unsure == true
                Circle().fill(model.health.running ? Color.green : .redInk).frame(width: 9, height: 9)
                Text(model.health.running ? "Key Proxy is running" : unsure ? "Key Proxy cannot check itself" : "Key Proxy is not running")
                    .text(13, .regular, model.health.running ? .faint : .redInk)
            }.padding(.leading, 20).padding(.bottom, model.version == nil ? 18 : 6)
            if let version = model.version { Text("Version \(version)").text(11, .regular, .faint).padding(.leading, 38).padding(.bottom, 16) }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private func navigation(_ title: LocalizedStringKey, _ symbol: String, _ page: Model.Page) -> some View {
        Button { model.page = page; model.refresh() } label: {
            let chosen = model.page == page
            HStack(spacing: 10) { Image(systemName: symbol).font(.system(size: 14)); Text(title).font(.system(size: 13, weight: .medium)); Spacer() }
                .foregroundStyle(chosen ? .white : Color.ink).padding(.horizontal, 10).frame(height: 36)
                .background(chosen ? Color.blue : .clear, in: RoundedRectangle(cornerRadius: 9)).contentShape(Rectangle())
                .contentShape(.focusEffect, RoundedRectangle(cornerRadius: 9))
        }.buttonStyle(Bare()).padding(.horizontal, 10)
    }

    /// One stop for the keyboard: the arrows move the choice, and the blue row shows where it is.
    private var list: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(spacing: 2) { ForEach(model.services) { row($0).id($0.id) } }.padding(.horizontal, 10)
            }.scrollBounceBehavior(.basedOnSize).frame(maxHeight: min(292, Double(model.services.count) * 49)).fixedSize(horizontal: false, vertical: true)
                .focusable(interactions: .edit).focused($inList).focusEffectDisabled()
                .overlay { Color.clear.padding(.horizontal, 10).ring(inList && model.byKeyboard && (model.page == .history || model.page == .interception || model.page == .agents), 9) }    // no blue row then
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
        let state: String = model.health.unsure == true ? String(localized: "Unknown") : !model.health.running ? "" : !on ? String(localized: "Off")
            : model.minutesLeft(service.id).map { String(localized: "\($0) min left") } ?? String(localized: "On")
        return Button { model.page = .service(service.id) } label: {
            HStack(spacing: 10) {
                Circle().fill(on ? (chosen ? .white : Color.green) : .clear)
                    .overlay(Circle().strokeBorder(on ? .clear : (chosen ? .white : Color.faint))).frame(width: 9, height: 9)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        Text(service.title).text(13, .medium, chosen ? .white : .ink).lineLimit(1)
                        if model.isMarked(service.id) {
                            Image(systemName: "exclamationmark.circle").font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(chosen ? .white : Color.redInk).accessibilityLabel("Refused")
                        }
                    }
                    Text(service.last4 == nil ? (service.isLocal ? String(localized: "no key set") : String(localized: "no key")) : service.dots).text(12, .regular, chosen ? .white.opacity(0.85) : .faint)
                }
                Spacer(minLength: 4)
                Text(state).text(12, .regular, chosen ? .white : .faint).fixedSize()
            }
            .padding(.horizontal, 10).frame(height: 47)
            .background(chosen ? Color.blue : .clear, in: RoundedRectangle(cornerRadius: 9)).contentShape(Rectangle())
        }.buttonStyle(Bare()).focusable(false)
    }
}

/// Copies a text and shows a tick for a moment.
struct CopyButton: View {
    let model: Model, text: String, help: LocalizedStringKey
    @State private var copied = false

    var body: some View {
        Button {
            model.copy(text); copied = true
            Task { try? await Task.sleep(for: .seconds(1.5)); copied = false }
        } label: {
            Image(systemName: copied ? "checkmark" : "doc.on.doc").font(.system(size: 10, weight: .medium))
                .foregroundStyle(copied ? Color.green : Color.blueInk).frame(width: 14, height: 14).contentShape(Rectangle())
        }.buttonStyle(Bare()).help(help).accessibilityLabel(help).accessibilityIdentifier("copy")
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
                    address(base).help("Agents reach the service at this address")
                    if let claude, claude != base { address(claude, "  for Claude Code") }
                    if service.intercepts == true {
                        Button { model.page = .interception; model.refresh() } label: {
                            Text("Caught for every program on this Mac").text(11, .medium, .blueInk)
                        }.buttonStyle(Bare()).padding(.top, 2).accessibilityIdentifier("caught")
                    }
                }
            }.padding(.top, 24).padding(.bottom, 18)
            term.padding(18).background(Color.card, in: RoundedRectangle(cornerRadius: 13))
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(service.ours?.id == "ollama" ? "No key needed" : service.last4 == nil ? (service.isLocal ? "No key set" : "No key") : "Key \(service.dots)").text(14, .semibold)
                    if service.isLocal && service.last4 == nil {
                        Text("Agents can also reach the model's app directly, around Key Proxy: switching off closes only this route.").text(13, .regular, .faint)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if let added = service.added { Text("Added \(Words.date(added, "MMMM d"))").text(13, .regular, .faint) }
                }
                Spacer()
                if !(service.ours?.id == "ollama") {
                    Button(service.last4 == nil ? "Enter…" : "Replace…") { model.show(.replace(service.id)) }.buttonStyle(Pill()).accessibilityIdentifier("replace")
                }
                Button("Delete…") { model.show(.delete(service.id)) }.buttonStyle(Pill(kind: .dangerText)).accessibilityIdentifier("delete")
            }.padding(.horizontal, 18).padding(.vertical, 12).frame(minHeight: 65).background(Color.card, in: RoundedRectangle(cornerRadius: 13)).padding(.top, 12)
            if model.sheet == nil, let error = model.error { Text(error).text(13, .regular, .redInk).padding(.top, 8) }
            HStack {
                Text("Recent requests").text(15, .semibold)
                Spacer()
                Button { model.page = .history } label: { Text("All history").text(13, .medium, .blueInk).contentShape(.focusEffect, RoundedRectangle(cornerRadius: 6).inset(by: -4)) }.buttonStyle(Bare())
            }.padding(.top, 22).padding(.bottom, 6)
            recent
        }.padding(.leading, 24).padding(.trailing, 34).disabled(model.busy)
    }

    private func address(_ base: String, _ note: LocalizedStringKey = "") -> some View {
        let url = "http://\(Place.address)/\(service.id)\(base)"
        return HStack(spacing: 5) {
            (Text(verbatim: url) + Text(note)).text(11, .regular, .faint).textSelection(.enabled)
            CopyButton(model: model, text: url, help: "Copy the address")
        }
    }

    private var term: some View {
        let on = model.isOn(service.id), left = model.minutesLeft(service.id)
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(!on ? "Off" : left.map { "On for \(Words.minutes($0)) more" } ?? "On").text(17, .semibold)
                    Text(!on ? (service.isLocal ? "The model cannot be reached through Key Proxy" : "Agents cannot reach the service")
                         : left == nil ? "On until you switch it off"
                         : "Switches off by itself at \(Words.date(Date(timeIntervalSince1970: Double(model.spans[service.id]?.end ?? 0)), "HH:mm"))")
                        .text(13, .regular, .faint)
                }
                Spacer()
                if on { Button("Switch Off") { Task { await model.switchOff(service.id) } }.buttonStyle(Pill()).accessibilityIdentifier("off") }
            }
            if on, left != nil {
                Capsule().fill(Color.amberSoft).frame(height: 6)
                    .overlay(alignment: .leading) { GeometryReader { g in Capsule().fill(Color.amber).frame(width: g.size.width * model.partLeft(service.id)) } }
                    .padding(.top, 14)
            }
            HStack(spacing: 7) {
                Text(on ? "Switch on again" : "Switch on").text(13, .regular, .faint).padding(.trailing, 6)
                ForEach(Term.allCases, id: \.self) { term in
                    Button(term.title) { Task { await model.make(.switchOn(id: service.id, term)) } }.buttonStyle(Pill(wide: true, height: 31))
                }
            }.padding(.top, 16).disabled(!service.isReady)
        }
    }

    @ViewBuilder private var recent: some View {
        let events = model.history.filter { $0.service == service.id }.prefix(3)
        if events.isEmpty { Text("No requests from agents yet").text(13, .regular, .faint).padding(.top, 6) }
        ForEach(Array(events.enumerated()), id: \.element.id) { index, event in
            let refusal = model.refusal(event)
            HStack(alignment: .top, spacing: 18) {
                Text(Words.date(event.time, "HH:mm")).text(13, .regular, refusal == nil ? .faint : .ink).monospacedDigit()
                VStack(alignment: .leading, spacing: 3) {
                    Text(model.action(event)).text(13, refusal == nil ? .regular : .semibold).lineLimit(1).truncationMode(.middle)
                    if let refusal {
                        Text("\(refusal.who): \(refusal.why)").text(13)
                        Text("What to do: \(refusal.whatToDo)").text(13).lineLimit(2)
                    }
                }
                Spacer()
                Text(refusal == nil ? "Done" : "Refused").text(13, refusal == nil ? .regular : .semibold, refusal == nil ? .faint : .redInk)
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
                Text("History").text(22, .bold)
                Spacer()
                HStack(spacing: 0) { choice("All", false); choice("Refusals only", true) }.padding(3).background(Color.pill, in: Capsule())
            }.padding(.top, 26).padding(.bottom, 14)
            if events.isEmpty {
                Text(model.onlyRefusals ? "No refusals" : "No requests from agents yet").text(13, .regular, .faint)
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(days, id: \.key) { day, events in
                            Text(Words.day(day, now: model.now)).text(13, .semibold).padding(.bottom, 12)
                            columns(Text("Time"), Text("Service"), Text("Request")) { Text("Result") }.text(12, .regular, .faint).padding(.bottom, 8)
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
            Text("No text of requests and no keys are kept here. An agent without a word of its own is “unnamed”.").text(13, .regular, .faint).padding(.vertical, 14).padding(.bottom, 8)
        }.padding(.leading, 24).padding(.trailing, 34)
    }

    private func choice(_ title: LocalizedStringKey, _ value: Bool) -> some View {
        Button { model.onlyRefusals = value } label: {
            Text(title).text(13, .medium).padding(.horizontal, 17).frame(height: 27)
                .background(model.onlyRefusals == value ? Color.sheetPaper : .clear, in: Capsule()).contentShape(Capsule())
        }.buttonStyle(Bare()).accessibilityAddTraits(model.onlyRefusals == value ? .isSelected : [])
    }

    private func columns(_ time: Text, _ service: Text, _ action: Text, lines: Int = 1, @ViewBuilder _ result: () -> some View) -> some View {
        HStack(alignment: .top, spacing: 0) {
            time.frame(width: 63, alignment: .leading)
            service.lineLimit(lines).padding(.trailing, 8).frame(width: 113, alignment: .leading)
            action.lineLimit(2).truncationMode(.middle).padding(.trailing, 10).frame(width: 131, alignment: .leading)
            VStack(alignment: .leading, spacing: 3) { result() }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func row(_ event: Event) -> some View {
        let name = Text(model.title(event.service)).fontWeight(.semibold)
        let mark = event.mark.map { Text(verbatim: $0).font(.system(size: 12)).foregroundStyle(Color.faint) }
        return columns(Text(Words.date(event.time, "HH:mm")).foregroundStyle(Color.faint).monospacedDigit(),
                       mark.map { Text("\(name)\n\($0)") } ?? name, Text(model.action(event)), lines: mark == nil ? 1 : 4) {
            if let refusal = model.refusal(event) {
                Text(refusal.who).fontWeight(.semibold).foregroundStyle(Color.redInk)
                Text(refusal.why)
                Text(refusal.whatToDo).foregroundStyle(Color.faint)
                if refusal.offersToOpen, let id = event.service, model.services.contains(where: { $0.id == id }) {
                    Button { model.page = .service(id) } label: { Text("Open \(model.title(id))").fontWeight(.medium).foregroundStyle(Color.blueInk) }.buttonStyle(Bare())
                }
            } else if event.status == 0 { Text("The agent did not wait for the answer").foregroundStyle(Color.faint) }
            else { Text("Done in \(Words.seconds(event.seconds)) s").foregroundStyle(Color.faint) }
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
        if model.health.unsure == true {
            Centered(red: true, title: "Key Proxy cannot check itself",
                     text: String(localized: "Its helper does not answer, but Key Proxy's address still does. Agents may still reach the services that are switched on."),
                     button: model.busy ? "Starting…" : "Start Again", below: "Did not help? Restart the Mac: Key Proxy opens by itself.") {
                Task { await model.restart() }
            }.disabled(model.busy)
        } else { stopped }
    }

    @ViewBuilder private var stopped: some View {
        let when = model.stopped.map { Words.date($0, "HH:mm") }, known = model.health.reason
        let first = when.map { known == nil ? String(localized: "It stopped at \($0) and could not start again by itself.") : String(localized: "It stopped at \($0).") }
            ?? (known == nil ? String(localized: "It could not start by itself.") : nil)
        Centered(red: true, title: "Key Proxy is not running",
                 text: [first, known, String(localized: "While it is stopped, agents cannot reach the services. The keys are kept.")].compactMap { $0 }.joined(separator: " "),
                 button: model.busy ? "Starting…" : "Start Again", below: "Did not help? Restart the Mac: Key Proxy opens by itself.") {
            Task { await model.restart() }
        }.disabled(model.busy)
    }
}
