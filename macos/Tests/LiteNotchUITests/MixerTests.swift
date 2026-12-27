import AppKit
import CoreAudio
import SwiftUI
import XCTest

@testable import LiteNotchUI

/// Records every tap made and removed; never touches real audio.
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
    func setOutputMuted(_ on: Bool) { outMuted = on }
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
        XCTAssertEqual(m.rowIDs, [MixerText.outputRow, MixerText.inputRow, "com.google.Chrome", "com.apple.Music"])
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
        XCTAssertEqual(m.rowIDs.prefix(2), [MixerText.outputRow, MixerText.inputRow])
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

    func testAnAppsOwnEQRunsInItsOwnTapAndIsSaved() {
        let (f, m) = setup()
        var saved: [MixerAppSetting] = []
        m.onSave = { saved = $0 }
        m.show()
        XCTAssertTrue(f.scaled.isEmpty, "nothing set: nothing runs")
        m.setEQ("com.apple.Music", .bassBoost)
        XCTAssertEqual(f.scaled.values.first?.eq, EqPreset.bassBoost.gains)
        XCTAssertEqual(f.scaled.values.first?.gain, 1, "full level, own EQ")
        XCTAssertEqual(saved, [MixerAppSetting(bundleId: "com.apple.Music", level: 100, muted: false, eq: .bassBoost)])
        m.setEQ("com.apple.Music", .vocal)
        XCTAssertEqual(f.scaled.count, 1, "a new preset reloads, never remakes")
        XCTAssertEqual(f.scaled.values.first?.eq, EqPreset.vocal.gains)
        m.setEQ("com.apple.Music", .custom)
        XCTAssertEqual(f.scaled.values.first?.eq, EqPreset.vocal.gains, "Custom starts from the preset it was on")
        XCTAssertEqual(saved.first?.bands, EqPreset.vocal.gains)
        m.setEQ("com.apple.Music", nil)
        XCTAssertTrue(f.scaled.isEmpty, "same as all apps at 100 %: nothing runs")
        XCTAssertEqual(saved, [])
    }

    func testOwnEQWithTheSystemEQ() {
        let (f, m) = setup()
        var excluded: [AudioObjectID] = []
        m.onTaps = { excluded = $0 }
        m.show()
        let system = EqPreset.trebleBoost.gains!
        m.setGlobalEQ(system)
        XCTAssertTrue(f.scaled.isEmpty, "apps on the system EQ go through the global tap only")
        m.setLevel("com.apple.Music", 0.5)
        XCTAssertEqual(f.scaled.values.first?.eq, system, "a scaled app plays the system EQ in its own path")
        XCTAssertEqual(excluded, [1], "and the global tap leaves it out: never twice")
        m.setEQ("com.google.Chrome", .flat)
        XCTAssertNil(f.scaled.values.first { $0.objects == [2, 3] }, "Off at 100 %, unmuted: no tap of its own")
        XCTAssertEqual(excluded, [1, 2, 3], "but the global tap leaves it out")
        m.setGlobalEQ(nil)
        XCTAssertNil(f.scaled.values.first { $0.objects == [1] }?.eq, "system EQ off follows")
        m.setLevel("com.google.Chrome", 0.5)
        XCTAssertEqual(f.scaled.values.first { $0.objects == [2, 3] }?.eq, EqPreset.flat.gains, "Off and scaled: the gain, no filter")
        m.setEQ("com.google.Chrome", nil)
        XCTAssertEqual(excluded, [1, 2, 3], "still scaled, so still left out")
        m.setLevel("com.google.Chrome", 1)
        XCTAssertEqual(excluded, [1])
    }

    func testCustomBandsPerApp() {
        let (f, m) = setup()
        var saved: [MixerAppSetting] = []
        m.onSave = { saved = $0 }
        m.show()
        m.setEQ("com.apple.Music", .bassBoost)
        m.moveBand("com.apple.Music", 9, to: 40)
        var want = EqPreset.bassBoost.gains!
        want[9] = 12
        XCTAssertEqual(m.prefs["com.apple.Music"]?.eq, .custom, "moving a band on a preset makes it Custom")
        XCTAssertEqual(f.scaled.values.first?.eq, want, "from the preset's bands, clamped, through the same path")
        XCTAssertEqual(f.scaled.count, 1, "reloaded, not remade")
        XCTAssertEqual(saved, [MixerAppSetting(bundleId: "com.apple.Music", level: 100, muted: false, eq: .custom, bands: want)])
        m.moveBand("com.apple.Music", 10, to: 3)
        m.moveBand("com.apple.Music", -1, to: 3)
        XCTAssertEqual(m.prefs["com.apple.Music"]?.bands, want, "no such band")
        m.setLevel("com.apple.Music", 0.5)
        XCTAssertEqual(f.scaled.values.first?.gain, MixerText.gain(0.5))
        XCTAssertEqual(f.scaled.values.first?.eq, want, "custom with volume")
        m.toggle("com.apple.Music")
        XCTAssertTrue(f.scaled.isEmpty, "custom with mute: only the gain-0 tap")
        m.toggle("com.apple.Music")
        XCTAssertEqual(f.scaled.values.first?.eq, want, "back with its bands")
    }

    func testSavedCustomBandsLoad() {
        let (f, m) = setup()
        m.load([
            MixerAppSetting(bundleId: "com.apple.Music", level: 100, muted: false, eq: .custom, bands: [3, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
            MixerAppSetting(bundleId: "com.google.Chrome", level: 100, muted: false, eq: .custom, bands: [1, 2]),
        ])
        m.show()
        XCTAssertEqual(f.scaled.values.first { $0.objects == [1] }?.eq, [3, 0, 0, 0, 0, 0, 0, 0, 0, 0])
        XCTAssertNil(m.prefs["com.google.Chrome"]?.eq, "a wrong band count follows all apps")
    }

    func testSameAsAllAppsFollowsTheSystemEQ() {
        let (f, m) = setup()
        m.show()
        m.setLevel("com.apple.Music", 0.5)
        m.setGlobalEQ(EqPreset.vocal.gains)
        XCTAssertEqual(f.scaled.values.first?.eq, EqPreset.vocal.gains)
        m.setGlobalEQ(EqPreset.loudness.gains)
        XCTAssertEqual(f.scaled.values.first?.eq, EqPreset.loudness.gains, "a system EQ change follows")
        m.setEQ("com.apple.Music", .bassBoost)
        m.setGlobalEQ(EqPreset.vocal.gains)
        XCTAssertEqual(f.scaled.values.first?.eq, EqPreset.bassBoost.gains, "its own does not")
    }

    func testEQLabels() {
        XCTAssertEqual(EqualizerText.choice(nil), "All apps")
        XCTAssertEqual(EqualizerText.choice(.flat), "Off")
        XCTAssertEqual(EqualizerText.choice(.bassBoost), "Bass")
        XCTAssertEqual(EqualizerText.choice(.custom), "Custom")
    }

    func testOwnEQWithMute() {
        let (f, m) = setup()
        m.show()
        m.setEQ("com.apple.Music", .loudness)
        m.toggle("com.apple.Music")
        XCTAssertTrue(f.scaled.isEmpty, "muted: only the gain-0 tap")
        XCTAssertEqual(f.live.count, 1)
        m.toggle("com.apple.Music")
        XCTAssertEqual(f.scaled.values.first?.eq, EqPreset.loudness.gains, "unmuted with its EQ")
        m.reset("com.apple.Music")
        XCTAssertTrue(f.scaled.isEmpty && f.live.isEmpty)
        XCTAssertNil(m.prefs["com.apple.Music"])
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
        XCTAssertEqual(MixerText.gain(2), 1)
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
        let room = NPanel.topicListWidth - NSpace.s - 2 * NSpace.m - 16 - NSpace.s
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
