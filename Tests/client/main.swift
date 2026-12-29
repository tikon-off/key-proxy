import Foundation
import Security
import Shared
@testable import UI

// Stands in for the window in tests/mac.sh: root puts it in the window's place, so the helper accepts it.
let a = CommandLine.arguments, client = HelperClient()
func service(_ id: String) -> Service {
    if var ours = known(id) { ours.vendor = id; return ours }
    return Service(id: Rules.address(from: id), title: id, host: a[5], header: "Authorization: Bearer")
}
// minutes as in Term's codes (0: until switched off), or a date: 2027-01-15
func term(_ text: String) -> Term {
    let day = text.split(separator: "-").compactMap { Int($0) }
    return day.count == 3 ? .until(Day(day[0], day[1], day[2])) : try! JSONDecoder().decode(Term.self, from: Data(text.utf8))
}
func agent(_ change: AgentChange) async {
    let answer = await client.agent(change)
    print(answer.error.map { "error: \($0)" } ?? "done \(answer.word ?? "")")
}
var change: Change?
switch a[1] {
case "add": change = .add(service(a[2]), key: a[3], term(a[4]))
case "model": change = .add(.model(id: Rules.address(from: a[2]), title: a[2], host: a[5], base: a[6]), key: a[3], term(a[4]))
// draft <company> <name> <key> <term> [address [more paths]]: what the form makes of a known company
case "draft":
    var draft = Draft(kind: known(a[2])!.sort, choice: a[2]); draft.name = a[3]
    if a.count > 6 { draft.address(typed: a[6]) }
    if a.count > 7 { draft.paths += " " + a[7] }
    change = .add(draft.service, key: a[4], term(a[5]))
case "local": change = .add(.model(id: Rules.address(from: a[2]), title: a[2], host: a[5], base: "/v1", kind: .local), key: a[3], term(a[4]))
case "replace": change = .replace(id: a[2], key: a[3])
case "delete": change = .delete(id: a[2])
case "on": change = .switchOn(id: a[2], term(a[3]))
case "intercept": change = .intercept(id: a[2])
// agent-add <program> [word [closed service]...]
case "agent-add": await agent(.add(program: a[2], word: a.count > 3 ? a[3] : nil, closed: Array(a.dropFirst(4))))
case "agent-rename": await agent(.rename(a[2], to: a[3]))
case "agent-delete": await agent(.delete(a[2]))
case "agent-close": await agent(.allow(a[2], service: a[3], false))
case "agent-open": await agent(.allow(a[2], service: a[3], true))
case "stop": print(await client.stopIntercepting(a[2]) ? "stopped" : "refused")
case "off": print(await client.switchOff(a[2]) ? "off" : "refused")
case "health": print(await client.health())
case "restart": print(await client.restart())
default: exit(2)
}
if let change {
    let answer = await client.change(change) { own in    // is the password still good for anything?
        let status = "system.privilege.admin".withCString { name in
            var item = AuthorizationItem(name: name, valueLength: 0, value: nil, flags: 0)
            return withUnsafeMutablePointer(to: &item) { item in
                var rights = AuthorizationRights(count: 1, items: item)
                return AuthorizationCopyRights(own, &rights, nil, [.extendRights], nil)
            }
        }
        print(status == errAuthorizationSuccess ? "REUSED" : "not reusable")
    }
    print(answer.cancelled ? "cancelled" : answer.error.map { "error: \($0)" } ?? "done, checked: \(answer.checked)")
}
