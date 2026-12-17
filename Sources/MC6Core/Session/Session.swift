import Foundation
import Observation

/// One line of the session log.
public struct LogEntry: Sendable, Equatable {
    public enum Event: Sendable, Equatable {
        /// MIDI output of a message. `live` is false in Dry Run, where the bytes go only to the log.
        case output(bytes: [UInt8], ports: Ports, pointer: String, live: Bool)
        /// A MIDI Clock Tap (U10).
        case tap
        /// The engine stopped and the session disarmed.
        case fault(EngineFault)
    }

    /// Scheduler time.
    public let time: Duration
    public let event: Event

    /// The scheduler time in milliseconds.
    public var milliseconds: Double { time / .milliseconds(1) }

    public init(time: Duration, event: Event) {
        self.time = time
        self.event = event
    }
}

/// The app's model: the imported backup, its engine and gesture recognizer, the armed state and the log.
///
/// U12 and spec 11: a session starts in Dry Run and sends nothing to the ports on import, startup or reset.
/// V22: import, reset and arm are a power-on of the MC6. Each runs the start bank's On Enter Bank messages, in Dry Run
/// for import and reset, live for arm. Re-import, reset, arm, disarm and an engine fault drop all pending work (an
/// engine generation bump). All of them except arm also disarm.
@MainActor @Observable
public final class Session {
    public enum Mode: Sendable, Equatable {
        /// Outputs go to the log only.
        case dryRun
        /// Outputs go to the MIDI ports and the log.
        case live
        /// Disarmed by a fault. Bytes sent before it cannot be taken back, so the host may be in a partial state.
        case error(EngineFault)
    }

    /// The default of `logLimit`.
    public static let defaultLogLimit = 10_000

    /// The most log entries kept in memory, at least 1. Older entries drop first, also when the limit goes down.
    public var logLimit: Int {
        get { storedLogLimit }
        set {
            // Not a `didSet` that assigns again: in an `@Observable` class that recurses.
            storedLogLimit = max(newValue, 1)
            if log.count > storedLogLimit { dropOldest(log.count - storedLogLimit) }
        }
    }
    private var storedLogLimit = Session.defaultLogLimit
    /// The most outputs of the Sent group that `groupOutputs` returns: the strip shows the newest.
    public static let shownGroupOutputs = 200
    /// The gesture times (V08). Each new recognizer gets them, so they stay across imports.
    public var timing = GestureTiming() {
        didSet { recognizer?.timing = timing }
    }

    public private(set) var mode: Mode = .dryRun
    public private(set) var engine: Engine?
    /// The last backup that loaded: the backup of the engine. A failed import keeps it.
    public var backup: Backup? { engine?.backup }
    /// Why the last import failed; empty after a good import.
    public private(set) var importProblems: [ImportProblem] = []
    public private(set) var log: [LogEntry] = []
    /// The entries dropped from the front of the log so far. With the index, it gives a row id that never moves.
    public private(set) var droppedLogEntries = 0
    /// The outputs since launch, in Dry Run and Live (V13). It only goes up, so a view can flash on each output
    /// also when the log is full and its length stays the same.
    public private(set) var outputCount = 0
    /// When the Sent group started (V12): the last footswitch down or engage, or the first pedal move after one.
    public private(set) var groupTime: Duration = .zero
    /// The value of `outputCount` when the Sent group started.
    private var groupStart = 0
    /// The Sent group started with a pedal move, so more pedal moves add to it.
    private var pedalGroup = false
    /// The stored preset of the last footswitch press or engage, for the center band of screen 1. Import and Reset clear it.
    public private(set) var lastPressed: PresetAddress?
    /// The tap tempo of MIDI Clock Tap messages (V10). Import and Reset clear it.
    public var bpm: Int? { tempo.bpm }
    private var tempo = TapTempo()

    private let scheduler: any Scheduler
    private let output: ArmedSink
    private var recognizer: GestureRecognizer?

    /// Passes outputs to the real sink only while the session is live.
    private final class ArmedSink: MidiSink {
        let sink: any MidiSink
        var live = false

        init(_ sink: any MidiSink) { self.sink = sink }

        func send(_ bytes: [UInt8], to ports: Ports) throws {
            if live { try sink.send(bytes, to: ports) }
        }
    }

    public init(scheduler: any Scheduler, output: any MidiSink) {
        self.scheduler = scheduler
        self.output = ArmedSink(output)
    }

    /// Imports a backup. On success it replaces the engine; on failure it keeps the previous backup
    /// and lists the problems. Both disarm.
    public func load(_ data: Data) {
        let backup: Backup
        do {
            backup = try Importer.load(data)
        } catch {
            importFailed(error.problems)
            return
        }
        engine?.cancel()
        let engine = Engine(backup: backup, scheduler: scheduler, sink: output)
        engine.onOutput = { [weak self] bytes, ports, pointer in
            guard let self else { return }
            outputCount += 1
            append(.output(bytes: bytes, ports: ports, pointer: pointer, live: output.live))
        }
        engine.onClockTap = { [weak self] in
            guard let self else { return }
            tempo.tap(at: scheduler.now)
            append(.tap)
        }
        engine.onFault = { [weak self] fault in
            guard let self else { return }
            append(.fault(fault))
            stop(.error(fault))
        }
        engine.onStepEnter = { [weak self] in self?.startGroup(pedal: false) }
        engine.onTempoStep = { [weak self] step in self?.tempo.step(step) }
        self.engine = engine
        let recognizer = GestureRecognizer(engine: engine, scheduler: scheduler)
        recognizer.timing = timing
        self.recognizer = recognizer
        lastPressed = nil
        tempo = TapTempo()
        importProblems = []
        startGroup(pedal: false)
        stop(.dryRun)
        engine.powerOn()
    }

    /// Imports the backup file at `url`. A file that cannot be read is a failed import with one problem at the file,
    /// so the problems of an earlier import do not stay on screen.
    public func load(contentsOf url: URL) {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            importFailed([ImportProblem(pointer: "", reason: "Could not read \(url.lastPathComponent): \(error.localizedDescription)")])
            return
        }
        load(data)
    }

    /// Takes the problems of a failed import off the screen. The backup, the place and the mode stay.
    public func dismissImportProblems() {
        importProblems = []
    }

    private func importFailed(_ problems: [ImportProblem]) {
        importProblems = problems
        disarm()
    }

    /// Sends outputs to the MIDI ports from now on. Only the user arms, also after an error.
    /// V22: Arm is a power-on. It drops pending work, so the rest of a Dry Run sequence never reaches the ports, restores
    /// the start state (U12) and then runs the start bank's On Enter Bank messages, live.
    public func arm() {
        engine?.reset()
        lastPressed = nil
        tempo = TapTempo()
        startGroup(pedal: false)
        output.live = true
        mode = .live
        engine?.powerOn()
    }

    /// Back to Dry Run. Drops the queue, the running trigger and held gestures.
    public func disarm() {
        engine?.cancel()
        stop(.dryRun)
    }

    /// Restores the start state (U12) and disarms. Ableton is not reset (spec 5.4).
    /// V22: then it runs the start bank's On Enter Bank messages, in Dry Run.
    public func reset() {
        engine?.reset()
        lastPressed = nil
        tempo = TapTempo()
        startGroup(pedal: false)
        stop(.dryRun)
        engine?.powerOn()
    }

    public func down(_ button: Footswitch, source: InputSource) {
        startGroup(pedal: false)
        // The recognizer's address, not the shown page: a second tap fires on the preset of the first tap.
        if let address = recognizer?.down(button, source: source) { lastPressed = address }
    }

    public func up(_ button: Footswitch, source: InputSource) {
        recognizer?.up(button, source: source)
    }

    /// V31: aux switch `number` (from 0) went down. A preset function starts a gesture on that preset of the shown
    /// bank. A bank or page step runs at the down.
    public func auxDown(_ number: Int, source: InputSource) {
        guard let backup else { return }
        switch backup.auxFunction(number) {
        case .preset:
            startGroup(pedal: false)
            if let address = recognizer?.down(.aux(number), source: source) { lastPressed = address }
        case .navigate(let step): navigate(step)
        case .nothing: break
        }
    }

    public func auxUp(_ number: Int, source: InputSource) {
        recognizer?.up(.aux(number), source: source)
    }

    public func focusLost() {
        recognizer?.focusLost()
    }

    /// How long a button must be held for Long Press (U08, V08); nil before the first good import.
    public var longPress: Duration? { recognizer?.longPress }

    /// A bank or page step of the keys or the bank sidebar (V01 to V03, V05).
    public func navigate(_ step: NavigationStep) {
        engine?.navigate(step)
    }

    /// V04: runs a stored preset of the shown bank as a short tap.
    public func engage(preset: Int) {
        guard let engine else { return }
        startGroup(pedal: false)
        let address = PresetAddress(bank: engine.state.bank, preset: preset)
        if engine.engage(preset: preset) { lastPressed = address }
    }

    /// Moves expression input `input` (0 to 3) to `value` (0 to 127).
    public func moveExpression(input: Int, to value: Int) {
        if !pedalGroup { startGroup(pedal: true) }
        engine?.moveExpression(input: input, to: value)
    }

    /// The size of the Sent group, also outputs that the log or the strip no longer has (V12).
    public var groupCount: Int { outputCount - groupStart }

    /// The newest outputs of the Sent group, up to `shownGroupOutputs`, oldest first (V12).
    /// A group longer than the log has only the outputs that the log keeps.
    public var groupOutputs: [LogEntry] {
        var left = min(groupCount, Self.shownGroupOutputs)
        var outputs: [LogEntry] = []
        for entry in log.reversed() {
            guard left > 0 else { break }
            guard case .output = entry.event else { continue }
            outputs.append(entry)
            left -= 1
        }
        return outputs.reversed()
    }

    private func startGroup(pedal: Bool) {
        groupStart = outputCount
        groupTime = scheduler.now
        pedalGroup = pedal
    }

    /// The log as JSON lines, one object per entry, with the time in milliseconds.
    public func exportLog() -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        var data = Data()
        for entry in log {
            // Encoding a struct of strings, numbers and arrays cannot fail.
            data += try! encoder.encode(Line(entry))
            data += Data("\n".utf8)
        }
        return data
    }

    private func stop(_ mode: Mode) {
        output.live = false
        self.mode = mode
    }

    /// A stable id of the log entry at `index`, for the rows of the Log window.
    public func logID(at index: Int) -> Int { droppedLogEntries + index }

    private func dropOldest(_ count: Int) {
        log.removeFirst(count)
        droppedLogEntries += count
    }

    private func append(_ event: LogEntry.Event) {
        // A full log drops its oldest tenth at once, so most appends move nothing.
        if log.count >= logLimit { dropOldest(log.count - logLimit + max(logLimit / 10, 1)) }
        log.append(LogEntry(time: scheduler.now, event: event))
    }
}

/// The JSON form of a log entry.
private struct Line: Encodable {
    let ms: Double
    let kind: String
    var bytes: [UInt8]?
    var ports: [Int]?
    var pointer: String?
    var live: Bool?
    var reason: String?

    init(_ entry: LogEntry) {
        ms = entry.milliseconds
        switch entry.event {
        case .output(let bytes, let ports, let pointer, let live):
            kind = "output"
            self.bytes = bytes
            self.ports = ports.numbers
            self.pointer = pointer
            self.live = live
        case .tap:
            kind = "tap"
        case .fault(let fault):
            kind = "fault"
            pointer = fault.pointer
            reason = fault.reason
        }
    }
}
