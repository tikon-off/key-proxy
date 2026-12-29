import AppKit
import SwiftUI

/// The one window: 890 by 680, its buttons in line with the tabs.
@MainActor public func makeWindow(_ model: Model) -> NSWindow {
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 890, height: 680),
                          styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView], backing: .buffered, defer: true)
    window.title = "Key Proxy"
    window.titleVisibility = .hidden
    window.titlebarAppearsTransparent = true
    window.toolbar = NSToolbar()    // empty: it moves the buttons in from the corner
    window.toolbarStyle = .unified
    window.isReleasedWhenClosed = false
    window.isMovableByWindowBackground = true
    let view = NSHostingView(rootView: MainView(model: model))
    view.sizingOptions = []
    window.contentView = view
    model.window = window
    window.setContentSize(NSSize(width: 890, height: 680))
    return window
}

/// Whether a click on the icon closes our window. The click itself makes macOS go back to the program used before, often
/// before we hear of the click: ours has then just lost the keyboard and may lie under a window it was in front of.
public func clickCloses(_ number: Int, in all: [[String: Any]], sinceKeyboard: TimeInterval) -> Bool {
    sinceKeyboard < 0.5 || isUncovered(number, in: all)
}

/// Whether our window is on the screen with no other program's window over any part of it. `all` comes from macOS, the front
/// window first, in one order for all displays: a window before ours may as well lie beside it or on another display.
func isUncovered(_ number: Int, in all: [[String: Any]]) -> Bool {
    func frame(_ w: [String: Any]) -> CGRect { (w[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) } ?? .null }
    guard let place = all.firstIndex(where: { $0[kCGWindowNumber as String] as? Int == number }) else { return false }
    let ours = all[place], owner = ours[kCGWindowOwnerPID as String] as? Int
    return !all[..<place].contains {
        $0[kCGWindowLayer as String] as? Int == 0 && $0[kCGWindowAlpha as String] as? Double != 0
            && $0[kCGWindowOwnerPID as String] as? Int != owner && frame($0).intersects(frame(ours))
    }
}
