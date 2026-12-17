/// A physical footswitch on the shown page. Spec 6.1: D E F on top, A B C below.
public enum Footswitch: Int, CaseIterable, Sendable {
    case a, b, c, d, e, f

    /// The letter on the button.
    public var letter: String { ["A", "B", "C", "D", "E", "F"][rawValue] }
}

/// A switch that has a gesture: a footswitch of the panel or an aux switch (V31).
public enum SwitchInput: Hashable, Comparable, Sendable {
    case panel(Footswitch)
    /// An aux switch by its switch number, from 0.
    case aux(Int)

    /// The panel switches in their order, then the aux switches by number.
    public static func < (a: SwitchInput, b: SwitchInput) -> Bool {
        switch (a, b) {
        case (.panel(let x), .panel(let y)): x.rawValue < y.rawValue
        case (.aux(let x), .aux(let y)): x < y
        case (.panel, .aux): true
        case (.aux, .panel): false
        }
    }
}
