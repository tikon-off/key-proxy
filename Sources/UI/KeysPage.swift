import AppKit
import Shared
import SwiftUI

/// The card of a list whose rows open, one at a time. One stop for the keyboard: the arrows move the choice,
/// Return opens it, and the frame shows where it is. What stands in an open row is reached with Tab.
struct ListCard<Item: Identifiable, Row: View, Controls: View, Detail: View, Footer: View>: View where Item.ID == String {
    let model: Model, items: [Item], name: String
    @Binding var expanded: String?
    @ViewBuilder let row: (Item) -> Row
    @ViewBuilder let controls: (Item) -> Controls
    @ViewBuilder let detail: (Item) -> Detail
    @ViewBuilder let footer: () -> Footer    // scrolls with the card
    @State private var choice: String?
    @FocusState private var inList: Bool

    var body: some View {
        // A choice can outlive its row: deleted, or a program renamed.
        let chosen = choice.flatMap { id in items.contains { $0.id == id } ? id : nil } ?? expanded ?? items.first?.id
        ScrollViewReader { reader in
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(items) { item in
                        let open = expanded == item.id
                        VStack(spacing: 0) {
                            HStack(spacing: 16) {
                                Button { choice = item.id; toggle(item.id) } label: {
                                    HStack(spacing: 14) {
                                        Image(systemName: open ? "chevron.down" : "chevron.right").font(.system(size: 10, weight: .semibold))
                                            .foregroundStyle(Color.faint).frame(width: 12)
                                        row(item)
                                    }.frame(maxHeight: .infinity).contentShape(Rectangle())
                                }.buttonStyle(Bare()).focusable(false).accessibilityIdentifier("\(name)-\(item.id)")
                                    .accessibilityAddTraits(open ? .isSelected : [])
                                controls(item)
                            }.frame(height: 58).ring(inList && model.byKeyboard && chosen == item.id, 6)
                            if open {
                                detail(item).padding(EdgeInsets(top: 12, leading: 16, bottom: 14, trailing: 16))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(Color.paper, in: RoundedRectangle(cornerRadius: 14)).padding(.bottom, 14)
                            }
                        }.id(item.id)
                        if item.id != items.last?.id { Rectangle().fill(Color.line).frame(height: 1) }
                    }
                }.padding(.horizontal, 16).background(Color.card, in: RoundedRectangle(cornerRadius: 16))
                footer()
            }
            .contentMargins(.bottom, 16, for: .scrollContent)
            .scrollBounceBehavior(.basedOnSize)
            .focusable(interactions: .edit).focused($inList).focusEffectDisabled()
            .onKeyPress(keys: [.upArrow, .downArrow]) { press in
                let ids = items.map(\.id), now = chosen.flatMap(ids.firstIndex(of:)) ?? 0
                let next = now + (press.key == .upArrow ? -1 : 1)
                if ids.indices.contains(next) { choice = ids[next]; reader.scrollTo(ids[next]) }
                return .handled
            }
            .onKeyPress(.return) {
                guard let chosen else { return .ignored }
                choice = chosen; toggle(chosen)
                return .handled
            }
            // Opened from elsewhere, the row may be below the edge.
            .onAppear { if let expanded { Task { reader.scrollTo(expanded) } } }
            // A form or the calendar took the keyboard, and macOS's password window after it: the list has it again.
            .onChange(of: model.sheet == nil && !model.busy) { _, free in if free && model.byKeyboard { Task { inList = true } } }
            .onChange(of: expanded) { _, id in if let id { choice = id; Task { reader.scrollTo(id) } } }
        }
    }

    private func toggle(_ id: String) { expanded = expanded == id ? nil : id; model.error = nil }
}

private extension View {
    /// The controls of a closed row are not places the Tab key stops at, or the list would be many of them.
    @ViewBuilder func stop(_ on: Bool) -> some View {
        if on { self } else { focusable(false) }
    }
}

/// The last column but one: when it happened, or that it was refused.
struct LastRequest: View {
    let last: (text: String, refused: Bool)
    var body: some View {
        Text(last.text).text(13, last.refused ? .semibold : .regular, last.refused ? .redInk : .faint)
            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.85).frame(width: 100, alignment: .leading)
    }
}

/// The list of terms, as macOS draws a menu, under `frame` of our window. `date`: "Until a date…" was chosen.
@MainActor private func pickTerm(under frame: CGRect, now: Term?) -> (term: Term?, date: Bool) {
    @MainActor final class Picked: NSObject {
        var tag: Int?
        @objc func pick(_ item: NSMenuItem) { tag = item.tag }
    }
    let picked = Picked(), menu = NSMenu()
    menu.autoenablesItems = false
    func add(_ title: String, _ tag: Int, ticked: Bool) {
        let item = menu.addItem(withTitle: title, action: #selector(Picked.pick(_:)), keyEquivalent: "")
        item.target = picked; item.tag = tag; item.state = ticked ? .on : .off
    }
    let dated = if case .until = now { true } else { false }
    for (tag, term) in Term.listed.enumerated() {
        if term == .untilOff { add(String(localized: "Until a date…"), -1, ticked: dated) }
        add(term.title, tag, ticked: term == now)
    }
    menu.addItem(.separator())
    menu.addItem(withTitle: String(localized: "Needs your password"), action: nil, keyEquivalent: "").isEnabled = false
    let view = NSApp.keyWindow?.contentView
    menu.popUp(positioning: nil, at: view == nil ? NSEvent.mouseLocation : NSPoint(x: frame.minX, y: frame.maxY + 4), in: view)
    guard let tag = picked.tag else { return (nil, false) }
    return tag < 0 ? (nil, true) : (Term.listed[tag], false)
}

/// Asks for how long, after the click or key press is over: the menu holds everything until it is closed.
@MainActor private func switchOn(_ model: Model, _ id: String, under frame: CGRect) {
    DispatchQueue.main.async {
        let now = model.term(of: id), picked = pickTerm(under: frame, now: now)
        if picked.date { model.show(.until(id, model.firstChoice(now))) }
        else if let term = picked.term { Task { await model.make(.switchOn(id: id, term)) } }
    }
}

/// Where the list of terms of each row stands, for the calendar to open under it.
struct TermPlaces: PreferenceKey {
    static var defaultValue: [String: Anchor<CGRect>] { [:] }
    static func reduce(value: inout [String: Anchor<CGRect>], nextValue: () -> [String: Anchor<CGRect>]) { value.merge(nextValue()) { $1 } }
}

/// How long one key stays on, and whether it is on at all. Switching off is done at once; switching on asks
/// for how long, then the password, and nothing here moves before that succeeds.
private struct TermControls: View {
    let model: Model, service: Service
    @State private var place = CGRect.zero

    var body: some View {
        let id = service.id, open = model.expandedKey == id, unsure = model.health.unsure == true, on = model.isSet(id)
        let stays = on ? Words.stays(until: model.spans[id]?.end ?? 0, now: model.now) : (String(localized: "Off"), false)
        HStack(spacing: 16) {
            Group {
                if unsure { Text("Unknown").text(13, .regular, .faint).padding(.leading, 12) }
                else if !on { Text("Off").text(13, .regular, .faint).padding(.leading, 12) }
                else {
                    Button { choose() } label: {
                        HStack {
                            Text(stays.0).text(13, stays.1 ? .semibold : .regular, stays.1 ? .amberInk : .ink).monospacedDigit().lineLimit(1)
                            Spacer(minLength: 4)
                            Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold)).foregroundStyle(stays.1 ? Color.amberInk : .ink)
                        }.padding(.leading, 12).padding(.trailing, 10).frame(height: 30).background(Color.pill, in: Capsule()).contentShape(Capsule())
                    }.buttonStyle(Bare()).stop(open).accessibilityLabel("How long \(service.title) stays on: \(stays.0)")
                        .accessibilityIdentifier("term-\(id)")
                }
            }.frame(width: 160, alignment: .leading)
                .anchorPreference(key: TermPlaces.self, value: .bounds) { [id: $0] }
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { place = $0 }
            Switch(label: String(localized: "Agents can use \(service.title)"), on: on, id: "access-\(id)") { new in
                if new { choose() } else { Task { await model.switchOff(id) } }
            }.stop(open).disabled(!service.isReady)
        }
    }

    private func choose() { switchOn(model, service.id, under: place) }
}

struct KeysPage: View {
    @Bindable var model: Model

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if model.sheet == nil, let error = model.error {
                Text(error).text(13, .regular, .redInk).padding(.horizontal, 16).padding(.bottom, 8)
            }
            HStack(spacing: 16) {
                HStack(spacing: 14) {
                    Text("Service").padding(.leading, 26).frame(maxWidth: .infinity, alignment: .leading)
                    Text("Key").frame(width: 100, alignment: .leading)
                    Text("Last request").frame(width: 100, alignment: .leading)
                }
                Text("Stays on").padding(.leading, 12).frame(width: 160, alignment: .leading)
                Text("Access").frame(width: 42).fixedSize().frame(width: 42)
            }.text(12, .regular, .faint).padding(.horizontal, 16).padding(.bottom, 7)
            ListCard(model: model, items: model.services, name: "key", expanded: $model.expandedKey) { service in
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(service.title).text(14, .semibold).lineLimit(1)
                        Text(service.isLocal ? String(localized: "on this Mac") : service.target).text(13, .regular, .faint)
                            .lineLimit(1).truncationMode(.middle)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    Text(key(service)).text(13, .regular, .faint).lineLimit(1).frame(width: 100, alignment: .leading)
                    LastRequest(last: model.lastRequest { $0.service == service.id })
                }
            } controls: {
                TermControls(model: model, service: $0)
            } detail: {
                KeyDetail(model: model, service: $0)
            } footer: {
                EmptyView()
            }
        }
        .padding(EdgeInsets(top: 6, leading: 42, bottom: 0, trailing: 42))
        .disabled(model.busy || !model.health.running)
        .environment(\.isCovered, model.sheet != nil || !model.health.running)    // faded once, as a whole
        .opacity(model.health.running ? 1 : 0.45)
    }

    private func key(_ service: Service) -> String {
        if service.last4 != nil { return service.dots }
        if service.ours?.id == "ollama" { return String(localized: "not needed") }
        return service.isLocal ? String(localized: "no key set") : String(localized: "no key")
    }
}

/// What an open row of a key shows.
private struct KeyDetail: View {
    let model: Model, service: Service

    var body: some View {
        let base = service.base ?? service.ours?.base ?? "", claude = service.claude ?? (service.isElsewhere ? nil : service.ours?.claude)
        VStack(alignment: .leading, spacing: 0) {
            address("Address for programs", base)
            if let claude, claude != base { address("Address for Claude Code", claude).padding(.top, 4) }
            if service.intercepts == true {
                Button { model.go(.interception) } label: {
                    Text("Caught for every program on this Mac").text(12, .medium, .blueInk).contentShape(Rectangle())
                }.buttonStyle(Bare()).padding(.top, 6).accessibilityIdentifier("caught")
            }
            if service.isLocal && service.last4 == nil {
                Text("Agents can also reach the model's app directly, around Key Proxy: switching off closes only this route.")
                    .text(12, .regular, .faint).fixedSize(horizontal: false, vertical: true).padding(.top, 6)
            }
            line.padding(.vertical, 10)
            HStack {
                Text("Recent requests").text(13, .semibold)
                Spacer()
                Button { model.allHistory(key: service.id) } label: {
                    Text("All history").text(13, .medium, .blueInk).contentShape(.focusEffect, RoundedRectangle(cornerRadius: 6).inset(by: -4))
                }.buttonStyle(Bare()).accessibilityIdentifier("all-history")
            }.padding(.bottom, 4)
            recent
            line.padding(.top, 6).padding(.bottom, 12)
            HStack(spacing: 8) {
                Text(state).text(13, .regular, .faint).lineLimit(1)
                Spacer()
                if service.ours?.id != "ollama" {
                    Button(service.last4 == nil ? "Enter…" : "Replace Key…") { model.show(.replace(service.id)) }.buttonStyle(Pill()).accessibilityIdentifier("replace")
                }
                Button("Delete…") { model.show(.delete(service.id)) }.buttonStyle(Pill(kind: .dangerText)).accessibilityIdentifier("delete")
            }
        }
    }

    private var line: some View { Rectangle().fill(Color.line).frame(height: 1) }

    private var state: String {
        if service.ours?.id == "ollama" { return String(localized: "No key needed") }
        if service.last4 == nil { return service.isLocal ? String(localized: "No key set") : String(localized: "No key") }
        return service.added.map { String(localized: "Key added \(Words.date($0, "MMMM d"))") } ?? String(localized: "Key \(service.dots)")
    }

    private func address(_ title: LocalizedStringKey, _ base: String) -> some View {
        let url = "http://\(Place.address)/\(service.id)\(base)"
        return HStack(spacing: 8) {
            Text(title).text(13, .semibold).fixedSize()
            Spacer()
            Text(verbatim: url).font(.system(size: 12, design: .monospaced)).foregroundStyle(Color.ink)
                .lineLimit(1).truncationMode(.middle).textSelection(.enabled).help(url)
            CopyButton(model: model, text: url, help: "Copy the address")
        }
    }

    private var none: String {
        if model.logPending { return String(localized: "Reading the history…") }
        if model.logUnreadable { return String(localized: "The history cannot be read in full") }
        if model.logTrimmed, let start = model.logStart { return String(localized: "None since \(Words.date(start, "MMMM d"))") }
        return String(localized: "No requests from agents yet")
    }

    @ViewBuilder private var recent: some View {
        let events = Array(model.history.lazy.filter { $0.service == service.id }.prefix(3))
        if events.isEmpty { Text(none).text(13, .regular, .faint).padding(.vertical, 6) }
        ForEach(events) { event in
            let refusal = model.refusal(event)
            HStack(alignment: .top, spacing: 16) {
                Text(Words.date(event.time, "HH:mm")).text(13).monospacedDigit()
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(Text(model.action(event))) \(Text(verbatim: event.agent ?? "").foregroundStyle(Color.faint))")
                        .font(.system(size: 13)).foregroundStyle(Color.ink).lineLimit(1).truncationMode(.middle)
                    if let refusal {
                        Text("\(Text(verbatim: "\(refusal.who):").fontWeight(.semibold).foregroundStyle(Color.redInk)) \(Text(verbatim: "\(refusal.why) \(refusal.whatToDo)"))")
                            .font(.system(size: 13)).foregroundStyle(Color.ink).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 4)
                Text(refusal == nil ? "Done" : "Refused").text(13, .regular, refusal == nil ? .faint : .redInk)
            }
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(refusal == nil ? .clear : Color.redSoft, in: RoundedRectangle(cornerRadius: 10))
        }
    }
}
