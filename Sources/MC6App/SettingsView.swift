import MC6Core
import SwiftUI

/// The Settings window: the General and Keys tabs. Every change applies at once, except the port names.
struct SettingsView: View {
    @Bindable var preferences: Preferences
    /// For the key recorder and the loaded backup.
    let model: AppModel

    /// The loaded backup, for the "from backup" values. Read here, so a backup loaded later shows too.
    private var backup: Backup? { model.session.backup }

    private static let logChoices = [1_000, 5_000, 10_000, 50_000, 100_000]

    var body: some View {
        TabView {
            general.tabItem { Label("General", systemImage: "gearshape") }
            keys.tabItem { Label("Keys", systemImage: "keyboard") }
        }
        // A recording ends with the window, so a later key down in the main window plays as usual.
        .onDisappear { model.recording = nil }
    }

    private var general: some View {
        Form {
            Section("Timing") {
                Picker("Long press", selection: $preferences.customLongPress) {
                    Text(verbatim: "From backup\(backup.map { " (\(100 + 50 * $0.longPressTime) ms)" } ?? "")").tag(false)
                    Text("Custom").tag(true)
                }
                if preferences.customLongPress {
                    milliseconds("Custom long press", $preferences.longPressMs, Preferences.longPressRange, step: 50)
                }
                milliseconds("Double tap window", $preferences.doubleTapMs, Preferences.doubleTapRange, step: 10)
            }
            Section("Pedal") {
                Stepper(value: $preferences.pedalStep, in: Preferences.pedalStepRange) {
                    Text(verbatim: "Arrow step: \(preferences.pedalStep)")
                }
                Stepper(value: $preferences.pedalFineStep, in: Preferences.pedalFineStepRange) {
                    Text(verbatim: "Fine step with Option: \(preferences.pedalFineStep)")
                }
                milliseconds("Hold sweep time, 0 to 127", $preferences.sweepMs, Preferences.sweepRange, step: 100)
            }
            Section("Display") {
                Picker("Screen brightness", selection: $preferences.customBrightness) {
                    Text(verbatim: "From backup\(backup.map { " (\(30 + 10 * $0.brightnessValue)%)" } ?? "")").tag(false)
                    Text("Custom").tag(true)
                }
                if preferences.customBrightness {
                    LabeledContent {
                        Slider(value: double($preferences.brightnessPercent), in: 30...100, step: 10)
                    } label: {
                        Text(verbatim: "Custom brightness: \(preferences.brightnessPercent)%")
                    }
                }
                Picker("Switch letters on screens", selection: $preferences.letters) {
                    Text(verbatim: "From backup\(backup.map { $0.showPresetLabels ? " (on)" : " (off)" } ?? "")")
                        .tag(LetterChoice.fromBackup)
                    Text("On").tag(LetterChoice.on)
                    Text("Off").tag(LetterChoice.off)
                }
            }
            Section {
                Toggle("Show the L-Aux 7 aux switches", isOn: $preferences.showAux)
                // V33: which switch of the resistor ladder sits at each place.
                ForEach(AuxUnit.placeNames.indices, id: \.self) { place in
                    Picker(AuxUnit.placeNames[place], selection: auxNumber(at: place)) {
                        ForEach(auxChoices, id: \.self) { Text(verbatim: auxTitle($0)).tag($0) }
                    }
                }
                Button("Restore the Default Order") { preferences.auxOrder = Preferences.defaultAuxOrder }
                    .disabled(preferences.auxOrder == Preferences.defaultAuxOrder)
            } header: {
                Text("Aux switches")
            } footer: {
                Text("The backup gives each aux switch a trigger value and a function, but not its place on the unit. Choose the switch that sits at each place. A switch that you move changes places with the switch that was there.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Log") {
                Picker("Keep entries", selection: $preferences.logLimit) {
                    ForEach(Self.logChoices, id: \.self) { Text(verbatim: $0.formatted()).tag($0) }
                }
            }
            Section {
                TextField("Port 1", text: portName(0))
                TextField("Port 2", text: portName(1))
            } header: {
                Text("MIDI ports")
            } footer: {
                Text("Applied at the next launch. The ports keep their unique IDs.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Startup and window") {
                Toggle("Open the last backup at launch", isOn: $preferences.openLastAtLaunch)
                Toggle("Start Live at launch", isOn: $preferences.startLive)
                    .disabled(!preferences.openLastAtLaunch)
                Toggle("Keep the window on top", isOn: $preferences.keepOnTop)
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
    }

    /// V15: one row per function, with its key, Record and Clear.
    private var keys: some View {
        Form {
            Section {
                ForEach(KeyFunction.allCases, id: \.self) { function in
                    keyRow(function)
                }
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    if let note = model.recordingNote {
                        Text(verbatim: note).foregroundStyle(.red)
                    }
                    Text("Click Record, then press a key. Escape cancels. A key that another function has moves here.")
                        .foregroundStyle(.secondary)
                    Button("Restore Defaults") {
                        model.recording = nil
                        preferences.keys = .defaults
                    }
                    .disabled(preferences.keys == .defaults)
                }
                .font(.caption)
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func keyRow(_ function: KeyFunction) -> some View {
        let isRecording = model.recording == function
        let code = preferences.keys.codes[function]
        return LabeledContent {
            HStack(spacing: 8) {
                Text(verbatim: isRecording ? "Press a key…" : code.map(KeyBindings.label) ?? "None")
                    .foregroundStyle(isRecording ? Color.accentColor : code == nil ? Color.secondary : Color.primary)
                    .frame(width: 96, alignment: .trailing)
                Button(isRecording ? "Cancel" : "Record") {
                    model.recording = isRecording ? nil : function
                }
                Button("Clear") { preferences.keys.clear(function) }
                    .disabled(code == nil)
            }
        } label: {
            Text(verbatim: Self.title(function))
        }
    }

    private static func title(_ function: KeyFunction) -> String {
        switch function {
        case .switchA: "Switch A"
        case .switchB: "Switch B"
        case .switchC: "Switch C"
        case .switchD: "Switch D"
        case .switchE: "Switch E"
        case .switchF: "Switch F"
        case .bankDown: "Bank Down"
        case .bankUp: "Bank Up"
        case .pageDown: "Page Down"
        case .pageUp: "Page Up"
        case .engageI: "Preset I"
        case .engageJ: "Preset J"
        case .engageK: "Preset K"
        case .pedalUp: "Pedal Up"
        case .pedalDown: "Pedal Down"
        case .aux1, .aux2, .aux3, .aux4, .aux5, .aux6, .aux7:
            "Aux " + AuxUnit.placeNames[KeyFunction.auxPlaces.firstIndex(of: function)!].lowercased()
        }
    }

    private func auxNumber(at place: Int) -> Binding<Int> {
        Binding(get: { preferences.auxOrder[place] }, set: { preferences.setAux($0, at: place) })
    }

    /// The first seven switches, the switches of the places and each switch that has a function in the backup.
    private var auxChoices: [Int] {
        let used = model.session.backup?.auxSwitches.filter { $0.function != .nothing }.map(\.number) ?? []
        return Set(Preferences.defaultAuxOrder + preferences.auxOrder + used).filter(Preferences.auxNumbers.contains).sorted()
    }

    /// "Switch 3, trigger 23: Preset P", or only the number without an aux switch in the backup.
    private func auxTitle(_ number: Int) -> String {
        guard let aux = model.session.backup?.auxSwitches.first(where: { $0.number == number }) else {
            return "Switch \(number + 1)"
        }
        return "Switch \(number + 1), trigger \(aux.triggerValue): \(AuxDisplay.text(aux.function))"
    }

    private func milliseconds(_ title: String, _ value: Binding<Int>, _ range: ClosedRange<Int>, step: Int) -> some View {
        LabeledContent {
            Slider(value: double(value), in: Double(range.lowerBound)...Double(range.upperBound), step: Double(step))
        } label: {
            Text(verbatim: "\(title): \(value.wrappedValue) ms")
        }
    }

    private func double(_ value: Binding<Int>) -> Binding<Double> {
        Binding(get: { Double(value.wrappedValue) }, set: { value.wrappedValue = Int($0.rounded()) })
    }

    /// An empty name falls back to the default name at the next launch.
    private func portName(_ index: Int) -> Binding<String> {
        Binding(
            get: { preferences.portNames[index] },
            set: { preferences.portNames[index] = $0 })
    }
}
