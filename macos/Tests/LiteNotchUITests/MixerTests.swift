import AppKit
import CAudioEQ
import CoreAudio
import SwiftUI
import XCTest

@testable import LiteNotchUI

/// Records every tap made and removed; never touches real audio.
/// Reported: the notch froze after volume keys. Every Core Audio listener
/// block ran a full mixer read; a burst queued more reads than the main
/// thread could finish. A burst in one turn must give one read.
final class CoalescedTests: XCTestCase {
    func testABurstOfChangesGivesOneCallAfterIt() {
        var calls = 0
        let c = Coalesced { calls += 1 }
        for _ in 0..<50 { c.poke() }
        XCTAssertEqual(calls, 0, "never inside the burst")
        let drained = expectation(description: "main queue")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 2)
        XCTAssertEqual(calls, 1)
        c.poke()
        let again = expectation(description: "again")
        DispatchQueue.main.async { again.fulfill() }
        wait(for: [again], timeout: 2)
        XCTAssertEqual(calls, 2, "a later change is still heard")
    }
}

final class FakeMixer: MixerSystem {
    var procs: [AudioProcess] = []
    var ids: [pid_t: AppIdentity] = [:]
    var parents: [pid_t: pid_t] = [:]
    var own: pid_t = 999
    var device: AudioObjectID? = 1
    var vol: Float? = 0.5
    var outMuted: Bool? = false
    var refuse: MixerError?
    var live: [AudioObjectID: [AudioObjectID]] = [:]
    var made = 0
    var removed: [AudioObjectID] = []
    var changed: (() -> Void)?
    private var next: AudioObjectID = 100

    var ownPID: pid_t { own }
    func processes() -> [AudioProcess] { procs }
    func identity(_ pid: pid_t) -> AppIdentity? { ids[pid] }
    func parent(_ pid: pid_t) -> pid_t? { parents[pid] }
    func runningApps() -> [AppIdentity] { ids.values.filter(\.regular) }
    func icon(_ pid: pid_t) -> NSImage? { nil }
    func outputDevice() -> AudioObjectID? { device }
    func outputName() -> String? { device.map { "Device \($0)\u{7}" } }
    func volume() -> Float? { vol }
    func setVolume(_ v: Float) { vol = v }
    func outputMuted() -> Bool? { outMuted }
    func setOutputMuted(_ on: Bool) { if outMuted != nil { outMuted = on } }
    var input: AudioObjectID? = 7
    var micVol: Float? = 0.5
    var micMuted: Bool? = false
    var refuseInput = false
    func inputDevice() -> AudioObjectID? { input }
    func inputName() -> String? { input.map { "Mic \($0)" } }
    func inputVolume() -> Float? { input == nil ? nil : micVol }
    func setInputVolume(_ v: Float) -> Bool {
        if refuseInput { return false }
        micVol = v
        return true
    }
    func inputMuted() -> Bool? { input == nil ? nil : micMuted }
    func setInputMuted(_ on: Bool) -> Bool {
        if refuseInput { return false }
        micMuted = on
        return true
    }
    /// Scaling taps alive now: their objects and gain (gain-0 mute taps are in `live`).
    var scaled: [AudioObjectID: (objects: [AudioObjectID], gain: Float, eq: [Int]?)] = [:]
    var unscaled: [AudioObjectID] = []
    var refuseScale: MixerError?
    /// Every tap started, with the gain its device plays at.
    var started: [Float] = []
    func scale(_ objects: [AudioObjectID], gain: Float, eq: [Int]?) throws -> AudioObjectID {
        if gain == 0, let refuse { throw refuse }
        if gain > 0, let refuseScale { throw refuseScale }
        next += 1
        started.append(gain)
        if gain == 0 {
            made += 1
            live[next] = objects
        } else {
            scaled[next] = (objects, gain, eq)
        }
        return next
    }
    func setGain(_ tap: AudioObjectID, _ gain: Float) { scaled[tap]?.gain = gain }
    func setEQ(_ tap: AudioObjectID, _ eq: [Int]?) { scaled[tap]?.eq = eq }
    var match = true
    func setMatch(_ on: Bool) { match = on }
    /// Taps give only zeros, as without the audio recording permission.
    var deaf = false
    func heard(_ tap: AudioObjectID) -> Bool { !deaf }
    func unscale(_ tap: AudioObjectID) {
        if live.removeValue(forKey: tap) != nil {
            removed.append(tap)
        } else {
            unscaled.append(tap)
            scaled[tap] = nil
        }
    }
    func watch(_ changed: @escaping () -> Void) { self.changed = changed }
    func unwatch() { changed = nil }

    func app(_ pid: pid_t, _ bundle: String, _ name: String, regular: Bool = true) {
        ids[pid] = AppIdentity(pid: pid, bundleID: bundle, name: name, regular: regular)
    }
}

@MainActor
final class MixerTests: XCTestCase {
    static func defaults(explained: Bool = true) -> UserDefaults {
        let d = UserDefaults(suiteName: "litenotch.mixer.tests.\(UUID().uuidString)")!
        d.set(explained, forKey: VolumeMixer.explainedKey)
        return d
    }

    /// Music playing, Chrome with a renderer helper playing, Safari silent.
    private func setup(explained: Bool = true) -> (FakeMixer, VolumeMixer) {
        let f = FakeMixer()
        f.app(10, "com.apple.Music", "Music")
        f.app(20, "com.google.Chrome", "Google Chrome")
        f.app(21, "com.google.Chrome.helper.Renderer", "Google Chrome Helper (Renderer)", regular: false)
        f.app(30, "com.apple.Safari", "Safari")
        f.procs = [
            AudioProcess(object: 1, pid: 10, bundleID: "com.apple.Music", playing: true),
            AudioProcess(object: 2, pid: 20, bundleID: "com.google.Chrome", playing: false),
            AudioProcess(object: 3, pid: 21, bundleID: "com.google.Chrome.helper.Renderer", playing: true),
            AudioProcess(object: 4, pid: 30, bundleID: "com.apple.Safari", playing: false),
        ]
        return (f, VolumeMixer(system: f, defaults: Self.defaults(explained: explained)))
    }

    func testListsAppsPlayingWithHelpersUnderTheirApp() {
        let (_, m) = setup()
        m.show()
        XCTAssertEqual(m.shown.map(\.name), ["Google Chrome", "Music"], "by name; silent Safari behind the fold")
        XCTAssertEqual(m.apps.map(\.name), ["Google Chrome", "Music", "Safari"], "every app with a process, playing first")
        XCTAssertEqual(m.folded, 1)
        XCTAssertEqual(m.apps.first?.objects, [2, 3], "the renderer joins Chrome")
        XCTAssertEqual(m.rowIDs, [MixerText.inputRow, MixerText.outputRow, "com.google.Chrome", "com.apple.Music"], "the microphone first")
        XCTAssertEqual(m.outputName, "Device 1", "the device's name is cleaned")
    }

    func testOwnerRules() {
        let f = FakeMixer()
        f.app(50, "com.example.Editor", "Editor")
        f.parents = [61: 60, 60: 50]
        // A helper with no bundle id, two levels below the app: the parents find it.
        let viaParent = AudioProcess(object: 1, pid: 61, bundleID: "", playing: true)
        // A daemon nobody owns: shown alone under its bundle id.
        let alone = AudioProcess(object: 2, pid: 70, bundleID: "com.apple.WebKit.GPU", playing: true)
        // No bundle, no name: a numbered process.
        let bare = AudioProcess(object: 3, pid: 80, bundleID: "", playing: true)
        // LiteNotch itself, and a helper of LiteNotch's.
        f.app(999, "dev.litenotch.app", "LiteNotch")
        let me = AudioProcess(object: 4, pid: 999, bundleID: "dev.litenotch.app", playing: true)
        let myHelper = AudioProcess(object: 5, pid: 998, bundleID: "dev.litenotch.app.helper", playing: true)
        let g = MixerText.group(
            [viaParent, alone, bare, me, myHelper], own: 999, identity: f.identity, parent: f.parent, apps: f.runningApps())
        XCTAssertEqual(Set(g.map(\.name)), ["com.apple.WebKit.GPU", "Editor", "Process 80"])
        XCTAssertFalse(g.contains { $0.objects.contains(4) || $0.objects.contains(5) }, "LiteNotch's own sound is never listed")
        XCTAssertEqual(g.first { $0.name == "Process 80" }?.id, "pid:80")
        // A parent loop stops.
        f.parents = [90: 91, 91: 90]
        XCTAssertEqual(
            MixerText.group(
                [AudioProcess(object: 9, pid: 90, bundleID: "", playing: true)], own: 1, identity: f.identity,
                parent: f.parent, apps: []
            ).count, 1)
    }

    func testNamesAreCleaned() {
        XCTAssertEqual(MixerText.clean("Evil\u{202E}App\n\tX"), "Evil\u{FFFD}App X")
        XCTAssertEqual(MixerText.clean("   "), "Unnamed app")
        XCTAssertEqual(MixerText.clean(String(repeating: "a", count: 200)).count, 60)
    }

    func testVolumeClamps() {
        let (f, m) = setup()
        m.show()
        m.setVolume(1.7)
        XCTAssertEqual(f.vol, 1)
        m.setVolume(-3)
        XCTAssertEqual(f.vol, 0)
        m.setVolume(.nan)
        XCTAssertEqual(f.vol, 0)
        XCTAssertEqual(MixerText.percent(0.625), "63%")
        f.vol = nil
        m.read()
        XCTAssertNil(m.volume, "a device without volume shows no slider")
        f.vol = 4
        m.read()
        XCTAssertEqual(m.volume, 1)
    }

    func testOutputMute() {
        let (f, m) = setup()
        m.show()
        m.toggle(MixerText.outputRow)
        XCTAssertEqual(f.outMuted, true)
        XCTAssertEqual(m.summary.0, "Muted")
        m.toggle(MixerText.outputRow)
        XCTAssertEqual(f.outMuted, false)
        XCTAssertEqual(f.made, 0, "the output's mute makes no tap")
    }

    func testAnOutputWithNoMuteControlNeverShowsMuted() {
        let (f, m) = setup()
        f.outMuted = nil
        m.show()
        XCTAssertFalse(m.outputCanMute)
        m.toggle(MixerText.outputRow)
        XCTAssertFalse(m.outputMuted, "the row shows the real state, not the request")
        XCTAssertNotEqual(m.summary.0, "Muted")
    }

    func testSavedMuteAndLevelApplyWithoutOpeningThePage() {
        let (f, m) = setup()
        m.load([MixerAppSetting(bundleId: "com.apple.Music", level: 100, muted: true, eq: EqLibrary.same)])
        XCTAssertEqual(Array(f.live.values), [[1]], "the saved mute taps Music at once (gain 0)")
        XCTAssertTrue(m.listening)
        m.load([MixerAppSetting(bundleId: "com.apple.Music", level: 50, muted: false, eq: EqLibrary.same)])
        XCTAssertEqual(f.scaled.values.map(\.gain), [0.25], "the saved level too")
        XCTAssertTrue(m.listening)
    }

    func testNothingSavedRunsNothing() {
        let (f, m) = setup()
        m.load([])
        XCTAssertEqual(f.made, 0)
        XCTAssertFalse(m.listening)
    }

    func testMuteMakesOneTapAndUnmuteRemovesIt() {
        let (f, m) = setup()
        m.show()
        m.toggle("com.google.Chrome")
        XCTAssertEqual(m.muted, ["com.google.Chrome"])
        XCTAssertEqual(Array(f.live.values), [[2, 3]], "every Chrome process in one tap")
        m.setMuted("com.google.Chrome", true)
        XCTAssertEqual(f.made, 1, "muting twice makes no second tap")
        m.toggle("com.google.Chrome")
        XCTAssertTrue(f.live.isEmpty)
        m.setMuted("com.google.Chrome", false)
        XCTAssertEqual(f.removed.count, 1, "unmuting twice removes nothing more")
        m.setMuted("com.nobody", true)
        XCTAssertEqual(f.made, 1, "an app not listed cannot be muted")
    }

    func testMicrophoneVolumeSetsAndClamps() {
        let (f, m) = setup()
        m.show()
        XCTAssertEqual(m.inputName, "Mic 7")
        XCTAssertEqual(m.inputVolume, 0.5)
        m.setInputVolume(1.7)
        XCTAssertEqual(f.micVol, 1)
        m.setInputVolume(-3)
        XCTAssertEqual(f.micVol, 0)
        m.setInputVolume(.nan)
        XCTAssertEqual(m.inputVolume, 0)
        XCTAssertEqual(m.rowIDs.prefix(2), [MixerText.inputRow, MixerText.outputRow])
    }

    func testAMicrophoneWithoutVolumeShowsNoSlider() {
        let (f, m) = setup()
        f.micVol = nil
        m.show()
        XCTAssertEqual(m.inputName, "Mic 7", "the row is still there")
        XCTAssertNil(m.inputVolume)
        f.input = nil
        m.read()
        XCTAssertNil(m.inputName, "no input device: no row")
        XCTAssertEqual(m.rowIDs.first, MixerText.outputRow)
        XCTAssertFalse(m.rowIDs.contains(MixerText.inputRow))
    }

    func testANewMicrophoneIsFollowed() {
        let (f, m) = setup()
        m.show()
        f.input = 9
        f.micVol = 0.25
        f.changed?()
        XCTAssertEqual(m.inputName, "Mic 9")
        XCTAssertEqual(m.inputVolume, 0.25)
    }

    func testMicrophoneMuteToggles() {
        let (f, m) = setup()
        m.show()
        m.toggle(MixerText.inputRow)
        XCTAssertEqual(f.micMuted, true)
        XCTAssertTrue(m.inputMuted)
        m.toggle(MixerText.inputRow)
        XCTAssertFalse(m.inputMuted)
        XCTAssertEqual(f.made, 0, "the microphone's mute makes no tap")
    }

    func testARefusedMicrophoneChangeSaysSo() {
        let (f, m) = setup()
        m.show()
        f.refuseInput = true
        m.setInputVolume(0.9)
        XCTAssertEqual(m.inputVolume, 0.5, "unchanged")
        XCTAssertEqual(m.problem, MixerText.inputFailed)
        m.toggle(MixerText.inputRow)
        XCTAssertFalse(m.inputMuted)
    }

    func testSilentAppsAreBehindShowAllAndCanBeSet() {
        let (f, m) = setup()
        m.show()
        XCTAssertFalse(m.rowIDs.contains("com.apple.Safari"))
        m.showAll = true
        XCTAssertEqual(m.shown.map(\.id), ["com.google.Chrome", "com.apple.Music", "com.apple.Safari"], "playing ones stay on top")
        XCTAssertTrue(m.rowIDs.contains("com.apple.Safari"))
        m.setLevel("com.apple.Safari", 0.5)
        XCTAssertTrue(f.scaled.isEmpty, "silent: set, nothing runs")
        m.showAll = false
        XCTAssertTrue(m.shown.contains { $0.id == "com.apple.Safari" }, "a set app stays above the fold")
        f.procs = f.procs.map {
            var p = $0
            p.playing = false
            return p
        }
        m.read()
        XCTAssertEqual(m.shown.map(\.id), ["com.apple.Safari"])
        XCTAssertEqual(m.folded, 2)
        f.procs = []
        m.read()
        XCTAssertEqual(m.folded, 0, "no processes, no fold")
    }

    // MARK: Per-app EQ

    private let lib = EqConfig(all: nil, presets: [EqUserPreset(id: "u1", name: "Mine", bands: [3, 0, 0, 0, 0, 0, 0, 0, 0, 0])])

    func testAnAppOnAPresetRunsInItsOwnTapAndIsSaved() {
        let (f, m) = setup()
        var saved: [MixerAppSetting] = []
        m.onSave = { saved = $0 }
        m.setLibrary(lib)
        m.show()
        XCTAssertTrue(f.scaled.isEmpty, "nothing set: nothing runs")
        m.setEQ("com.apple.Music", "bass_boost")
        XCTAssertEqual(f.scaled.values.first?.eq, EqPreset.bassBoost.gains)
        XCTAssertEqual(f.scaled.values.first?.gain, 1, "full level, own EQ")
        XCTAssertEqual(saved, [MixerAppSetting(bundleId: "com.apple.Music", level: 100, muted: false, eq: "bass_boost")])
        m.setEQ("com.apple.Music", "u1")
        XCTAssertEqual(f.scaled.count, 1, "a new preset reloads, never remakes")
        XCTAssertEqual(f.scaled.values.first?.eq, lib.presets[0].bands)
        m.setEQ("com.apple.Music", EqLibrary.same)
        XCTAssertTrue(f.scaled.isEmpty, "same as all apps (off) at 100 %: nothing runs")
        XCTAssertEqual(saved, [])
    }

    /// Editing a preset changes every app on it, live, without remaking its tap.
    func testAnAppOnAPresetFollowsLiveEdits() {
        let (f, m) = setup()
        m.setLibrary(lib)
        m.show()
        m.setEQ("com.apple.Music", "u1")
        m.setEQ("com.google.Chrome", "u1")
        XCTAssertEqual(f.scaled.count, 2)
        m.setLibrary(EqLibrary.setBand("u1", 9, to: 6, in: lib))
        XCTAssertEqual(f.scaled.count, 2, "reloaded, not remade")
        XCTAssertTrue(f.scaled.values.allSatisfy { $0.eq?[9] == 6 }, "both follow")
        m.setLibrary(.default)
        XCTAssertTrue(f.scaled.values.allSatisfy { $0.eq == nil }, "a deleted preset: no filter until the core sends Same")
    }

    func testOffAndSameWithAllApps() {
        let (f, m) = setup()
        var excluded: [AudioObjectID] = []
        m.onTaps = { excluded = $0 }
        m.show()
        m.setLibrary(EqConfig(all: "treble_boost", presets: []))
        XCTAssertTrue(f.scaled.isEmpty, "apps on all apps' EQ go through the global tap only")
        m.setLevel("com.apple.Music", 0.5)
        XCTAssertEqual(f.scaled.values.first?.eq, EqPreset.trebleBoost.gains, "a scaled app plays all apps' EQ in its own path")
        XCTAssertEqual(excluded, [1], "and the global tap leaves it out: never twice")
        m.setEQ("com.google.Chrome", EqLibrary.off)
        XCTAssertNil(f.scaled.values.first { $0.objects == [2, 3] }, "Off at 100 %, unmuted: no tap of its own")
        XCTAssertEqual(excluded, [1, 2, 3], "but the global tap leaves it out")
        m.setLibrary(.default)
        XCTAssertNil(f.scaled.values.first { $0.objects == [1] }?.eq, "all apps off follows")
        m.setEQ("com.google.Chrome", EqLibrary.same)
        XCTAssertEqual(excluded, [1])
    }

    func testSavedChoicesLoad() {
        let (f, m) = setup()
        m.setLibrary(lib)
        m.load([MixerAppSetting(bundleId: "com.apple.Music", level: 100, muted: false, eq: "u1")])
        m.show()
        XCTAssertEqual(f.scaled.values.first { $0.objects == [1] }?.eq, lib.presets[0].bands)
        XCTAssertEqual(m.preset("com.apple.Music"), "u1")
        XCTAssertNil(m.preset("com.google.Chrome"), "all apps off: nothing to edit")
        m.setLibrary(EqConfig(all: "vocal", presets: lib.presets))
        XCTAssertEqual(m.preset("com.google.Chrome"), "vocal", "same as all apps edits all apps'")
    }

    func testEQLabels() {
        XCTAssertEqual(EqualizerText.choice(EqLibrary.same, in: lib), "All apps")
        XCTAssertEqual(EqualizerText.choice(EqLibrary.off, in: lib), "Off")
        XCTAssertEqual(EqualizerText.choice("bass_boost", in: lib), "Bass boost")
        XCTAssertEqual(EqualizerText.choice("u1", in: lib), "Mine")
        XCTAssertEqual(EqualizerText.choice("gone", in: lib), "All apps")
    }

    func testOwnEQWithMute() {
        let (f, m) = setup()
        m.show()
        m.setEQ("com.apple.Music", "loudness")
        m.toggle("com.apple.Music")
        XCTAssertTrue(f.scaled.isEmpty, "muted: only the gain-0 tap")
        XCTAssertEqual(f.live.count, 1)
        m.toggle("com.apple.Music")
        XCTAssertEqual(f.scaled.values.first?.eq, EqPreset.loudness.gains, "unmuted with its EQ")
        m.reset("com.apple.Music")
        XCTAssertTrue(f.scaled.isEmpty && f.live.isEmpty)
        XCTAssertNil(m.prefs["com.apple.Music"])
    }

    // MARK: Up to 120 %

    func testAnAppGoesTo120PercentAndNoFurther() {
        XCTAssertEqual(MixerText.clampLevel(1.5), 1.2)
        XCTAssertEqual(MixerText.clampLevel(-1), 0)
        XCTAssertEqual(MixerText.clampLevel(.nan), 0)
        XCTAssertEqual(MixerText.gain(1.2), 1.44, accuracy: 1e-6, "+3.2 dB at the top")
        XCTAssertEqual(MixerText.gain(9), 1.44, accuracy: 1e-6)
        XCTAssertEqual(MixerText.percent(1.2), "120%")
        let (f, m) = setup()
        m.show()
        m.setLevel("com.apple.Music", 1)
        XCTAssertTrue(f.scaled.isEmpty, "100 %: no tap at all")
        m.setLevel("com.apple.Music", 1.7)
        XCTAssertEqual(m.level("com.apple.Music"), 1.2)
        XCTAssertEqual(f.scaled.values.first?.gain ?? 0, 1.44, accuracy: 1e-6, "above 100 %: a tap")
        XCTAssertTrue(MixerText.needsScale(1.1, muted: false))
        XCTAssertFalse(MixerText.needsScale(1, muted: false))
        m.setLevel("com.apple.Music", 1)
        XCTAssertTrue(f.scaled.isEmpty, "back at 100 %: gone")
    }

    func testASaved150LoadsAs120() {
        let (f, m) = setup()
        m.load([MixerAppSetting(bundleId: "com.apple.Music", level: 150, muted: false)])
        m.show()
        XCTAssertEqual(m.level("com.apple.Music"), 1.2)
        XCTAssertEqual(f.scaled.values.first?.gain ?? 0, 1.44, accuracy: 1e-6)
    }

    /// The limiter: unity up to 0.9, never past 1, never turning back.
    func testTheSoftClip() {
        for x in stride(from: -0.9 as Float, through: 0.9, by: 0.01) { XCTAssertEqual(lneq_soft_clip(x), x) }
        var last = lneq_soft_clip(-100)
        for x in stride(from: -100 as Float, through: 100, by: 0.05) {
            let y = lneq_soft_clip(x)
            XCTAssertLessThanOrEqual(abs(y), 1)
            XCTAssertGreaterThanOrEqual(y, last, "monotonic at \(x)")
            last = y
        }
        XCTAssertLessThanOrEqual(lneq_soft_clip(.infinity), 1)
        XCTAssertEqual(lneq_soft_clip(.nan), 0, "NaN is silence")
    }

    /// A full-scale sine through Bass boost at 120 % through the real IOProc stays inside full scale.
    func testBassBoostAt120PercentStaysInsideFullScale() throws {
        try fullScale(match: false)
        try fullScale(match: true)
    }

    private func fullScale(match: Bool) throws {
        let e = try XCTUnwrap(lneq_new())
        defer { lneq_free(e) }
        EQMath.coefficients(EqPreset.bassBoost.gains, rate: 48000, match: match).withUnsafeBufferPointer {
            lneq_load(e, $0.baseAddress)
        }
        lneq_set_gain(e, MixerText.gain(1.2))
        let n = 4800
        var input = (0..<n * 2).map { i in Float(sin(Double(i / 2) * 2 * .pi * 64 / 48000)) }
        var output = [Float](repeating: 0, count: n * 2)
        var peak: Float = 0
        input.withUnsafeMutableBytes { inBytes in
            output.withUnsafeMutableBytes { outBytes in
                var inList = AudioBufferList(
                    mNumberBuffers: 1,
                    mBuffers: AudioBuffer(mNumberChannels: 2, mDataByteSize: UInt32(inBytes.count), mData: inBytes.baseAddress))
                var outList = AudioBufferList(
                    mNumberBuffers: 1,
                    mBuffers: AudioBuffer(mNumberChannels: 2, mDataByteSize: UInt32(outBytes.count), mData: outBytes.baseAddress))
                for _ in 0..<4 { _ = lneq_mix_ioproc(0, nil, &inList, nil, &outList, nil, UnsafeMutableRawPointer(e)) }
            }
        }
        peak = output.map(abs).max() ?? 0
        XCTAssertLessThanOrEqual(peak, 1, "match \(match)")
        XCTAssertGreaterThan(peak, 0.85, "still loud")
    }

    // MARK: A tap that hears nothing

    private func silentSetup(deaf: Bool) -> (FakeMixer, VolumeMixer, () -> Void) {
        let (f, m) = setup()
        f.deaf = deaf
        var pending: [() -> Void] = []
        m.after = { _, run in pending.append(run) }
        m.show()
        return (
            f, m,
            {
                pending.forEach { $0() }; pending = []
            }
        )
    }

    /// Reported: an app's volume moved, all its sound gone (no permission: the tap gave zeros).
    func testAVolumeTapThatHearsNothingWhileTheAppPlaysIsUndone() {
        let (f, m, run) = silentSetup(deaf: true)
        m.setLevel("com.apple.Music", 0.5)
        XCTAssertEqual(f.scaled.count, 1)
        run()
        XCTAssertTrue(f.scaled.isEmpty, "the app plays again untouched")
        XCTAssertTrue(m.needsPermission)
        XCTAssertEqual(m.problem, "Could not change the volume of Music. " + MixerText.denied)
        m.read()
        XCTAssertTrue(f.scaled.isEmpty, "no retry on its own")
        m.setLevel("com.apple.Music", 0.6)
        XCTAssertEqual(f.scaled.count, 1, "the user's next change tries again")
    }

    func testAVolumeTapIsKeptWhileNothingPlays() {
        let (f, m, run) = silentSetup(deaf: true)
        m.setLevel("com.apple.Music", 0.5)
        f.procs[0].playing = false
        run()
        XCTAssertEqual(f.scaled.count, 1)
        XCTAssertNil(m.problem)
    }

    func testAVolumeTapThatHearsSoundIsKept() {
        let (f, m, run) = silentSetup(deaf: false)
        m.setLevel("com.apple.Music", 0.5)
        run()
        XCTAssertEqual(f.scaled.count, 1)
        XCTAssertNil(m.problem)
    }

    /// A mute is silent on purpose: never judged.
    func testAMuteIsNeverJudgedSilent() {
        let (f, m, run) = silentSetup(deaf: true)
        m.setMuted("com.apple.Music", true)
        run()
        XCTAssertEqual(f.live.count, 1, "the mute tap stays")
        XCTAssertTrue(m.muted.contains("com.apple.Music"))
        XCTAssertNil(m.problem)
    }

    // MARK: One slider column

    /// Reported: the slider's width followed the app's name. Every row's now starts at the same x, as wide.
    func testEverySliderSitsInTheSameColumn() throws {
        let (f, m) = setup()
        f.app(40, "com.example.long", "An app with a remarkably long name that goes on and on")
        f.procs.append(AudioProcess(object: 9, pid: 40, bundleID: "com.example.long", playing: true))
        m.setLevel("com.apple.Music", 0.5)
        m.show()
        SliderFrames.byRow = [:]
        let host = NSHostingView(rootView: MixerRows(mixer: m, selected: nil).frame(width: 420).environment(\.colorScheme, .dark))
        host.frame = NSRect(x: 0, y: 0, width: 420, height: 400)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: true)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        let short = try XCTUnwrap(SliderFrames.byRow["com.apple.Music"])
        let long = try XCTUnwrap(SliderFrames.byRow["com.example.long"])
        XCTAssertEqual(short.width, MixerText.sliderWidth, accuracy: 0.5)
        XCTAssertEqual(long.width, short.width, accuracy: 0.5)
        XCTAssertEqual(long.minX, short.minX, accuracy: 0.5, "the same x for a short and a long name")
        let out = try XCTUnwrap(SliderFrames.byRow[MixerText.outputRow])
        let mic = try XCTUnwrap(SliderFrames.byRow[MixerText.inputRow])
        XCTAssertEqual(out.minX, short.minX, accuracy: 0.5, "the speaker too")
        XCTAssertEqual(mic.minX, short.minX, accuracy: 0.5, "and the microphone")
        window.contentView = nil
    }

    // MARK: Remembered per app

    func testChoicesAreSavedByBundleIDNewestLast() {
        let (f, m) = setup()
        var saved: [[MixerAppSetting]] = []
        m.onSave = { saved.append($0) }
        f.app(40, "", "Helper", regular: true)
        f.procs.append(AudioProcess(object: 9, pid: 40, bundleID: "", playing: true))
        m.show()
        m.setLevel("com.apple.Music", 0.5)
        m.toggle("com.google.Chrome")
        m.setLevel("com.apple.Music", 0.4)
        XCTAssertEqual(
            saved.last,
            [
                MixerAppSetting(bundleId: "com.google.Chrome", level: 100, muted: true),
                MixerAppSetting(bundleId: "com.apple.Music", level: 40, muted: false),
            ])
        m.setLevel("pid:40", 0.5)
        XCTAssertEqual(m.level("pid:40"), 0.5, "no bundle id: set for this run")
        XCTAssertFalse(saved.last!.contains { $0.bundleId.hasPrefix("pid:") }, "never saved")
        m.reset("com.apple.Music")
        XCTAssertEqual(saved.last?.map(\.bundleId), ["com.google.Chrome"], "Reset forgets it")
        XCTAssertEqual(m.level("com.apple.Music"), 1)
        XCTAssertTrue(f.scaled.values.allSatisfy { $0.objects != [1] }, "and its tap goes")
    }

    func testASavedChoiceIsAppliedWhenTheAppPlaysWithANewPid() {
        let (f, m) = setup()
        f.procs = []
        m.load([MixerAppSetting(bundleId: "com.apple.Music", level: 50, muted: false)])
        m.show()
        XCTAssertTrue(f.scaled.isEmpty, "not running: nothing runs")
        XCTAssertTrue(m.listening, "listening for it")
        // Relaunched with a new pid, silent first.
        f.app(77, "com.apple.Music", "Music")
        f.procs = [AudioProcess(object: 31, pid: 77, bundleID: "com.apple.Music", playing: false)]
        f.changed?()
        XCTAssertTrue(f.scaled.isEmpty, "silent: still nothing runs")
        XCTAssertEqual(m.apps.map(\.id), ["com.apple.Music"], "listed, so it can be changed before it plays")
        f.procs[0].playing = true
        f.changed?()
        XCTAssertEqual(f.scaled.values.first?.objects, [31])
        XCTAssertEqual(f.scaled.values.first?.gain, 0.25)
        m.load([MixerAppSetting(bundleId: "com.apple.Music", level: 50, muted: false)])
        XCTAssertEqual(f.scaled.count, 1, "the same list again changes nothing")
    }

    func testASilentAppSetBeforeItPlays() {
        let (f, m) = setup()
        m.load([MixerAppSetting(bundleId: "com.apple.Safari", level: 100, muted: true)])
        m.show()
        XCTAssertTrue(m.apps.contains { $0.id == "com.apple.Safari" })
        XCTAssertEqual(f.made, 0, "silent: no tap yet")
        f.procs[3].playing = true
        f.changed?()
        XCTAssertEqual(f.live.values.first, [4], "muted the moment it plays")
    }

    func testAnUnknownSavedAppDoesNothingAndTheListIsCapped() {
        let (f, m) = setup()
        var saved: [MixerAppSetting] = []
        m.onSave = { saved = $0 }
        m.load(
            (0..<MixerText.maxSaved).map { MixerAppSetting(bundleId: "com.example.app\($0)", level: 30, muted: false) }
                + [MixerAppSetting(bundleId: "", level: 10, muted: true)])
        m.show()
        XCTAssertTrue(f.scaled.isEmpty && f.live.isEmpty, "none of them is running")
        XCTAssertEqual(m.prefs.count, MixerText.maxSaved, "an empty id is skipped")
        m.setLevel("com.apple.Music", 0.5)
        XCTAssertEqual(saved.count, MixerText.maxSaved)
        XCTAssertEqual(saved.first?.bundleId, "com.example.app1", "the oldest dropped")
        XCTAssertEqual(saved.last?.bundleId, "com.apple.Music")
    }

    func testARefusedSavedMuteIsUndone() {
        let (f, m) = setup()
        var saved: [MixerAppSetting] = []
        m.onSave = { saved = $0 }
        f.refuse = .refused(-1)
        m.load([MixerAppSetting(bundleId: "com.apple.Music", level: 100, muted: true)])
        m.show()
        XCTAssertTrue(m.muted.isEmpty)
        XCTAssertNotNil(m.problem)
        XCTAssertEqual(saved, [], "unmuted, so nothing left to save")
    }

    /// Reported: Mute did nothing. A bare muted tap mutes only while a device
    /// reads it, so a mute must start a device playing the tap at gain 0.
    func testMuteStartsADeviceAtGainZero() {
        let (f, m) = setup()
        m.show()
        XCTAssertTrue(f.started.isEmpty, "nothing muted or scaled: nothing runs")
        m.toggle("com.google.Chrome")
        XCTAssertEqual(f.started, [0], "the mute tap is played, silent")
        m.toggle("com.google.Chrome")
        XCTAssertTrue(f.live.isEmpty && f.scaled.isEmpty, "unmuted: nothing runs")
    }

    func testAMutedAppStaysListedWhenSilentAndItsTapGoesWhenItQuits() {
        let (f, m) = setup()
        m.show()
        m.toggle("com.apple.Music")
        f.procs[0].playing = false
        f.changed?()
        XCTAssertTrue(m.apps.contains { $0.id == "com.apple.Music" }, "muted and silent: still there to unmute")
        // Music quits while muted, with the page closed.
        m.hide()
        XCTAssertTrue(m.listening, "a tap keeps the listener on")
        f.procs.removeFirst()
        f.changed?()
        XCTAssertTrue(f.live.isEmpty, "the tap went with the app")
        XCTAssertEqual(m.muted, ["com.apple.Music"], "remembered for its next launch")
        XCTAssertTrue(m.listening, "something set: listening, to catch it playing again")
        m.reset("com.apple.Music")
        XCTAssertFalse(m.listening, "nothing on screen, nothing set: no listener")
    }

    func testANewHelperOfAMutedAppIsMutedToo() {
        let (f, m) = setup()
        m.show()
        m.toggle("com.google.Chrome")
        f.app(22, "com.google.Chrome.helper", "Google Chrome Helper", regular: false)
        f.procs.append(AudioProcess(object: 7, pid: 22, bundleID: "com.google.Chrome.helper", playing: true))
        f.changed?()
        XCTAssertEqual(Array(f.live.values), [[2, 3, 7]])
        XCTAssertEqual(f.removed.count, 1, "the old tap replaced")
        f.changed?()
        XCTAssertEqual(f.made, 2, "nothing changed: the tap stays")
    }

    func testOutputChangeWhileMutedRemakesTheTap() {
        let (f, m) = setup()
        m.show()
        m.toggle("com.apple.Music")
        f.device = 2  // AirPods connected
        f.changed?()
        XCTAssertEqual(f.made, 2)
        XCTAssertEqual(f.live.count, 1, "one tap, on the new output")
        XCTAssertEqual(m.muted, ["com.apple.Music"])
        // No output at all, then back.
        f.device = nil
        f.changed?()
        XCTAssertEqual(m.muted, ["com.apple.Music"])
        XCTAssertNil(m.outputName, "no output, no name")
        // The remake refused: shown as not muted, nothing left behind.
        f.device = 3
        f.refuse = .refused(-50)
        f.changed?()
        XCTAssertTrue(m.muted.isEmpty)
        XCTAssertTrue(f.live.isEmpty)
        XCTAssertNotNil(m.problem)
    }

    func testRefusedMuteSaysWhyAndTheCardAsksForPermission() {
        let (f, m) = setup()
        m.show()
        f.refuse = .refused(560_492_391)
        m.toggle("com.apple.Music")
        XCTAssertTrue(m.muted.isEmpty)
        XCTAssertTrue(m.needsPermission)
        XCTAssertEqual(m.summary.1, "Permission needed")
        XCTAssertTrue(m.problem?.contains("Music") == true)
        // Allowed later: the next mute works and the warning goes.
        f.refuse = nil
        m.toggle("com.apple.Music")
        XCTAssertEqual(m.muted, ["com.apple.Music"])
        XCTAssertNil(m.problem)
        XCTAssertFalse(m.needsPermission)
        // An old macOS: said plainly, no permission talk.
        f.refuse = .unsupported
        m.toggle("com.google.Chrome")
        XCTAssertEqual(m.problem, MixerText.tooOld)
    }

    func testTheFirstMuteExplainsFirst() {
        let (f, m) = setup(explained: false)
        m.show()
        m.toggle("com.apple.Music")
        XCTAssertEqual(m.pendingMute, "com.apple.Music")
        XCTAssertEqual(f.made, 0, "nothing asked of macOS before the explanation")
        m.pendingMute = nil  // Cancel
        XCTAssertFalse(m.explained)
        m.toggle("com.apple.Music")
        m.confirmMute()
        XCTAssertEqual(f.made, 1)
        XCTAssertTrue(m.explained)
        m.toggle("com.apple.Music")
        m.toggle("com.apple.Music")
        XCTAssertNil(m.pendingMute, "explained once only")
        XCTAssertEqual(f.made, 2)
    }

    func testListensOnlyWhileShownAndStopRemovesEveryTap() {
        let (f, m) = setup()
        XCTAssertFalse(m.listening)
        m.show()
        m.show()  // the card and the page at once
        m.hide()
        XCTAssertTrue(m.listening)
        m.hide()
        m.hide()
        XCTAssertFalse(m.listening)
        XCTAssertNil(f.changed)
        m.show()
        m.toggle("com.apple.Music")
        m.toggle("com.google.Chrome")
        m.stop()
        XCTAssertTrue(f.live.isEmpty, "quitting removes every tap")
        XCTAssertFalse(m.listening)
    }

    func testCardStates() {
        let (f, m) = setup()
        m.show()
        XCTAssertEqual(m.summary.0, "50%")
        XCTAssertEqual(m.summary.1, "2 apps playing")
        m.toggle("com.apple.Music")
        XCTAssertEqual(m.summary.1, "1 app muted")
        m.toggle("com.apple.Music")
        f.procs = [f.procs[0]]
        m.read()
        XCTAssertEqual(m.summary.1, "1 app playing")
        f.procs = []
        m.read()
        XCTAssertEqual(m.summary.1, "Nothing playing")
        f.vol = nil
        m.read()
        XCTAssertEqual(m.summary.0, "\u{2013}")
        let pane = MacPane(store: MacStore(probe: FakeMacProbe()), page: .constant(.main))
        XCTAssertEqual(pane.summary(.mixer).1, "Not available")
    }

    /// Every sidebar title fits the sidebar in its bold (selected) weight; "Large downloads" did not.
    func testLevelToGain() {
        XCTAssertEqual(MixerText.gain(0), 0)
        XCTAssertEqual(MixerText.gain(1), 1)
        XCTAssertEqual(MixerText.gain(0.5), 0.25)
        XCTAssertEqual(MixerText.gain(2), 1.44, accuracy: 1e-6, "clamped at 120 %")
        XCTAssertEqual(MixerText.gain(-1), 0)
        XCTAssertEqual(MixerText.gain(.nan), 0)
        XCTAssertTrue(MixerText.needsScale(0, muted: false), "0 % is a silent scale, not a mute")
        XCTAssertTrue(MixerText.needsScale(0.99, muted: false))
        XCTAssertFalse(MixerText.needsScale(1, muted: false))
        XCTAssertFalse(MixerText.needsScale(0.5, muted: true))
    }

    func testLevelBelowFullMakesOneScaleTapAndFullRemovesIt() {
        let (f, m) = setup()
        m.show()
        XCTAssertEqual(m.level("com.apple.Music"), 1)
        m.setLevel("com.apple.Music", 0.5)
        XCTAssertEqual(f.scaled.count, 1)
        let tap = f.scaled.keys.first!
        XCTAssertEqual(f.scaled[tap]?.objects, [1])
        XCTAssertEqual(f.scaled[tap]?.gain, 0.25)
        m.setLevel("com.apple.Music", 0.2)
        XCTAssertEqual(f.scaled.count, 1, "dragging changes the gain, never remakes the tap")
        XCTAssertEqual(f.scaled[tap]!.gain, 0.04, accuracy: 0.0001)
        m.setLevel("com.apple.Music", 0)
        XCTAssertEqual(f.scaled[tap]?.gain, 0, "0 % keeps the tap, silent")
        m.setLevel("com.apple.Music", 1)
        XCTAssertTrue(f.scaled.isEmpty, "100 %: nothing runs")
        XCTAssertEqual(f.unscaled, [tap])
        XCTAssertTrue(m.levels.isEmpty)
        m.setLevel("com.unknown", 0.5)
        XCTAssertTrue(f.scaled.isEmpty, "an app not listed is ignored")
    }

    func testMuteReplacesTheScaleTapAndUnmuteBringsItBack() {
        let (f, m) = setup()
        m.show()
        m.setLevel("com.apple.Music", 0.5)
        m.toggle("com.apple.Music")
        XCTAssertTrue(f.scaled.isEmpty, "muted: only the mute tap")
        XCTAssertEqual(f.live.count, 1)
        m.setLevel("com.apple.Music", 0.3)
        XCTAssertTrue(f.scaled.isEmpty, "a level set while muted waits")
        m.toggle("com.apple.Music")
        XCTAssertTrue(f.live.isEmpty)
        XCTAssertEqual(f.scaled.values.first?.gain ?? -1, 0.09, accuracy: 0.0001, "unmuted at the level set")
    }

    func testAScaledAppQuittingTakesItsTapAndLevel() {
        let (f, m) = setup()
        m.show()
        m.setLevel("com.apple.Music", 0.5)
        f.procs.removeAll { $0.pid == 10 }
        f.changed?()
        XCTAssertTrue(f.scaled.isEmpty)
        XCTAssertEqual(f.unscaled.count, 1)
        XCTAssertEqual(m.levels["com.apple.Music"], 0.5, "remembered")
        XCTAssertFalse(m.apps.contains { $0.id == "com.apple.Music" })
    }

    func testOutputChangeRemakesTheScaleTapAtTheSameLevel() {
        let (f, m) = setup()
        m.show()
        m.setLevel("com.apple.Music", 0.5)
        let old = f.scaled.keys.first!
        f.device = 2
        f.changed?()
        XCTAssertEqual(f.unscaled, [old])
        XCTAssertEqual(f.scaled.count, 1)
        XCTAssertEqual(f.scaled.values.first?.gain, 0.25)
        // A scaled app that falls silent stays listed, so its slider can go back to 100 %.
        f.procs = f.procs.map {
            var p = $0; p.playing = false; return p
        }
        f.changed?()
        XCTAssertEqual(m.shown.map(\.id), ["com.apple.Music"])
    }

    func testRefusedScaleSaysWhyAndKeepsListening() {
        let (f, m) = setup()
        m.show()
        f.refuseScale = .refused(-1)
        m.setLevel("com.apple.Music", 0.5)
        XCTAssertTrue(f.scaled.isEmpty)
        XCTAssertTrue(m.needsPermission)
        XCTAssertEqual(m.problem, "Could not change the volume of Music. " + MixerText.denied)
        f.refuseScale = nil
        m.setLevel("com.apple.Music", 0.4)
        XCTAssertEqual(f.scaled.count, 1, "tried again on the next move")
        XCTAssertNil(m.problem)
        XCTAssertFalse(m.needsPermission)
        f.refuseScale = .unsupported
        m.setLevel("com.google.Chrome", 0.5)
        XCTAssertEqual(m.problem, MixerText.tooOld)
    }

    func testStopRemovesScaleTapsAndAScaleKeepsTheListener() {
        let (f, m) = setup()
        m.show()
        m.setLevel("com.apple.Music", 0.5)
        m.hide()
        XCTAssertTrue(m.listening, "a scaled app is followed while hidden")
        m.stop()
        XCTAssertTrue(f.scaled.isEmpty)
        XCTAssertFalse(m.listening)
    }

    func testSidebarTitlesFit() {
        let font = NSFont.systemFont(ofSize: NType.emphasis.size, weight: .semibold)
        let room = NB.sidebarWidth - NSpace.s - 2 * NSpace.s - 20 - NSpace.s
        for p in UtilityPane.allCases {
            let w = (UtilityPane.title(p) as NSString).size(withAttributes: [.font: font]).width
            XCTAssertLessThanOrEqual(w, room, UtilityPane.title(p))
        }
    }

    /// The page in each state, drawn off-screen, within the panel's 220 pt;
    /// PNGs to `LITENOTCH_SHOT_DIR` when set.
    func testThePageAndCardDrawInEveryState() throws {
        let store = MacStore(probe: FakeMacProbe())
        var states: [(String, VolumeMixer)] = []
        let (_, playing) = setup()
        states.append(("playing", playing))
        let (fn, nothing) = setup()
        fn.procs = []
        states.append(("nothing", nothing))
        let (fd, denied) = setup()
        fd.refuse = .refused(-1)
        denied.show()
        denied.toggle("com.apple.Music")
        states.append(("denied", denied))
        let (_, explain) = setup(explained: false)
        explain.show()
        explain.toggle("com.apple.Music")
        states.append(("explain", explain))
        let (fm, many) = setup()
        for i in 0..<8 {
            let pid = pid_t(200 + i)
            fm.app(pid, "com.example.app\(i)", "App \(i)")
            fm.procs.append(AudioProcess(object: AudioObjectID(50 + i), pid: pid, bundleID: "com.example.app\(i)", playing: true))
        }
        many.show()
        many.toggle("com.example.app1")
        states.append(("many-muted", many))
        for (name, m) in states {
            m.read()
            // ImageRenderer leaves the page's scroll view blank, so the rows are drawn alone too.
            let rows = AnyView(
                MixerRows(mixer: m, selected: "com.apple.Music").padding(.horizontal, NSpace.l).tileBackground(squircle(NB.radiusTile)))
            for (p, body) in [("rows", rows), ("page", nil), ("overview", nil)] as [(String, AnyView?)] {
                let pane: UtilityPane = p == "overview" ? .overview : .mixer
                let view = (body ?? AnyView(MacPane(store: store, mixer: m, page: .constant(.main), pane: pane)))
                    .frame(width: p == "rows" ? 446 : 598, height: 220, alignment: .top).padding(NSpace.l).background(Color.black)
                    .environment(\.colorScheme, .dark)
                let host = NSHostingController(rootView: view.frame(width: 622))
                XCTAssertLessThanOrEqual(host.sizeThatFits(in: CGSize(width: 622, height: 244)).height, 244, name)
                let image = ImageRenderer(content: view)
                image.scale = 2
                XCTAssertNotNil(image.nsImage, name)
                if let dir = ProcessInfo.processInfo.environment["LITENOTCH_SHOT_DIR"], let tiff = image.nsImage?.tiffRepresentation,
                    let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])
                {
                    try png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("mixer-\(p)-\(name).png"))
                }
            }
        }
    }
}
