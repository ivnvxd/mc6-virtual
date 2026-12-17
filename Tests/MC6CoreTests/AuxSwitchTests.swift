import Carbon.HIToolbox
import Foundation
import Testing
@testable import MC6Core

/// The aux switches of a resistor ladder on Omniport 1 (V31), the pedal input (V32) and the keys of the aux places
/// (V33). The values come from the L-Aux 7 backup of 2026-12-17, as the Morningstar editor shows them:
/// switch 1 Preset Q, 2 Preset R, 3 Preset P, 4 Preset M, 5 Bank Jump to bank 2, 6 Preset N, 7 Preset O.
/// HOME Q (L1 STOP): Press sends CC31 127 on channel 1, waits 10 ms and sends CC31 0. Long Press does the same
/// with CC34. HOME is limited to one page, so presets M to R are on a hidden page.
@MainActor @Suite(.needsSpec) struct AuxSwitchTests {
    static let ladder = "/data/controller_settings/data/resistor_ladder_aux/data"
    static let port1Type = "/data/controller_settings/data/omniports/data/0/data/type"
    static let q = 16

    /// The first fixture with a ladder on Omniport 1 and the given function values of its first switches.
    static func ladderBackup(_ functions: [(f1: Int, f2: Int)]) throws -> Backup {
        var edits: [Fixture.Edit] = [.set(port1Type, Importer.ladderOmniport)]
        for (index, function) in functions.enumerated() {
            edits += [.set("\(ladder)/\(index)/data/f1", function.f1), .set("\(ladder)/\(index)/data/f2", function.f2)]
        }
        return try Importer.load(try Fixture.mutated(edits))
    }

    static func ms(_ value: Int) -> Duration { .milliseconds(value) }

    // MARK: - Import

    @Test("V31: the L-Aux 7 backup has presets Q, R, P and M, a Bank Jump to bank 2 and presets N and O")
    func functions() throws {
        let switches = try Fixture.aux().auxSwitches
        #expect(switches.map(\.number) == Array(0..<16))
        #expect(switches.prefix(7).map(\.function) == [
            .preset(16), .preset(17), .preset(15), .preset(12), .navigate(.select(FixtureBank.tones)), .preset(13), .preset(14),
        ])
        #expect(switches.prefix(7).map(\.triggerValue) == [10, 17, 23, 28, 33, 37, 41])
        #expect(switches.dropFirst(7).allSatisfy { $0.function == .nothing })
    }

    @Test("V31: the L-Aux 7 backup loads with no skipped item; switches 4, 6 and 7 have an unused bank number")
    func notes() throws {
        let backup = try Fixture.aux()
        #expect(backup.notes.allSatisfy { !$0.isSkipped })
        let unused = backup.notes.filter { $0.pointer.hasPrefix(Self.ladder) }
        #expect(unused.map(\.pointer) == [3, 5, 6].map { "\(Self.ladder)/\($0)/data/f2" })
        #expect(unused.allSatisfy { $0.kind == .unusedValue })
        // Each one has its own line, also when two switches have the same text.
        #expect(ImportText.lines(unused, in: backup).map { $0.prefix(13) } == ["Aux switch 4:", "Aux switch 6:", "Aux switch 7:"])
    }

    @Test("V31: a backup whose Omniport 1 is no resistor ladder has no aux switches")
    func noLadder() throws {
        #expect(try Fixture.backup().auxSwitches.isEmpty)
        #expect(try Fixture.audited().auxSwitches.isEmpty)
        // Functions that stay in the file do nothing while the port has another type.
        let backup = try Importer.load(try Fixture.mutated([.set("\(Self.ladder)/0/data/f1", 32)]))
        #expect(backup.auxSwitches.isEmpty)
        #expect(backup.auxFunction(0) == .nothing)
    }

    @Test("V31: the bank and page functions of the editor: Bank Down, Bank Up, Toggle Page, Page Up, Page Down")
    func steps() throws {
        let backup = try Self.ladderBackup([(1, 0), (2, 0), (3, 0), (13, 0), (14, 0), (32, 0), (55, 0)])
        #expect(backup.auxSwitches.prefix(7).map(\.function) == [
            .navigate(.bankDown), .navigate(.bankUp), .navigate(.pageUp), .navigate(.pageUp), .navigate(.pageDown),
            .preset(0), .preset(23),
        ])
        #expect(backup.notes.filter { $0.pointer.hasPrefix(Self.ladder) }.isEmpty)
    }

    @Test("V31, V18: an aux function that the app does not run does nothing and gets a note")
    func skippedFunction() throws {
        let backup = try Self.ladderBackup([(4, 0), (99, 0)])
        #expect(backup.auxSwitches.prefix(2).map(\.function) == [.nothing, .nothing])
        let notes = backup.notes.filter { $0.pointer.hasPrefix(Self.ladder) }
        #expect(notes.map(\.pointer) == ["\(Self.ladder)/0/data/f1", "\(Self.ladder)/1/data/f1"])
        #expect(notes.allSatisfy { $0.kind == .setting })
        #expect(notes[0].text.contains("MIDI Clock Tap Tempo"))
        #expect(notes[1].text.contains("function 99"))
    }

    @Test("V31, V01: the bank of an aux Bank Jump is a production bank")
    func jumpBank() throws {
        #expect(try !Fixture.backup().productionBanks.contains(40))
        let backup = try Self.ladderBackup([(Importer.auxBankJump, 40)])
        #expect(backup.auxFunction(0) == .navigate(.select(40)))
        #expect(backup.productionBanks.contains(40))
    }

    @Test("V32: the pedal moves the first Omniport of type Expression: input 2 with the L-Aux 7, else input 1")
    func pedalInput() throws {
        let aux = try Fixture.aux()
        #expect(aux.pedalInput == 1)
        #expect(aux.banks[FixtureBank.home].expressions[0].messages.isEmpty)
        #expect(!aux.banks[FixtureBank.home].expressions[1].messages.isEmpty)
        #expect(try Fixture.backup().pedalInput == 0)
        #expect(try Fixture.audited().pedalInput == 0)
    }

    @Test("V32: screen 3 names the input of the pedal")
    func pedalOnScreen() throws {
        let backup = try Fixture.aux()
        let screens = ScreenDisplay.screens(
            RuntimeState(backup: backup), in: backup, lastPressed: nil, expression: 127, showLetters: false)
        #expect(screens[2].center.first == [.text("EXP 2: 100%")])
    }

    // MARK: - Gestures

    @Test("V31: a tap on aux switch 1 runs Press of HOME Q, a preset on a hidden page")
    func tap() throws {
        let backup = try Fixture.aux()
        #expect(backup.banks[FixtureBank.home].pageCount == 1)
        let h = EngineHarness(backup)
        let address = h.recognizer.down(.aux(0), source: .mouse)
        #expect(address == PresetAddress(bank: FixtureBank.home, preset: Self.q))
        h.scheduler.advance(by: Self.ms(50))
        h.recognizer.up(.aux(0), source: .mouse)
        h.scheduler.advance(by: .seconds(1))
        #expect(h.bytes == [cc(1, 31, 127), cc(1, 31, 0)])
        #expect(h.faults.isEmpty)
    }

    @Test("V31, U08: a hold of aux switch 1 runs Press and then Long Press of HOME Q")
    func hold() throws {
        let h = EngineHarness(try Fixture.aux())
        h.recognizer.down(.aux(0), source: .keyboard)
        h.scheduler.advance(by: h.recognizer.longPress - Self.ms(1))
        #expect(h.bytes == [cc(1, 31, 127), cc(1, 31, 0)])
        h.scheduler.advance(by: Self.ms(100))
        #expect(h.bytes == [cc(1, 31, 127), cc(1, 31, 0), cc(1, 34, 127), cc(1, 34, 0)])
        h.recognizer.up(.aux(0), source: .keyboard)
        h.scheduler.advance(by: .seconds(1))
        #expect(h.bytes.count == 4)
        #expect(h.faults.isEmpty)
    }

    @Test("V31: an aux switch presses its preset of the shown bank")
    func shownBank() throws {
        let h = EngineHarness(try Fixture.aux())
        h.engine.navigate(.select(FixtureBank.looper))
        #expect(h.recognizer.down(.aux(3), source: .mouse) == PresetAddress(bank: FixtureBank.looper, preset: 12))
    }

    @Test("V31: an aux switch without a preset function starts no gesture")
    func noGesture() throws {
        let h = EngineHarness(try Fixture.aux())
        #expect(h.recognizer.down(.aux(4), source: .mouse) == nil)
        #expect(h.recognizer.down(.aux(9), source: .mouse) == nil)
        h.recognizer.up(.aux(4), source: .mouse)
        h.scheduler.advance(by: .seconds(1))
        #expect(h.bytes.isEmpty)
    }

    @Test("U08: a down of an aux switch ends the wait of a panel switch for a second tap")
    func endsWait() throws {
        // A waits for a second tap. The aux switch presses preset G, which sends CC 1 with value 7 at its Press.
        var presets = [GestureTests.recorder(1)] + Array(repeating: [Message](), count: 5)
        presets.append(GestureTests.recorder(7, actions: [1]))
        var backup = EngineTests.backup([presets])
        backup.auxSwitches = [AuxSwitch(number: 0, triggerValue: 10, function: .preset(6))]
        let h = EngineHarness(backup)
        GestureTests.tap(h, .a)
        #expect(GestureTests.fired(h) == ["A1"])
        h.recognizer.down(.aux(0), source: .mouse)
        #expect(GestureTests.fired(h) == ["A1", "A2", "A9", "G1"])
    }

    // MARK: - Session

    @Test("V31: aux switch 5 jumps to page 1 of bank 2, and aux switch 1 is the last pressed preset")
    func session() throws {
        let scheduler = FakeScheduler()
        let session = Session(scheduler: scheduler, output: RecordingSink(scheduler: scheduler))
        session.load(try Fixture.auxData())
        session.auxDown(0, source: .mouse)
        session.auxUp(0, source: .mouse)
        scheduler.advance(by: .seconds(1))
        #expect(session.lastPressed == PresetAddress(bank: FixtureBank.home, preset: Self.q))
        session.auxDown(4, source: .mouse)
        session.auxUp(4, source: .mouse)
        scheduler.advance(by: .seconds(1))
        #expect(session.engine?.state.place == Place(bank: FixtureBank.tones, page: 0))
        #expect(session.lastPressed == PresetAddress(bank: FixtureBank.home, preset: Self.q))
    }

    // MARK: - Labels

    @Test("V31: each aux switch shows the name of what it runs in the shown bank")
    func labels() throws {
        let backup = try Fixture.aux()
        var state = RuntimeState(backup: backup)
        func names() -> [String] {
            (0..<8).map {
                AuxDisplay.label(of: $0, state, in: backup).parts.map(\.text).joined().trimmingCharacters(in: .whitespaces)
            }
        }
        #expect(names() == ["L1 STOP", "PAGE+", "L1 REC/DUB", "LOOPER", "TONES", "PEDALS", "DAW", ""])
        state.bank = FixtureBank.looper
        #expect(names() == ["L1 STOP", "PAGE+", "L1 REC/DUB", "BACK", "TONES", "PEDALS", "DAW", ""])
        #expect((0..<8).map { AuxDisplay.label(of: $0, state, in: backup).function } == [
            "Preset Q", "Preset R", "Preset P", "Preset M", "Bank Jump to bank 2", "Preset N", "Preset O", "Do Nothing",
        ])
        #expect(AuxDisplay.label(of: 0, state, in: try Self.ladderBackup([(2, 0)])).parts == [.text("BANK UP")])
    }

    // MARK: - Keys

    @Test("V33: 4 5 6 press the left aux places and 7 8 9 0 the front ones")
    func keys() {
        let keys = [kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9, kVK_ANSI_0]
        for (place, key) in keys.enumerated() {
            #expect(KeyCommand(keyCode: UInt16(key), modifiers: [], map: .defaults) == .aux(place))
        }
        #expect(KeyFunction.auxPlaces.map(\.command) == (0..<7).map { KeyCommand.aux($0) })
    }

    @Test("V33: a key map from before the aux places gets their default keys, unless a key is in use")
    func olderMap() throws {
        var map = try #require(KeyBindings.decoded(Data(#"{"switchA": 0, "bankUp": 21}"#.utf8)))
        map.addDefaults(of: KeyFunction.auxPlaces)
        // Key 4 (code 21) stays with Bank Up, so the first aux place has no key.
        #expect(map.codes[.aux1] == nil)
        #expect(map.codes[.bankUp] == UInt16(kVK_ANSI_4))
        #expect(map.codes[.aux2] == UInt16(kVK_ANSI_5))
        #expect(map.codes[.aux7] == UInt16(kVK_ANSI_0))
        #expect(map.codes[.switchB] == nil)
    }
}

private extension NamePart {
    /// The text of a part, with nothing for an icon.
    var text: String { if case .text(let text) = self { text } else { "" } }
}
