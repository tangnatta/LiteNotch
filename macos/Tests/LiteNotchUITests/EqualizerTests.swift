import AppKit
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
}

@MainActor
final class EqualizerTests: XCTestCase {
    private func on(_ bands: [Int], preset: EqPreset = .custom) -> EqConfig {
        EqConfig(enabled: true, preset: preset, bands: bands)
    }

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
        for p in EqPreset.allCases where p != .custom {
            let g = try! XCTUnwrap(p.gains)
            XCTAssertEqual(g.count, SettingsLimits.eqBands, "\(p)")
            XCTAssertTrue(g.allSatisfy { SettingsLimits.eqDB.contains($0) }, "\(p)")
        }
        XCTAssertEqual(EqPreset.flat.gains, Array(repeating: 0, count: 10))
        XCTAssertNil(EqPreset.custom.gains)
        XCTAssertGreaterThan(EqPreset.bassBoost.gains![0], 0)
        XCTAssertGreaterThan(EqPreset.trebleBoost.gains![9], 0)
        XCTAssertEqual(EqPreset.allCases.compactMap(\.gains).count, Set(EqPreset.allCases.compactMap(\.gains)).count, "no two alike")
        let d = try! JSONDecoder().decode([EqPreset].self, from: Data(#"["vocal","jazz"]"#.utf8))
        XCTAssertEqual(d, [.vocal, .custom], "unknown loads as custom")
    }

    func testChoosingAndMovingBands() {
        let c = EqualizerRows.choose(.vocal, in: .default)
        XCTAssertEqual(c.bands, EqPreset.vocal.gains)
        XCTAssertEqual(c.preset, .vocal)
        let moved = EqualizerRows.move(0, to: 40, in: c)
        XCTAssertEqual(moved.bands[0], 12)
        XCTAssertEqual(moved.preset, .custom)
        XCTAssertEqual(EqualizerRows.move(0, to: -2, in: moved).preset, .vocal, "back on the preset's own value")
        XCTAssertEqual(EqualizerRows.move(10, to: 3, in: c), c, "no such band")
    }

    func testWhenATapIsNeeded() {
        XCTAssertFalse(EQMath.needsTap(.default))
        XCTAssertFalse(EQMath.needsTap(on(Array(repeating: 0, count: 10))), "on but flat")
        XCTAssertFalse(EQMath.needsTap(EqConfig(enabled: false, preset: .bassBoost, bands: EqPreset.bassBoost.gains!)))
        XCTAssertTrue(EQMath.needsTap(on([0, 0, 0, 0, 0, 0, 0, 0, 0, -1])))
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
        e.set(EqualizerRows.choose(.bassBoost, in: on([])))
        XCTAssertEqual(f.starts.count, 1)
        XCTAssertEqual(f.loads.last, EQMath.coefficients(EqPreset.bassBoost.gains!, rate: 48000))
        XCTAssertNotNil(f.changed, "listens while running")
        e.set(EqualizerRows.choose(.vocal, in: on([])))
        XCTAssertEqual(f.starts.count, 1, "a new preset only reloads")
        XCTAssertEqual(f.loads.count, 2)
        e.set(EqualizerRows.choose(.flat, in: on([])))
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
        XCTAssertEqual(f.loads.last, EQMath.coefficients([3, 0, 0, 0, 0, 0, 0, 0, 0, 0], rate: 44100))
        f.device = 2
        f.changed?()
        XCTAssertEqual(f.starts.count, 2, "a new output: remade")
        XCTAssertEqual(f.stops, 1)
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

    // MARK: Scope

    private func scopedMixer() -> (FakeMixer, VolumeMixer) {
        let f = FakeMixer()
        f.app(10, "com.apple.Music", "Music")
        f.procs = [AudioProcess(object: 1, pid: 10, bundleID: "com.apple.Music", playing: true)]
        let m = VolumeMixer(system: f, defaults: MixerTests.defaults())
        m.show()
        return (f, m)
    }

    func testTheScopeIsAllAppsUnlessAListedAppIsChosen() {
        let (_, m) = scopedMixer()
        XCTAssertNil(EqualizerRows.scoped(m), "all apps by default")
        m.eqScope = "com.apple.Music"
        XCTAssertEqual(EqualizerRows.scoped(m)?.name, "Music")
        m.eqScope = "com.gone.app"
        XCTAssertNil(EqualizerRows.scoped(m), "an app no longer listed shows all apps")
    }

    func testResetIsPerScope() {
        let (_, m) = scopedMixer()
        var sent: EqConfig?
        let all = EqualizerRows.choose(.bassBoost, in: on([]))
        m.setEQ("com.apple.Music", .vocal)
        m.setLevel("com.apple.Music", 0.5)
        m.eqScope = "com.apple.Music"
        // The app's Reset: back to all apps', the level kept, the system EQ untouched.
        m.setEQ("com.apple.Music", nil)
        XCTAssertNil(m.prefs["com.apple.Music"]?.eq)
        XCTAssertEqual(m.level("com.apple.Music"), 0.5)
        XCTAssertNil(sent)
        // All apps' Reset: flat, the switch kept.
        let flat = EqualizerRows.choose(.flat, in: all)
        sent = flat
        XCTAssertEqual(sent?.bands, Array(repeating: 0, count: 10))
        XCTAssertTrue(sent?.enabled == true)
        for scheme in [ColorScheme.dark, .light] {
            for scope in [nil, "com.apple.Music"] {
                m.eqScope = scope
                let image = ImageRenderer(content: EqualizerReset(eq: all, send: { _ in }, mixer: m).environment(\.colorScheme, scheme))
                XCTAssertNotNil(image.nsImage)
            }
        }
    }

    func testThePageHasNoMixerNoteAndTheMixerNoEQSwitch() {
        let (_, m) = scopedMixer()
        let rows = MixerRows(mixer: m, selected: nil)
        XCTAssertNil(rows.openEQ, "no equalizer wired: the label does nothing")
        XCTAssertFalse(Mirror(reflecting: rows).children.contains { $0.label == "equalizer" }, "the mixer page holds no equalizer switch")
    }

    // MARK: Drawn

    func testThePageDrawsInBothSchemes() throws {
        let f = FakeEqualizer()
        let refused = FakeEqualizer()
        refused.refuse = .refused(-1)
        let failing = Equalizer(system: refused)
        failing.set(on([1, 0, 0, 0, 0, 0, 0, 0, 0, 0]))
        let states: [(String, Equalizer, EqConfig)] = [
            ("off", Equalizer(system: f), .default),
            ("bass", Equalizer(system: f), EqualizerRows.choose(.bassBoost, in: on([]))),
            ("failed", failing, on([1, 0, 0, 0, 0, 0, 0, 0, 0, 0])),
        ]
        let (_, mixer) = scopedMixer()
        let scoped: [(String, EqPreset?)] = [("app-same", nil), ("app-off", .flat), ("app-bass", .bassBoost), ("app-custom", .custom)]
        for (name, preset) in [("all-scope", EqPreset?.none)] + scoped {
            mixer.eqScope = name == "all-scope" ? nil : "com.apple.Music"
            mixer.setEQ("com.apple.Music", preset)
            for scheme in [ColorScheme.dark, .light] {
                let view = EqualizerRows(equalizer: Equalizer(system: f), eq: on([]), send: { _ in }, mixer: mixer)
                    .padding(.horizontal, NSpace.l).tileBackground(squircle(NB.radiusTile))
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
        for (name, e, c) in states {
            for scheme in [ColorScheme.dark, .light] {
                let view = EqualizerRows(equalizer: e, eq: c, send: { _ in }).padding(.horizontal, NSpace.l)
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
}
