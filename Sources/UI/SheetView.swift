import Shared
import SwiftUI

struct SheetView: View {
    let model: Model, sheet: Model.Sheet
    var body: some View {
        switch sheet {
        case .until: EmptyView()    // not in the middle of the window: see DateUnderRow
        case let .add(draft): AddSheet(model: model, draft: draft)
        case let .replace(id): if let s = model.services.first(where: { $0.id == id }) { ReplaceSheet(model: model, service: s) }
        case let .delete(id): if let s = model.services.first(where: { $0.id == id }) { DeleteSheet(model: model, service: s) }
        case let .addAgent(word): AddAgentSheet(model: model, word: word)
        case let .programReady(word): if let agent = model.agents.first(where: { $0.word == word }) { ReadySheet(model: model, agent: agent) }
        case let .renameAgent(word): RenameAgentSheet(model: model, word: word)
        case let .deleteAgent(word): DeleteAgentSheet(model: model, word: word)
        case let .note(title, text):
            VStack(alignment: .leading, spacing: 10) {
                Text(title).text(17, .semibold)
                Text(text).text(13).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                HStack { Spacer(); Button("OK") { model.show(nil) }.buttonStyle(Pill(kind: .main)).keyboardShortcut(.defaultAction) }.padding(.top, 8)
            }.padding(24).frame(width: 395)
        }
    }
}

/// The last line of each sheet, and the reason if the change was refused.
private struct Bottom: View {
    let model: Model, title: LocalizedStringKey, kind: Pill.Kind, ready: Bool
    var asks = true, saysWhy = true, width: CGFloat?
    let action: () async -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if saysWhy, let error = model.error { Text(error).text(12, .regular, .redInk).fixedSize(horizontal: false, vertical: true) }
            HStack(spacing: 8) {
                Text(model.busy ? (asks ? "Waiting and checking…" : "Saving…") : asks ? "Needs your password" : "").text(13, .regular, .faint)
                Spacer()
                Button("Cancel") { model.show(nil) }.buttonStyle(Pill()).keyboardShortcut(.cancelAction)
                Button(title) { Task { await action() } }.buttonStyle(Pill(kind: kind, wide: width != nil)).frame(width: width).keyboardShortcut(.defaultAction).disabled(!ready)
            }.disabled(model.busy)
        }.padding(.top, 8)
    }
}

private struct Labeled<Content: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder let content: Content
    var body: some View { VStack(alignment: .leading, spacing: 6) { Text(title).text(13, .medium); content } }
}

private struct Hint: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).text(12.5, .regular, .faint).fixedSize(horizontal: false, vertical: true) }
}

/// Dots only. macOS keeps other programs from reading the keyboard while the cursor is here.
private struct KeyField: View {
    @Binding var key: String
    @Binding var clipboard: Clipboard
    var prompt: String?
    var body: some View {
        SecureField("", text: $key, prompt: prompt.map { Text($0) }).field().onChange(of: key) { old, new in clipboard.fieldChanged(from: old, to: new) }
    }
}

private func cleaned(_ key: String) -> String { key.trimmingCharacters(in: .whitespacesAndNewlines) }

/// One sheet of one size: the fields never move, only what is in them changes. What a known company needs is filled in,
/// and the owner may correct it.
struct AddSheet: View {
    enum Place { case kind, service, name, address, key, term }
    let model: Model
    @State var draft: Draft
    @State private var clipboard = Clipboard()
    @FocusState private var focus: Place?

    private var ours: Service? { draft.choice.flatMap(known) }
    private var none: Bool { draft.choice == nil }
    private var needsNoKey: Bool { draft.choice == "ollama" }
    private var service: Service { draft.service }
    private var there: Service? { none ? nil : model.services.first { $0.id == service.id } }
    private var isReady: Bool {
        !none && !draft.name.isEmpty && !draft.address.isEmpty && (draft.kind == .local || !cleaned(draft.key).isEmpty)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Add Key").text(17, .semibold)
            VStack(alignment: .leading, spacing: 14) {
                kinds
                HStack(spacing: 10) {
                    Labeled(title: "Service") { companies }
                    Labeled(title: "Name") { TextField("", text: $draft.name).field().focused($focus, equals: .name).disabled(none).accessibilityIdentifier("name") }
                }
                Labeled(title: "Address") {
                    TextField("", text: Binding { draft.address } set: { draft.address(typed: $0) }).field(whole: draft.address)
                        .focused($focus, equals: .address).disabled(none).accessibilityIdentifier("address")
                }
                HStack(spacing: 10) {
                    Labeled(title: "Key") {
                        KeyField(key: $draft.key, clipboard: $clipboard, prompt: keyPrompt).focused($focus, equals: .key).disabled(none || needsNoKey).accessibilityIdentifier("key")
                    }
                    Labeled(title: "Switch on") { term.disabled(none) }
                }
                HStack(spacing: 10) {
                    Labeled(title: "How to send the key") { TextField("", text: $draft.header).field(whole: draft.header).disabled(none) }
                    Labeled(title: "Open paths") {
                        TextField("", text: $draft.paths, prompt: none ? nil : Text("All")).field(whole: draft.paths).disabled(none).accessibilityIdentifier("paths")
                    }
                }
            }.disabled(model.busy)
            hint.frame(height: 32, alignment: .topLeading)
            Bottom(model: model, title: there.map { "Open \($0.title)" } ?? "Save", kind: .main, ready: there != nil || isReady,
                   asks: there == nil, saysWhy: false, width: 152) {
                if let there { model.openKey(there.id); model.show(nil) } else { await save() }
            }.padding(.top, -8)
        }.padding(24).frame(width: 455).onAppear { focus = .kind }
            .disabled(draft.picking).environment(\.isCovered, draft.picking).accessibilityHidden(draft.picking)
            .overlay {
                if draft.picking {
                    DateCard(model: model, day: model.firstChoice(draft.term), asks: false) { close() } set: { draft.term = .until($0); close() }
                }
            }
    }

    private func close() {
        draft.picking = false
        Task { focus = .term }
    }

    private var keyPrompt: String? {
        if none { return nil }
        if needsNoKey { return String(localized: "Not needed") }
        if let there { return there.last4 == nil ? nil : there.dots }
        return draft.kind == .local ? String(localized: "Optional") : nil
    }

    /// One line, or two; its place is always kept.
    private var hint: some View {
        let service = service, elsewhere = !none && service.isElsewhere, more = !none && service.opensMore
        let text: String = if let error = model.error { error }
            else if none { String(localized: "Choose a service: what is known fills in by itself.") }
            else if let there { String(localized: "\(there.title) is already added. For a second key, give another name.") }
            else if elsewhere, let ours { String(localized: "Not the usual address of \(ours.title): the key will go there.") + (more ? String(localized: " More is open than usual.") : "") }
            else if more { String(localized: "Agents will get more than usual.") }
            else if draft.kind == .local { String(localized: "The model's app shows the port in its settings.") }
            else if draft.address.isEmpty && draft.kind == .model { String(localized: "Address: the whole base URL from the service's documents.") }
            else if service.paths.isEmpty { draft.choice == "github" ? String(localized: "Agents will get everything the key allows: make a key with few rights.") : String(localized: "Agents will get everything the key allows.") }
            else { String(localized: "The key will go only to this address.") }
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(text).text(12, .regular, model.error != nil || elsewhere || more ? .redInk : .faint).lineLimit(2).help(text)
            if model.error == nil, there == nil, elsewhere || more {
                Button { draft.usual() } label: { Text("Restore Usual").text(12, .medium, .blueInk) }.buttonStyle(.plain).fixedSize().accessibilityIdentifier("usual")
            }
        }
    }

    private func save() async {
        let key = needsNoKey ? "" : cleaned(draft.key), service = service
        if let wrong = Rules.problem(with: service, among: model.services) ?? (key.isEmpty ? nil : Rules.problem(withKey: key, for: service)) {
            model.error = wrong
            return
        }
        guard let answer = await model.make(.add(service, key: key, draft.term)) else { return }
        clipboard.wipe()
        model.openKey(service.id)
        model.show(answer.checked ? nil : service.isLocal
            ? .note(title: String(localized: "Service added"), text: String(localized: "But \(service.title) does not answer now. Start the app and its server, and agents can reach the model."))
            : .note(title: String(localized: "Key saved, not checked"),
                    text: String(localized: "\(service.title) has no free way to check a key. Whether it works will show at the first request.")))
    }

    // MARK: what kind, whose, and for how long

    /// Always the same four. With the keyboard: the arrows, then Tab.
    private var kinds: some View {
        HStack(spacing: 8) {
            ForEach(Kind.allCases, id: \.self) { kind in
                let on = draft.kind == kind
                Button { choose(kind) } label: {
                    VStack(spacing: 7) {
                        Image(systemName: symbol(for: kind)).font(.system(size: 16))
                        Text(kind.title).font(.system(size: 13, weight: .medium)).multilineTextAlignment(.center).lineSpacing(-1)
                    }
                    .foregroundStyle(on ? .white : Color.ink).frame(maxWidth: .infinity).frame(height: 73)
                    .background(on ? Color.blue : .tile, in: RoundedRectangle(cornerRadius: 11)).contentShape(Rectangle())
                    .ring(on && focus == .kind && model.byKeyboard, 11)
                }.buttonStyle(.plain).focusable(false).accessibilityAddTraits(on ? .isSelected : []).accessibilityIdentifier(kind.rawValue)
            }
        }
        .stops($focus, .kind, .leftArrow, .rightArrow) { step in next(Kind.allCases, draft.kind, step).map(choose) }
    }

    /// The companies of that kind. With the keyboard: up and down, then Enter or Tab.
    private var companies: some View {
        Menu {
            ForEach(choices, id: \.self) { id in Button(title(id, inMenu: true)) { choose(id); toFields() } }
        } label: { menuLabel(draft.choice.map { title($0, inMenu: false) } ?? String(localized: "Choose")) }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).focusable(false).field().ring(focus == .service && model.byKeyboard, 8)
            .stops($focus, .service, .upArrow, .downArrow) { step in next(choices, draft.choice, step).map(choose) }
            .accessibilityIdentifier("service")
            .onKeyPress(.return) {
                guard !none, there == nil else { return .ignored }
                toFields()
                return .handled
            }
    }
    /// With the keyboard: up and down, then Space on a date opens its calendar.
    private var term: some View {
        let dated = if case .until = draft.term { true } else { false }
        let date = dated ? draft.term : .until(model.firstChoice(nil))
        let all = Term.listed.dropLast() + [date, .untilOff]
        return Menu {
            ForEach(Array(Term.listed.enumerated()), id: \.offset) { _, t in
                if t == .untilOff { Button("Until a date…") { draft.picking = true } }
                Button(t.title) { draft.term = t }
            }
        } label: { menuLabel(none ? "" : draft.term.title) }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).focusable(false).field().ring(focus == .term && model.byKeyboard, 8)
            .stops($focus, .term, .upArrow, .downArrow) { step in next(Array(all), draft.term, step).map { draft.term = $0 } }
            .onKeyPress(.space) {
                guard dated else { return .ignored }
                draft.picking = true
                return .handled
            }
            .accessibilityIdentifier("switch-on")
    }
    private func next<T: Equatable>(_ all: [T], _ now: T?, _ step: Int) -> T? {
        let place = (now.flatMap(all.firstIndex(of:)) ?? -1) + step
        return all.indices.contains(place) ? all[place] : nil
    }

    private var choices: [String] { catalog.filter { $0.sort == draft.kind }.map(\.id) + [""] }
    private func title(_ id: String, inMenu: Bool) -> String {
        guard let service = known(id) else {
            return switch draft.kind { case .model, .local: String(localized: "Other…"); case .search: String(localized: "Other…"); case .other: String(localized: "Own service…") }
        }
        return inMenu && model.services.contains { $0.id == id } ? String(localized: "\(service.title) — already added") : service.title
    }
    private func choose(_ kind: Kind) {
        if kind != draft.kind { draft = Draft(kind: kind) }
        model.error = nil
    }
    private func choose(_ id: String) {
        if id != draft.choice { draft = Draft(kind: draft.kind, choice: id) }    // with an empty key: it must not go to another company
        model.error = nil
    }
    /// To the first field the owner has to fill in.
    private func toFields() { Task { focus = there != nil || draft.choice == "" ? .name : needsNoKey ? .term : .key } }
    private func menuLabel(_ text: String) -> some View {
        HStack { Text(text).lineLimit(1); Spacer(); Image(systemName: "chevron.down").font(.system(size: 11, weight: .semibold)) }.contentShape(Rectangle())
    }
}

private extension View {
    /// A place the Tab key stops at, where two arrows go through the choices.
    func stops(_ focus: FocusState<AddSheet.Place?>.Binding, _ place: AddSheet.Place, _ back: KeyEquivalent, _ on: KeyEquivalent, _ step: @escaping (Int) -> Void?) -> some View {
        focusable(interactions: .edit).focused(focus, equals: place).focusEffectDisabled()
            .onKeyPress(keys: [back, on]) { _ = step($0.key == back ? -1 : 1); return .handled }
    }
}

private struct ReplaceSheet: View {
    let model: Model, service: Service
    @State private var key = ""
    @State private var clipboard = Clipboard()
    @FocusState private var typing: Bool

    var body: some View {
        let away = service.isLocal && service.last4 != nil && cleaned(key).isEmpty    // an empty field takes the key away
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                Text(service.last4 == nil ? "Enter Key for \(service.title)" : "Replace Key for \(service.title)").text(17, .semibold)
                if let added = service.added { Text("Now \(service.dots), added \(Words.date(added, "MMMM d"))").text(13, .regular, .faint) }
            }
            Labeled(title: "New key") {
                KeyField(key: $key, clipboard: $clipboard).focused($typing).onAppear { typing = true }.disabled(model.busy)
                Hint(service.isLocal ? String(localized: "The one set in the model app's settings.") + (service.last4 == nil ? "" : String(localized: " To remove only the key, leave the field empty."))
                     : service.ours?.id == "brave" || service.ours == nil || service.isElsewhere
                     ? String(localized: "Make the new key at the service's website. It cannot be checked first: the old one is erased at once. The time switched on does not change.")
                     : String(localized: "Make the new key at the service's website. The old one is erased once the service accepts the new one. The time switched on does not change."))
            }
            Bottom(model: model, title: away ? "Remove Key" : service.last4 == nil ? "Save" : "Replace", kind: .main, ready: away || !cleaned(key).isEmpty) {
                let key = cleaned(key), old = service
                if !away, let problem = Rules.problem(withKey: key, for: service) { model.error = problem; return }
                guard let answer = await model.make(.replace(id: service.id, key: key)) else { return }
                clipboard.wipe()
                if old.isLocal { model.show(nil); return }
                let first = answer.checked ? String(localized: "\(old.title) accepted the new key.") : String(localized: "The new key is not checked: \(old.title) has no free check.")
                let second = old.last4 == nil ? "" : String(localized: " The old key \(old.dots) still works at the service: delete it there.")
                model.show(.note(title: String(localized: "Key saved"), text: first + second))
            }
        }.padding(24).frame(width: 415)
    }
}

private struct DeleteSheet: View {
    let model: Model, service: Service
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(service.last4 == nil || service.isLocal ? "Delete \(service.title)?" : "Delete Key for \(service.title)?").text(17, .semibold)
            Group {
                if service.isLocal {
                    Text("The model can no longer be reached through Key Proxy. The model's app itself stays as it is.")
                    if service.last4 != nil { Text("The key is erased too. To remove only the key, click “Replace Key…” and leave the field empty.").foregroundStyle(Color.faint) }
                } else {
                    Text("Agents lose access to the service at once. Key Proxy forgets the key. To give access back, paste it again or make a new one.")
                    Text("The key keeps working at the service. If it is no longer needed, delete it there too.").foregroundStyle(Color.faint)
                }
            }.text(13).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            Bottom(model: model, title: "Delete", kind: .danger, ready: true) {
                if await model.make(.delete(id: service.id)) != nil { model.show(nil) }
                // Deleted, but not all of it: this sheet has no service to show any more.
                else if !model.services.contains(where: { $0.id == service.id }), let error = model.error {
                    model.show(.note(title: String(localized: "Service deleted"), text: error))
                }
            }
        }.padding(24).frame(width: 395)
    }
}

/// Everything about a new program on one sheet: which, its word, what it can use.
private struct AddAgentSheet: View {
    let model: Model
    @State private var choice = programs[0]    // "" is another program, typed below
    @State private var other = ""
    @State private var word: String
    @State private var closed: Set<String> = []
    @FocusState private var typing: Bool
    init(model: Model, word: String) { self.model = model; _word = State(initialValue: word) }

    var body: some View {
        let program = choice.isEmpty ? other.trimmingCharacters(in: .whitespaces) : choice
        let services = model.services.filter(\.isReady)
        VStack(alignment: .leading, spacing: 0) {
            Text("Add Program").text(17, .bold).padding(.bottom, 14)
            VStack(alignment: .leading, spacing: 0) {
                Text("Which one").text(13, .semibold).padding(.bottom, 6)
                HStack(spacing: 6) {
                    // "Claude Code" needs more room than the others.
                    ForEach(programs, id: \.self) { button($0, $0).frame(width: $0 == programs[0] ? 112 : $0 == "opencode" ? 85 : nil) }
                    button("", String(localized: "Other"))
                }
                if choice.isEmpty {
                    TextField("", text: $other, prompt: Text("Its name")).field().focused($typing).onAppear { typing = true }
                        .accessibilityIdentifier("program").padding(.top, 8)
                }
                Text("Its word").text(13, .semibold).padding(.top, 16).padding(.bottom, 6)
                HStack(spacing: 6) {
                    TextField("", text: $word).field().accessibilityIdentifier("word")
                    Button("Another") { word = Rules.newWord(among: model.agents + [Agent(word: word, program: "")]); model.error = nil }
                        .buttonStyle(Pill()).accessibilityIdentifier("another")
                }
                Text("A New Zealand bird, or type your own. History shows this name.").text(13, .regular, .faint).padding(.top, 6).padding(.bottom, 16)
                if !services.isEmpty {
                    Text("Can use").text(13, .semibold)
                    let list = CanUse(services: services, word: word, prefix: "can", enabled: true) { !closed.contains($0) } set: { id, open in
                        if open { closed.remove(id) } else { closed.insert(id) }
                    }
                    // Many keys must not push the buttons out of the window.
                    if services.count > 10 { ScrollView { list }.frame(height: 170) } else { list }
                }
            }.disabled(model.busy)
            Bottom(model: model, title: "Add", kind: .main, ready: !program.isEmpty && !word.isEmpty, asks: false) {
                if let problem = Rules.problem(withProgram: program) ?? Rules.problem(withWord: word, among: model.agents) { model.error = problem; return }
                let shut = services.map(\.id).filter(closed.contains)
                if await model.edit(.add(program: program, word: word, closed: shut)) { model.show(.programReady(word)) }
            }.padding(.top, 10)
        }.padding(24).frame(width: 500)
    }

    private func button(_ value: String, _ title: String) -> some View {
        Button(title) { choice = value; model.error = nil }.buttonStyle(Pill(kind: choice == value ? .main : .plain, wide: true, height: 32))
            .accessibilityAddTraits(choice == value ? .isSelected : [])
    }
}

/// After a program was added: what to start it with.
private struct ReadySheet: View {
    let model: Model, agent: Agent

    var body: some View {
        let claude = agent.program == "Claude Code", lines = launchLines(agent.program, word: agent.word).contains { $0.line != nil }
        VStack(alignment: .leading, spacing: 0) {
            Text("\(agent.word) is ready").text(17, .bold).padding(.bottom, 4)
            Text(claude ? "Start \(agent.program) with these lines in Terminal. Its requests will show in History as \(agent.word)."
                 : lines ? "Set up \(agent.program) with these lines. Its requests will show in History as \(agent.word)."
                 : "Set up \(agent.program) with its word. Its requests will show in History as \(agent.word).")
                .text(13, .regular, .faint).fixedSize(horizontal: false, vertical: true).padding(.bottom, 14)
            LaunchLines(model: model, program: agent.program, word: agent.word, firstNote: !claude)
            HStack {
                Spacer()
                Button("Done") { model.show(nil) }.buttonStyle(Pill(kind: .main)).keyboardShortcut(.defaultAction).accessibilityIdentifier("done")
                    .background { Button("") { model.show(nil) }.keyboardShortcut(.cancelAction).opacity(0).focusable(false).accessibilityHidden(true) }    // Esc too
            }.padding(.top, 18)
        }.padding(24).frame(width: 500)
    }
}

private struct RenameAgentSheet: View {
    let model: Model, word: String
    @State private var new: String
    @FocusState private var typing: Bool
    init(model: Model, word: String) { self.model = model; self.word = word; _new = State(initialValue: word) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Rename \(word)").text(17, .semibold)
            Labeled(title: "New word") {
                TextField("", text: $new).field().focused($typing).onAppear { typing = true }.disabled(model.busy).accessibilityIdentifier("word")
                Hint(String(localized: "A program set up with “\(word)” becomes “unnamed” until its settings say the new word, and what is closed to it is then open."))
            }
            Bottom(model: model, title: "Rename", kind: .main, ready: !new.isEmpty && new != word, asks: false) {
                if let problem = Rules.problem(withWord: new, among: model.agents.filter { $0.word != word }) { model.error = problem; return }
                let open = model.expandedProgram == word
                if await model.edit(.rename(word, to: new)) {
                    if open { model.expandedProgram = new }
                    model.show(nil)
                }
            }
        }.padding(24).frame(width: 415)
    }
}

private struct DeleteAgentSheet: View {
    let model: Model, word: String
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Delete \(word)?").text(17, .semibold)
            Text("A program still set up with this word passes as “unnamed”, and can use every service that is switched on, also those closed to \(word).")
                .text(13).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            Bottom(model: model, title: "Delete", kind: .danger, ready: true, asks: false) {
                if await model.edit(.delete(word)) { model.show(nil) }
            }
        }.padding(24).frame(width: 395)
    }
}
