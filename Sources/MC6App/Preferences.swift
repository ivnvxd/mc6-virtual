import Foundation
import MC6Core
import MC6MIDI
import Observation

/// Where the switch letters come from.
enum LetterChoice: String, CaseIterable {
    case fromBackup, on, off
}

/// The Settings window values and the recent files, stored in UserDefaults (V11).
/// Every change calls `onChange`, so the app applies it at once.
@MainActor @Observable
final class Preferences {
    static let longPressRange = 300...1500
    static let doubleTapRange = 150...600
    static let pedalStepRange = 1...32
    static let pedalFineStepRange = 1...8
    static let sweepRange = 300...3000
    static let brightnessRange = 30...100
    static let logLimitRange = 1_000...100_000
    static let zoomRange = 70...150
    static let zoomStep = 10
    static let sentHeightRange = 80...600

    /// False uses the backup's long-press time.
    var customLongPress: Bool { didSet { save(customLongPress, "customLongPress") } }
    var longPressMs: Int { didSet { save(longPressMs, "longPressMs") } }
    var doubleTapMs: Int { didSet { save(doubleTapMs, "doubleTapMs") } }
    var pedalStep: Int { didSet { save(pedalStep, "pedalStep") } }
    var pedalFineStep: Int { didSet { save(pedalFineStep, "pedalFineStep") } }
    /// A held pedal key sweeps from 0 to 127 in this time (V16).
    var sweepMs: Int { didSet { save(sweepMs, "sweepMs") } }
    /// False uses the backup's `brightnessValue`.
    var customBrightness: Bool { didSet { save(customBrightness, "customBrightness") } }
    var brightnessPercent: Int { didSet { save(brightnessPercent, "brightnessPercent") } }
    var letters: LetterChoice { didSet { save(letters.rawValue, "letters") } }
    var logLimit: Int { didSet { save(logLimit, "logLimit") } }
    /// Port 1 and port 2. They apply at the next launch.
    var portNames: [String] { didSet { save(portNames, "portNames") } }
    var openLastAtLaunch: Bool { didSet { save(openLastAtLaunch, "openLastAtLaunch") } }
    /// Arm after the last backup opens at launch (V09).
    var startLive: Bool { didSet { save(startLive, "startLive") } }
    var keepOnTop: Bool { didSet { save(keepOnTop, "keepOnTop") } }
    /// The L-Aux 7 aux switch unit shows around the panel.
    var showAux: Bool { didSet { save(showAux, "showAux") } }
    /// V33: the switch number (from 0) at each of the seven places of the L-Aux 7: the left side from top to
    /// bottom, then the front from left to right.
    var auxOrder: [Int] { didSet { save(auxOrder, "auxOrder") } }
    static let defaultAuxOrder = Array(0..<7)
    /// The switch numbers of a resistor ladder on the MC6 Pro.
    static let auxNumbers = 0..<16
    /// Only the panel and the banners show, while a backup is loaded.
    var compact: Bool { didSet { save(compact, "compact") } }
    /// The panel zoom in percent, 70 to 150 in steps of 10.
    var zoomPercent: Int { didSet { save(zoomPercent, "zoomPercent") } }
    /// The height of the Sent pane in points. The divider sets it. It is a window size, not a setting, so it skips `onChange`.
    var sentHeight: Int { didSet { defaults.set(sentHeight, forKey: "sentHeight") } }
    /// The pane shows the whole log, not only the last press. A view choice, so it skips `onChange` too.
    var paneHistory: Bool { didSet { defaults.set(paneHistory, forKey: "paneHistory") } }
    /// Which key does which function (V15).
    var keys: KeyBindings { didSet { save(keys.encoded(), "keyMap") } }
    var recent: RecentFiles { didSet { save(recent.paths, "recentFiles") } }

    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        func int(_ key: String, _ fallback: Int, _ range: ClosedRange<Int>) -> Int {
            let value = defaults.object(forKey: key) as? Int ?? fallback
            return min(max(value, range.lowerBound), range.upperBound)
        }
        func bool(_ key: String, _ fallback: Bool) -> Bool { defaults.object(forKey: key) as? Bool ?? fallback }
        customLongPress = bool("customLongPress", false)
        longPressMs = int("longPressMs", 700, Self.longPressRange)
        doubleTapMs = int("doubleTapMs", Int(GestureTiming.defaultDoubleTapWindow / .milliseconds(1)), Self.doubleTapRange)
        pedalStep = int("pedalStep", 8, Self.pedalStepRange)
        pedalFineStep = int("pedalFineStep", 1, Self.pedalFineStepRange)
        sweepMs = int("sweepMs", 1000, Self.sweepRange)
        customBrightness = bool("customBrightness", false)
        brightnessPercent = int("brightnessPercent", 100, Self.brightnessRange)
        letters = defaults.string(forKey: "letters").flatMap(LetterChoice.init) ?? .fromBackup
        logLimit = int("logLimit", Session.defaultLogLimit, Self.logLimitRange)
        // A name left empty in Settings falls back to its default.
        let names = defaults.stringArray(forKey: "portNames") ?? []
        portNames = names.count == 2
            ? zip(names, VirtualPorts.defaultNames).map { $0.trimmingCharacters(in: .whitespaces).isEmpty ? $1 : $0 }
            : VirtualPorts.defaultNames
        openLastAtLaunch = bool("openLastAtLaunch", true)
        startLive = bool("startLive", false)
        keepOnTop = bool("keepOnTop", false)
        showAux = bool("showAux", false)
        // A stored order must name seven different switches.
        let order = defaults.array(forKey: "auxOrder") as? [Int] ?? []
        auxOrder = order.count == Self.defaultAuxOrder.count && Set(order).count == order.count
            && order.allSatisfy(Self.auxNumbers.contains) ? order : Self.defaultAuxOrder
        compact = bool("compact", false)
        zoomPercent = int("zoomPercent", 100, Self.zoomRange)
        sentHeight = int("sentHeight", 200, Self.sentHeightRange)
        paneHistory = bool("paneHistory", false)
        var keys = defaults.data(forKey: "keyMap").flatMap(KeyBindings.decoded) ?? .defaults
        // V33: a key map that was saved before the aux places gets their default keys, once.
        if !bool("auxKeysAdded", false) {
            keys.addDefaults(of: KeyFunction.auxPlaces)
            defaults.set(true, forKey: "auxKeysAdded")
        }
        self.keys = keys
        recent = RecentFiles(paths: defaults.stringArray(forKey: "recentFiles") ?? [])
    }

    /// The gesture times for the session (V08).
    var timing: GestureTiming {
        GestureTiming(
            longPress: customLongPress ? .milliseconds(longPressMs) : nil,
            doubleTapWindow: .milliseconds(doubleTapMs))
    }

    /// The screen brightness, 0.3 to 1.
    func brightness(_ backup: Backup?) -> Double {
        let percent = customBrightness ? brightnessPercent : 30 + 10 * (backup?.brightnessValue ?? 7)
        return Double(percent) / 100
    }

    /// V33: puts switch `number` at `place`. The place that had this switch gets the switch that was here.
    func setAux(_ number: Int, at place: Int) {
        var order = auxOrder
        if let other = order.firstIndex(of: number) { order[other] = order[place] }
        order[place] = number
        auxOrder = order
    }

    /// Zooms in or out by one step, within the range.
    func zoom(by steps: Int) {
        zoomPercent = min(max(zoomPercent + steps * Self.zoomStep, Self.zoomRange.lowerBound), Self.zoomRange.upperBound)
    }

    func showLetters(_ backup: Backup?) -> Bool {
        switch letters {
        case .fromBackup: backup?.showPresetLabels ?? false
        case .on: true
        case .off: false
        }
    }

    /// Stores the one changed value and applies the settings.
    private func save(_ value: Any?, _ key: String) {
        defaults.set(value, forKey: key)
        onChange?()
    }
}
