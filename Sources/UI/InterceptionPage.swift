import Shared
import SwiftUI

/// The lines a program on Node or Python needs: they keep certificate lists of their own.
private let exports = [
    "export NODE_EXTRA_CA_CERTS=\(Place.dir)/\(Place.bundle)",
    "export SSL_CERT_FILE=\(Place.dir)/\(Place.fullBundle) REQUESTS_CA_BUNDLE=\(Place.dir)/\(Place.fullBundle)",
]

struct InterceptionPage: View {
    let model: Model

    var body: some View {
        let services = model.services.filter { !$0.isLocal && $0.isReady }
        VStack(alignment: .leading, spacing: 0) {
            Text("Interception").text(22, .bold).padding(.top, 26).padding(.bottom, 8)
            Text("A program that lets you set only a key can still use Key Proxy: its calls to the service's address are caught on this Mac and get the key from here.")
                .text(13, .regular, .faint).fixedSize(horizontal: false, vertical: true).padding(.bottom, 12)
            status
            if let error = model.error, model.sheet == nil { Text(error).text(13, .regular, .redInk).padding(.bottom, 8) }
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if services.isEmpty { Text("No service with a key yet.").text(13, .regular, .faint) }
                    ForEach(services) { row($0) }
                    programs.padding(.top, 10)
                    if !model.leftovers.isEmpty { leftovers.padding(.top, 10) }
                }.padding(.bottom, 20)
            }.scrollBounceBehavior(.basedOnSize)
        }.padding(.leading, 24).padding(.trailing, 34).disabled(model.busy)
    }

    /// What keeps catching from working, if anything does.
    @ViewBuilder private var status: some View {
        let health = model.health, catching = !model.services.caught.isEmpty
        let deaf = catching && health.catching == false
        if let other = health.portTaken, let port = health.takenPort {
            if deaf { trouble("Port \(port) is taken by “\(other)”: quit it, then press Start Again.", restarts: true) }
            else if catching { trouble("Port \(port) is also used by “\(other)”: it gets no calls made to 127.0.0.1 or ::1.", restarts: false) }
            else { trouble("Port \(port) is used by “\(other)”: quit it to catch a host.", restarts: false) }
        } else if deaf { trouble("Key Proxy does not listen on ports 443 and 80.", restarts: true) }
        if health.dns == false { trouble("The name service of Key Proxy is not running.", restarts: false) }
    }

    private func trouble(_ text: LocalizedStringKey, restarts: Bool) -> some View {
        HStack {
            Text(text).text(13, .regular, .redInk)
            Spacer()
            if restarts { Button("Start Again") { Task { await model.restart() } }.buttonStyle(Pill(height: 29)) }
        }.padding(.horizontal, 14).padding(.vertical, 9).background(Color.redSoft, in: RoundedRectangle(cornerRadius: 10)).padding(.bottom, 10)
    }

    private func row(_ service: Service) -> some View {
        let on = service.intercepts == true
        let problem = on ? nil : Rules.problem(catching: service, among: model.services)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(service.title).text(14, .semibold, problem == nil ? .ink : .faint)
                    Text(service.host).text(12, .regular, .faint)
                }
                Spacer()
                if on { Text("Caught").text(12, .regular, .faint) }    // the switch alone is grey in a window behind others
                Toggle("Catch for every program on this Mac", isOn: Binding { on } set: { new in
                    Task { if new { await model.make(.intercept(id: service.id)) } else { await model.stopIntercepting(service.id) } }
                }).toggleStyle(.switch).labelsHidden().disabled(problem != nil || (!on && !model.health.running))
                    .accessibilityIdentifier("catch-\(service.id)")
            }
            if let problem { Text(problem).text(12, .regular, .faint) }
            if service.host == "api.anthropic.com" || service.ours?.id == "anthropic" {
                Text("Claude Code signed in with a subscription keeps its own sign-in and is not charged to this key. It must trust the certificate: give it the Node line below.")
                    .text(12, .regular, .faint).fixedSize(horizontal: false, vertical: true)
            }
            if on { trust(service.host) }
        }.padding(.horizontal, 16).padding(.vertical, 11).background(Color.card, in: RoundedRectangle(cornerRadius: 13))
    }

    @ViewBuilder private func trust(_ host: String) -> some View {
        let trusted = model.trusted.contains(host)
        HStack(spacing: 8) {
            Image(systemName: trusted ? "checkmark.seal" : "exclamationmark.triangle").font(.system(size: 12, weight: .semibold))
                .foregroundStyle(trusted ? Color.green : Color.amber)
            Text(trusted ? "macOS trusts its certificate" : "macOS does not trust its certificate yet").text(12, .regular, trusted ? .faint : .ink)
            Spacer()
            if !trusted { Button("Trust…") { Task { await model.trust(host) } }.buttonStyle(Pill(kind: .main, height: 27)).accessibilityIdentifier("trust-\(host)") }
        }
    }

    private var programs: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Programs on Node or Python").text(15, .semibold)
            ForEach(exports, id: \.self) { line in
                HStack(alignment: .top, spacing: 8) {
                    Text(verbatim: line).font(.system(size: 11, design: .monospaced)).foregroundStyle(Color.ink).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    CopyButton(model: model, text: line, help: "Copy the line")
                }.padding(.horizontal, 12).padding(.vertical, 8).background(Color.card, in: RoundedRectangle(cornerRadius: 9))
            }
            Text("Apps that use macOS's own checks need nothing.").text(12, .regular, .faint)
        }
    }

    private var leftovers: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Certificates no longer used").text(15, .semibold)
            ForEach(model.leftovers) { leftover in
                HStack {
                    Text(verbatim: "Key Proxy \(leftover.host)").text(13)
                    Spacer()
                    Button("Remove") { Task { await model.remove(leftover) } }.buttonStyle(Pill(height: 27))
                }
            }
        }
    }
}
