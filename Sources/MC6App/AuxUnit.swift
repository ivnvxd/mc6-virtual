import SwiftUI

/// The L-Aux 7 aux switch unit around the panel, at the sizes of the hardware: 254 by 140 mm around the 180 by
/// 100 mm of the MC6 Pro. A wing with three switches stands left of the panel. In front, a flat strip runs along
/// the whole width, and below it an angled face holds four switches. The switches have no function, because the app
/// does not read the Omniport settings of the backup. Shapes only, so `ImageRenderer` draws it.
struct AuxUnit: ViewModifier {
    let shown: Bool

    /// The seam between the unit and the panel.
    static let gap: CGFloat = 4
    /// From the left side of the unit to the middle of its left switches.
    private static let margin: CGFloat = 52
    /// The left switches stand one switch distance left of the first column of the panel.
    static let wing = margin + PanelView.pitch - PanelView.edge - gap
    /// The unit is 40 mm deeper than the panel: a flat strip, then the angled face. The face is drawn as the
    /// player sees it, higher than from straight above, so a switch fits.
    static let strip: CGFloat = 40
    static let face: CGFloat = 120
    static let front = strip + face

    func body(content: Content) -> some View {
        if shown {
            content
                .padding(.leading, Self.wing + Self.gap)
                .padding(.bottom, Self.gap + Self.front)
                .background { housing }
                .overlay(alignment: .topLeading) { wingSwitches }
                .overlay(alignment: .bottomLeading) { faceSwitches }
        } else {
            content
        }
    }

    /// Top and bottom at the left, in line with the two switch rows of the panel. The middle one sits halfway
    /// between them and the first column of the panel.
    private var wingSwitches: some View {
        let left = Self.margin - FootswitchView.size / 2
        return VStack(alignment: .leading, spacing: 0) {
            auxSwitch.padding(.leading, left)
            Spacer(minLength: 0)
            auxSwitch.padding(.leading, left + PanelView.pitch / 2)
            Spacer(minLength: 0)
            auxSwitch.padding(.leading, left)
        }
        .padding(.vertical, 26)
        .frame(width: Self.wing, alignment: .leading)
        .padding(.bottom, Self.gap + Self.front)
    }

    /// One switch under each switch column of the panel and one under the left switches of the wing.
    private var faceSwitches: some View {
        HStack(spacing: PanelView.pitch - FootswitchView.size) {
            ForEach(0..<4, id: \.self) { _ in auxSwitch }
        }
        .padding(.leading, Self.margin - FootswitchView.size / 2)
        // In the middle of the face, above its foot.
        .frame(height: Self.face - 12)
        .padding(.bottom, 12)
    }

    private var auxSwitch: some View {
        ZStack {
            Circle().fill(Color.black.opacity(0.3)).padding(3)
            SwitchKnob(isHeld: false)
        }
        .frame(width: FootswitchView.size, height: FootswitchView.size)
        .help("This aux switch has no function yet. The app does not read the Omniport settings of the backup.")
        .accessibilityHidden(true)
    }

    /// Matte black plastic, a little darker than the panel. The strip shows the layers of the print. The face is
    /// almost the same tone: it starts at a faint edge and gets darker toward the floor.
    private var housing: some View {
        let outline = RoundedRectangle(cornerRadius: 14)
        let top = AuxHousing(wing: Self.wing, gap: Self.gap, front: Self.front)
        return ZStack {
            // The seam: the dark gap between the unit and the panel.
            outline.fill(Color(white: 0.03))
            top
                .fill(
                    LinearGradient(colors: [Self.plastic.mix(white: 0.04), Self.plastic], startPoint: .top, endPoint: .bottom),
                    style: AuxHousing.fill)
                .overlay(alignment: .bottom) {
                    VStack(spacing: 0) {
                        Self.plastic
                            .overlay(PrintLayers().stroke(Color.white.opacity(0.035), lineWidth: 1))
                            .overlay(alignment: .top) { Color.black.opacity(0.4).frame(height: 1) }
                            .frame(height: Self.strip)
                        LinearGradient(
                            colors: [Self.plastic.mix(white: 0.035), Self.plastic, Self.plastic.mix(white: -0.25)],
                            startPoint: .top, endPoint: .bottom)
                            .overlay(alignment: .top) { Color.white.opacity(0.09).frame(height: 1) }
                            // The foot of the unit, under the face.
                            .overlay(alignment: .bottom) {
                                Color.black.opacity(0.22)
                                    .overlay(alignment: .top) { Color.black.opacity(0.5).frame(height: 1) }
                                    .frame(height: 12)
                            }
                            .frame(height: Self.face)
                    }
                }
                .clipShape(top, style: AuxHousing.fill)
        }
        // The cut for the panel goes past the outline at the top and at the right.
        .clipShape(outline)
        .overlay(
            outline.strokeBorder(
                LinearGradient(
                    colors: [Color.white.opacity(0.2), Color.white.opacity(0.05), Color.black.opacity(0.3)],
                    startPoint: .top, endPoint: .bottom),
                lineWidth: 1))
        .shadow(color: .black.opacity(0.4), radius: 10, y: 5)
    }

    private static let plastic = Color(red: 0.115, green: 0.118, blue: 0.125)
}

/// The top of the unit: its whole outline without the place of the panel. The cut follows the round corners of
/// the panel at the distance of the seam, so the seam has one width all the way. Fill it with the even-odd rule.
private struct AuxHousing: Shape {
    static let fill = FillStyle(eoFill: true)
    // The sizes come as values: `path(in:)` is not on the main actor, and the constants of `AuxUnit` are.
    let wing: CGFloat
    let gap: CGFloat
    let front: CGFloat

    func path(in rect: CGRect) -> Path {
        let radius: CGFloat = 14
        var path = Path(roundedRect: rect, cornerRadius: radius)
        let panel = CGRect(
            x: rect.minX + wing, y: rect.minY - gap,
            width: rect.width - wing + gap, height: rect.height - front + gap)
        path.addRoundedRect(in: panel, cornerSize: CGSize(width: radius + gap, height: radius + gap))
        return path
    }
}

/// Fine lines along the strip, like the layers of a 3D print.
private struct PrintLayers: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        for y in stride(from: rect.minY + 3, to: rect.maxY, by: 3) {
            path.move(to: CGPoint(x: rect.minX, y: y))
            path.addLine(to: CGPoint(x: rect.maxX, y: y))
        }
        return path
    }
}
