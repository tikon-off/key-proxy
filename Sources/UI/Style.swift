import AppKit
import Shared
import SwiftUI

extension Color {
    private static func pair(_ light: UInt32, _ dark: UInt32) -> Color {
        func color(_ hex: UInt32) -> NSColor {
            NSColor(srgbRed: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255, alpha: 1)
        }
        return Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? color(dark) : color(light) })
    }
    static let paper = pair(0xFFFFFF, 0x1C1C1E), card = pair(0xF5F5F7, 0x28282B)
    static let sheetPaper = pair(0xFFFFFF, 0x1E1E21), pill = pair(0xE8E8E8, 0x3A3A3D), tile = pair(0xF0F0F0, 0x363639)
    static let ink = pair(0x1D1D1F, 0xF2F2F4), faint = pair(0x6A6A6F, 0xA0A0A6), line = pair(0xE3E3E6, 0x3A3A3E)
    static let blue = pair(0x0066DB, 0x0A6FE0), blueInk = pair(0x005BC4, 0x5EA8FF), blueSoft = pair(0xDFEAFA, 0x14365E)
    static let red = pair(0xB8261C, 0xC23328), redInk = pair(0xB8261C, 0xFF7A70), redSoft = pair(0xFDECEA, 0x45211F)
    static let green = pair(0x1F8A3B, 0x30B455), amber = pair(0xD9861C, 0xE09A35), amberInk = pair(0x8F4B00, 0xFFB757)
    static let off = pair(0xC9C9CF, 0x56565B)    // the track of a switch that is off
    static let seg = pair(0xFFFFFF, 0x58585D)    // the chosen one of a row of choices
}

/// The key drawn by hand: Apple's symbols may not be used in an app's own icon.
struct KeyShape: Shape {
    func path(in r: CGRect) -> Path {
        func at(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: r.minX + x * r.width / 24, y: r.minY + y * r.height / 24) }
        var p = Path()
        p.addEllipse(in: CGRect(origin: at(2.6, 11), size: CGSize(width: r.width * 10.4 / 24, height: r.height * 10.4 / 24)))
        p.move(to: at(11.5, 12.5)); p.addLine(to: at(21.5, 2.5))
        p.move(to: at(17, 7)); p.addLine(to: at(20.4, 10.4))
        return p
    }
}

struct KeyMark: View {
    var size: Double, width: Double
    var body: some View { KeyShape().stroke(style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round)).frame(width: size, height: size) }
}

/// The icon in the menu bar, with a red dot after a refusal.
@MainActor public func menuIcon(marked: Bool) -> NSImage {
    let image = NSImage(size: NSSize(width: 19, height: 18), flipped: true) { _ in
        let path = NSBezierPath(cgPath: KeyShape().path(in: CGRect(x: 0.5, y: 0.5, width: 17, height: 17)).cgPath)
        path.lineWidth = 1.6; path.lineCapStyle = .round
        (marked ? NSColor.labelColor : .black).setStroke(); path.stroke()    // macOS colours a template by itself
        if marked { NSColor.systemRed.setFill(); NSBezierPath(ovalIn: NSRect(x: 11.5, y: 10.5, width: 7, height: 7)).fill() }
        return true
    }
    image.isTemplate = !marked    // a template takes the colour of the menu bar, but has no red
    image.accessibilityDescription = marked ? String(localized: "Key Proxy: a refusal") : "Key Proxy"
    return image
}

public struct AppIcon: View {
    public init() {}
    public var body: some View {
        RoundedRectangle(cornerRadius: 185, style: .continuous).fill(Color(red: 0, green: 0.4, blue: 0.86).gradient)
            .overlay(KeyMark(size: 470, width: 50).foregroundStyle(.white))
            .frame(width: 824, height: 824).padding(100)
    }
}

struct Pill: ButtonStyle {
    enum Kind { case plain, main, danger, dangerText }
    var kind = Kind.plain, wide = false, height = 33.0
    @Environment(\.isEnabled) private var enabled
    @Environment(\.isCovered) private var covered
    func makeBody(configuration: Configuration) -> some View {
        let fill: Color = switch kind { case .main: .blue; case .danger: .red; default: .pill }
        let ink: Color = switch kind { case .main, .danger: .white; case .dangerText: .redInk; case .plain: .ink }
        configuration.label.font(.system(size: 13, weight: .medium)).foregroundStyle(ink).lineLimit(1)
            .padding(.horizontal, wide ? 6 : 16).frame(maxWidth: wide ? .infinity : nil).frame(height: height)
            .background(fill, in: Capsule()).contentShape(Capsule())
            .opacity(enabled || covered ? (configuration.isPressed ? 0.7 : 1) : 0.5)
    }
}

/// A button with a look of its own.
struct Bare: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.isCovered) private var covered
    func makeBody(configuration: Configuration) -> some View { configuration.label.opacity(enabled || covered ? (configuration.isPressed ? 0.7 : 1) : 0.5) }
}

extension EnvironmentValues {
    /// Under a form the window takes neither mouse nor keyboard, but looks as before.
    @Entry var isCovered = false
}

/// A switch drawn by us: it shows the state and nothing else, so a click that has yet to ask the owner leaves it
/// as it was, and it keeps its colour in a window behind others. VoiceOver and the tests see an ordinary switch.
struct Switch: View {
    let label: String, on: Bool, id: String
    let set: (Bool) -> Void

    var body: some View {
        Button { set(!on) } label: {
            Capsule().fill(on ? Color.blue : .off).frame(width: 42, height: 24)
                .overlay(alignment: on ? .trailing : .leading) {
                    Capsule().fill(.white).frame(width: 24, height: 20).shadow(color: .black.opacity(0.25), radius: 1.5, y: 1).padding(2)
                }.contentShape(Capsule()).contentShape(.focusEffect, Capsule())
        }.buttonStyle(Bare())
            .accessibilityRepresentation {
                Toggle(label, isOn: Binding { on } set: { set($0) }).toggleStyle(.switch).accessibilityIdentifier(id)
            }
    }
}

struct Field: ViewModifier {
    let whole: String?
    @Environment(\.isEnabled) private var enabled
    func body(content: Content) -> some View {
        content.textFieldStyle(.plain).font(.system(size: 13)).foregroundStyle(enabled ? Color.ink : .faint).truncationMode(.tail)
            .padding(.horizontal, 11).frame(height: 33)
            .background(enabled ? .clear : Color.tile, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.faint.opacity(enabled ? 0.6 : 0.2)))
            .help(whole ?? "")
    }
}

extension View {
    /// Shows where the keyboard is.
    func ring(_ on: Bool, _ radius: Double) -> some View {
        overlay { if on { RoundedRectangle(cornerRadius: radius + 3).strokeBorder(Color.blue.opacity(0.45), lineWidth: 3).padding(-4) } }
    }
    /// `whole` is shown on hover, for what may not fit.
    func field(whole: String? = nil) -> some View { modifier(Field(whole: whole)) }
    func text(_ size: Double, _ weight: Font.Weight = .regular, _ color: Color = .ink) -> some View {
        font(.system(size: size, weight: weight)).foregroundStyle(color)
    }
}

func symbol(for service: Service) -> String {
    switch service.ours?.id {
    case "firecrawl": "doc.text"
    case "github": "chevron.left.forwardslash.chevron.right"
    default: symbol(for: service.sort)
    }
}
func symbol(for kind: Kind) -> String {
    switch kind { case .model: "bubble.left"; case .local: "desktopcomputer"; case .search: "magnifyingglass"; case .other: "globe" }
}

enum Words {
    static let locale = Locale(identifier: "en_US")
    static func date(_ date: Date, _ format: String) -> String {
        let f = DateFormatter(); f.locale = locale; f.dateFormat = format
        return f.string(from: date)
    }
    /// How long a key that is on stays so, as its row says it. `limited`: it is counting down.
    static func stays(until end: Int, now: Date) -> (text: String, limited: Bool) {
        if end >= forever { return (String(localized: "Until switched off"), false) }
        let left = Double(end) - now.timeIntervalSince1970
        func whole(_ unit: Double) -> Int { max(1, Int((left / unit).rounded(.up))) }
        if whole(60) < 60 { return (String(localized: "\(whole(60)) min left"), true) }
        // A day and a week keep the time of day, so when the clocks go back they are an hour longer: not "25 h", not "8 days".
        if left < 2 * 86400 { return (String(localized: "\(left > 86400 && left <= 90000 ? 24 : whole(3600)) h left"), true) }
        if left <= 14 * 86400 + 3600 { return (String(localized: "\(Int(((left - 3600) / 86400).rounded(.up))) days left"), true) }
        // A date ends at the midnight after it: the second before is still the day that was chosen.
        let last = Date(timeIntervalSince1970: Double(end - 1)), calendar = Calendar.ofThisMac()
        let format = dayFormat("MMM d", Day(last, in: calendar), today: Day(now, in: calendar))
        return (String(localized: "Until \(date(last, format))"), false)
    }
    /// `format` with the year when the month alone could be taken for this one: a date a year ahead.
    static func dayFormat(_ format: String, _ day: Day, today: Day) -> String {
        day.year != today.year && day.month == today.month ? "\(format), yyyy" : format
    }
    static func day(_ date: Date, now: Date) -> String {
        let calendar = Calendar.current, day = Words.date(date, "MMMM d")
        if calendar.isDate(date, inSameDayAs: now) { return String(localized: "Today, \(day)") }
        if let before = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: before) {
            return String(localized: "Yesterday, \(day)")
        }
        return day
    }
    static func seconds(_ s: Double) -> String { s.formatted(.number.precision(.fractionLength(1)).locale(locale)) }
}
