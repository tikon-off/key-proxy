import Shared
import SwiftUI

struct SheetView: View {
    let model: Model, sheet: Model.Sheet
    var body: some View {
        switch sheet {
        case let .add(draft): AddSheet(model: model, draft: draft)
        case let .replace(id): if let s = model.services.first(where: { $0.id == id }) { ReplaceSheet(model: model, service: s) }
        case let .delete(id): if let s = model.services.first(where: { $0.id == id }) { DeleteSheet(model: model, service: s) }
        case let .note(title, text):
            VStack(alignment: .leading, spacing: 10) {
                Text(title).text(17, .semibold)
                Text(text).text(13).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                HStack { Spacer(); Button("Понятно") { model.show(nil) }.buttonStyle(Pill(kind: .main)).keyboardShortcut(.defaultAction) }.padding(.top, 8)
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
                Text(model.busy ? "Жду пароль и проверяю…" : asks ? "Mac спросит пароль" : "").text(13, .regular, .faint)
                Spacer()
                Button("Отмена") { model.show(nil) }.buttonStyle(Pill()).keyboardShortcut(.cancelAction)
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
            Text("Добавить ключ").text(17, .semibold)
            VStack(alignment: .leading, spacing: 14) {
                kinds
                HStack(spacing: 10) {
                    Labeled(title: "Сервис") { companies }
                    Labeled(title: "Название") { TextField("", text: $draft.name).field().focused($focus, equals: .name).disabled(none).accessibilityIdentifier("name") }
                }
                Labeled(title: "Адрес") {
                    TextField("", text: Binding { draft.address } set: { draft.address(typed: $0) }).field(whole: draft.address)
                        .focused($focus, equals: .address).disabled(none).accessibilityIdentifier("address")
                }
                HStack(spacing: 10) {
                    Labeled(title: "Ключ") {
                        KeyField(key: $draft.key, clipboard: $clipboard, prompt: keyPrompt).focused($focus, equals: .key).disabled(none || needsNoKey).accessibilityIdentifier("key")
                    }
                    Labeled(title: "Включить") { term.disabled(none) }
                }
                HStack(spacing: 10) {
                    Labeled(title: "Как отправлять ключ") { TextField("", text: $draft.header).field(whole: draft.header).disabled(none) }
                    Labeled(title: "Открытые пути") {
                        TextField("", text: $draft.paths, prompt: none ? nil : Text("Все")).field(whole: draft.paths).disabled(none).accessibilityIdentifier("paths")
                    }
                }
            }.disabled(model.busy)
            hint.frame(height: 32, alignment: .topLeading)
            Bottom(model: model, title: there.map { "Открыть \($0.title)" } ?? "Сохранить", kind: .main, ready: there != nil || isReady,
                   asks: there == nil, saysWhy: false, width: 152) {
                if let there { model.page = .service(there.id); model.show(nil) } else { await save() }
            }.padding(.top, -8)
        }.padding(24).frame(width: 455).onAppear { focus = .kind }
    }

    private var keyPrompt: String? {
        if none { return nil }
        if needsNoKey { return String(localized: "Не нужен") }
        if let there { return there.last4 == nil ? nil : there.dots }
        return draft.kind == .local ? String(localized: "Можно не заполнять") : nil
    }

    /// One line, or two; its place is always kept.
    private var hint: some View {
        let service = service, elsewhere = !none && service.isElsewhere, more = !none && service.opensMore
        let text: String = if let error = model.error { error }
            else if none { String(localized: "Выбери сервис: что известно, заполнится само.") }
            else if let there { String(localized: "\(there.title) уже добавлен. Для второго ключа дай другое название.") }
            else if elsewhere, let ours { String(localized: "Адрес не обычный для \(ours.title): ключ уйдёт туда.") + (more ? String(localized: " Открыто больше обычного.") : "") }
            else if more { String(localized: "Агентам откроется больше обычного.") }
            else if draft.kind == .local { String(localized: "Порт есть в настройках программы.") }
            else if draft.address.isEmpty && draft.kind == .model { String(localized: "Адрес: base URL из документов сервиса, целиком.") }
            else if service.paths.isEmpty { draft.choice == "github" ? String(localized: "Агентам откроется всё, что разрешает ключ: создай ключ с малыми правами.") : String(localized: "Агентам откроется всё, что разрешает ключ.") }
            else { String(localized: "Ключ будет уходить только на этот адрес.") }
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(text).text(12, .regular, model.error != nil || elsewhere || more ? .redInk : .faint).lineLimit(2).help(text)
            if model.error == nil, there == nil, elsewhere || more {
                Button { draft.usual() } label: { Text("Вернуть обычное").text(12, .medium, .blueInk) }.buttonStyle(.plain).fixedSize().accessibilityIdentifier("usual")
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
        model.page = .service(service.id)
        model.show(answer.checked ? nil : service.isLocal
            ? .note(title: String(localized: "Сервис добавлен"), text: String(localized: "Но \(service.title) сейчас не отвечает. Запусти программу и её сервер, и агенты смогут обращаться к модели."))
            : .note(title: String(localized: "Ключ сохранён, но не проверен"),
                    text: String(localized: "Проверить ключ \(service.title) бесплатно нельзя. Подошёл ли он, будет видно после первого обращения.")))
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
        } label: { menuLabel(draft.choice.map { title($0, inMenu: false) } ?? String(localized: "Выбери")) }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).focusable(false).field().ring(focus == .service && model.byKeyboard, 8)
            .stops($focus, .service, .upArrow, .downArrow) { step in next(choices, draft.choice, step).map(choose) }
            .accessibilityIdentifier("service")
            .onKeyPress(.return) {
                guard !none, there == nil else { return .ignored }
                toFields()
                return .handled
            }
    }
    private var term: some View {
        Menu { ForEach(Term.allCases, id: \.self) { t in Button(t.title) { draft.term = t } } } label: { menuLabel(none ? "" : draft.term.title) }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).focusable(false).field().ring(focus == .term && model.byKeyboard, 8)
            .stops($focus, .term, .upArrow, .downArrow) { step in next(Term.allCases, draft.term, step).map { draft.term = $0 } }
    }
    private func next<T: Equatable>(_ all: [T], _ now: T?, _ step: Int) -> T? {
        let place = (now.flatMap(all.firstIndex(of:)) ?? -1) + step
        return all.indices.contains(place) ? all[place] : nil
    }

    private var choices: [String] { catalog.filter { $0.sort == draft.kind }.map(\.id) + [""] }
    private func title(_ id: String, inMenu: Bool) -> String {
        guard let service = known(id) else {
            return switch draft.kind { case .model, .local: String(localized: "Другая…"); case .search: String(localized: "Другой…"); case .other: String(localized: "Свой сервис…") }
        }
        return inMenu && model.services.contains { $0.id == id } ? String(localized: "\(service.title) — уже добавлен") : service.title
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
                Text(service.last4 == nil ? "Ввести ключ \(service.title)" : "Заменить ключ \(service.title)").text(17, .semibold)
                if let added = service.added { Text("Сейчас \(service.dots), добавлен \(Words.date(added, "d MMMM"))").text(13, .regular, .faint) }
            }
            Labeled(title: "Новый ключ") {
                KeyField(key: $key, clipboard: $clipboard).focused($typing).onAppear { typing = true }.disabled(model.busy)
                Hint(service.isLocal ? String(localized: "Тот, что задан в настройках программы.") + (service.last4 == nil ? "" : String(localized: " Чтобы убрать только ключ, оставь поле пустым."))
                     : service.ours?.id == "brave" || service.ours == nil || service.isElsewhere
                     ? String(localized: "Новый ключ создаётся на сайте сервиса. Проверить его заранее нельзя: старый сотрётся сразу. Срок доступа не изменится.")
                     : String(localized: "Новый ключ создаётся на сайте сервиса. Старый сотрётся, когда сервис примет новый. Срок доступа не изменится."))
            }
            Bottom(model: model, title: away ? "Убрать ключ" : service.last4 == nil ? "Сохранить" : "Заменить", kind: .main, ready: away || !cleaned(key).isEmpty) {
                let key = cleaned(key), old = service
                if !away, let problem = Rules.problem(withKey: key, for: service) { model.error = problem; return }
                guard let answer = await model.make(.replace(id: service.id, key: key)) else { return }
                clipboard.wipe()
                if old.isLocal { model.show(nil); return }
                let first = answer.checked ? String(localized: "\(old.title) принял новый ключ.") : String(localized: "Новый ключ не проверен: у \(old.title) нет бесплатной проверки.")
                let second = old.last4 == nil ? "" : String(localized: " Старый ключ \(old.dots) на сайте сервиса ещё действует: удали его там.")
                model.show(.note(title: String(localized: "Ключ сохранён"), text: first + second))
            }
        }.padding(24).frame(width: 415)
    }
}

private struct DeleteSheet: View {
    let model: Model, service: Service
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(service.last4 == nil || service.isLocal ? "Удалить \(service.title)?" : "Удалить ключ \(service.title)?").text(17, .semibold)
            Group {
                if service.isLocal {
                    Text("Через Key Proxy к модели будет не обратиться. Сама программа с моделью останется как была.")
                    if service.last4 != nil { Text("Ключ тоже сотрётся. Чтобы убрать только ключ, нажми «Заменить…» и оставь поле пустым.").foregroundStyle(Color.faint) }
                } else {
                    Text("Агенты сразу потеряют доступ к сервису. Программа забудет ключ. Чтобы вернуть доступ, вставь его ещё раз или создай новый.")
                    Text("На сайте сервиса ключ продолжит действовать. Если он больше не нужен, удали его и там.").foregroundStyle(Color.faint)
                }
            }.text(13).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            Bottom(model: model, title: "Удалить", kind: .danger, ready: true) {
                if await model.make(.delete(id: service.id)) != nil { model.show(nil) }
            }
        }.padding(24).frame(width: 395)
    }
}
