import AppKit
import Carbon.HIToolbox
import CAudioEQ
import CoreAudio
import SwiftUI
import XCTest

@testable import LiteNotchUI

/// Records starts, loads and stops; never touches real audio.
final class FakeEqualizer: EqualizerSystem {
    var device: AudioObjectID? = 1
    var rate: Double = 48000
    var refuse: MixerError?
    var starts: [[AudioObjectID]] = []
    var loads: [[Float]] = []
    var stops = 0
    var changed: (() -> Void)?
    var live = false

    func outputDevice() -> AudioObjectID? { device }
    func start(excluding: [AudioObjectID]) throws -> Double {
        if let refuse { throw refuse }
        starts.append(excluding)
        live = true
        return rate
    }
    func sampleRate() -> Double? { live ? rate : nil }
    func load(_ coefficients: [Float]) { loads.append(coefficients) }
    func stop() {
        stops += 1
        live = false
    }
    func watch(_ changed: @escaping () -> Void) { self.changed = changed }
    func unwatch() { changed = nil }
    var heardSound = true
    var others = false
    func heard() -> Bool { heardSound }
    func playing(excluding: [AudioObjectID]) -> Bool { others }
}

@MainActor
final class EqualizerTests: XCTestCase {
    /// All apps on a user preset with these bands.
    private func on(_ bands: [Int]) -> EqConfig {
        EqConfig(all: "u1", presets: [EqUserPreset(id: "u1", name: "Mine", bands: bands)])
    }
    private func all(_ p: EqPreset) -> EqConfig { EqConfig(all: p.rawValue, presets: []) }

    // MARK: Math

    func testAZeroBandIsIdentity() {
        XCTAssertEqual(EQMath.peaking(0, freq: 1000, rate: 48000), .identity)
        XCTAssertEqual(EQMath.peaking(6, freq: 16000, rate: 32000), .identity, "above 0.45 of the rate it would alias")
        XCTAssertEqual(EQMath.peaking(6, freq: 100, rate: 0), .identity)
    }

    func testAPeakingBandsResponseAtItsCentreIsItsGain() {
        for rate in [44100.0, 48000, 96000] {
            for (f, g) in [(32.0, 12.0), (1000, -6), (8000, 3), (16000, -12)] {
                let b = EQMath.peaking(g, freq: f, rate: rate)
                XCTAssertEqual(b.responseDB(f, rate: rate), g, accuracy: 0.01, "\(f) Hz at \(rate)")
                XCTAssertEqual(b.responseDB(f / 16, rate: rate), 0, accuracy: 0.6, "far below, nearly flat")
            }
        }
        // Known value (RBJ cookbook, +6 dB at 1 kHz, 48 kHz, Q 1.41).
        let b = EQMath.peaking(6, freq: 1000, rate: 48000)
        XCTAssertEqual(b.b0, 1.03158, accuracy: 0.00005)
        XCTAssertEqual(b.a1, b.b1, accuracy: 1e-12)
    }

    func testPreGainIsTheLargestBoost() {
        XCTAssertEqual(EQMath.preGainDB([6, 5, 0, -12]), -6)
        XCTAssertEqual(EQMath.preGainDB([-3, -1]), 0, "cuts need no headroom")
        XCTAssertEqual(EQMath.preGainDB([]), 0)
        let c = EQMath.coefficients([12, 0, 0, 0, 0, 0, 0, 0, 0, 0], rate: 48000)
        XCTAssertEqual(c.count, 51)
        XCTAssertEqual(Double(c[50]), pow(10, -12.0 / 20), accuracy: 1e-6)
        XCTAssertEqual(Array(c[5..<10]), [1, 0, 0, 0, 0], "a 0 dB band is identity")
        XCTAssertEqual(EQMath.coefficients([99] + Array(repeating: 0, count: 9), rate: 48000)[50], c[50], "clamped to 12")
    }

    func testThePresetTables() {
        for p in EqPreset.allCases {
            XCTAssertEqual(p.gains.count, SettingsLimits.eqBands, "\(p)")
            XCTAssertTrue(p.gains.allSatisfy { SettingsLimits.eqDB.contains($0) }, "\(p)")
        }
        XCTAssertEqual(EqPreset.flat.gains, Array(repeating: 0, count: 10))
        XCTAssertGreaterThan(EqPreset.bassBoost.gains[0], 0)
        XCTAssertGreaterThan(EqPreset.trebleBoost.gains[9], 0)
        XCTAssertEqual(Set(EqPreset.allCases.map(\.gains)).count, EqPreset.allCases.count, "no two alike")
    }

    func testWhenATapIsNeeded() {
        XCTAssertNil(EqLibrary.allBands(.default), "off")
        XCTAssertNil(EqLibrary.allBands(on(Array(repeating: 0, count: 10))), "on but flat")
        XCTAssertNil(EqLibrary.allBands(all(.flat)))
        XCTAssertNil(EqLibrary.allBands(EqConfig(all: "gone", presets: [])), "an unknown preset is off")
        XCTAssertEqual(EqLibrary.allBands(on([0, 0, 0, 0, 0, 0, 0, 0, 0, -1])), [0, 0, 0, 0, 0, 0, 0, 0, 0, -1])
    }

    // MARK: Loudness

    func testKWeightingFollowsBS1770() {
        XCTAssertEqual(EQMath.kWeightDB(1000), 0, accuracy: 0.7, "about 0 dB at 1 kHz")
        XCTAssertEqual(EQMath.kWeightDB(10000), 4, accuracy: 0.8, "the +4 dB shelf")
        XCTAssertEqual(EQMath.kWeightDB(100), -0.7, accuracy: 0.8)
        XCTAssertLessThan(EQMath.kWeightDB(20), -5, "rolled off below ~100 Hz")
    }

    func testLoudnessCompensation() {
        let flat = Array(repeating: 0, count: 10)
        XCTAssertEqual(EQMath.compensationDB(flat), 0, "Flat: exactly 0, matched")
        XCTAssertEqual(EQMath.preGainDB(flat), 0, "and not")
        let up6 = Array(repeating: 6, count: 10)
        // About −6: the ten overlapping peaks add a little ripple between centres (−7.2 measured).
        XCTAssertEqual(EQMath.compensationDB(up6), -6, accuracy: 1.5)
        XCTAssertEqual(EQMath.preGainDB(up6), -6)
        var low = flat
        low[0] = 6
        var mid = flat
        mid[5] = 6
        XCTAssertLessThan(EQMath.compensationDB(low), 0)
        XCTAssertLessThan(abs(EQMath.compensationDB(low)), abs(EQMath.compensationDB(mid)), "K-weighting discounts the lows")
        var last = Double.infinity
        for v in -12...12 {
            var g = flat
            g[5] = v
            let c = EQMath.compensationDB(g)
            XCTAssertLessThanOrEqual(c, last + 1e-9, "monotonic at \(v)")
            last = c
        }
        XCTAssertEqual(EQMath.compensationDB(Array(repeating: -12, count: 10)), 6, "clamped at +6")
        XCTAssertEqual(EQMath.compensationDB(Array(repeating: 12, count: 10)), -12, "clamped at −12")
        let on = EQMath.coefficients(up6, rate: 48000, match: true)
        XCTAssertEqual(Double(on[50]), pow(10, EQMath.compensationDB(up6) / 20), accuracy: 1e-6)
    }

    func testTheSwitchRoundTripsAndDefaultsOn() throws {
        let old = try JSONDecoder().decode(EqConfig.self, from: Data(#"{"all":null,"presets":[]}"#.utf8))
        XCTAssertTrue(old.matchLoudness, "an old file matches loudness")
        var c = EqConfig.default
        c.matchLoudness = false
        XCTAssertEqual(try JSONDecoder().decode(EqConfig.self, from: JSONEncoder().encode(c)), c)
        let f = FakeEqualizer()
        let e = Equalizer(system: f)
        e.set(all(.bassBoost))
        XCTAssertEqual(f.loads.last, EQMath.coefficients(EqPreset.bassBoost.gains, rate: 48000, match: true))
        var off = all(.bassBoost)
        off.matchLoudness = false
        e.set(off)
        XCTAssertEqual(f.loads.last, EQMath.coefficients(EqPreset.bassBoost.gains, rate: 48000, match: false), "the switch reloads")
        let fm = FakeMixer()
        let m = VolumeMixer(system: fm, defaults: MixerTests.defaults())
        m.setLibrary(off)
        XCTAssertFalse(fm.match, "the mixer's paths follow")
    }

    // MARK: A tap that hears nothing

    private func silentEQ(heard: Bool, others: Bool) -> (FakeEqualizer, Equalizer, () -> Void) {
        let f = FakeEqualizer()
        f.heardSound = heard
        f.others = others
        let e = Equalizer(system: f)
        var pending: [() -> Void] = []
        e.after = { _, run in pending.append(run) }
        e.set(all(.bassBoost))
        return (
            f, e,
            {
                pending.forEach { $0() }; pending = []
            }
        )
    }

    /// Reported: the EQ on, all sound gone (no permission: the tap gave zeros while muting every app).
    func testATapThatHearsNothingWhileAppsPlayIsUndone() {
        let (f, e, run) = silentEQ(heard: false, others: true)
        XCTAssertTrue(e.running)
        run()
        XCTAssertFalse(e.running)
        XCTAssertFalse(f.live, "the tap and its aggregate are gone")
        XCTAssertTrue(e.needsPermission)
        XCTAssertEqual(e.problem, EqualizerText.failed)
        e.update()
        XCTAssertEqual(f.starts.count, 1, "no retry on its own")
        e.set(EqConfig.default)
        e.set(all(.bassBoost))
        XCTAssertEqual(f.starts.count, 2, "turning it on again tries again")
    }

    func testATapIsKeptWhileNothingPlays() {
        let (f, e, run) = silentEQ(heard: false, others: false)
        run()
        XCTAssertTrue(e.running && f.live)
        XCTAssertNil(e.problem)
    }

    func testATapThatHearsSoundIsKept() {
        let (f, e, run) = silentEQ(heard: true, others: true)
        run()
        XCTAssertTrue(e.running && f.live)
        XCTAssertNil(e.problem)
    }

    /// The C side: only the tap's input counts, so a muted path (gain 0) still hears.
    func testTheIOProcHearsTheInputNotTheOutput() throws {
        let e = try XCTUnwrap(lneq_new())
        defer { lneq_free(e) }
        lneq_set_gain(e, 0)
        var input = [Float](repeating: 0, count: 512)
        var output = [Float](repeating: 0, count: 512)
        func run() {
            input.withUnsafeMutableBytes { i in
                output.withUnsafeMutableBytes { o in
                    var inList = AudioBufferList(
                        mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: 2, mDataByteSize: UInt32(i.count), mData: i.baseAddress))
                    var outList = AudioBufferList(
                        mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: 2, mDataByteSize: UInt32(o.count), mData: o.baseAddress))
                    _ = lneq_mix_ioproc(0, nil, &inList, nil, &outList, nil, UnsafeMutableRawPointer(e))
                }
            }
        }
        run()
        XCTAssertEqual(lneq_heard(e), 0, "zeros are not heard")
        input[7] = 0.2
        run()
        XCTAssertEqual(lneq_heard(e), 1, "heard, though muted at gain 0")
    }

    // MARK: Library

    func testCreatingRenamingAndDuplicatingKeepNamesUniqueAndCapped() throws {
        var c = EqConfig.default
        let (c1, a) = try XCTUnwrap(EqLibrary.create("Mine", bands: [40, -40], in: c))
        XCTAssertEqual(c1.presets.first?.bands, [12, -12, 0, 0, 0, 0, 0, 0, 0, 0], "clamped, made ten")
        XCTAssertTrue(a.hasPrefix("u-") && a.count <= 40 && a.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" })
        let (c2, b) = try XCTUnwrap(EqLibrary.create("mine", bands: [], in: c1))
        XCTAssertEqual(c2.presets.last?.name, "mine 2", "unique, case ignored")
        XCTAssertNotEqual(a, b)
        c = EqLibrary.rename(b, to: "  " + String(repeating: "x", count: 60), in: c2)
        XCTAssertEqual(c.presets.last?.name.count, SettingsLimits.eqNameMax)
        XCTAssertEqual(EqLibrary.rename(b, to: "Mine", in: c).presets.last?.name, "Mine 2", "not the other's name")
        XCTAssertEqual(EqLibrary.rename(a, to: "Mine", in: c).presets.first?.name, "Mine", "its own name is free")
        XCTAssertEqual(EqLibrary.rename("vocal", to: "X", in: c), c, "a built-in keeps its name")
        let (c3, d) = try XCTUnwrap(EqLibrary.duplicate("vocal", in: c))
        XCTAssertEqual(EqLibrary.name(d, in: c3), "Vocal copy")
        XCTAssertEqual(EqLibrary.bands(d, in: c3), EqPreset.vocal.gains)
        XCTAssertNil(EqLibrary.duplicate("gone", in: c))
        let full = EqConfig(all: nil, presets: (0..<100).map { EqUserPreset(id: "p\($0)", name: "\($0)", bands: []) })
        XCTAssertNil(EqLibrary.create("One more", bands: [], in: full), "at the cap of 100")
        XCTAssertNil(EqLibrary.duplicate("vocal", in: full))
    }

    func testDeletingTurnsAllAppsOffAndBandsStayInRange() {
        let c = on([1, 2, 3, 4, 5, 6, 7, 8, 9, 10])
        XCTAssertEqual(EqLibrary.delete("u1", in: c), .default)
        XCTAssertEqual(EqLibrary.delete("vocal", in: all(.vocal)), all(.vocal), "a built-in cannot go")
        XCTAssertEqual(EqLibrary.setBand("u1", 0, to: 99, in: c).presets[0].bands[0], 12)
        XCTAssertEqual(EqLibrary.setBand("u1", 10, to: 3, in: c), c, "no such band")
        XCTAssertEqual(EqLibrary.setBand("bass_boost", 0, to: 3, in: c), c, "a built-in never changes")
    }

    // MARK: Graph

    func testGraphPointsToDBAndBack() {
        let w: CGFloat = 300
        let h: CGFloat = 112
        for db in -12...12 {
            XCTAssertEqual(EQGraphMath.db(atY: EQGraphMath.y(Double(db), height: h), height: h), db)
        }
        for i in 0..<10 { XCTAssertEqual(EQGraphMath.point(atX: EQGraphMath.x(i, width: w), width: w), i) }
        XCTAssertEqual(EQGraphMath.y(0, height: h), h / 2, "0 dB in the middle")
        XCTAssertEqual(EQGraphMath.db(atY: -50, height: h), 12, "above the top: clamped")
        XCTAssertEqual(EQGraphMath.db(atY: h + 50, height: h), -12)
        XCTAssertEqual(EQGraphMath.point(atX: -20, width: w), 0)
        XCTAssertEqual(EQGraphMath.point(atX: w + 20, width: w), 9)
        XCTAssertEqual(EQGraphMath.x(0, width: w), EQGraphMath.inset)
        XCTAssertEqual(EQGraphMath.x(9, width: w), w - EQGraphMath.inset)
        XCTAssertFalse(EQGraphMath.curve(EqPreset.vocal.gains, size: CGSize(width: w, height: h)).isEmpty)
    }

    /// The C filter itself: a +12 dB band at 1 kHz with the pre-gain is ~0 dB there, and a 0 dB EQ passes samples unchanged.
    func testTheRealtimeFilterMatchesTheMath() throws {
        let e = try XCTUnwrap(lneq_new())
        defer { lneq_free(e) }
        let rate = 48000.0
        func run(_ f: Double) -> Double {
            let n = 9600
            var buf = (0..<n * 2).map { i in Float(sin(Double(i / 2) * 2 * .pi * f / rate)) }
            buf.withUnsafeMutableBufferPointer { lneq_run(e, $0.baseAddress, UInt32(n), 2, 0) }
            let tail = stride(from: n, to: n * 2, by: 2).map { Double(buf[$0]) }
            return 20 * log10(tail.map(abs).max()!)
        }
        XCTAssertEqual(run(1000), 0, accuracy: 0.01, "flat at first")
        var gains = Array(repeating: 0, count: 10)
        gains[5] = 12
        EQMath.coefficients(gains, rate: rate).withUnsafeBufferPointer { lneq_load(e, $0.baseAddress) }
        XCTAssertEqual(run(1000), 0, accuracy: 0.2, "+12 at the centre, −12 pre-gain")
        XCTAssertEqual(run(64), -12, accuracy: 0.3, "far away only the pre-gain")
    }

    // MARK: Controller

    func testOffOrFlatRunsNothing() {
        let f = FakeEqualizer()
        let e = Equalizer(system: f)
        e.set(.default)
        e.set(on(Array(repeating: 0, count: 10)))
        XCTAssertTrue(f.starts.isEmpty)
        XCTAssertFalse(e.running)
    }

    func testOnStartsLoadsAndTurningOffStops() {
        let f = FakeEqualizer()
        let e = Equalizer(system: f)
        e.set(all(.bassBoost))
        XCTAssertEqual(f.starts.count, 1)
        XCTAssertEqual(f.loads.last, EQMath.coefficients(EqPreset.bassBoost.gains, rate: 48000, match: true))
        XCTAssertNotNil(f.changed, "listens while running")
        e.set(all(.vocal))
        XCTAssertEqual(f.starts.count, 1, "a new preset only reloads")
        XCTAssertEqual(f.loads.count, 2)
        e.set(all(.flat))
        XCTAssertFalse(e.running)
        XCTAssertEqual(f.stops, 1)
        XCTAssertNil(f.changed)
    }

    func testADeviceChangeRestartsAndARateChangeRecomputes() {
        let f = FakeEqualizer()
        let e = Equalizer(system: f)
        e.set(on([3, 0, 0, 0, 0, 0, 0, 0, 0, 0]))
        f.rate = 44100
        f.changed?()
        XCTAssertEqual(f.starts.count, 1)
        XCTAssertEqual(e.rate, 44100)
        XCTAssertEqual(f.loads.last, EQMath.coefficients([3, 0, 0, 0, 0, 0, 0, 0, 0, 0], rate: 44100, match: true))
        f.device = 2
        f.changed?()
        XCTAssertEqual(f.starts.count, 2, "a new output: remade")
        XCTAssertEqual(f.stops, 1)
    }

    /// The same strings as the core's `a_thai_name_is_cut_by_scalars_as_the_shell_cuts_it`.
    func testAThaiNameIsCutAsTheCoreCutsIt() {
        let thai = String(repeating: "\u{0E17}\u{0E35}\u{0E48}", count: 15)
        let want = String(repeating: "\u{0E17}\u{0E35}\u{0E48}", count: 13) + "\u{0E17}"
        XCTAssertEqual(EqLibrary.uniqueName(thai, in: EqConfig.default), want)
        XCTAssertEqual(EqLibrary.uniqueName(want, in: EqConfig.default), want)
        XCTAssertEqual(EqLibrary.cut("\u{1F600}\u{1F44D}\u{1F3FD}", 2), "\u{1F600}\u{1F44D}", "emoji by scalars too")
    }

    func testAFailedRestartKeepsWatchingAndRecovers() {
        let f = FakeEqualizer()
        let e = Equalizer(system: f)
        e.set(on([3, 0, 0, 0, 0, 0, 0, 0, 0, 0]))
        f.device = nil
        f.refuse = .refused(-1)
        f.changed?()
        XCTAssertFalse(e.running)
        f.device = 1
        f.refuse = nil
        f.changed?()
        XCTAssertTrue(e.running, "the device came back: started again")
        XCTAssertNil(e.problem)
        f.refuse = .refused(-1)
        e.exclude([7])
        XCTAssertFalse(e.running)
        f.refuse = nil
        f.changed?()
        XCTAssertTrue(e.running, "a refused restart after an exclude change recovers too")
        XCTAssertNil(e.problem)
        XCTAssertEqual(f.starts.last, [7])
    }

    func testMixerTapsAreLeftOutAndChangeRestarts() {
        let f = FakeEqualizer()
        let e = Equalizer(system: f)
        e.exclude([7])
        e.set(on([0, 0, 0, 0, 0, 0, 0, 0, 0, 2]))
        XCTAssertEqual(f.starts, [[7]])
        e.exclude([7])
        XCTAssertEqual(f.starts.count, 1, "the same set changes nothing")
        e.exclude([9, 7, 9])
        XCTAssertEqual(f.starts.last, [7, 9])
    }

    func testTheMixerReportsItsTaps() {
        let f = FakeMixer()
        f.app(10, "com.apple.Music", "Music")
        f.procs = [AudioProcess(object: 1, pid: 10, bundleID: "com.apple.Music", playing: true)]
        let m = VolumeMixer(system: f, defaults: MixerTests.defaults())
        var seen: [[AudioObjectID]] = []
        m.onTaps = { seen.append($0) }
        m.show()
        m.setLevel("com.apple.Music", 0.5)
        m.toggle("com.apple.Music")
        m.toggle("com.apple.Music")
        m.setLevel("com.apple.Music", 1)
        XCTAssertEqual(seen.first, [])
        XCTAssertEqual(seen.last, [])
        XCTAssertTrue(seen.contains([1]))
    }

    func testARefusalSaysWhyAndNeverCrashes() {
        let f = FakeEqualizer()
        f.refuse = .refused(-1)
        let e = Equalizer(system: f)
        e.set(on([1, 0, 0, 0, 0, 0, 0, 0, 0, 0]))
        XCTAssertFalse(e.running)
        XCTAssertEqual(e.problem, EqualizerText.failed)
        XCTAssertTrue(e.needsPermission)
        f.refuse = nil
        e.set(on([2, 0, 0, 0, 0, 0, 0, 0, 0, 0]))
        XCTAssertTrue(e.running)
        XCTAssertNil(e.problem)
        f.refuse = .unsupported
        e.stop()
        e.set(on([3, 0, 0, 0, 0, 0, 0, 0, 0, 0]))
        XCTAssertEqual(e.problem, EqualizerText.tooOld)
        e.set(.default)
        XCTAssertNil(e.problem, "off clears it")
    }

    // MARK: Page

    private var keep: [AppModel] = []

    private func page(_ eq: EqConfig? = nil) throws -> (MockBridge, PanelState) {
        let bridge = MockBridge()
        let model = AppModel(bridge: bridge)
        var vm = try fixture("utilities")
        vm.settings.mac.enabled = true
        vm.settings.eq = eq ?? on([0, 0, 0, 0, 0, 0, 0, 0, 0, 0])
        model.apply(vm)
        keep.append(model)
        model.primary.open()
        model.primary.app?.equalizer = Equalizer(system: FakeEqualizer())
        return (bridge, model.primary)
    }

    /// The `eq` of the last settings sent.
    private func lastEq(_ b: MockBridge) -> EqConfig? {
        b.sent.compactMap { json -> EqConfig? in
            guard let o = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
                o["cmd"] as? String == "set_settings", let s = o["settings"] as? [String: Any], let eq = s["eq"],
                let data = try? JSONSerialization.data(withJSONObject: eq)
            else { return nil }
            return try? JSONDecoder().decode(EqConfig.self, from: data)
        }.last
    }

    func testEditingABuiltInMakesACopyAndNeverChangesIt() throws {
        let (b, p) = try page()
        p.eqSelect("bass_boost")
        p.eqSetBand(9, 7)
        XCTAssertNil(lastEq(b), "nothing sent: a built-in never changes")
        XCTAssertEqual(p.eqShownBands[9], 7, "the edit shows")
        p.eqSetBand(9, 0)
        XCTAssertNil(p.eqDraft, "back on the built-in's own value: no edit")
        p.eqSetBand(9, 7)
        p.eqSaveDraft()
        let c = try XCTUnwrap(lastEq(b))
        let copy = try XCTUnwrap(c.presets.last)
        XCTAssertEqual(copy.name, "Bass boost copy")
        XCTAssertEqual(copy.bands, EqPreset.bassBoost.gains.enumerated().map { $0.offset == 9 ? 7 : $0.element })
        XCTAssertEqual(p.eqPreset, copy.id, "the copy is shown")
        XCTAssertNil(p.eqDraft)
        XCTAssertEqual(EqPreset.bassBoost.gains[9], 0)
    }

    func testEditingAUserPresetSendsItAtOnce() throws {
        let (b, p) = try page()
        p.eqSelect("u1")
        p.eqSetBand(3, 40)
        XCTAssertEqual(lastEq(b)?.presets.first?.bands[3], 12, "clamped")
        XCTAssertNil(p.eqDraft)
    }

    func testDeleteTakesTwoSteps() throws {
        let (b, p) = try page()
        p.eqSelect("u1")
        let t = Date()
        XCTAssertFalse(p.eqDelete(at: t), "the first click arms")
        XCTAssertTrue(p.eqDeleteArmed)
        XCTAssertNil(lastEq(b))
        XCTAssertTrue(p.eqDelete(at: t.addingTimeInterval(1)), "the second deletes")
        XCTAssertEqual(lastEq(b), .default, "and All apps on it goes Off")
        XCTAssertNil(p.eqPreset)
        p.eqSelect("u1")
        XCTAssertFalse(p.eqDelete(at: t))
        XCTAssertFalse(p.eqDelete(at: t.addingTimeInterval(ConfirmGate.window + 1)), "too late: armed again, not deleted")
        p.eqSelect("vocal")
        XCTAssertFalse(p.eqDelete(at: t), "a built-in cannot be deleted")
        XCTAssertFalse(p.eqDelete(at: t.addingTimeInterval(1)))
    }

    func testKeysPickAPointAndMoveIt() throws {
        let (b, p) = try page()
        p.selectTab(.mac)
        p.utilityPane = .eq
        p.eqSelect("u1")
        XCTAssertTrue(p.pageContext.eq)
        XCTAssertEqual(PageKeys.action(.left, p.pageContext), .eqPoint(-1))
        XCTAssertEqual(PageKeys.action(.up, p.pageContext), .eqNudge(1))
        XCTAssertTrue(p.pageKey(.left))
        XCTAssertEqual(p.eqPoint, 0, "clamped at the first")
        for _ in 0..<12 { _ = p.pageKey(.right) }
        XCTAssertEqual(p.eqPoint, 9, "clamped at the last")
        XCTAssertTrue(p.pageKey(.up))
        XCTAssertEqual(lastEq(b)?.presets.first?.bands[9], 1, "1 dB up")
        XCTAssertTrue(PageKeys.help(p.pageContext).contains { $0.what == "Pick a point" })
        p.utilityPane = .mixer
        XCTAssertNil(PageKeys.action(.left, p.pageContext), "elsewhere ← → still change tab")
        XCTAssertEqual(PageKeys.key(keyCode: kVK_LeftArrow, characters: nil, flags: []), .left)
        XCTAssertNil(PageKeys.key(keyCode: kVK_LeftArrow, characters: nil, flags: .command))
    }

    // MARK: Drawn

    func testThePageDrawsInBothSchemes() throws {
        let (_, p) = try page(on([3, 0, -2, 0, 5, 0, 0, 4, 0, -6]))
        let refused = FakeEqualizer()
        refused.refuse = .refused(-1)
        let failing = Equalizer(system: refused)
        failing.set(on([1, 0, 0, 0, 0, 0, 0, 0, 0, 0]))
        let states: [(String, Equalizer, () -> Void)] = [
            ("user", Equalizer(system: FakeEqualizer()), { p.eqSelect("u1") }),
            ("builtin", Equalizer(system: FakeEqualizer()), { p.eqSelect("bass_boost") }),
            ("draft", Equalizer(system: FakeEqualizer()), { p.eqSetBand(0, 12) }),
            (
                "armed", Equalizer(system: FakeEqualizer()),
                {
                    p.eqSelect("u1")
                    p.eqDelete()
                }
            ),
            ("failed", failing, {}),
        ]
        for (name, e, setUp) in states {
            setUp()
            for scheme in [ColorScheme.dark, .light] {
                let view = EqualizerRows(equalizer: e, model: p).padding(.horizontal, NSpace.l)
                    .tileBackground(squircle(NB.radiusTile))
                    .frame(width: 446).padding(NSpace.l).background(scheme == .dark ? Color.black : Color.white)
                    .environment(\.colorScheme, scheme)
                let image = ImageRenderer(content: view)
                image.scale = 2
                XCTAssertNotNil(image.nsImage, name)
                if let dir = ProcessInfo.processInfo.environment["LITENOTCH_SHOT_DIR"], let tiff = image.nsImage?.tiffRepresentation,
                    let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])
                {
                    try png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("eq-\(name)-\(scheme).png"))
                }
            }
        }
    }

    /// Reported: every preset silenced everything. An output device with its own
    /// input streams (a headset's microphone) puts them before the tap's stereo
    /// stream in the aggregate's input, and the IOProc played the first buffer.
    func testTheTapIsTheLastInputBufferNotTheOutputDevicesMicrophone() throws {
        let e = try XCTUnwrap(lneq_new())
        defer { lneq_free(e) }
        EQMath.coefficients(EqPreset.bassBoost.gains, rate: 48000, match: true).withUnsafeBufferPointer {
            lneq_load(e, $0.baseAddress)
        }
        let n = 4800
        var mic = [Float](repeating: 0, count: n)
        var tap = (0..<n * 2).map { i in Float(0.3 * sin(Double(i / 2) * 2 * .pi * 1000 / 48000)) }
        var out = [Float](repeating: 0, count: n * 2)
        let input = AudioBufferList.allocate(maximumBuffers: 2)
        defer { free(input.unsafeMutablePointer) }
        mic.withUnsafeMutableBytes { m in
            tap.withUnsafeMutableBytes { t in
                out.withUnsafeMutableBytes { o in
                    input[0] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(m.count), mData: m.baseAddress)
                    input[1] = AudioBuffer(mNumberChannels: 2, mDataByteSize: UInt32(t.count), mData: t.baseAddress)
                    var output = AudioBufferList(
                        mNumberBuffers: 1,
                        mBuffers: AudioBuffer(mNumberChannels: 2, mDataByteSize: UInt32(o.count), mData: o.baseAddress))
                    for _ in 0..<4 { _ = lneq_ioproc(0, nil, input.unsafePointer, nil, &output, nil, UnsafeMutableRawPointer(e)) }
                }
            }
        }
        XCTAssertGreaterThan(out.map(abs).max() ?? 0, 0.1, "the tap reaches the output")
    }
}
