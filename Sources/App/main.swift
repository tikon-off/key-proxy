import AppKit
import UI

@MainActor
final class App: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let model = Model()
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private lazy var window = makeWindow(model)
    private var marked: Bool?
    private var beats = 0
    private var lostKeyboard = Date.distantPast    // when our window last lost it

    func applicationDidFinishLaunching(_ notification: Notification) {
        window.delegate = self
        item.button?.target = self
        item.button?.action = #selector(open)
        NSApp.mainMenu = menu()
        NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown]) { event in
            MainActor.assumeIsolated {
                if event.type != .keyDown { self.model.byKeyboard = false }
                else if [48, 123, 124, 125, 126].contains(event.keyCode) { self.model.byKeyboard = true }    // Tab and the arrows
            }
            return event
        }
        beat()
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in MainActor.assumeIsolated { self.beat() } }
    }

    /// Each second with the window open, every five without it; the service itself is asked less often.
    private func beat() {
        let visible = window.isVisible
        if visible || beats % 5 == 0 { model.refresh() }
        if beats % (visible ? 10 : 60) == 0 { Task { await model.checkHealth() } }
        beats += 1
        if visible && window.isKeyWindow { model.markSeen() }
        let mark = model.unseen != nil
        if mark != marked { marked = mark; item.button?.image = menuIcon(marked: mark) }
    }

    func windowDidResignKey(_ notification: Notification) { lostKeyboard = Date() }

    /// The second click closes the window; one that lies behind others comes to the front.
    @objc private func open() {
        // macOS is asking for the password, or we wait for the helper: show the window, but leave it open and the keyboard where it is.
        if model.busy { window.orderFrontRegardless(); return }
        let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let sinceKeyboard = window.isKeyWindow ? 0 : Date().timeIntervalSince(lostKeyboard)
        if window.isVisible && clickCloses(window.windowNumber, in: all, sinceKeyboard: sinceKeyboard) { window.close(); return }
        model.opened()
        if !window.isVisible { window.center(); model.byKeyboard = false }
        window.makeKeyAndOrderFront(nil)
        // A click on a menu bar icon does not make its program active, and the polite activate() is refused then.
        NSApp.activate(ignoringOtherApps: true)
        beats = 0
        beat()
    }

    /// Never seen, but without it Cmd-V and Cmd-W do nothing.
    private func menu() -> NSMenu {
        let edit = NSMenu(), menu = NSMenu(), item = NSMenuItem()
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        item.submenu = edit
        menu.addItem(item)
        return menu
    }
}

let app = NSApplication.shared, delegate = App()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
