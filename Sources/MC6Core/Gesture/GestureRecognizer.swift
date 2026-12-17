/// The input that pressed a footswitch. Only the source that started a gesture ends it.
public enum InputSource: Sendable {
    case mouse, keyboard
}

/// The gesture times of the Settings window (V08). A change applies from the next first down.
public struct GestureTiming: Equatable, Sendable {
    /// U08: the default wait for a second tap, on presets with double-tap messages.
    public static let defaultDoubleTapWindow = Duration.milliseconds(300)

    /// Replaces the backup's long-press time; nil uses the backup.
    public var longPress: Duration?
    /// How long a preset with double-tap messages waits for a second tap.
    public var doubleTapWindow: Duration

    public init(longPress: Duration? = nil, doubleTapWindow: Duration = Self.defaultDoubleTapWindow) {
        self.longPress = longPress
        self.doubleTapWindow = doubleTapWindow
    }
}

/// Turns footswitch downs and ups into switch actions (spec 6.2, U08) and sends them to the engine.
/// V31: an aux switch with a preset function has the same gestures on its preset of the shown bank.
///
/// The preset address is captured at the first down and kept until the gesture ends.
/// A generation bump of the engine forgets every gesture: a button held across it fires nothing more.
@MainActor
public final class GestureRecognizer {
    /// The last actions of each gesture (spec 6.2).
    private static let tapEnd = [SwitchAction.release, SwitchAction.releaseAll]
    private static let holdEnd = [SwitchAction.longPressRelease, SwitchAction.releaseAll]
    private static let doubleTapEnd = [SwitchAction.doubleTap, SwitchAction.doubleTapRelease, SwitchAction.releaseAll]
    private static let longDoubleTapEnd = [SwitchAction.longDoubleTapRelease, SwitchAction.releaseAll]

    /// U08: the editor's long-press time, `100 + 50 * longPressTime` ms.
    public let backupLongPress: Duration
    /// The times for the next gesture. A gesture keeps the times of its first down (V08).
    public var timing = GestureTiming()
    /// The long-press time of the next gesture.
    public var longPress: Duration { timing.longPress ?? backupLongPress }

    private enum Phase {
        /// First down, before Long Press.
        case pressed
        /// Long Press has fired.
        case held
        /// The first tap ended on a preset with double-tap messages.
        case waiting
        /// Second down, before Long Double Tap.
        case secondPressed
        /// Long Double Tap has fired.
        case secondHeld
    }

    private struct Gesture {
        let address: PresetAddress
        var source: InputSource
        /// The engine generation at the first down.
        let generation: Int
        var phase: Phase
        var timer: Wakeup?
        /// The times at the first down (V08).
        let timing: (longPress: Duration, doubleTapWindow: Duration)
        /// The queued Press of the first down, which focus loss before Long Press withdraws.
        let press: Int
    }

    private let engine: Engine
    private let scheduler: any Scheduler
    private var gestures: [SwitchInput: Gesture] = [:]

    public init(engine: Engine, scheduler: any Scheduler) {
        self.engine = engine
        self.scheduler = scheduler
        backupLongPress = .milliseconds(100 + 50 * engine.backup.longPressTime)
    }

    /// A footswitch went down. A down on a footswitch that is already down does nothing (key repeat, second source).
    /// Returns the stored preset that the down acts on: the preset of the first tap for a second tap, nil when ignored.
    @discardableResult
    public func down(_ button: Footswitch, source: InputSource) -> PresetAddress? {
        down(.panel(button), source: source)
    }

    /// A footswitch went up. An up from another source than the one that pressed it does nothing.
    public func up(_ button: Footswitch, source: InputSource) {
        up(.panel(button), source: source)
    }

    /// `down` for a footswitch or an aux switch. An aux switch without a preset function is ignored.
    @discardableResult
    public func down(_ button: SwitchInput, source: InputSource) -> PresetAddress? {
        forgetStale()
        if var gesture = gestures[button] {
            guard gesture.phase == .waiting else { return nil }
            stopTimer(of: button)
            gesture.phase = .secondPressed
            gesture.source = source
            gesture.timer = startTimer(button, after: gesture.timing.longPress)
            gestures[button] = gesture
            return gesture.address
        }
        // The address of the page shown at the down, before a deferred Release below can change the page.
        guard let address = address(of: button) else { return nil }
        // Another button ends a wait for a second tap as a single tap.
        for other in gestures.keys.sorted() where gestures[other]?.phase == .waiting {
            finish(other, Self.tapEnd)
        }
        let timer = startTimer(button, after: longPress)
        let generation = engine.generation
        let press = engine.enqueue(address, SwitchAction.press)
        gestures[button] = Gesture(
            address: address, source: source, generation: generation, phase: .pressed,
            timer: timer, timing: (longPress, timing.doubleTapWindow), press: press)
        return address
    }

    /// `up` for a footswitch or an aux switch.
    public func up(_ button: SwitchInput, source: InputSource) {
        forgetStale()
        guard var gesture = gestures[button], gesture.source == source else { return }
        switch gesture.phase {
        case .pressed:
            guard hasDoubleTap(gesture.address) else { return finish(button, Self.tapEnd) }
            stopTimer(of: button)
            gesture.phase = .waiting
            gesture.timer = startTimer(button, after: gesture.timing.doubleTapWindow)
            gestures[button] = gesture
        case .held: finish(button, Self.holdEnd)
        case .secondPressed: finish(button, Self.doubleTapEnd)
        case .secondHeld: finish(button, Self.longDoubleTapEnd)
        case .waiting: break
        }
    }

    /// The window lost focus. A held gesture past its long press releases; one before its long press ends silently.
    /// A wait for a second tap ends as a single tap. An action that already runs, such as a Press at a Delay, finishes:
    /// focus loss is not a generation bump (spec 5.4), and the cancel policy only stops unintended actions (spec 6.2).
    /// The Press of a gesture that ends silently and still waits in the queue is removed: it has sent nothing yet.
    public func focusLost() {
        forgetStale()
        for button in gestures.keys.sorted() {
            switch gestures[button]?.phase {
            case .held: finish(button, Self.holdEnd)
            case .secondHeld: finish(button, Self.longDoubleTapEnd)
            case .waiting: finish(button, Self.tapEnd)
            case .pressed:
                // V30: a Press that never ran pressed nothing, so the preset does not toggle.
                let withdrawn = gestures[button].map { engine.withdraw($0.press) } ?? false
                finish(button, [], toggles: !withdrawn)
            case .secondPressed:
                // The second down queued nothing. The first tap's Press stays: only the second tap is dropped.
                finish(button, [])
            case nil: break
            }
        }
    }

    private func timerFired(_ button: SwitchInput) {
        forgetStale()
        guard var gesture = gestures[button] else { return }
        gesture.timer = nil
        switch gesture.phase {
        case .pressed:
            gesture.phase = .held
            gestures[button] = gesture
            engine.enqueue(gesture.address, SwitchAction.longPress)
        case .secondPressed:
            gesture.phase = .secondHeld
            gestures[button] = gesture
            engine.enqueue(gesture.address, SwitchAction.longDoubleTap)
        case .waiting: finish(button, Self.tapEnd)
        case .held, .secondHeld: break
        }
    }

    /// Ends a gesture and sends its last actions. They stop at the first one that bumps the generation (a fault).
    /// V25: then the input ends, so a Bank Jump of the gesture runs. A gesture from an older generation ends nothing.
    /// V30: a Toggle Mode preset toggles, unless `toggles` is false.
    private func finish(_ button: SwitchInput, _ actions: [Int], toggles: Bool = true) {
        stopTimer(of: button)
        guard let gesture = gestures.removeValue(forKey: button) else { return }
        for action in actions where engine.generation == gesture.generation {
            engine.enqueue(gesture.address, action)
        }
        if engine.generation == gesture.generation { engine.endInput(toggling: toggles ? gesture.address : nil) }
    }

    /// Forgets every gesture that started before the last generation bump, without sending anything.
    private func forgetStale() {
        for (button, gesture) in gestures where gesture.generation != engine.generation {
            finish(button, [])
        }
    }

    /// The stored preset under a switch. V31: an aux switch presses its preset of the shown bank, also a preset
    /// on a page that the bank hides. Nil for an aux switch with another function.
    private func address(of button: SwitchInput) -> PresetAddress? {
        switch button {
        case .panel(let button): return engine.state.address(of: button)
        case .aux(let number):
            guard case .preset(let preset) = engine.backup.auxFunction(number) else { return nil }
            return PresetAddress(bank: engine.state.bank, preset: preset)
        }
    }

    private func startTimer(_ button: SwitchInput, after delay: Duration) -> Wakeup {
        scheduler.schedule(after: delay) { [weak self] in self?.timerFired(button) }
    }

    private func stopTimer(of button: SwitchInput) {
        if let timer = gestures[button]?.timer { scheduler.cancel(timer) }
        gestures[button]?.timer = nil
    }

    /// U08: only presets with Double Tap, Double Tap Release, Long Double Tap or Long Double Tap Release messages wait.
    private func hasDoubleTap(_ address: PresetAddress) -> Bool {
        let messages = engine.backup.banks[address.bank].presets[address.preset].messages
        return messages.contains { SwitchAction.secondTap.contains($0.action) }
    }
}
