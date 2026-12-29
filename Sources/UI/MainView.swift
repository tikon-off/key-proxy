import Shared
import SwiftUI

public struct MainView: View {
    @Bindable var model: Model
    public init(model: Model) { self.model = model }

    public var body: some View {
        VStack(spacing: 0) {
            TopBar(model: model)
            if !model.health.running { StoppedBand(model: model) }
            Group {
                switch model.page {
                case .history: HistoryPage(model: model)
                case .interception: InterceptionPage(model: model)    // also while stopped: turning off works
                case .programs: AgentsPage(model: model)    // also while stopped: the words can be copied
                case .about: AboutPage(model: model)
                case .keys where model.services.isEmpty: FirstKey(model: model)
                case .keys: KeysPage(model: model)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .background(Color.paper)
        .disabled(model.sheet != nil).environment(\.isCovered, model.sheet != nil).accessibilityHidden(model.sheet != nil)    // or Tab would leave the form
        .overlayPreferenceValue(TermPlaces.self) { places in
            if case let .until(id, day) = model.sheet {
                DateUnderRow(model: model, id: id, day: day, place: places[id])
            } else if let sheet = model.sheet {
                Color.black.opacity(0.25)
                SheetView(model: model, sheet: sheet)
                    .background { RoundedRectangle(cornerRadius: 20).fill(Color.sheetPaper).shadow(color: .black.opacity(0.3), radius: 30, y: 12) }
                    .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(Color.line))
            }
        }
        .frame(width: 890, height: 680)
        .ignoresSafeArea()
        .focusEffectDisabled(!model.byKeyboard)    // macOS gives the keyboard to something as soon as the window opens, and would frame it
        .environment(\.locale, Words.locale)
    }
}

/// The tabs, in line with the window's buttons, which macOS puts 26 points down; the plus where there is
/// something to add.
private struct TopBar: View {
    let model: Model

    var body: some View {
        HStack(spacing: 0) {
            tab("Keys", .keys, "tab-keys")
            tab("History", .history, "tab-history")
            tab("Interception", .interception, "tab-interception")
            tab("Programs", .programs, "tab-programs")
            tab("About", .about, "tab-about")
        }
        .disabled(model.busy)    // or what a change answers would land on another page
        .padding(3).background(Color.pill, in: Capsule())
        .frame(maxWidth: .infinity)
        .overlay(alignment: .trailing) {
            switch model.page {
            case .keys: plus("Add Key", "add") { model.show(.add(Draft())) }
            case .programs: plus("Add Program", "add-agent") { model.show(.addAgent(Rules.newWord(among: model.agents))) }
            default: EmptyView()
            }
        }
        .padding(.horizontal, 16).frame(height: 52)
        .background { Color.clear.contentShape(Rectangle()).gesture(WindowDragGesture()) }    // the empty places move the window
        .padding(.bottom, 8)
    }

    private func tab(_ title: LocalizedStringKey, _ page: Model.Page, _ id: String) -> some View {
        let chosen = model.page == page
        return Button { model.go(page) } label: {
            Text(title).text(13, chosen ? .semibold : .medium).padding(.horizontal, 18).frame(height: 28)
                .background { if chosen { Capsule().fill(Color.seg).shadow(color: .black.opacity(0.16), radius: 1.5, y: 1) } }
                .contentShape(Capsule()).contentShape(.focusEffect, Capsule())
        }.buttonStyle(Bare()).accessibilityIdentifier(id).accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private func plus(_ title: LocalizedStringKey, _ id: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "plus").font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 34, height: 34).background(Color.blue, in: Circle()).contentShape(Circle()).contentShape(.focusEffect, Circle())
        }.buttonStyle(Bare()).help(title).accessibilityLabel(title).accessibilityIdentifier(id).disabled(model.busy || !model.health.running)
    }
}

/// Over every page while the service does not run, or nobody can tell whether it does.
private struct StoppedBand: View {
    let model: Model

    private var title: String {
        model.health.unsure == true ? String(localized: "Key Proxy cannot check itself.") : String(localized: "Key Proxy is not running.")
    }
    private var text: String {
        if model.health.unsure == true {    // it may well run: nothing here says it stopped
            return String(localized: "Its helper does not answer, but Key Proxy's address still does. Agents may still reach the services that are switched on.")
        }
        let when = model.stopped.map { Words.date($0, "HH:mm") }, known = model.health.reason
        let first = when.map { known == nil ? String(localized: "It stopped at \($0) and could not start again by itself.") : String(localized: "It stopped at \($0).") }
            ?? (known == nil ? String(localized: "It could not start by itself.") : nil)
        return [first, known, String(localized: "While it is stopped, agents cannot reach the services. The keys are kept.")].compactMap { $0 }.joined(separator: " ")
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.circle").font(.system(size: 18, weight: .medium)).foregroundStyle(Color.redInk)
            VStack(alignment: .leading, spacing: 3) {
                Text("\(Text(title).fontWeight(.semibold).foregroundStyle(Color.redInk)) \(Text(verbatim: text).foregroundStyle(Color.ink))")
                    .font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
                Text("Did not help? Restart the Mac: Key Proxy opens by itself.").text(12, .regular, .faint)
            }.frame(maxWidth: .infinity, alignment: .leading)
            Button(model.busy ? "Starting…" : "Start Again") { Task { await model.restart() } }
                .buttonStyle(Pill(kind: .main)).disabled(model.busy).accessibilityIdentifier("start-again")
        }
        .padding(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 14))
        .background(Color.redSoft, in: RoundedRectangle(cornerRadius: 16))
        .padding(.horizontal, 42).padding(.bottom, 12)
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
            }.padding(.top, 4).padding(.bottom, 14)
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
            Text("No text of requests and no keys are kept here. A program without a word of its own is “unnamed”.").text(13, .regular, .faint).padding(.vertical, 14).padding(.bottom, 8)
        }.padding(.horizontal, 42)
    }

    private func choice(_ title: LocalizedStringKey, _ value: Bool) -> some View {
        Button { model.onlyRefusals = value } label: {
            Text(title).text(13, .medium).padding(.horizontal, 17).frame(height: 27)
                .background(model.onlyRefusals == value ? Color.seg : .clear, in: Capsule()).contentShape(Capsule())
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
                    Button { model.openKey(id) } label: { Text("Open \(model.title(id))").fontWeight(.medium).foregroundStyle(Color.blueInk) }.buttonStyle(Bare())
                }
            } else if event.status == 0 { Text("The agent did not wait for the answer").foregroundStyle(Color.faint) }
            else { Text("Done in \(Words.seconds(event.seconds)) s").foregroundStyle(Color.faint) }
        }.text(13)
    }
}

struct FirstKey: View {
    let model: Model
    var body: some View {
        VStack(spacing: 0) {
            KeyMark(size: 34, width: 3).foregroundStyle(Color.blueInk)
                .frame(width: 72, height: 72).background(Color.blueSoft, in: RoundedRectangle(cornerRadius: 20))
            Text("Add your first key").text(22, .bold).padding(.top, 20).padding(.bottom, 6)
            Text("When an agent needs a service, Key Proxy adds the key on the way and passes the answer back. The agent never sees the key.")
                .text(14, .regular, .faint).multilineTextAlignment(.center).lineSpacing(3).frame(width: 370).fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 22)
            Button("Add Key") { model.show(.add(Draft())) }.buttonStyle(Pill(kind: .main, height: 38)).disabled(!model.health.running)
        }.padding(.bottom, 60).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct AboutPage: View {
    let model: Model

    var body: some View {
        let running = model.health.running
        VStack(spacing: 0) {
            KeyMark(size: 42, width: 3.5).foregroundStyle(.white)
                .frame(width: 88, height: 88).background(Color.blue, in: RoundedRectangle(cornerRadius: 24))
            Text(verbatim: "Key Proxy").text(22, .bold).padding(.top, 20).padding(.bottom, 4)
            Text("Keeps your keys on this Mac and adds them to requests, so agents never see them.")
                .text(14, .regular, .faint).multilineTextAlignment(.center).lineSpacing(3).frame(width: 380).fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 26)
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Text("Status").text(13)
                    Spacer()
                    Circle().fill(running ? Color.green : .redInk).frame(width: 9, height: 9)
                    Text(running ? "Running" : model.health.unsure == true ? "Cannot check itself" : "Not running")
                        .text(13, .semibold, running ? .ink : .redInk)
                }.frame(height: 50).accessibilityElement(children: .combine).accessibilityIdentifier("status")
                Rectangle().fill(Color.line).frame(height: 1)
                HStack {
                    Text("Version").text(13)
                    Spacer()
                    Text(verbatim: model.version ?? "—").text(13, .regular, .faint).monospacedDigit()
                }.frame(height: 50)
            }.padding(.horizontal, 18).frame(width: 420).background(Color.card, in: RoundedRectangle(cornerRadius: 16))
        }.padding(.top, model.health.running ? 84 : 44).frame(maxWidth: .infinity)
    }
}
