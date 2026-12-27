import Foundation
import Shared

private let daemons = "/Library/LaunchDaemons", agents = "/Library/LaunchAgents"
private let helperLabel = Place.helper, appLabel = "local.key-proxy.app"
private let app = "Key Proxy.app"

private func plist(_ label: String, _ program: [String], _ more: [String: Any]) -> Data {
    let all = more.merging(["Label": label, "ProgramArguments": program, "RunAtLoad": true]) { mine, _ in mine }
    return try! PropertyListSerialization.data(fromPropertyList: all, format: .xml, options: 0)
}

private func createAccount() throws {
    if accountIDs() != nil { return }
    var uid = 400
    while getpwuid(uid_t(uid)) != nil { uid += 1 }
    let user = "/Users/\(account)"
    for (name, value) in [("", ""), ("PrimaryGroupID", "-2"), ("UserShell", "/usr/bin/false"), ("NFSHomeDirectory", "/var/empty"),
                          ("Password", "*"), ("IsHidden", "1"), ("UniqueID", String(uid))] {    // the id last: now it exists
        let answer = name.isEmpty ? run("/usr/bin/dscl", ".", "-create", user) : run("/usr/bin/dscl", ".", "-create", user, name, value)
        if answer.code != 0 { throw Failure("не получилось создать учётную запись \(account)") }
    }
    for _ in 0..<50 where accountIDs() == nil { usleep(200_000) }
}

/// Everything that runs must belong to root and be closed for writing, folders above it included.
private func checkPlace(_ next: String) throws {
    for item in ["/", "/Library", daemons, agents, Place.dir, next, "\(next)/helper", "\(next)/caddy", "\(next)/\(app)"] {
        var info = stat()
        guard lstat(item, &info) == 0, info.st_uid == 0, info.st_mode & S_IFMT != S_IFLNK, info.st_mode & 0o002 == 0,
              info.st_mode & 0o020 == 0 || info.st_gid == 0 else { throw Failure("\(item) может изменить не только root") }
    }
    let lists = run("/bin/ls", "-lde", Place.dir, next, "\(next)/helper", "\(next)/caddy", "\(next)/\(app)").text
    if lists.range(of: "\n [0-9]+: ", options: .regularExpression) != nil { throw Failure("у файлов программы есть список доступа (ACL)") }
}

/// Runs from the unpacked package, /Library/KeyProxy/next. Until the new service answers, the old one can come back.
func install() throws {
    let files = FileManager.default, dir = Place.dir, next = "\(dir)/next", service = "\(daemons)/\(label).plist"
    guard getuid() == 0, let user = ProcessInfo.processInfo.environment["SUDO_UID"], user != "0" else {
        throw Failure("запусти эту команду через sudo из своей учётной записи")
    }
    umask(0o022)
    try checkPlace(next)
    try createAccount()
    guard let ids = accountIDs() else { throw Failure("нет учётной записи \(account)") }
    for (name, mode, owner) in [("log", 0o755, ids.0), ("private", 0o700, ids.0), (Place.on, 0o755, 0)] {
        let folder = "\(dir)/\(name)"
        if mkdir(folder, mode_t(mode) & 0o700) != 0 && errno != EEXIST { throw Failure("не получилось создать \(folder)") }
        guard lchown(folder, owner, 0) == 0, chmod(folder, mode_t(mode)) == 0 else { throw Failure("не получилось закрыть \(folder)") }
    }

    let store = Store(owner: ids), caddy = Caddy(store: store)
    let fresh = !files.fileExists(atPath: store.servicesFile)
    try store.takeOverOldFiles()
    let config = caddyfile(services: try store.services())
    do { try caddy.check(config, with: "\(next)/caddy") } catch {
        if fresh { unlink(store.servicesFile) }
        throw error
    }

    // Keep the old service whole, switch over, and go back if the new one does not answer.
    let parts = ["\(dir)/caddy", "\(dir)/Caddyfile", service]
    let hadOld = parts.allSatisfy { files.fileExists(atPath: $0) }
    for part in parts where hadOld {
        unlink(part + ".old")
        guard link(part, part + ".old") == 0 else { throw Failure("не получилось сохранить прежнюю версию") }
    }
    for stray in [SIGINT, SIGTERM, SIGHUP] { signal(stray, SIG_IGN) }    // Ctrl-C must not leave the service stopped
    caddy.stop()
    do {
        guard rename("\(next)/caddy", "\(dir)/caddy") == 0 else { throw Failure("Не получилось поставить Caddy.") }
        try store.write(Data(config.utf8), to: "\(dir)/Caddyfile", mode: 0o644)
        try store.write(plist(label, ["\(dir)/caddy", "run", "--config", "\(dir)/Caddyfile"], ["UserName": account, "KeepAlive": true]),
                        to: service, mode: 0o644)
        if !caddy.start(expecting: caddy.revision(in: config)) {
            throw Failure(caddy.health().reason ?? "Новая служба не запустилась.")
        }
    } catch {
        let reason = (error as? Failure)?.text ?? error.localizedDescription
        guard hadOld else { throw Failure("\(reason) Служба не работает. Потом повтори установку: ключи на месте.") }
        caddy.stop()
        for part in parts { rename(part + ".old", part) }
        if fresh { unlink(store.servicesFile) }
        let back = caddy.start(expecting: nil)
        throw Failure("\(reason) Возвращена прежняя версия, " + (back ? "она работает." : "но она ОСТАНОВЛЕНА.") + " Потом повтори установку: ключи на месте.")
    }

    for part in parts { unlink(part + ".old") }
    for old in ["\(dir)/private/key", "\(dir)/services", "\(dir)/key-proxy"] { unlink(old) }

    // The helper and the window. Their old copies are moved away whole, never written into.
    run("/bin/launchctl", "bootout", "gui/\(user)/\(appLabel)")
    run("/bin/launchctl", "bootout", "system/\(helperLabel)")
    guard rename("\(next)/helper", "\(dir)/helper") == 0 else { throw Failure("не получилось поставить helper") }
    try? files.removeItem(atPath: "\(dir)/\(app)")
    guard rename("\(next)/\(app)", "\(dir)/\(app)") == 0 else { throw Failure("не получилось поставить программу") }
    try store.write(plist(helperLabel, ["\(dir)/helper"], ["MachServices": [helperLabel: true], "RunAtLoad": false]),
                    to: "\(daemons)/\(helperLabel).plist", mode: 0o644)
    try store.write(plist(appLabel, ["\(dir)/\(app)/Contents/MacOS/Key Proxy"], ["KeepAlive": true, "ProcessType": "Interactive"]),
                    to: "\(agents)/\(appLabel).plist", mode: 0o644)
    for (domain, folder, name) in [("system", daemons, helperLabel), ("gui/\(user)", agents, appLabel)] {
        var code: Int32 = -1    // launchd may still be putting the old one away
        for _ in 0..<25 where code != 0 {
            code = run("/bin/launchctl", "bootstrap", domain, "\(folder)/\(name).plist").code
            if code != 0 { usleep(400_000) }
        }
        if code != 0 { throw Failure("служба ключей работает, но \(name) не запустился: перезагрузи Mac") }
    }
    try? files.removeItem(atPath: next)
    let kept = try store.services().map { "\($0.title) \($0.last4 == nil ? "(без ключа)" : $0.dots)" }.joined(separator: ", ")
    print("Готово: значок с ключом появился в строке меню. " + (kept.isEmpty ? "Ключей пока нет." : "Ключи на месте: \(kept)."))
}

func uninstall() throws {
    guard getuid() == 0 else { throw Failure("запусти эту команду через sudo") }
    for user in run("/usr/bin/stat", "-f", "%u", "/dev/console").text.split(separator: "\n") {
        run("/bin/launchctl", "bootout", "gui/\(user)/\(appLabel)")
    }
    run("/bin/launchctl", "bootout", "system/\(helperLabel)")
    Caddy(store: Store()).stop()
    run("/usr/bin/security", "authorizationdb", "remove", "local.key-proxy.change")
    for item in ["\(agents)/\(appLabel).plist", "\(daemons)/\(helperLabel).plist", "\(daemons)/\(label).plist", Place.dir] {
        try? FileManager.default.removeItem(atPath: item)
    }
    print("Программа и ключи удалены. На сайтах сервисов ключи продолжают действовать: удали их и там.")
    // Last, because macOS may ask the owner in its own window, and that may take any time or end with a no.
    guard accountIDs() != nil else { return }
    print("Осталась пустая служебная учётная запись \(account). Если macOS спросит, можно ли Терминалу управлять компьютером, это её удаление. Отказать тоже можно.")
    fflush(stdout)
    print(run("/usr/bin/dscl", ".", "-delete", "/Users/\(account)").code == 0 ? "Учётная запись удалена."
        : "Учётная запись осталась: macOS не разрешила её удалить. Она безвредна: без пароля, файлов и ключей.")
}
