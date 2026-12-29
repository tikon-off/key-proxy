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
            Text("Interception").text(22, .bold).padding(.bottom, 4)
            Text("A program that lets you set only a key can still use Key Proxy: its calls to the service's address are caught on this Mac and get the key from here.")
                .text(13, .regular, .faint).fixedSize(horizontal: false, vertical: true).frame(maxWidth: 600, alignment: .leading).padding(.bottom, 14)
            status
            if let error = model.error, model.sheet == nil { Text(error).text(13, .regular, .redInk).padding(.bottom, 8) }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if services.isEmpty { Text("No service with a key yet.").text(13, .regular, .faint) }
                    else {
                        VStack(spacing: 0) {
                            ForEach(services) { service in
                                row(service)
                                if service.id != services.last?.id { Rectangle().fill(Color.line).frame(height: 1) }
                            }
                        }.padding(.horizontal, 16).background(Color.card, in: RoundedRectangle(cornerRadius: 16))
                    }
                    programs.padding(.top, 16)
                    if !model.leftovers.isEmpty { leftovers.padding(.top, 16) }
                }.padding(.bottom, 8)
            }.scrollBounceBehavior(.basedOnSize)
        }.padding(EdgeInsets(top: 4, leading: 42, bottom: 8, trailing: 42)).disabled(model.busy)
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
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(service.title).text(14, .semibold, problem == nil ? .ink : .faint).lineLimit(1)
                    Text(service.host).text(13, .regular, .faint).lineLimit(1).truncationMode(.middle)
                }.frame(maxWidth: .infinity, alignment: .leading)
                if on { trust(service.host) }
                Switch(label: String(localized: "Catch for every program on this Mac: \(service.title)"), on: on, id: "catch-\(service.id)") { new in
                    Task { if new { await model.intercept(service.id) } else { await model.stopIntercepting(service.id) } }
                }.disabled(problem != nil || (!on && !model.health.running)).padding(.leading, 8)
            }.frame(height: 58)
            if let problem { note(problem) }
            if service.host == "api.anthropic.com" {
                note(String(localized: "Claude Code signed in with a subscription keeps its own sign-in and is not charged to this key. Claude Code installed with its own installer trusts the certificate once macOS does; on npm with Node older than 22.15 it needs the Node line below."))
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).text(13, .regular, .faint).fixedSize(horizontal: false, vertical: true).frame(maxWidth: 560, alignment: .leading)
            .padding(.top, -4).padding(.bottom, 12)
    }

    @ViewBuilder private func trust(_ host: String) -> some View {
        let trusted = model.trusted.contains(host)
        HStack(spacing: 7) {
            Image(systemName: trusted ? "checkmark.seal" : "exclamationmark.triangle").font(.system(size: 13, weight: .semibold))
                .foregroundStyle(trusted ? Color.green : Color.amberInk)
            Text(trusted ? "macOS trusts its certificate" : "Not trusted by macOS yet").text(13, .regular, trusted ? .faint : .ink).fixedSize()
        }
        if !trusted { Button("Trust…") { Task { await model.trust(host) } }.buttonStyle(Pill(kind: .main, height: 28)).accessibilityIdentifier("trust-\(host)") }
    }

    private var programs: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Programs on Node or Python").text(15, .semibold)
            ForEach(exports, id: \.self) { line in
                HStack(spacing: 12) {
                    Text(verbatim: line).font(.system(size: 12, design: .monospaced)).foregroundStyle(Color.ink).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    CopyButton(model: model, text: line, help: "Copy the line")
                }.padding(.horizontal, 14).padding(.vertical, 9).background(Color.card, in: RoundedRectangle(cornerRadius: 12))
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
