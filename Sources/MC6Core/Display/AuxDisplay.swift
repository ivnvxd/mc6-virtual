/// What an aux switch shows on the unit (V31).
public struct AuxLabel: Equatable, Sendable {
    /// The name of what the switch runs in the shown bank, with its icons. Empty for a switch that does nothing.
    public let parts: [NamePart]
    /// The function in the words of the editor, such as "Preset Q" or "Bank Jump to bank 2".
    public let function: String
}

/// The labels of the aux switches, from plain values, so snapshot mode needs no engine.
public enum AuxDisplay {
    public static func label(of number: Int, _ state: RuntimeState, in backup: Backup) -> AuxLabel {
        let function = backup.auxFunction(number)
        let parts: [NamePart]
        switch function {
        case .nothing: parts = []
        case .preset(let preset):
            parts = NamePart.parts(ScreenDisplay.name(of: PresetAddress(bank: state.bank, preset: preset), state, in: backup))
        case .navigate(.select(let bank)): parts = NamePart.parts(backup.banks[bank].name)
        case .navigate: parts = [.text(text(function).uppercased())]
        }
        return AuxLabel(parts: parts, function: text(function))
    }

    /// The function in the words of the editor. Banks count from 1, as in the editor.
    public static func text(_ function: AuxFunction) -> String {
        switch function {
        case .nothing: "Do Nothing"
        case .preset(let preset): "Preset \(String(UnicodeScalar(UInt8(ascii: "A") + UInt8(preset))))"
        case .navigate(.bankDown): "Bank Down"
        case .navigate(.bankUp): "Bank Up"
        case .navigate(.pageDown): "Page Down"
        case .navigate(.pageUp): "Page Up"
        case .navigate(.select(let bank)): "Bank Jump to bank \(bank + 1)"
        }
    }
}
