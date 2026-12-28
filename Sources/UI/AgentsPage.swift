import Shared
import SwiftUI

/// How a program is started with its word: the lines to copy, and where they go.
func launchLines(_ program: String, word: String) -> [(note: String, line: String?)] {
    let local = "http://\(Place.address)"
    func option(_ id: String) -> String { #""\#(id)": { "options": { "baseURL": "\#(local)/\#(id)/v1", "apiKey": "\#(word)" } }"# }
    switch program {
    case "Claude Code":
        return [(String(localized: "Start it with:"), "ANTHROPIC_BASE_URL=\(local)/anthropic ANTHROPIC_AUTH_TOKEN=\(word) claude")]
    case "Codex":
        return [(String(localized: "Start it with:"), "OPENAI_API_KEY=\(word) codex"),
                (String(localized: "and have this line in ~/.codex/config.toml:"), "openai_base_url = \"\(local)/openai/v1\"")]
    case "opencode":
        return [(String(localized: "Under “provider” in opencode.json:"), option("anthropic")), (String(localized: "or, for OpenAI:"), option("openai"))]
    default:
        return [(String(localized: "Use \(word) as the key."), nil)]
    }
}

struct AgentsPage: View {
    let model: Model

    var body: some View {
        let services = model.services.filter(\.isReady)
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Agents").text(22, .bold)
                Spacer()
                Button("Add Agent") { model.show(.addAgent) }.buttonStyle(Pill(kind: .main, height: 31))
                    .disabled(!model.health.running).accessibilityIdentifier("add-agent")
            }.padding(.top, 26).padding(.bottom, 8)
            Text("Give each agent a word of its own to send in place of a key: History then says who asked, and a service can be closed to one agent and open to another.")
                .text(13, .regular, .faint).fixedSize(horizontal: false, vertical: true).padding(.bottom, 6)
            Text("The word tells who asked. It is not a password: any program on this Mac can read another agent's settings and use its word.")
                .text(13, .regular, .faint).fixedSize(horizontal: false, vertical: true).padding(.bottom, 12)
            if let error = model.error, model.sheet == nil { Text(error).text(13, .regular, .redInk).padding(.bottom, 8) }
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if model.agents.isEmpty { Text("No agent yet. Every program passes as “unnamed”.").text(13, .regular, .faint) }
                    ForEach(model.agents) { card($0, services) }
                }.padding(.bottom, 20)
            }.scrollBounceBehavior(.basedOnSize)
        }.padding(.leading, 24).padding(.trailing, 34).disabled(model.busy)
    }

    private func card(_ agent: Agent, _ services: [Service]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(verbatim: "\(agent.word) · \(agent.program)").text(14, .semibold).lineLimit(1).truncationMode(.middle)
                CopyButton(model: model, text: agent.word, help: "Copy the word")
                Spacer()
                Button("Rename…") { model.show(.renameAgent(agent.word)) }.buttonStyle(Pill(height: 27))
                    .disabled(!model.health.running).accessibilityIdentifier("rename-\(agent.word)")
                Button("Delete…") { model.show(.deleteAgent(agent.word)) }.buttonStyle(Pill(kind: .dangerText, height: 27))
                    .disabled(!model.health.running).accessibilityIdentifier("delete-\(agent.word)")
            }
            if !services.isEmpty {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 24), count: 2), alignment: .leading, spacing: 6) {
                    ForEach(services) { service in
                        HStack(spacing: 8) {
                            Text(service.title).text(13).lineLimit(1)
                            Spacer()
                            // The switch alone is grey in a window behind others.
                            if agent.closed.contains(service.id) { Text("Closed").text(12, .regular, .faint) }
                            Toggle("\(service.title) for \(agent.word)", isOn: Binding { !agent.closed.contains(service.id) } set: { open in
                                Task { await model.edit(.allow(agent.word, service: service.id, open)) }
                            }).toggleStyle(.switch).controlSize(.mini).labelsHidden().disabled(!model.health.running)
                                .accessibilityIdentifier("agent-\(agent.word)-\(service.id)")
                        }
                    }
                }
            }
            ForEach(launchLines(agent.program, word: agent.word), id: \.note) { note, line in
                VStack(alignment: .leading, spacing: 4) {
                    Text(note).text(12, .regular, .faint)
                    if let line {
                        HStack(alignment: .top, spacing: 8) {
                            Text(verbatim: line).font(.system(size: 11, design: .monospaced)).foregroundStyle(Color.ink).textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 4)
                            CopyButton(model: model, text: line, help: "Copy the line")
                        }.padding(.horizontal, 10).padding(.vertical, 7).background(Color.paper, in: RoundedRectangle(cornerRadius: 8))
                    }
                }
            }
        }.padding(.horizontal, 16).padding(.vertical, 12).background(Color.card, in: RoundedRectangle(cornerRadius: 13))
    }
}
