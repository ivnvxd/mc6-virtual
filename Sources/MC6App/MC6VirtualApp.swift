import AppKit
import MC6Core
import MC6MIDI
import Observation
import SwiftUI
import UniformTypeIdentifiers

struct MC6VirtualApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    private let model = AppModel()

    var body: some Scene {
        Window("MC6 Virtual", id: "main") {
            MainWindow(model: model)
        }
        .windowResizability(.contentSize)
        // A file from Finder or the Dock goes to `AppDelegate.application(_:open:)`. Without this line SwiftUI
        // also makes a new main window for the event and closes the old one, and that close quits the app.
        .handlesExternalEvents(matching: [])
        .commands { AppCommands(model: model) }
        Window("Log", id: "log") {
            LogView(model: model)
        }
        .keyboardShortcut("l", modifiers: [.command, .option])
        // Or a file from Finder would open the Log window.
        .handlesExternalEvents(matching: [])
        Settings {
            SettingsView(preferences: model.preferences, model: model)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// The app's model, which `AppModel.init` sets, so files from Finder and the Dock reach it.
    @MainActor static weak var model: AppModel?

    /// Quit with the window, so no hidden instance keeps the virtual ports.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    /// A backup opened from Finder or dropped on the Dock icon opens like Open: it replaces the backup, in Dry Run (V09).
    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.first(where: { $0.pathExtension.lowercased() == "json" }) else { return }
        Self.model?.open(url)
    }
}

/// The app state around the session: the virtual ports, the held buttons for the hold ring, the pedal value,
/// the settings and the open file.
@MainActor @Observable
final class AppModel {
    let session: Session
    let preferences: Preferences
    /// The file of the loaded backup, for Reload.
    private(set) var backupURL: URL?
    /// The name of the file that did not load, for the banner. The title still shows the loaded file.
    private(set) var failedFile: String?
    /// Why the virtual ports could not be created. Arm stays off.
    let portError: String?
    /// The buttons held now, with the source that holds each. Only that source ends the hold.
    private(set) var held: [Footswitch: InputSource] = [:]
    /// The aux places held now (V33), with the switch number that each pressed and its source.
    private(set) var heldAux: [Int: (number: Int, source: InputSource)] = [:]
    /// The pedal, 0 to 127. It moves the expression input of the backup (V32). The session does not store the value.
    var expression = 0 {
        didSet {
            if expression != oldValue { session.moveExpression(input: session.backup?.pedalInput ?? 0, to: expression) }
        }
    }
    /// A log file that could not be written. A backup that could not be read is in `session.importProblems`.
    var fileError: String?
    /// The Reset confirmation is showing.
    var confirmReset = false
    /// The function that Settings records a key for. `KeyInput` gives it the next key down (V15).
    var recording: KeyFunction? {
        didSet { recordingNote = nil }
    }
    /// Why the last key did not record, for example a key with Option.
    var recordingNote: String?
    /// The activity light is bright: for 120 ms after each output (V13).
    private(set) var activityFlash = false
    @ObservationIgnored private var flashEnd: Task<Void, Never>?
    /// The held pedal key and when it went down (V16).
    @ObservationIgnored private var sweep: (up: Bool, fine: Bool, start: Int, began: ContinuousClock.Instant)?
    @ObservationIgnored private var sweepTimer: Timer?
    /// The pointer is over the pedal, so a scroll moves it (V17).
    @ObservationIgnored var pedalHovered = false
    @ObservationIgnored private var scrollSteps = ScrollSteps()
    @ObservationIgnored private var keys: KeyInput?
    /// The main window. Keys work only while it is key, and closing it quits the app.
    @ObservationIgnored private(set) weak var mainWindow: NSWindow?
    @ObservationIgnored private var closeObserver: (any NSObjectProtocol)?

    init() {
        preferences = Preferences()
        defer { AppDelegate.model = self }
        let output: any MidiSink
        do {
            output = try VirtualPorts(names: preferences.portNames)
            portError = nil
        } catch {
            output = NoPorts(error: error)
            portError = "\(error)"
        }
        session = Session(scheduler: DispatchScheduler(), output: output)
        keys = KeyInput(model: self)
        applyPreferences()
        preferences.onChange = { [weak self] in self?.applyPreferences() }
        // V09, V11: open the last backup in Dry Run, or Live when Settings says so and the ports work.
        if preferences.openLastAtLaunch, let path = preferences.recent.paths.first {
            open(URL(fileURLWithPath: path))
            if preferences.startLive, portError == nil, session.importProblems.isEmpty { session.arm() }
        }
    }

    /// Takes the main window once SwiftUI has made it.
    func attach(_ window: NSWindow) {
        guard mainWindow !== window else { return }
        mainWindow = window
        // The ports must not stay taken by a hidden app, also while the Log window is open.
        closeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: window, queue: .main
        ) { _ in
            MainActor.assumeIsolated { NSApp.terminate(nil) }
        }
        applyPreferences()
    }

    private func applyPreferences() {
        session.timing = preferences.timing
        session.logLimit = preferences.logLimit
        mainWindow?.level = preferences.keepOnTop ? .floating : .normal
    }

    /// Opens a backup file. A backup that loads goes to the top of the recent files.
    /// A file that fails stays where it is in the list, so a missing drive can come back.
    func open(_ url: URL) {
        session.load(contentsOf: url)
        fileError = nil
        failedFile = session.importProblems.isEmpty ? nil : url.lastPathComponent
        guard session.importProblems.isEmpty else { return }
        backupURL = url
        preferences.recent.opened(url.path)
    }

    /// Lights the activity light for 120 ms. A new output during the flash starts the 120 ms again.
    func flashActivity() {
        activityFlash = true
        flashEnd?.cancel()
        flashEnd = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            self?.activityFlash = false
        }
    }

    /// Reads the open backup file again (V09: in Dry Run).
    func reload() {
        if let backupURL { open(backupURL) }
    }

    /// V16: a pedal key down moves one step at once, then a 60 Hz timer sweeps while the key is held.
    /// A sweep that runs stops first, so the other pedal key starts its own sweep from the current value.
    func startPedal(up: Bool, fine: Bool) {
        stopPedal()
        sweep = (up, fine, expression, .now)
        applySweep()
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.applySweep() }
        }
        // The common modes keep the timer running while a menu is open or the mouse drags.
        RunLoop.main.add(timer, forMode: .common)
        sweepTimer = timer
    }

    /// Ends the sweep. With `up`, only a sweep in that direction ends: the up of the other pedal key does nothing.
    func stopPedal(up: Bool? = nil) {
        guard let sweep, up == nil || up == sweep.up else { return }
        sweepTimer?.invalidate()
        sweepTimer = nil
        self.sweep = nil
    }

    /// Sets the pedal from the mouse: a drag ends a sweep that runs (V16).
    func setPedal(_ value: Int) {
        stopPedal()
        expression = value
    }

    /// V17: a scroll over the pedal. It ends a sweep that runs (V16).
    func scrollPedal(deltaY: Double, precise: Bool, inverted: Bool) {
        stopPedal()
        let steps = scrollSteps.add(deltaY: deltaY, precise: precise, inverted: inverted, arrowStep: preferences.pedalStep)
        expression = min(127, max(0, expression + steps))
    }

    private func applySweep() {
        guard let sweep else { return }
        expression = PedalRamp.value(
            start: sweep.start, up: sweep.up, step: sweep.fine ? preferences.pedalFineStep : preferences.pedalStep,
            elapsed: .now - sweep.began, sweep: .milliseconds(preferences.sweepMs), fine: sweep.fine)
    }

    func down(_ button: Footswitch, source: InputSource) {
        guard held[button] == nil else { return }
        held[button] = source
        session.down(button, source: source)
    }

    func up(_ button: Footswitch, source: InputSource) {
        guard held[button] == source else { return }
        held[button] = nil
        session.up(button, source: source)
    }

    /// V33: the aux switch at `place` of the L-Aux 7 went down. Settings says which switch number sits there.
    func auxDown(_ place: Int, source: InputSource) {
        guard heldAux[place] == nil, preferences.auxOrder.indices.contains(place) else { return }
        let number = preferences.auxOrder[place]
        heldAux[place] = (number, source)
        session.auxDown(number, source: source)
    }

    func auxUp(_ place: Int, source: InputSource) {
        guard let held = heldAux[place], held.source == source else { return }
        heldAux[place] = nil
        session.auxUp(held.number, source: source)
    }

    func focusLost() {
        stopPedal()
        held = [:]
        heldAux = [:]
        session.focusLost()
    }

    func openPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        // A file that cannot be read is a failed import: the session lists it as the one problem.
        open(url)
    }

    func exportLog() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "jsonl") ?? .json]
        panel.nameFieldStringValue = "MC6 Virtual log.jsonl"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try session.exportLog().write(to: url)
            fileError = nil
        } catch {
            fileError = "Could not write \(url.lastPathComponent): \(error.localizedDescription)"
        }
    }
}

/// Stands in for the virtual ports when they could not be created: every send fails.
private final class NoPorts: MidiSink {
    let error: any Error

    init(error: any Error) { self.error = error }

    func send(_ bytes: [UInt8], to ports: Ports) throws { throw error }
}
