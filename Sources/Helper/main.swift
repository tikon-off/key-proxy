import Foundation
import Security
import Shared

/// Root's part of Key Proxy. launchd starts it when the window calls; `install` and `uninstall` are run by hand.
final class Helper: NSObject, NSXPCListenerDelegate, HelperProtocol {
    private let changes = Changes(Store(owner: accountIDs()))

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.exportedInterface = NSXPCInterface(with: HelperProtocol.self)
        connection.exportedObject = self
        connection.resume()
        return true
    }
    func change(_ change: Data, authorization: Data, reply: @escaping (Data) -> Void) {
        let answer = (try? JSONDecoder().decode(Change.self, from: change))
            .map { changes.perform($0, authorization: authorization) } ?? Answer(error: "Malformed request.")
        reply(try! JSONEncoder().encode(answer))
    }
    func switchOff(_ id: String, reply: @escaping (Bool) -> Void) { reply(changes.switchOff(id)) }
    func stopIntercepting(_ id: String, reply: @escaping (Bool) -> Void) { reply(changes.stopIntercepting(id)) }
    func agent(_ change: Data, reply: @escaping (Data) -> Void) {
        let answer = (try? JSONDecoder().decode(AgentChange.self, from: change))
            .map { changes.agent($0) } ?? Answer(error: "Malformed request.")
        reply(try! JSONEncoder().encode(answer))
    }
    func health(reply: @escaping (Data) -> Void) { reply(try! JSONEncoder().encode(changes.caddy.fullHealth())) }
    func restart(reply: @escaping (Data) -> Void) { reply(try! JSONEncoder().encode(changes.restart())) }
}

/// The fingerprint of the installed window: the only program the helper talks to.
func fingerprint(of path: String) -> String? {
    var code: SecStaticCode?, info: CFDictionary?
    guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &code) == errSecSuccess, let code,
          SecCodeCopySigningInformation(code, [], &info) == errSecSuccess,
          let hash = (info as? [CFString: Any])?[kSecCodeInfoUnique] as? Data else { return nil }
    return hash.map { String(format: "%02x", $0) }.joined()
}

switch CommandLine.arguments.dropFirst().first {
case nil:
    umask(0o022)
    guard let hash = fingerprint(of: "\(Place.dir)/Key Proxy.app") else { exit(1) }
    let listener = NSXPCListener(machServiceName: Place.helper)
    let helper = Helper()
    listener.delegate = helper
    listener.setConnectionCodeSigningRequirement("cdhash H\"\(hash)\"")
    listener.resume()
    RunLoop.main.run()
case "serve":    // launchd starts Caddy through this, as root
    umask(0o022)
    serve()
case "dns":
    serveNames()
case "install", "uninstall":
    do { try CommandLine.arguments[1] == "install" ? install() : uninstall() } catch {
        print("Key Proxy: \((error as? Failure)?.text ?? error.localizedDescription)")
        exit(1)
    }
default:
    print("sudo \(Place.dir)/helper uninstall")
    exit(2)
}
