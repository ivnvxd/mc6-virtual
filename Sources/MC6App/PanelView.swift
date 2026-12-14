import MC6Core
import SwiftUI

/// The mode color of the activity light (V13).
enum ActivityMode {
    case dryRun, live, error

    init(_ mode: Session.Mode) {
        switch mode {
        case .dryRun: self = .dryRun
        case .live: self = .live
        case .error: self = .error
        }
    }

    var color: Color {
        switch self {
        case .dryRun: Color(white: 0.75)
        case .live: Color(red: 0.2, green: 0.9, blue: 0.35)
        case .error: Color(red: 1, green: 0.25, blue: 0.2)
        }
    }
}

/// Makes the mode label a control: a faint plate, a click area and the button trait. With no action it changes nothing.
/// A gesture, not a `Button` or a `Menu`, so `ImageRenderer` draws the label and `ZoomedPanel` scales it.
private struct ModeMenuControl: ViewModifier {
    let action: (() -> Void)?

    func body(content: Content) -> some View {
        if let action {
            content
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .background(Capsule().fill(Color.white.opacity(0.07)))
                .contentShape(Capsule())
                .onTapGesture(perform: action)
                .help("Arm or disarm, reset, or leave compact mode.")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction(.default, action)
                .padding(-4)
        } else {
            content
        }
    }
}

/// The MC6 Pro face: D E F on top, the three screens, A B C below, on a dark anodized panel.
/// Built from plain values with shapes, text and images only, so `ImageRenderer` can draw it for snapshots.
struct PanelView: View {
    let screens: [Screen]
    let brightness: Double
    let held: Set<Footswitch>
    let longPress: Duration
    var mode: ActivityMode = .dryRun
    /// The mode in words next to the light, for compact mode, where the toolbar badge is hidden. Nil prints "MIDI".
    var modeLabel: String?
    /// Compact mode: a click on the mode label calls this, and the label draws as a control. Nil draws print only.
    var onModeMenu: (() -> Void)?
    /// True for 120 ms after each output (V13).
    var flash = false
    /// The shown page (0 is page 1) and the page count of the shown bank, for the page dots.
    var page = 0
    var pageCount = 1
    /// The keys shown on the switches and the print lines.
    var keys: KeyBindings = .defaults
    /// The bank and page print lines step banks and pages (V14). Nil draws them as print only.
    var onNavigate: ((NavigationStep) -> Void)?
    var onDown: (Footswitch) -> Void = { _ in }
    var onUp: (Footswitch) -> Void = { _ in }

    /// The width of a screen column.
    static let column: CGFloat = 200
    /// The distance between two switches of a row: 75 mm of the 180 mm that the 640 points of the panel stand for.
    /// As on the hardware, the switches stand wider apart than the screens, so the outer ones sit near the corners.
    static let pitch: CGFloat = 267
    /// From the side of the panel to the middle of an outer switch, 15 mm.
    static let edge: CGFloat = inset + FootswitchView.size / 2
    private static let inset: CGFloat = 15
    static let surface = Color(red: 0x2A / 255, green: 0x2C / 255, blue: 0x2F / 255)
    static let silkscreen = Color(red: 0xB9 / 255, green: 0xBC / 255, blue: 0xC0 / 255)

    var body: some View {
        VStack(spacing: 22) {
            row([.d, .e, .f])
                .overlay { printLines(("PAGE DOWN", .pageDown), ("PAGE UP", .pageUp)) }
            HStack(spacing: 0) {
                ForEach(screens.indices, id: \.self) { index in
                    ScreenView(screen: screens[index], brightness: brightness, held: held, onDown: onDown, onUp: onUp)
                        .frame(width: Self.column)
                }
            }
            row([.a, .b, .c])
                .overlay { printLines(("BANK DOWN", .bankDown), ("BANK UP", .bankUp)) }
        }
        .padding(.vertical, 26)
        .padding(.horizontal, Self.inset)
        .overlay(alignment: .top) { pageDots.padding(.top, 10) }
        // A little above the ring of the right switch.
        .overlay(alignment: .topTrailing) { activityLight.padding(.trailing, 10).padding(.top, 7) }
        .deviceSurface()
    }

    /// A small light in the corner: dim in the mode color, bright for a moment on each output.
    private var activityLight: some View {
        HStack(spacing: 4) {
            if let modeLabel {
                Text(verbatim: modeLabel).font(PanelFont.print(10)).tracking(1).foregroundStyle(mode.color)
            } else {
                Text(verbatim: "MIDI").font(PanelFont.print(9)).tracking(1).foregroundStyle(Self.silkscreen.opacity(0.7))
            }
            Circle()
                .fill(mode.color.opacity(flash ? 1 : 0.3))
                .frame(width: 8, height: 8)
                .shadow(color: mode.color.opacity(flash ? 0.9 : 0), radius: 4)
            if onModeMenu != nil {
                Image(systemName: "chevron.down").font(.system(size: 7, weight: .bold)).foregroundStyle(mode.color.opacity(0.8))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: modeLabel ?? "MIDI activity"))
        .accessibilityHidden(modeLabel == nil)
        .modifier(ModeMenuControl(action: onModeMenu))
    }

    private func row(_ buttons: [Footswitch]) -> some View {
        HStack(spacing: Self.pitch - FootswitchView.size) {
            ForEach(buttons, id: \.self) { button in
                FootswitchView(
                    button: button, key: KeyCommand.footswitch(button).label(in: keys), isHeld: held.contains(button),
                    longPress: longPress,
                    // The letter of the right switch is on its inner side, as on the hardware.
                    labelLeading: button == buttons.last,
                    onDown: { onDown(button) }, onUp: { onUp(button) })
            }
        }
    }

    /// The two print lines between the switches of a row: the hardware's two-switch combos.
    private func printLines(_ left: (String, NavigationStep), _ right: (String, NavigationStep)) -> some View {
        HStack(spacing: 0) {
            PrintLine(text: left.0, key: KeyCommand.navigate(left.1).label(in: keys), action: onNavigate.map { go in { go(left.1) } })
            PrintLine(text: right.0, key: KeyCommand.navigate(right.1).label(in: keys), action: onNavigate.map { go in { go(right.1) } })
        }
    }

    /// One dot per page of the shown bank, the shown page bright. A bank with one page shows no dot.
    private var pageDots: some View {
        HStack(spacing: 5) {
            ForEach(0..<(pageCount > 1 ? pageCount : 0), id: \.self) { index in
                Circle()
                    .fill(Self.silkscreen.opacity(index == page ? 0.95 : 0.25))
                    .frame(width: 6, height: 6)
            }
        }
        .accessibilityElement()
        .accessibilityLabel(Text(verbatim: "Page \(page + 1) of \(pageCount)"))
        .accessibilityHidden(pageCount <= 1)
    }
}

extension Color {
    /// The color with white added (0 to 1) or black added (0 to -1).
    func mix(white amount: Double) -> Color {
        let rgb = NSColor(self).usingColorSpace(.sRGB) ?? .black
        func channel(_ value: CGFloat) -> Double {
            amount >= 0 ? Double(value) + (1 - Double(value)) * amount : Double(value) * (1 + amount)
        }
        return Color(.sRGB, red: channel(rgb.redComponent), green: channel(rgb.greenComponent), blue: channel(rgb.blueComponent))
    }
}

extension View {
    /// The dark anodized body of the panel and of the pedal.
    func deviceSurface() -> some View {
        background(
            RoundedRectangle(cornerRadius: 14)
                // Light from above: the top of the body is a little lighter, and the top edge catches the light.
                .fill(LinearGradient(
                    colors: [PanelView.surface.mix(white: 0.05), PanelView.surface, PanelView.surface.mix(white: -0.04)],
                    startPoint: .top, endPoint: .bottom))
                .overlay(
                    RoundedRectangle(cornerRadius: 14).strokeBorder(
                        LinearGradient(
                            colors: [Color.white.opacity(0.22), Color.white.opacity(0.05), Color.black.opacity(0.3)],
                            startPoint: .top, endPoint: .bottom),
                        lineWidth: 1))
                .shadow(color: .black.opacity(0.4), radius: 10, y: 5))
    }
}

/// "— BANK DOWN —" as printed between two switches, with its key. With an action it is a click target that
/// lights up under the pointer. It uses a gesture, not a `Button`, so `ImageRenderer` draws it for snapshots.
private struct PrintLine: View {
    let text: String
    let key: String
    let action: (() -> Void)?

    private let hovering = State(initialValue: false)

    var body: some View {
        let lit = action != nil && hovering.wrappedValue
        HStack(spacing: 5) {
            Rectangle().fill(PanelView.silkscreen.opacity(0.5)).frame(height: 1)
            VStack(spacing: 3) {
                Text(verbatim: text).font(PanelFont.print(9)).tracking(1.2).fixedSize()
                KeyCap(key: key)
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 3).fill(Color.white.opacity(lit ? 0.12 : 0)))
            Rectangle().fill(PanelView.silkscreen.opacity(0.5)).frame(height: 1)
        }
        .foregroundStyle(lit ? Color.white : PanelView.silkscreen)
        // From ring to ring: the line joins the two switches of the combo.
        .frame(width: PanelView.pitch - 88)
        .contentShape(Rectangle())
        .onHover { hovering.wrappedValue = $0 }
        .onTapGesture { action?() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: text.capitalized))
        .accessibilityAddTraits(action == nil ? [] : .isButton)
        .accessibilityAction { action?() }
        .frame(width: PanelView.pitch)
    }
}
