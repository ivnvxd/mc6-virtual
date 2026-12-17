/// The band of one switch on a screen. Plain values, so a view only draws them.
public struct Band: Equatable, Sendable {
    public let button: Footswitch
    public let address: PresetAddress
    /// The temporary name (U09), else the toggle name at Position 2, else the short name.
    public let parts: [NamePart]
    public let position: Position
    public let text: RGB
    public let background: RGB
    /// The LED color, drawn as a strip on the outer edge of the screen.
    public let strip: RGB
    /// The switch letter, when switch letters are on.
    public let letter: String?
    /// The import skipped content of this preset (V18, V19).
    public let skipped: Bool
}

/// One of the three screens between the switch rows: the upper switch, the center lines and the lower switch.
public struct Screen: Equatable, Sendable {
    public let top: Band
    /// One entry per line.
    public let center: [[NamePart]]
    /// The center band colors: black on white, except the bank name on screen 2 (V27).
    public let centerText: RGB
    public let centerBackground: RGB
    /// The tap tempo, on screen 3 only. The view draws it after the bank and page, as the MC6 Pro does.
    public let tempo: Int?
    public let bottom: Band
}

/// The three screens of the MC6 Pro panel, from plain values, so snapshot mode needs no engine.
public enum ScreenDisplay {
    /// Screen 1 serves D and A, screen 2 E and B, screen 3 F and C.
    private static let columns: [(top: Footswitch, bottom: Footswitch)] = [(.d, .a), (.e, .b), (.f, .c)]

    public static func screens(
        _ state: RuntimeState, in backup: Backup, lastPressed: PresetAddress?, expression: Int, bpm: Int? = nil,
        showLetters: Bool
    ) -> [Screen] {
        let bank = backup.banks[state.bank]
        let skipped = backup.skippedPresets
        let centers: [[[NamePart]]] = [
            lastPressed.map { address in
                let preset = backup.banks[address.bank].presets[address.preset]
                let long = state.name(.long, of: address, stored: preset.longName)
                let parts = NamePart.parts(long.isEmpty ? state.name(.short, of: address, stored: preset.shortName) : long)
                return parts.isEmpty ? [] : [parts]
            } ?? [],
            [NamePart.parts(bank.name)],
            [
                // V32: the input that the pedal moves.
                [.text("EXP \(backup.pedalInput + 1): \(Int((Double(expression) * 100 / 127).rounded()))%")],
                [.text("B\(String(format: "%03d", state.bank + 1)) PG\(state.page + 1)")],
            ],
        ]
        let black = Palette.color(0), white = Palette.color(7)
        // V27: the bank name in the bank colors, temporary then stored. V07: a name never vanishes into its background.
        var bankText = black, bankBackground = white
        if bank.colorEnabled {
            let colors = state.bankColors[state.bank] ?? bank.nameColors
            (bankText, bankBackground) = (Palette.color(colors.text), Palette.color(colors.background))
            if bankText == bankBackground { bankText = bankText == white ? black : white }
        }
        return columns.enumerated().map { index, column in
            Screen(
                top: band(column.top, state, backup, showLetters, skipped),
                center: centers[index],
                centerText: index == 1 ? bankText : black,
                centerBackground: index == 1 ? bankBackground : white,
                tempo: index == 2 ? bpm : nil,
                bottom: band(column.bottom, state, backup, showLetters, skipped))
        }
    }

    /// The name that a preset shows now: the temporary name (U09), else the toggle name at Position 2, else the
    /// short name.
    static func name(of address: PresetAddress, _ state: RuntimeState, in backup: Backup) -> String {
        let preset = backup.banks[address.bank].presets[address.preset]
        let toggle = state.name(.toggle, of: address, stored: preset.toggleName)
        return state.names[NameKey(address: address, kind: .current)]
            ?? (state[position: address] == .two && !toggle.isEmpty
                ? toggle : state.name(.short, of: address, stored: preset.shortName))
    }

    private static func band(
        _ button: Footswitch, _ state: RuntimeState, _ backup: Backup, _ showLetters: Bool, _ skipped: Set<PresetAddress>
    ) -> Band {
        let address = state.address(of: button)
        let bank = backup.banks[address.bank]
        let preset = bank.presets[address.preset]
        let position = state[position: address]
        let name = name(of: address, state, in: backup)
        let colors = state.colors[address] ?? (position == .two ? preset.toggleColors : preset.colors)
        var text = Palette.color(colors.text)
        var background = Palette.color(colors.background)
        var strip = Palette.color(colors.strip)
        if !bank.colorEnabled {
            (text, background, strip) = (Palette.color(7), Palette.color(0), Palette.color(0))
        }
        // V07: a name must never vanish into its background.
        if text == background { text = text == Palette.color(7) ? Palette.color(0) : Palette.color(7) }
        return Band(
            button: button, address: address, parts: NamePart.parts(name), position: position,
            text: text, background: background, strip: strip, letter: showLetters ? button.letter : nil,
            skipped: skipped.contains(address))
    }
}
