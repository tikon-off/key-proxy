import CoreGraphics
import Foundation

// A hand on the keyboard and mouse of a one-time Mac: keys click <x> <y> | type <text> | return | tab | down | right | left | escape | paste
// | password <text> | cancel. The last two first click into the password window of macOS.
let a = CommandLine.arguments, source = CGEventSource(stateID: .hidSystemState)

func press(_ code: CGKeyCode, _ text: String? = nil, command: Bool = false) {
    for down in [true, false] {
        let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down)!
        if let text { event.keyboardSetUnicodeString(stringLength: text.utf16.count, unicodeString: Array(text.utf16)) }
        if command { event.flags = .maskCommand }
        event.post(tap: .cghidEventTap)
        usleep(20_000)
    }
}
func click(_ x: Double, _ y: Double) {
    for type in [CGEventType.mouseMoved, .leftMouseDown, .leftMouseUp] {
        CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: CGPoint(x: x, y: y), mouseButton: .left)!.post(tap: .cghidEventTap)
        usleep(80_000)
    }
    usleep(200_000)
}
/// The field for the name stands 36 points above the one for the password.
func clickPasswordWindow(above: Double = 0) {
    for _ in 0..<40 {
        let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
        if let bounds = windows.first(where: { $0[kCGWindowOwnerName as String] as? String == "SecurityAgent" })?[kCGWindowBounds as String],
           let frame = CGRect(dictionaryRepresentation: bounds as! CFDictionary), frame.height > 200 {
            usleep(500_000)
            click(frame.midX, frame.maxY - 110 - above)
            return
        }
        usleep(250_000)
    }
    print("no password window")
    exit(1)
}

switch a[1] {
case "click": click(Double(a[2])!, Double(a[3])!)
case "type": for letter in a[2] { press(0, String(letter)) }
case "return": press(36)
case "tab": press(48)
case "down": press(125)
case "right": press(124)
case "left": press(123)
case "escape": press(53)
case "paste": press(9, command: true)
case "password":    // as another administrator, whose password the test knows
    clickPasswordWindow(above: 36)
    for _ in 0..<40 { press(124) }    // to the end, then wipe the name; there is no Cmd-A in that window
    for _ in 0..<40 { press(51) }
    for letter in "kptest" { press(0, String(letter)) }
    clickPasswordWindow()
    for letter in a[2] { press(0, String(letter)) }
    press(36)
case "cancel": clickPasswordWindow(); press(53)
default: exit(2)
}
