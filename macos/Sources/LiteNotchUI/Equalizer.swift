import AppKit
import AudioToolbox
import CAudioEQ
import CoreAudio
import SwiftUI

// Utilities › Equalizer: ten peaking bands on the Mac's whole output. While
// on with a band away from 0 dB, a muted private global tap takes every
// process's sound except LiteNotch's own and the apps the volume mixer has
// a tap on (muted or scaled: tapping them again would play them twice, or
// unmute a muted app), and a private aggregate device runs a C IOProc
// (`lneq_ioproc`) that filters it and plays it to the output. Off, or flat,
// none of it exists. Coefficients are computed here and handed over with
// `lneq_load`. Apps with a mixer tap play these bands in that tap instead
// (`VolumeMixer.setLibrary`).

/// `settings.eq`: what all apps play (nil is off, else a preset id) and
/// the user's presets; the core keeps it valid.
public struct EqConfig: Codable, Equatable {
    public var all: String?
    public var presets: [EqUserPreset]
    /// Each preset matched to Flat's loudness (default), else lowered by its largest boost.
    public var matchLoudness = true
    public static let `default` = EqConfig(all: nil, presets: [])
    enum CodingKeys: String, CodingKey { case all, presets, matchLoudness }

    public init(all: String?, presets: [EqUserPreset], matchLoudness: Bool = true) {
        self.all = all
        self.presets = presets
        self.matchLoudness = matchLoudness
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        all = try c.decodeIfPresent(String.self, forKey: .all)
        presets = try c.decodeIfPresent([EqUserPreset].self, forKey: .presets) ?? []
        matchLoudness = try c.decodeIfPresent(Bool.self, forKey: .matchLoudness) ?? true
    }

    /// `all` is written as null when off, as the core writes it.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(all, forKey: .all)
        try c.encode(presets, forKey: .presets)
        try c.encode(matchLoudness, forKey: .matchLoudness)
    }
}

public struct EqUserPreset: Codable, Equatable, Identifiable {
    public var id: String
    public var name: String
    public var bands: [Int]
}

/// The built-in presets; read-only. Their raw values are the core's fixed ids.
public enum EqPreset: String, CaseIterable, Equatable {
    case flat
    case bassBoost = "bass_boost"
    case vocal
    case trebleBoost = "treble_boost"
    case loudness

    public var title: String {
        switch self {
        case .flat: return "Flat"
        case .bassBoost: return "Bass boost"
        case .vocal: return "Vocal"
        case .trebleBoost: return "Treble boost"
        case .loudness: return "Loudness"
        }
    }

    /// dB per band.
    public var gains: [Int] {
        switch self {
        case .flat: return [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
        case .bassBoost: return [6, 5, 4, 2, 0, 0, 0, 0, 0, 0]
        case .vocal: return [-2, -2, -1, 0, 2, 4, 4, 2, 0, -1]
        case .trebleBoost: return [0, 0, 0, 0, 0, 1, 2, 4, 5, 6]
        case .loudness: return [5, 4, 2, 0, -1, 0, 1, 2, 4, 5]
        }
    }
}

/// The preset library's rules, pure. The core checks the same again.
public enum EqLibrary {
    /// An app's choices besides a preset.
    public static let same = "same"
    public static let off = "off"

    public static func builtin(_ id: String) -> EqPreset? { EqPreset(rawValue: id) }

    /// A preset's bands; nil for an unknown id (or same/off).
    public static func bands(_ id: String?, in c: EqConfig) -> [Int]? {
        guard let id else { return nil }
        return builtin(id)?.gains ?? c.presets.first { $0.id == id }?.bands
    }

    public static func name(_ id: String?, in c: EqConfig) -> String? {
        guard let id else { return nil }
        return builtin(id)?.title ?? c.presets.first { $0.id == id }?.name
    }

    /// Built-ins, then the user's, as (id, name).
    public static func entries(_ c: EqConfig) -> [(id: String, name: String)] {
        EqPreset.allCases.map { ($0.rawValue, $0.title) } + c.presets.map { ($0.id, $0.name) }
    }

    /// The bands all apps play, nil when off or flat (nothing runs).
    public static func allBands(_ c: EqConfig) -> [Int]? {
        bands(c.all, in: c).flatMap { $0.contains { $0 != 0 } ? $0 : nil }
    }

    /// The core's charset and length: letters, digits, `-`, `_`, at most 40.
    public static func newID() -> String {
        "u-" + UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: "").prefix(20)
    }

    /// At most `n` Unicode scalars, as the core counts (Rust `chars`): by
    /// characters, a Thai or emoji name the core then cut differently.
    public static func cut(_ s: String, _ n: Int) -> String { String(String.UnicodeScalarView(s.unicodeScalars.prefix(n))) }

    /// `base`, else `base 2`, `base 3`…, case ignored, at most `nameMax`.
    public static func uniqueName(_ base: String, in c: EqConfig, except: String? = nil) -> String {
        let clean = cut(base.trimmingCharacters(in: .whitespacesAndNewlines), SettingsLimits.eqNameMax)
        let name = clean.isEmpty ? "Preset" : clean
        let taken = Set(c.presets.filter { $0.id != except }.map { $0.name.lowercased() })
        if !taken.contains(name.lowercased()) { return name }
        for i in 2... {
            let tail = " \(i)"
            let n = cut(name, SettingsLimits.eqNameMax - tail.unicodeScalars.count).trimmingCharacters(in: .whitespaces) + tail
            if !taken.contains(n.lowercased()) { return n }
        }
        return name
    }

    /// A new preset; nil at the cap.
    public static func create(_ name: String, bands: [Int], in c: EqConfig) -> (EqConfig, String)? {
        guard c.presets.count < SettingsLimits.eqMaxPresets else { return nil }
        var c = c
        let id = newID()
        c.presets.append(EqUserPreset(id: id, name: uniqueName(name, in: c), bands: EQMath.padded(bands)))
        return (c, id)
    }

    public static func duplicate(_ id: String, in c: EqConfig) -> (EqConfig, String)? {
        guard let b = bands(id, in: c), let n = name(id, in: c) else { return nil }
        return create("\(n) copy", bands: b, in: c)
    }

    /// Renames one of the user's; built-ins keep their names.
    public static func rename(_ id: String, to name: String, in c: EqConfig) -> EqConfig {
        var c = c
        guard let i = c.presets.firstIndex(where: { $0.id == id }) else { return c }
        c.presets[i].name = uniqueName(name, in: c, except: id)
        return c
    }

    /// Deletes one of the user's; All apps on it goes Off (apps on it, the core sends back to Same).
    public static func delete(_ id: String, in c: EqConfig) -> EqConfig {
        var c = c
        guard c.presets.contains(where: { $0.id == id }) else { return c }
        c.presets.removeAll { $0.id == id }
        if c.all == id { c.all = nil }
        return c
    }

    /// One band of one of the user's presets; a built-in never changes.
    public static func setBand(_ id: String, _ i: Int, to v: Int, in c: EqConfig) -> EqConfig {
        var c = c
        guard let p = c.presets.firstIndex(where: { $0.id == id }), c.presets[p].bands.indices.contains(i) else { return c }
        c.presets[p].bands[i] = EQMath.clamp(v)
        return c
    }
}

/// A biquad's coefficients, normalised so a0 = 1.
public struct Biquad: Equatable {
    public var b0, b1, b2, a1, a2: Double
    public static let identity = Biquad(b0: 1, b1: 0, b2: 0, a1: 0, a2: 0)

    /// The gain in dB at `freq` Hz.
    public func responseDB(_ freq: Double, rate: Double) -> Double {
        let w = 2 * Double.pi * freq / rate
        func mag(_ c0: Double, _ c1: Double, _ c2: Double) -> Double {
            let re = c0 + c1 * cos(w) + c2 * cos(2 * w)
            let im = -(c1 * sin(w) + c2 * sin(2 * w))
            return (re * re + im * im).squareRoot()
        }
        return 20 * log10(mag(b0, b1, b2) / mag(1, a1, a2))
    }
}

public enum EQMath {
    public static let bands: [Double] = [32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
    public static let range = SettingsLimits.eqDB
    /// About an octave wide, so neighbouring bands overlap smoothly.
    static let q = 1.41

    /// RBJ peaking filter; identity at 0 dB, and at or above 0.45 of the rate.
    public static func peaking(_ gainDB: Double, freq: Double, rate: Double) -> Biquad {
        guard gainDB != 0, rate > 0, freq < rate * 0.45 else { return .identity }
        let a = pow(10, gainDB / 40)
        let w = 2 * Double.pi * freq / rate
        let alpha = sin(w) / (2 * q)
        let a0 = 1 + alpha / a
        return Biquad(
            b0: (1 + alpha * a) / a0, b1: -2 * cos(w) / a0, b2: (1 - alpha * a) / a0,
            a1: -2 * cos(w) / a0, a2: (1 - alpha / a) / a0)
    }

    /// Match loudness off: lower everything by the largest boost (eqMac's
    /// "Peak Limiter"), 0 when no band boosts.
    public static func preGainDB(_ gains: [Int]) -> Double { -Double(max(0, gains.max() ?? 0)) }

    /// ITU-R BS.1770-5 Annex 1 K-weighting, its published 48 kHz coefficients:
    /// stage 1 a high shelf (+4 dB above ~2 kHz), stage 2 a high-pass (RLB).
    static let kShelf = Biquad(
        b0: 1.53512485958697, b1: -2.69169618940638, b2: 1.19839281085285, a1: -1.69065929318241, a2: 0.73248077421585)
    static let kHighPass = Biquad(b0: 1, b1: -2, b2: 1, a1: -1.99004745483398, a2: 0.99007225036621)

    /// The K-weighting's gain in dB at `freq`.
    public static func kWeightDB(_ freq: Double) -> Double {
        kShelf.responseDB(freq, rate: 48000) + kHighPass.responseDB(freq, rate: 48000)
    }

    /// 400 points, log-spaced from 20 Hz to 20 kHz. Pink noise has equal
    /// energy per octave, so on a log grid every point weighs the same.
    static let grid: [Double] = (0..<400).map { 20 * pow(1000, Double($0) / 399) }
    static let kWeights: [Double] = grid.map { pow(10, kWeightDB($0) / 10) }

    /// Match loudness on: −(L_eq − L_flat), the BS.1770 loudness of pink
    /// noise through the preset (its biquads' magnitude, analytically)
    /// against the same without it, clamped to −12…+6 dB. Static: computed
    /// once per preset and rate, off the audio thread. flowEQ meters
    /// BS.1770 loudness live before and after its EQ instead; we chose the
    /// static form to avoid pumping and a per-sample metering cost.
    public static func compensationDB(_ gains: [Int], rate: Double = 48000) -> Double {
        let g = padded(gains)
        guard g.contains(where: { $0 != 0 }) else { return 0 }
        let filters = bands.indices.map { peaking(Double(g[$0]), freq: bands[$0], rate: rate) }
        var eq = 0.0
        var flat = 0.0
        for (f, w) in zip(grid, kWeights) {
            let db = f < rate / 2 ? filters.reduce(0) { $0 + $1.responseDB(f, rate: rate) } : 0
            eq += w * pow(10, db / 10)
            flat += w
        }
        return min(max(-10 * log10(eq / flat), -12), 6)
    }

    public static func clamp(_ v: Int) -> Int { min(max(v, range.lowerBound), range.upperBound) }

    /// One gain per band, each clamped; missing bands are 0 dB, extra ones dropped.
    public static func padded(_ gains: [Int]) -> [Int] { bands.indices.map { i in i < gains.count ? clamp(gains[i]) : 0 } }

    /// What `lneq_load` takes: b0 b1 b2 a1 a2 per band, then the linear
    /// pre-gain: loudness matching, or minus the largest boost.
    public static func coefficients(_ gains: [Int], rate: Double, match: Bool = false) -> [Float] {
        let g = padded(gains)
        var out: [Float] = []
        for (i, f) in bands.enumerated() {
            let b = peaking(Double(g[i]), freq: f, rate: rate)
            out += [b.b0, b.b1, b.b2, b.a1, b.a2].map { Float($0) }
        }
        return out + [Float(pow(10, (match ? compensationDB(g, rate: rate) : preGainDB(g)) / 20))]
    }

    public static func label(_ freq: Double) -> String { freq >= 1000 ? "\(Int(freq / 1000)) kHz" : "\(Int(freq)) Hz" }

    public static func db(_ v: Int) -> String { v > 0 ? "+\(v) dB" : "\(v) dB" }
}

/// Core Audio for the equalizer; a fake stands in for it in tests.
public protocol EqualizerSystem: AnyObject {
    func outputDevice() -> AudioObjectID?
    /// Starts the global tap minus `excluding` and LiteNotch, the aggregate
    /// and the IOProc, flat at first; the sample rate it runs at.
    func start(excluding: [AudioObjectID]) throws -> Double
    /// The running aggregate's sample rate.
    func sampleRate() -> Double?
    func load(_ coefficients: [Float])
    func stop()
    /// Calls `changed` on the main queue when the default output or the rate changes.
    func watch(_ changed: @escaping () -> Void)
    func unwatch()
    /// Whether the running tap has given any sample that is not 0.
    func heard() -> Bool
    /// Whether a process other than these (and LiteNotch) is playing.
    func playing(excluding: [AudioObjectID]) -> Bool
}

@MainActor
public final class Equalizer: ObservableObject {
    @Published public private(set) var running = false
    @Published public private(set) var problem: String?
    @Published public private(set) var needsPermission = false
    let system: EqualizerSystem
    /// The bands all apps play; nil is off (`EqLibrary.allBands`).
    private var config: [Int]?
    private var match = true
    private var excluded: [AudioObjectID] = []
    private var device: AudioObjectID?
    public private(set) var rate: Double = 0
    /// Undone for a silent tap: stays off until the user changes the setting.
    private var silenced = false
    private var starts = 0
    /// Runs the silence check later; tests run it by hand.
    var after: (Double, @escaping () -> Void) -> Void = { d, f in DispatchQueue.main.asyncAfter(deadline: .now() + d, execute: f) }

    public init(system: EqualizerSystem) { self.system = system }

    /// The saved settings (every view model; acts only on a change).
    public func set(_ c: EqConfig) {
        let b = EqLibrary.allBands(c)
        guard b != config || c.matchLoudness != match else { return }
        config = b
        match = c.matchLoudness
        silenced = false
        update()
    }

    /// The processes the volume mixer has a tap on.
    public func exclude(_ objects: [AudioObjectID]) {
        let s = Array(Set(objects)).sorted()
        guard s != excluded else { return }
        excluded = s
        if running { update(restart: true) }
    }

    func update(restart: Bool = false) {
        guard let bands = config else {
            stop()
            problem = nil
            needsPermission = false
            return
        }
        guard !silenced else { return }
        let now = system.outputDevice()
        // A new output: the aggregate must play to it instead.
        // Still watching: if the restart fails, the next device change tries again.
        if running && (restart || now != device) {
            system.stop()
            running = false
        }
        if !running {
            do {
                rate = try system.start(excluding: excluded)
                device = now
                running = true
                problem = nil
                needsPermission = false
                system.watch { [weak self] in MainActor.assumeIsolated { self?.update() } }
                starts += 1
                let n = starts
                after(1) { [weak self] in MainActor.assumeIsolated { if self?.starts == n { self?.checkHeard() } } }
            } catch {
                if case MixerError.unsupported = error {
                    problem = EqualizerText.tooOld
                } else {
                    needsPermission = true
                    problem = EqualizerText.failed
                }
                return
            }
        } else if let r = system.sampleRate() {
            rate = r
        }
        system.load(EQMath.coefficients(bands, rate: rate, match: match))
    }

    /// Reported: the EQ on, all sound gone. Without the system audio recording
    /// permission the tap gives only zeros while its mute still silences
    /// every app, so a tap that has heard nothing while something plays is
    /// undone, not retried, and the page asks for the permission.
    func checkHeard() {
        guard running, !system.heard(), system.playing(excluding: excluded) else { return }
        stop()
        silenced = true
        needsPermission = true
        problem = EqualizerText.failed
    }

    /// Off, flat, or LiteNotch quits.
    public func stop() {
        system.unwatch()
        if running {
            system.stop()
            running = false
        }
    }
}

public enum EqualizerText {
    public static let failed = "Could not start the equalizer. " + MixerText.denied
    public static let tooOld = "The equalizer needs macOS 14.2 or later."
    public static let allApps = "All apps"
    public static let same = "Same as all apps"
    public static let off = "Off"
    public static let saveAsNew = "Save as new preset"

    /// An app's choice in a word: its mixer row's label.
    public static func choice(_ eq: String, in c: EqConfig) -> String {
        switch eq {
        case EqLibrary.same: return allApps
        case EqLibrary.off: return off
        default: return EqLibrary.name(eq, in: c) ?? allApps
        }
    }
}

/// Core Audio itself.
public final class CoreAudioEqualizer: EqualizerSystem {
    private typealias M = CoreAudioMixer
    private var tap = AudioObjectID(kAudioObjectUnknown)
    private var aggregate = AudioObjectID(kAudioObjectUnknown)
    private var proc: AudioDeviceIOProcID?
    private var eq: OpaquePointer?
    private var listeners: [(AudioObjectID, AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []

    public init() {}

    /// Straight into C: no capture, so no Swift runtime on the audio thread.
    private static let ioProc: AudioDeviceIOProc = { d, n, i, it, o, ot, c in lneq_ioproc(d, n, i, it, o, ot, c) }

    public func outputDevice() -> AudioObjectID? {
        M.value(M.system, M.address(kAudioHardwarePropertyDefaultOutputDevice), AudioObjectID(0)).flatMap { $0 == 0 ? nil : $0 }
    }

    /// LiteNotch's own process object: its output must never be tapped again.
    private func ownObject() -> AudioObjectID? {
        var a = M.address(kAudioHardwarePropertyTranslatePIDToProcessObject)
        var pid = getpid()
        var obj = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let ok = AudioObjectGetPropertyData(M.system, &a, UInt32(MemoryLayout<pid_t>.size), &pid, &size, &obj)
        return ok == noErr && obj != kAudioObjectUnknown ? obj : nil
    }

    public func start(excluding: [AudioObjectID]) throws -> Double {
        guard #available(macOS 14.2, *) else { throw MixerError.unsupported }
        stop()
        guard let out = outputDevice(), let outUID = M.string(out, M.address(kAudioDevicePropertyDeviceUID)) else {
            throw MixerError.refused(kAudioHardwareBadDeviceError)
        }
        // Without itself excluded the EQ would tap and mute its own output.
        guard let own = ownObject() else { throw MixerError.refused(kAudioHardwareIllegalOperationError) }
        let d = CATapDescription(stereoGlobalTapButExcludeProcesses: excluding + [own])
        d.muteBehavior = .muted
        d.isPrivate = true
        d.name = "LiteNotch equalizer"
        var status = AudioHardwareCreateProcessTap(d, &tap)
        guard status == noErr, tap != kAudioObjectUnknown else {
            tap = AudioObjectID(kAudioObjectUnknown)
            throw MixerError.refused(status)
        }
        let desc: [String: Any] = [
            kAudioAggregateDeviceNameKey: "LiteNotch equalizer",
            kAudioAggregateDeviceUIDKey: "dev.litenotch.eq.\(UUID().uuidString)",
            kAudioAggregateDeviceMainSubDeviceKey: outUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outUID]],
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: d.uuid.uuidString, kAudioSubTapDriftCompensationKey: true]],
        ]
        status = AudioHardwareCreateAggregateDevice(desc as CFDictionary, &aggregate)
        if status == noErr, aggregate != kAudioObjectUnknown, let e = lneq_new() {
            eq = e
            status = AudioDeviceCreateIOProcID(aggregate, Self.ioProc, UnsafeMutableRawPointer(e), &proc)
            if status == noErr, let proc {
                status = AudioDeviceStart(aggregate, proc)
                if status == noErr { return sampleRate() ?? 48000 }
            }
        }
        stop()
        throw MixerError.refused(status == noErr ? kAudioHardwareUnspecifiedError : status)
    }

    public func heard() -> Bool { eq.map { lneq_heard($0) != 0 } ?? false }

    public func playing(excluding: [AudioObjectID]) -> Bool {
        let own = getpid()
        return CoreAudioMixer().processes().contains { $0.playing && $0.pid != own && !excluding.contains($0.object) }
    }

    public func sampleRate() -> Double? {
        guard aggregate != kAudioObjectUnknown else { return nil }
        return M.value(aggregate, M.address(kAudioDevicePropertyNominalSampleRate), Float64(0)).flatMap { $0 > 0 ? $0 : nil }
    }

    private var limiterRate: Double = 0

    /// Measurements only (`EqualizerE2ETests`): 0 runs no limiter, 2 the true-peak one.
    func limiterMode(_ mode: Int32) { if let eq { lneq_bench_mode(eq, mode, 1) } }

    public func load(_ coefficients: [Float]) {
        guard let eq, coefficients.count == EQMath.bands.count * 5 + 1 else { return }
        // A new rate resets the limiter (on the audio thread); a new preset keeps its state.
        if let r = sampleRate(), r != limiterRate {
            limiterRate = r
            lneq_set_rate(eq, r)
        }
        coefficients.withUnsafeBufferPointer { lneq_load(eq, $0.baseAddress) }
    }

    public func stop() {
        if let proc {
            // Stop returns once the IOProc is no longer running, so its state can go after it.
            AudioDeviceStop(aggregate, proc)
            AudioDeviceDestroyIOProcID(aggregate, proc)
        }
        proc = nil
        if aggregate != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(aggregate) }
        aggregate = AudioObjectID(kAudioObjectUnknown)
        if tap != kAudioObjectUnknown, #available(macOS 14.2, *) { AudioHardwareDestroyProcessTap(tap) }
        tap = AudioObjectID(kAudioObjectUnknown)
        if let eq { lneq_free(eq) }
        eq = nil
        limiterRate = 0
    }

    public func watch(_ changed: @escaping () -> Void) {
        unwatch()
        var targets = [(M.system, M.address(kAudioHardwarePropertyDefaultOutputDevice))]
        if aggregate != kAudioObjectUnknown { targets.append((aggregate, M.address(kAudioDevicePropertyNominalSampleRate))) }
        for (id, addr) in targets {
            var a = addr
            let block: AudioObjectPropertyListenerBlock = { _, _ in changed() }
            if AudioObjectAddPropertyListenerBlock(id, &a, .main, block) == noErr { listeners.append((id, addr, block)) }
        }
    }

    public func unwatch() {
        for (id, addr, block) in listeners {
            var a = addr
            AudioObjectRemovePropertyListenerBlock(id, &a, .main, block)
        }
        listeners = []
    }
}

/// The graph editor's geometry, pure: ten points evenly across, ±12 dB
/// up and down from the middle, `inset` kept clear at every edge.
public enum EQGraphMath {
    static let inset: CGFloat = 8

    public static func x(_ i: Int, width: CGFloat) -> CGFloat {
        inset + CGFloat(i) * (width - 2 * inset) / CGFloat(SettingsLimits.eqBands - 1)
    }

    public static func y(_ db: Double, height: CGFloat) -> CGFloat {
        height / 2 - CGFloat(db) / CGFloat(EQMath.range.upperBound) * (height / 2 - inset)
    }

    /// The whole dB at a height, clamped to the range.
    public static func db(atY y: CGFloat, height: CGFloat) -> Int {
        let half = max(1, height / 2 - inset)
        return EQMath.clamp(Int(((height / 2 - y) / half * CGFloat(EQMath.range.upperBound)).rounded()))
    }

    /// The nearest point to an x, clamped to the first and last.
    public static func point(atX x: CGFloat, width: CGFloat) -> Int {
        let step = max(1, (width - 2 * inset) / CGFloat(SettingsLimits.eqBands - 1))
        return min(max(Int(((x - inset) / step).rounded()), 0), SettingsLimits.eqBands - 1)
    }

    /// A smooth curve through every point (Catmull-Rom as cubic Béziers).
    static func curve(_ bands: [Int], size: CGSize) -> Path {
        let p = bands.indices.map { CGPoint(x: x($0, width: size.width), y: y(Double(bands[$0]), height: size.height)) }
        var path = Path()
        guard let first = p.first else { return path }
        path.move(to: first)
        for i in 0..<(p.count - 1) {
            let p0 = p[max(i - 1, 0)], p1 = p[i], p2 = p[i + 1], p3 = p[min(i + 2, p.count - 1)]
            path.addCurve(
                to: p2, control1: CGPoint(x: p1.x + (p2.x - p0.x) / 6, y: p1.y + (p2.y - p0.y) / 6),
                control2: CGPoint(x: p2.x - (p3.x - p1.x) / 6, y: p2.y - (p3.y - p1.y) / 6))
        }
        return path
    }
}

/// Ten draggable points on a light grid with a 0 dB line. Drawn by a
/// Canvas only when it changes: no animation runs.
struct EQGraph: View {
    let bands: [Int]
    /// The point the keys move, drawn in the accent.
    let selected: Int
    let set: (Int, Int) -> Void
    let pick: (Int) -> Void
    @State private var dragging: Int?
    static let height: CGFloat = 112

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            ZStack(alignment: .topLeading) {
                Canvas { ctx, size in
                    var grid = Path()
                    for db in stride(from: -12, through: 12, by: 6) where db != 0 {
                        let y = EQGraphMath.y(Double(db), height: size.height)
                        grid.move(to: CGPoint(x: 0, y: y))
                        grid.addLine(to: CGPoint(x: size.width, y: y))
                    }
                    for i in bands.indices {
                        let x = EQGraphMath.x(i, width: size.width)
                        grid.move(to: CGPoint(x: x, y: 0))
                        grid.addLine(to: CGPoint(x: x, y: size.height))
                    }
                    ctx.stroke(grid, with: .color(NT.hairline), lineWidth: 0.5)
                    var zero = Path()
                    zero.move(to: CGPoint(x: 0, y: size.height / 2))
                    zero.addLine(to: CGPoint(x: size.width, y: size.height / 2))
                    ctx.stroke(zero, with: .color(NT.text3), lineWidth: 1)
                    ctx.stroke(EQGraphMath.curve(bands, size: size), with: .color(NT.accentText), lineWidth: 2)
                    for i in bands.indices {
                        let c = CGPoint(x: EQGraphMath.x(i, width: size.width), y: EQGraphMath.y(Double(bands[i]), height: size.height))
                        let r: CGFloat = i == selected ? 5 : 3.5
                        ctx.fill(
                            Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)),
                            with: .color(i == selected ? NT.accentText : NT.text1))
                    }
                }
                if let i = dragging, bands.indices.contains(i) {
                    Text(verbatim: EQMath.db(bands[i])).nfont(.caption).monospacedDigit().foregroundStyle(NT.text1)
                        .fixedSize()
                        .position(
                            x: min(max(EQGraphMath.x(i, width: size.width), 24), size.width - 24),
                            y: max(EQGraphMath.y(Double(bands[i]), height: size.height) - 12, 8))
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        let i = dragging ?? EQGraphMath.point(atX: g.startLocation.x, width: size.width)
                        if dragging == nil {
                            dragging = i
                            pick(i)
                        }
                        set(i, EQGraphMath.db(atY: g.location.y, height: size.height))
                    }
                    .onEnded { _ in dragging = nil })
        }
        .frame(height: Self.height)
        .accessibilityElement()
        .accessibilityLabel(Text(verbatim: "\(EQMath.label(EQMath.bands[selected])) band"))
        .accessibilityValue(Text(verbatim: EQMath.db(selectedGain)))
        .accessibilityAdjustableAction { d in set(selected, selectedGain + (d == .increment ? 1 : -1)) }
    }

    private var selectedGain: Int { bands.indices.contains(selected) ? bands[selected] : 0 }
}

extension PanelState {
    var eqConfig: EqConfig { view?.settings.eq ?? .default }
    /// The preset shown: the one picked, else all apps', else Flat.
    public var eqShown: String { eqPreset ?? eqConfig.all ?? EqPreset.flat.rawValue }
    /// Its bands, with a built-in's unsaved edit.
    public var eqShownBands: [Int] {
        eqDraft ?? EqLibrary.bands(eqShown, in: eqConfig) ?? EqPreset.flat.gains
    }

    func sendEq(_ c: EqConfig) {
        guard var s = view?.settings else { return }
        s.eq = c
        send(.setSettings(s))
    }

    public func eqSelect(_ id: String) {
        eqPreset = id
        eqDraft = nil
        eqDisarm()
    }

    public func eqSetMatch(_ on: Bool) {
        guard var s = view?.settings else { return }
        s.eq.matchLoudness = on
        send(.setSettings(s))
    }

    /// All apps: nil is Off.
    public func eqSetAll(_ id: String?) {
        var c = eqConfig
        c.all = id
        sendEq(c)
    }

    /// A point moved. One of the user's changes at once (and every app on it);
    /// a built-in keeps an unsaved edit, offered as a new preset.
    public func eqSetBand(_ i: Int, _ v: Int) {
        guard (0..<SettingsLimits.eqBands).contains(i) else { return }
        if let b = EqLibrary.builtin(eqShown) {
            var d = eqShownBands
            d[i] = EQMath.clamp(v)
            eqDraft = d == b.gains ? nil : d
        } else {
            let c = EqLibrary.setBand(eqShown, i, to: v, in: eqConfig)
            if c != eqConfig { sendEq(c) }
        }
    }

    /// ↑ ↓ on the page: the selected point by 1 dB.
    public func eqNudge(_ d: Int) {
        let p = min(max(eqPoint, 0), SettingsLimits.eqBands - 1)
        eqSetBand(p, eqShownBands[p] + d)
    }

    /// ← → on the page: the next point, clamped.
    public func eqPick(_ d: Int) { eqPoint = min(max(eqPoint + d, 0), SettingsLimits.eqBands - 1) }

    /// A built-in's edit becomes a preset of the user's, shown next.
    public func eqSaveDraft() {
        guard let d = eqDraft, let name = EqLibrary.name(eqShown, in: eqConfig),
            let (c, id) = EqLibrary.create("\(name) copy", bands: d, in: eqConfig)
        else { return }
        sendEq(c)
        eqSelect(id)
    }

    public func eqNew() {
        guard let (c, id) = EqLibrary.create("New preset", bands: EqPreset.flat.gains, in: eqConfig) else { return }
        sendEq(c)
        eqSelect(id)
    }

    public func eqDuplicate() {
        guard let (c, id) = EqLibrary.duplicate(eqShown, in: eqConfig) else { return }
        sendEq(c)
        eqSelect(id)
    }

    public func eqRename(_ name: String) { sendEq(EqLibrary.rename(eqShown, to: name, in: eqConfig)) }

    /// Delete takes two clicks within `ConfirmGate.window`; true when it deleted.
    @discardableResult public func eqDelete(at now: Date = Date()) -> Bool {
        guard EqLibrary.builtin(eqShown) == nil else { return false }
        guard eqDeleteGate.tap(at: now) else {
            eqDeleteArmed = true
            DispatchQueue.main.asyncAfter(deadline: .now() + ConfirmGate.window) { [weak self] in
                if self?.eqDeleteGate.isArmed(at: Date()) == false { self?.eqDeleteArmed = false }
            }
            return false
        }
        eqDeleteArmed = false
        sendEq(EqLibrary.delete(eqShown, in: eqConfig))
        eqPreset = nil
        eqDraft = nil
        return true
    }

    func eqDisarm() {
        eqDeleteGate.disarm()
        eqDeleteArmed = false
    }
}

/// The Equalizer page: All apps (Off or a preset), then the library as a
/// menu with its actions, then the graph of the preset shown. Stacked, not
/// a list beside the graph: 220 pt is too short for both, and a menu holds
/// 100 presets with long names without growing.
struct EqualizerRows: View {
    @ObservedObject var equalizer: Equalizer
    @ObservedObject var model: PanelState
    @State private var renaming: String?

    var body: some View {
        let c = model.eqConfig
        let shown = model.eqShown
        let builtin = EqLibrary.builtin(shown) != nil
        VStack(alignment: .leading, spacing: 0) {
            if let p = equalizer.problem { problem(p) }
            HStack(spacing: NSpace.m) {
                Text(verbatim: EqualizerText.allApps).nfont(.body).foregroundStyle(NT.text1).lineLimit(1).fixedSize()
                Spacer(minLength: NSpace.m)
                Menu {
                    Button(EqualizerText.off) { model.eqSetAll(nil) }
                    Divider()
                    ForEach(EqLibrary.entries(c), id: \.id) { e in Button(e.name) { model.eqSetAll(e.id) } }
                } label: {
                    menuLabel(EqLibrary.name(c.all, in: c) ?? EqualizerText.off)
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden)
                .accessibilityLabel(Text(verbatim: "All apps EQ, \(EqLibrary.name(c.all, in: c) ?? EqualizerText.off)"))
            }
            .frame(minHeight: MacPane.stripHeight)
            Hairline()
            HStack(spacing: NSpace.m) {
                Text(verbatim: "Match loudness").nfont(.body).foregroundStyle(NT.text1).lineLimit(1)
                Spacer(minLength: NSpace.m)
                NotchToggle(isOn: Binding(get: { c.matchLoudness }, set: { model.eqSetMatch($0) }), label: "Match loudness")
            }
            .frame(minHeight: MacPane.stripHeight)
            .help("On: every preset plays as loud as Flat. Off: lowered by its largest boost.")
            Hairline()
            HStack(spacing: NSpace.s) {
                if let text = renaming {
                    TextField("", text: Binding(get: { text }, set: { renaming = EqLibrary.cut($0, SettingsLimits.eqNameMax) }))
                        .textFieldStyle(.plain).nfont(.body).foregroundStyle(NT.text1)
                        .onSubmit {
                            model.eqRename(text)
                            renaming = nil
                        }
                        .accessibilityLabel(Text(verbatim: "Preset name"))
                } else {
                    Menu {
                        ForEach(EqLibrary.entries(c), id: \.id) { e in Button(e.name) { model.eqSelect(e.id) } }
                    } label: {
                        menuLabel(EqLibrary.name(shown, in: c) ?? EqPreset.flat.title)
                    }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden)
                    .accessibilityLabel(Text(verbatim: "Preset, \(EqLibrary.name(shown, in: c) ?? "")"))
                }
                Spacer(minLength: NSpace.s)
                if model.eqDraft != nil {
                    TextPill(title: EqualizerText.saveAsNew, height: NControl.small) { model.eqSaveDraft() }
                        .disabled(c.presets.count >= SettingsLimits.eqMaxPresets)
                } else if renaming != nil {
                    TextPill(title: "Done", height: NControl.small) {
                        model.eqRename(renaming ?? "")
                        renaming = nil
                    }
                } else {
                    let full = c.presets.count >= SettingsLimits.eqMaxPresets
                    IconButton(symbol: "plus", label: "New preset", size: NGlyph.small, frame: 22) { model.eqNew() }
                        .disabled(full)
                    IconButton(symbol: "plus.square.on.square", label: "Duplicate", size: NGlyph.small, frame: 22) {
                        model.eqDuplicate()
                    }
                    .disabled(full)
                    if !builtin {
                        IconButton(symbol: "pencil", label: "Rename", size: NGlyph.small, frame: 22) {
                            renaming = EqLibrary.name(shown, in: c)
                        }
                        if model.eqDeleteArmed {
                            TextPill(title: "Delete?", tint: NT.deny, height: NControl.small) { model.eqDelete() }
                        } else {
                            IconButton(symbol: "trash", label: "Delete", size: NGlyph.small, frame: 22) { model.eqDelete() }
                        }
                    }
                }
            }
            .frame(minHeight: MacPane.stripHeight)
            Hairline()
            EQGraph(bands: model.eqShownBands, selected: model.eqPoint, set: model.eqSetBand, pick: { model.eqPoint = $0 })
                .padding(.vertical, NSpace.s)
            HStack {
                Text(verbatim: EQMath.label(EQMath.bands[0])).nfont(.caption).foregroundStyle(NT.text3)
                Spacer(minLength: NSpace.s)
                Text(verbatim: builtin ? "Built in: edits save as a new preset" : "Every app on it follows")
                    .nfont(.caption).foregroundStyle(NT.text3).lineLimit(1)
                Spacer(minLength: NSpace.s)
                Text(verbatim: EQMath.label(EQMath.bands[EQMath.bands.count - 1])).nfont(.caption).foregroundStyle(NT.text3)
            }
            .padding(.bottom, NSpace.s)
        }
        .onChange(of: model.eqShown) { _, _ in renaming = nil }
    }

    private func menuLabel(_ title: String) -> some View {
        HStack(spacing: NSpace.xs) {
            Text(verbatim: title).nfont(.body).foregroundStyle(NT.text1).lineLimit(1).truncationMode(.tail)
            Image(systemName: "chevron.up.chevron.down").glyph(NGlyph.small).foregroundStyle(NT.text3)
        }
    }

    private func problem(_ text: String) -> some View {
        HStack(spacing: NSpace.s) {
            Text(verbatim: text).nfont(.caption).foregroundStyle(NT.deny).lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
            if equalizer.needsPermission {
                TextPill(title: "Open", height: NControl.small) { NSWorkspace.shared.open(MixerText.privacyURL) }
            }
        }
        .padding(.vertical, NSpace.m)
    }
}

/// For snapshots: nothing is tapped.
final class StandInEqualizer: EqualizerSystem {
    var refuse = false
    init() {}
    func outputDevice() -> AudioObjectID? { 1 }
    func start(excluding: [AudioObjectID]) throws -> Double {
        if refuse { throw MixerError.refused(-1) }
        return 48000
    }
    func sampleRate() -> Double? { 48000 }
    func heard() -> Bool { true }
    func playing(excluding: [AudioObjectID]) -> Bool { false }
    func load(_ coefficients: [Float]) {}
    func stop() {}
    func watch(_ changed: @escaping () -> Void) {}
    func unwatch() {}
}
