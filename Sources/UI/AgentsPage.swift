import Shared
import SwiftUI

/// How a program is started with its word: the lines to copy, and where they go.
func launchLines(_ program: String, word: String) -> [(note: String, line: String?)] {
    let local = "http://\(Place.address)"
    func option(_ id: String) -> String { #""\#(id)": { "options": { "baseURL": "\#(local)/\#(id)/v1", "apiKey": "\#(word)" } }"# }
    switch program {
    case "Claude Code":
        return [(String(localized: "Start it with"), "ANTHROPIC_BASE_URL=\(local)/anthropic ANTHROPIC_AUTH_TOKEN=\(word) claude")]
    case "Codex":
        return [(String(localized: "Start it with"), "OPENAI_API_KEY=\(word) codex"),
                (String(localized: "and have this line in ~/.codex/config.toml"), "openai_base_url = \"\(local)/openai/v1\"")]
    case "opencode":
        return [(String(localized: "Under “provider” in opencode.json"), option("anthropic")), (String(localized: "or, for OpenAI"), option("openai"))]
    default:
        return [(String(localized: "Use \(word) as the key."), nil)]
    }
}

/// The launch lines of a program, each with its copy button. `firstNote`: false where the text above says it.
struct LaunchLines: View {
    let model: Model, program: String, word: String
    var firstNote = true

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(launchLines(program, word: word).enumerated()), id: \.offset) { index, launch in
                VStack(alignment: .leading, spacing: 6) {
                    if let line = launch.line {
                        if index > 0 || firstNote { Text(launch.note).text(13, index == 0 ? .semibold : .regular, index == 0 ? .ink : .faint) }
                        HStack(spacing: 12) {
                            Text(verbatim: line).font(.system(size: 12, design: .monospaced)).foregroundStyle(Color.ink).textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                            CopyButton(model: model, text: line, help: "Copy the line")
                        }.padding(.horizontal, 14).padding(.vertical, 9).overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.line))
                    } else {
                        HStack(spacing: 8) {
                            Text(launch.note).text(13)
                            CopyButton(model: model, text: word, help: "Copy the word")
                        }
                    }
                }
            }
        }
    }
}

/// A switch for each service with a key, two in a line.
struct CanUse: View {
    let services: [Service], word: String, prefix: String, enabled: Bool
    let isOpen: (String) -> Bool
    let set: (String, Bool) -> Void

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 40), count: 2), alignment: .leading, spacing: 0) {
            ForEach(services) { service in
                HStack(spacing: 8) {
                    Text(service.title).text(13).lineLimit(1)
                    Spacer()
                    Switch(label: String(localized: "\(service.title) for \(word)"), on: isOpen(service.id), id: "\(prefix)-\(service.id)") { set(service.id, $0) }
                        .disabled(!enabled)
                }.frame(height: 34)
            }
        }
    }
}

struct AgentsPage: View {
    @Bindable var model: Model

    var body: some View {
        let services = model.services.filter(\.isReady)
        VStack(alignment: .leading, spacing: 0) {
            if model.sheet == nil, let error = model.error { Text(error).text(13, .regular, .redInk).padding(.horizontal, 16).padding(.bottom, 8) }
            if model.agents.isEmpty {
                Text("No program has a word yet. Every program passes as “unnamed”.").text(13, .regular, .faint).padding(.horizontal, 16).padding(.top, 6)
            } else {
                HStack(spacing: 14) {
                    Text("Program").padding(.leading, 26).frame(maxWidth: .infinity, alignment: .leading)
                    Text("Can use").frame(width: 130, alignment: .leading)
                    Text("Last request").frame(width: 100, alignment: .leading)
                }.text(12, .regular, .faint).padding(.horizontal, 16).padding(.bottom, 7)
                ListCard(model: model, items: model.agents, name: "program", expanded: $model.expandedProgram) { agent in
                    HStack(spacing: 14) {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(verbatim: agent.word).text(14, .semibold).lineLimit(1).truncationMode(.middle)
                            Text(verbatim: agent.program).text(13, .regular, .faint).lineLimit(1)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        Text(Self.count(agent, services)).text(13).frame(width: 130, alignment: .leading)
                        LastRequest(last: model.lastRequest { $0.agent == agent.word })
                    }
                } controls: { _ in
                    EmptyView()
                } detail: {
                    detail($0, services)
                } footer: {
                    about
                }
            }
            if model.agents.isEmpty {
                about
                Spacer(minLength: 0)
            }
        }
        .padding(EdgeInsets(top: 6, leading: 42, bottom: 0, trailing: 42))
        .disabled(model.busy)
    }

    private var about: some View {
        Text("Each program sends its own word in place of a key, so History knows who asked. The word is not a password: any program on this Mac can read it. Programs without a word show as “unnamed”.")
            .text(13, .regular, .faint).fixedSize(horizontal: false, vertical: true).frame(maxWidth: 640, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.top, 14)
    }

    /// How many of the services with a key the program can use.
    static func count(_ agent: Agent, _ services: [Service]) -> String {
        let all = services.count, open = services.filter { !agent.closed.contains($0.id) }.count
        if all == 0 { return String(localized: "No keys yet") }
        if all == 1 { return String(localized: "\(open) of 1 key") }
        return open == all ? String(localized: "All \(all) keys") : String(localized: "\(open) of \(all) keys")
    }

    private func detail(_ agent: Agent, _ services: [Service]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if !services.isEmpty {
                Text("Can use").text(13, .semibold)
                CanUse(services: services, word: agent.word, prefix: "agent-\(agent.word)", enabled: model.health.running) {
                    !agent.closed.contains($0)
                } set: { id, open in
                    Task { await model.edit(.allow(agent.word, service: id, open)) }
                }.padding(.top, 2).padding(.bottom, 10)
            }
            LaunchLines(model: model, program: agent.program, word: agent.word)
            HStack(spacing: 6) {
                Button { model.allHistory(program: agent.word) } label: {
                    Text("All history").text(13, .medium, .blueInk).contentShape(.focusEffect, RoundedRectangle(cornerRadius: 6).inset(by: -4))
                }.buttonStyle(Bare()).accessibilityIdentifier("all-history")
                Spacer()
                Button("Rename…") { model.show(.renameAgent(agent.word)) }.buttonStyle(Pill())
                    .disabled(!model.health.running).accessibilityIdentifier("rename-\(agent.word)")
                Button("Delete…") { model.show(.deleteAgent(agent.word)) }.buttonStyle(Pill(kind: .dangerText))
                    .disabled(!model.health.running).accessibilityIdentifier("delete-\(agent.word)")
            }.padding(.top, 12)
        }
    }
}
