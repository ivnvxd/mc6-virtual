import Foundation

/// An imported MC6 Pro `allBanks` backup. The original bytes stay unchanged; the rest is decoded from them.
public struct Backup: Sendable {
    /// The file exactly as read. The app never writes it back.
    public let original: Data
    /// All banks, indexed by bank ID.
    public let banks: [Bank]
    /// V01: bank 0, every bank with a message, and the banks that their Bank Jump and Engage Preset messages reach,
    /// also in bank messages. Only these can run.
    public let productionBanks: Set<Int>
    /// The editor option index; the long-press time is `100 + 50 * index` ms.
    public let longPressTime: Int
    /// The editor option index 0 to 7; the screen brightness is `30 + 10 * index` percent.
    public var brightnessValue = 7
    /// The switch letters show on the screens.
    public var showPresetLabels = false
    /// `sendToPort` of MIDI channels 1 to 16, at index `channel - 1`.
    public let sendToPort: [Int]
    /// Inert bytes and skipped data that the profile allows, with their pointers.
    public let notes: [ImportNote]
    /// V31: the aux switches of the resistor ladder on Omniport 1. Empty when Omniport 1 has another type.
    public var auxSwitches: [AuxSwitch] = []
    /// V32: the expression input (0 to 3) that the pedal of the app moves.
    public var pedalInput = 0

    /// V31: what aux switch `number` (from 0) does. A switch that the backup does not have does nothing.
    public func auxFunction(_ number: Int) -> AuxFunction {
        auxSwitches.first { $0.number == number }?.function ?? .nothing
    }

    /// The switch presets with skipped content, whose bands show the mark.
    public var skippedPresets: Set<PresetAddress> { Set(notes.compactMap(\.address)) }

    public var counts: MessageCounts {
        var counts = MessageCounts(total: 0, production: 0, switchMessages: 0, expression: 0)
        for bank in banks {
            let switches = bank.presets.reduce(0) { $0 + $1.messages.count }
            let expressions = bank.expressions.reduce(0) { $0 + $1.messages.count }
            counts.total += switches + expressions
            counts.switchMessages += switches
            counts.expression += expressions
            if productionBanks.contains(bank.number) { counts.production += switches + expressions }
        }
        return counts
    }
}

/// V31: one switch of the resistor ladder on Omniport 1.
public struct AuxSwitch: Sendable, Equatable {
    /// The switch number, from 0. The editor shows it from 1.
    public let number: Int
    /// The reading of the calibration menu that tells the switches apart on the hardware.
    public let triggerValue: Int
    public let function: AuxFunction

    public init(number: Int, triggerValue: Int, function: AuxFunction) {
        self.number = number
        self.triggerValue = triggerValue
        self.function = function
    }
}

/// V31: what an aux switch does.
public enum AuxFunction: Sendable, Equatable {
    /// Do Nothing, or a function that the app does not run.
    case nothing
    /// A bank or page step. A Bank Jump is `select`: page 1 of its bank.
    case navigate(NavigationStep)
    /// Presses a preset (0 to 23) of the shown bank, like its footswitch.
    case preset(Int)
}

public struct MessageCounts: Sendable, Equatable {
    public var total: Int
    public var production: Int
    public var switchMessages: Int
    public var expression: Int
}

public struct Bank: Sendable {
    public let number: Int
    public let name: String
    /// 0 means no limit (four pages); 1 to 3 limit paging. Other values load as 0, with a note.
    public let pageLimit: Int
    /// Switch presets A to X.
    public let presets: [Preset]
    /// Expression presets for inputs 1 to 4.
    public let expressions: [Preset]
    /// The bank description of the editor.
    public var description = ""
    /// False draws the bank's presets white on black.
    public var colorEnabled = true
    /// V21: the Engage Preset messages that run when the shown bank changes to this bank, in slot order.
    public var enterMessages: [BankMessage] = []
    /// V27: the palette colors of the bank name on screen 2.
    public var nameColors = NameColors()
}

/// V27: the palette indexes (0 to 127) of a bank name. Without them in the backup, black on white.
public struct NameColors: Sendable, Equatable {
    public var text = 0
    public var background = 7

    public init(text: Int = 0, background: Int = 7) {
        self.text = text
        self.background = background
    }
}

/// V21: a bank message that the app runs: an Engage Preset On Enter Bank.
public struct BankMessage: Sendable, Equatable {
    public let slot: Int
    /// On Enter Bank (Execute Once Only): it runs once after each power-on (V22).
    public let once: Bool
    public let target: PresetAddress
    /// The action of the target preset, 0 (No Action) to 9.
    public let action: Int
    /// JSON Pointer of the source message in the backup.
    public let pointer: String

    public init(slot: Int, once: Bool, target: PresetAddress, action: Int, pointer: String) {
        self.slot = slot
        self.once = once
        self.target = target
        self.action = action
        self.pointer = pointer
    }
}

public struct Preset: Sendable {
    public let shortName: String
    public let toggleName: String
    public let toMsgScroll: Bool
    /// Only the non-empty slots (`t != 0`), in slot order.
    public let messages: [Message]
    /// The name the center band shows after a press. Can be empty.
    public var longName = ""
    /// The palette colors at Position 1.
    public var colors = PresetColors()
    /// The palette colors at Position 2.
    public var toggleColors = PresetColors()
    /// V30: Toggle Mode. The preset changes position at the end of each press.
    public var toggleMode = false
}

/// The palette indexes (0 to 127) of one preset position: the strip on the screen edge, the name and its background.
public struct PresetColors: Sendable, Equatable {
    public var strip = 0
    public var text = 7
    public var background = 0

    public init(strip: Int = 0, text: Int = 7, background: Int = 0) {
        self.strip = strip
        self.text = text
        self.background = background
    }
}

public struct Message: Sendable, Equatable {
    public let slot: Int
    /// Switch action 0 (No Action) to 9; 0 for expression messages.
    public let action: Int
    public let gate: Gate
    public let command: Command
    /// JSON Pointer of the source message in the backup.
    public let pointer: String
}

/// The switch action numbers of `Message.action` (spec 6.2). Expression messages use 0 too, as Expression.
public enum SwitchAction {
    public static let press = 1
    public static let release = 2
    public static let longPress = 3
    public static let longPressRelease = 4
    public static let doubleTap = 5
    public static let doubleTapRelease = 6
    public static let longDoubleTap = 7
    public static let longDoubleTapRelease = 8
    public static let releaseAll = 9
    /// V20: no press runs a No Action message. Only an Engage with this target action runs it.
    public static let noAction = 0
    /// Every action of a press.
    public static let all = 1...9
    /// The actions that a switch message can hold and an Engage can target: No Action and the press actions.
    public static let targets = 0...9
    /// The actions of a second tap: Double Tap to Long Double Tap Release.
    public static let secondTap = 5...8
}

/// The `tg` position filter of a message.
public enum Gate: Sendable, Equatable {
    case position1, position2, both
}

/// A note about the import: content the app skips or replaces (V18, V19), or a remark that changes no output.
public struct ImportNote: Sendable, Equatable {
    /// The kinds in the order of the summary: skipped or replaced content first, then remarks.
    public enum Kind: Sendable, Equatable, CaseIterable {
        /// A message the app does not run.
        case skippedMessage
        /// Toggle groups do not run, and neither does Toggle Mode of an expression preset.
        case toggleMode, toggleGroup
        case bankMessage
        case bankClear
        /// A controller setting that the app ignores, or replaces with the nearest supported value.
        case setting
        /// A color outside 0 to 127, shown as the nearest color (V06).
        case color
        /// Remarks that change no output.
        case unusedValue, engageCycle, startBank, unnamedColor, colorsOff

        /// True for content that the app skips or replaces.
        public var isSkipped: Bool {
            switch self {
            case .skippedMessage, .toggleMode, .toggleGroup, .bankMessage, .bankClear, .setting, .color: true
            case .unusedValue, .engageCycle, .startBank, .unnamedColor, .colorsOff: false
            }
        }
    }

    public let pointer: String
    /// One or two plain sentences.
    public let text: String
    public let kind: Kind
    /// The switch preset whose band shows the skipped mark. Only skipped messages and toggle groups have one.
    public let address: PresetAddress?
    /// The `t` of a skipped message or bank message, for the summary.
    public let messageType: Int?

    public var isSkipped: Bool { kind.isSkipped }

    public init(pointer: String, text: String, kind: Kind, address: PresetAddress? = nil, messageType: Int? = nil) {
        self.pointer = pointer
        self.text = text
        self.kind = kind
        self.address = address
        self.messageType = messageType
    }
}

/// One reason a backup does not load.
public struct ImportProblem: Error, Sendable, Equatable {
    public let pointer: String
    public let reason: String
}

/// A backup that does not load, with every reason found.
public struct ImportError: Error, Sendable {
    public let problems: [ImportProblem]
}

// MARK: - Raw JSON shape (spec section 4.1). Unknown keys stay only in `Backup.original`.

/// The keys that say what kind of file a backup is. They decode before the rest, so a file of another kind
/// gets one problem and not a decoding error from deep inside its body.
struct ImportHeader: Decodable {
    let schemaVersion: Int
    let dumpType: String
    let deviceModel: Int
}

/// The whole file. `ImportHeader` checks the header keys before this decodes.
struct RawFile: Decodable {
    let data: RawData
}

struct RawData: Decodable {
    let bankArray: [RawBank]
    let settings: Wrapped<RawSettings>

    enum CodingKeys: String, CodingKey {
        case bankArray
        case settings = "controller_settings"
    }
}

/// The `{"type": ..., "data": ...}` envelope used throughout the settings. The importer checks `type`.
struct Wrapped<Value: Decodable>: Decodable {
    let type: String
    let data: Value
}

struct RawBank: Decodable {
    let bankNumber: Int
    let bankName: String
    let bankDescription: String
    let isColorEnabled: Bool
    let bankClearToggle: Bool
    let pageLimit: Int
    /// V27: the bank name colors. Older backups may not have them.
    let backgroundColor: Int?
    let textColor: Int?
    let bankMsgArray: [RawMessage]
    let presetArray: [RawPreset]
    let expPresetArray: [RawPreset]
}

struct RawPreset: Decodable {
    let presetNum: Int
    let bankNum: Int
    let isExp: Bool
    let shortName: String
    let toggleName: String
    let longName: String
    let ledColor: Int
    let ledToggleColor: Int
    let nameColor: Int
    let nameToggleColor: Int
    let backgroundColor: Int
    let toggleBackgroundColor: Int
    let toToggle: Bool
    let toMsgScroll: Bool
    let toggleGroup: Int
    let msgArray: [RawMessage]
}

struct RawMessage: Decodable {
    let data: [Int]
    let m: Int
    let c: Int
    let t: Int
    let a: Int
    let tg: Int
}

struct RawSettings: Decodable {
    let general: Wrapped<RawGeneral>
    let midiChannels: Wrapped<[Wrapped<RawChannel>]>
    let midiEvents: Wrapped<[Wrapped<RawEvent>]>
    /// The editor's Bank Arrangement. The app reads it only for a note (V01), so another shape is no load error.
    let bankArrangement: Lenient<Wrapped<[Wrapped<RawArrangement>]>>?
    /// V31, V32: the Omniport types and the aux switches. A backup without them, or with another shape, still loads.
    let omniports: Lenient<Wrapped<[Wrapped<RawOmniport>]>>?
    let ladder: Lenient<Wrapped<[Wrapped<RawLadderSwitch>]>>?

    enum CodingKeys: String, CodingKey {
        case general = "controller_settings"
        case midiChannels = "midi_channels"
        case midiEvents = "midi_events"
        case bankArrangement = "bank_arrangement"
        case omniports
        case ladder = "resistor_ladder_aux"
    }
}

/// One Omniport: what is connected, and the functions of a TRS aux switch.
struct RawOmniport: Decodable {
    let portNum: Int
    let type: Int
    let fixedSwTip: Int
    let fixedSwRing: Int
    let fixedSwTipRing: Int
}

/// One switch of the resistor ladder. `f2` is the bank of a Bank Jump.
struct RawLadderSwitch: Decodable {
    let switchNumber: Int
    let triggerValue: Int
    let f1: Int
    let f2: Int
}

/// One place of the Bank Arrangement: the bank at that place.
struct RawArrangement: Decodable {
    let bankNum: Int
}

/// A value that decodes to nil when its JSON has another shape.
struct Lenient<Value: Decodable>: Decodable {
    let value: Value?

    init(from decoder: Decoder) throws {
        value = try? Value(from: decoder)
    }
}

struct RawGeneral: Decodable {
    let savePresetToggle: Bool
    let longPressTime: Int
    let midiSendDelay: Int
    let bankChangeDelayTime: Int
    let midiClockOutputPorts: Int
    let loadLastBankOnStartup: Bool
    let numMidiCable: Int
    let brightnessValue: Int
    let showPresetLabels: Bool
}

struct RawChannel: Decodable {
    let channel: Int
    let sendToPort: Int
    let remap: Int
    let isMidiChannelOffset: Bool
    let engageEnabled: Bool
    let bypassEnabled: Bool
    let dataAttributes: [[Int]]
}

/// A MIDI event converter. A non-zero source or target type enables it.
struct RawEvent: Decodable {
    let typeFrom: Int
    let typeTo: Int
}
