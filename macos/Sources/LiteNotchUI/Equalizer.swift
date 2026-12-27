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
// (`VolumeMixer.setGlobalEQ`).

/// `settings.eq`; the core clamps it.
public struct EqConfig: Codable, Equatable {
    public var enabled: Bool
    public var preset: EqPreset
    public var bands: [Int]
    public static let `default` = EqConfig(
        enabled: false, preset: .flat, bands: Array(repeating: 0, count: SettingsLimits.eqBands))
}

public enum EqPreset: String, Codable, CaseIterable, Equatable {
    case flat
    case bassBoost = "bass_boost"
    case vocal
    case trebleBoost = "treble_boost"
    case loudness
    case custom

    public init(from decoder: Decoder) throws {
        self = EqPreset(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .custom
    }

    public var title: String {
        switch self {
        case .flat: return "Flat"
        case .bassBoost: return "Bass"
        case .vocal: return "Vocal"
        case .trebleBoost: return "Treble"
        case .loudness: return "Loudness"
        case .custom: return "Custom"
        }
    }

    /// dB per band; nil for Custom.
    public var gains: [Int]? {
        switch self {
        case .flat: return [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
        case .bassBoost: return [6, 5, 4, 2, 0, 0, 0, 0, 0, 0]
        case .vocal: return [-2, -2, -1, 0, 2, 4, 4, 2, 0, -1]
        case .trebleBoost: return [0, 0, 0, 0, 0, 1, 2, 4, 5, 6]
        case .loudness: return [5, 4, 2, 0, -1, 0, 1, 2, 4, 5]
        case .custom: return nil
        }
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

    /// Lowers everything by the largest boost, so a full-scale signal cannot clip.
    public static func preGainDB(_ gains: [Int]) -> Double { -Double(max(0, gains.max() ?? 0)) }

    /// A tap runs only when on and some band is away from 0 dB.
    public static func needsTap(_ c: EqConfig) -> Bool { c.enabled && c.bands.contains { $0 != 0 } }

    /// What `lneq_load` takes: b0 b1 b2 a1 a2 per band, then the linear pre-gain.
    public static func coefficients(_ gains: [Int], rate: Double) -> [Float] {
        let g = bands.indices.map { i in i < gains.count ? min(max(gains[i], range.lowerBound), range.upperBound) : 0 }
        var out: [Float] = []
        for (i, f) in bands.enumerated() {
            let b = peaking(Double(g[i]), freq: f, rate: rate)
            out += [b.b0, b.b1, b.b2, b.a1, b.a2].map { Float($0) }
        }
        return out + [Float(pow(10, preGainDB(g) / 20))]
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
}

@MainActor
public final class Equalizer: ObservableObject {
    @Published public private(set) var running = false
    @Published public private(set) var problem: String?
    @Published public private(set) var needsPermission = false
    private let system: EqualizerSystem
    private var config = EqConfig.default
    private var excluded: [AudioObjectID] = []
    private var device: AudioObjectID?
    public private(set) var rate: Double = 0

    public init(system: EqualizerSystem) { self.system = system }

    /// The saved settings (every view model; acts only on a change).
    public func set(_ c: EqConfig) {
        guard c != config else { return }
        config = c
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
        guard EQMath.needsTap(config) else {
            stop()
            problem = nil
            needsPermission = false
            return
        }
        let now = system.outputDevice()
        // A new output: the aggregate must play to it instead.
        if running && (restart || now != device) { halt() }
        if !running {
            do {
                rate = try system.start(excluding: excluded)
                device = now
                running = true
                problem = nil
                needsPermission = false
                system.watch { [weak self] in MainActor.assumeIsolated { self?.update() } }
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
        system.load(EQMath.coefficients(config.bands, rate: rate))
    }

    private func halt() {
        system.unwatch()
        system.stop()
        running = false
    }

    /// Off, flat, or LiteNotch quits.
    public func stop() {
        if running { halt() }
    }
}

public enum EqualizerText {
    public static let failed = "Could not start the equalizer. " + MixerText.denied
    public static let tooOld = "The equalizer needs macOS 14.2 or later."
    public static let allApps = "All apps"
    public static let same = "Same as all apps"
    public static let off = "Off for this app"

    /// An app's choice in a word: its mixer row's label.
    public static func choice(_ eq: EqPreset?) -> String {
        switch eq {
        case nil: return allApps
        case .flat: return "Off"
        case let p?: return p.title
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

    public func sampleRate() -> Double? {
        guard aggregate != kAudioObjectUnknown else { return nil }
        return M.value(aggregate, M.address(kAudioDevicePropertyNominalSampleRate), Float64(0)).flatMap { $0 > 0 ? $0 : nil }
    }

    public func load(_ coefficients: [Float]) {
        guard let eq, coefficients.count == EQMath.bands.count * 5 + 1 else { return }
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

/// The Equalizer page: what it applies to (all apps or one), then for all
/// apps the switch, the presets and a row per band; for one app its choice
/// and, for its own EQ, the bands.
struct EqualizerRows: View {
    @ObservedObject var equalizer: Equalizer
    let eq: EqConfig
    let send: (EqConfig) -> Void
    /// The volume mixer, for the per-app scope; nil shows all apps only.
    var mixer: VolumeMixer? = nil

    var body: some View {
        if let mixer {
            ScopedRows(mixer: mixer, rows: self)
        } else {
            rows(nil)
        }
    }

    /// The app shown, if the scope names one still in the list.
    static func scoped(_ m: VolumeMixer) -> MixerApp? {
        m.eqScope.flatMap { id in m.apps.first { $0.id == id } }
    }

    @ViewBuilder func rows(_ mixer: VolumeMixer?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let p = equalizer.problem { problem(p) }
            if let mixer {
                scopeRow(mixer)
                Hairline()
            }
            if let mixer, let app = Self.scoped(mixer) {
                appRows(mixer, app)
            } else {
                allRows
            }
        }
    }

    private func scopeRow(_ mixer: VolumeMixer) -> some View {
        let app = Self.scoped(mixer)
        let m = mixer
        let listed = m.apps
        return HStack(spacing: NSpace.m) {
            Text(verbatim: "Applies to").nfont(.body).foregroundStyle(NT.text1).lineLimit(1)
            Spacer(minLength: NSpace.m)
            Menu {
                Button(EqualizerText.allApps) { mixer.eqScope = nil }
                ForEach(listed) { a in Button(a.name) { mixer.eqScope = a.id } }
            } label: {
                menuLabel(app?.name ?? EqualizerText.allApps)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel(Text(verbatim: "Applies to \(app?.name ?? EqualizerText.allApps)"))
        }
        .frame(minHeight: MacPane.stripHeight)
    }

    private func menuLabel(_ title: String) -> some View {
        HStack(spacing: NSpace.xs) {
            Text(verbatim: title).nfont(.body).foregroundStyle(NT.text1).lineLimit(1)
            Image(systemName: "chevron.up.chevron.down").glyph(NGlyph.small).foregroundStyle(NT.text3)
        }
    }

    @ViewBuilder private var allRows: some View {
        HStack(spacing: NSpace.m) {
            Text(verbatim: "Equalizer").nfont(.body).foregroundStyle(NT.text1).lineLimit(1)
            Spacer(minLength: NSpace.m)
            NotchToggle(
                isOn: Binding(
                    get: { eq.enabled },
                    set: {
                        var c = eq
                        c.enabled = $0
                        send(c)
                    }), label: "Equalizer")
        }
        .frame(minHeight: MacPane.stripHeight)
        Hairline()
        SegmentedPill(
            options: EqPreset.allCases.filter { $0 != .custom }.map { ($0, $0.title) },
            selection: Binding(get: { eq.preset }, set: { send(Self.choose($0, in: eq)) }),
            label: "Preset", height: NControl.small
        )
        .frame(minHeight: MacPane.stripHeight)
        ForEach(Array(EQMath.bands.enumerated()), id: \.offset) { i, f in
            Hairline()
            band(i, f, value: eq.bands.indices.contains(i) ? eq.bands[i] : 0) { send(Self.move(i, to: $0, in: eq)) }
        }
    }

    /// One app: same as all apps, off, a preset or custom; the bands for its own.
    @ViewBuilder private func appRows(_ mixer: VolumeMixer, _ app: MixerApp) -> some View {
        let pref = mixer.prefs[app.id]
        let own = pref?.eq
        HStack(spacing: NSpace.m) {
            Text(verbatim: "EQ").nfont(.body).foregroundStyle(NT.text1).lineLimit(1)
            Spacer(minLength: NSpace.m)
            Menu {
                Button(EqualizerText.same) { mixer.setEQ(app.id, nil) }
                Button(EqualizerText.off) { mixer.setEQ(app.id, .flat) }
                ForEach(EqPreset.allCases.filter { $0 != .flat }, id: \.self) { p in
                    Button(p.title) { mixer.setEQ(app.id, p) }
                }
            } label: {
                menuLabel(own == nil ? EqualizerText.same : own == .flat ? EqualizerText.off : own?.title ?? "")
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel(Text(verbatim: "\(app.name) EQ, \(EqualizerText.choice(own))"))
        }
        .frame(minHeight: MacPane.stripHeight)
        if let bands = pref?.ownBands {
            ForEach(Array(EQMath.bands.enumerated()), id: \.offset) { i, f in
                Hairline()
                band(i, f, value: bands.indices.contains(i) ? bands[i] : 0) { mixer.moveBand(app.id, i, to: $0) }
            }
        }
    }

    /// A preset puts its gains in every band.
    static func choose(_ p: EqPreset, in c: EqConfig) -> EqConfig {
        var c = c
        c.preset = p
        if let g = p.gains { c.bands = g }
        return c
    }

    /// One band moved by hand: Custom, unless the bands are a preset's.
    static func move(_ i: Int, to v: Int, in c: EqConfig) -> EqConfig {
        var c = c
        guard c.bands.indices.contains(i) else { return c }
        c.bands[i] = min(max(v, EQMath.range.lowerBound), EQMath.range.upperBound)
        c.preset = EqPreset.allCases.first { $0.gains == c.bands } ?? .custom
        return c
    }

    private func band(_ i: Int, _ f: Double, value v: Int, set: @escaping (Int) -> Void) -> some View {
        HStack(spacing: NSpace.m) {
            Text(verbatim: EQMath.label(f)).nfont(.body).foregroundStyle(NT.text1).monospacedDigit()
                .frame(width: 52, alignment: .leading)
            Slider(
                value: Binding(get: { Double(v) }, set: { set(Int($0.rounded())) }),
                in: Double(EQMath.range.lowerBound)...Double(EQMath.range.upperBound), step: 1
            )
            .controlSize(.mini).tint(NT.accent)
            .accessibilityLabel(Text(verbatim: "\(EQMath.label(f)) band"))
            Text(verbatim: EQMath.db(v)).nfont(.caption).monospacedDigit().foregroundStyle(NT.text2)
                .frame(width: 40, alignment: .trailing)
        }
        .frame(minHeight: MacPane.stripHeight)
        .accessibilityElement(children: .contain)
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

/// Observes the mixer, so the page follows the scope and the app's choice.
private struct ScopedRows: View {
    @ObservedObject var mixer: VolumeMixer
    let rows: EqualizerRows
    var body: some View {
        rows.rows(mixer)
            .onAppear { mixer.show() }
            .onDisappear { mixer.hide() }
    }
}

/// The page's Reset: the shown scope only (all apps flat; one app back to all apps').
struct EqualizerReset: View {
    let eq: EqConfig
    let send: (EqConfig) -> Void
    var mixer: VolumeMixer? = nil

    var body: some View {
        if let mixer {
            Scoped(mixer: mixer, eq: eq, send: send)
        } else {
            Self.all(eq, send)
        }
    }

    static func all(_ eq: EqConfig, _ send: @escaping (EqConfig) -> Void) -> some View {
        TextPill(title: "Reset", height: NControl.small) { send(EqualizerRows.choose(.flat, in: eq)) }
            .disabled(eq.bands.allSatisfy { $0 == 0 })
    }

    private struct Scoped: View {
        @ObservedObject var mixer: VolumeMixer
        let eq: EqConfig
        let send: (EqConfig) -> Void
        var body: some View {
            if let app = EqualizerRows.scoped(mixer) {
                TextPill(title: "Reset", height: NControl.small) { mixer.setEQ(app.id, nil) }
                    .disabled(mixer.prefs[app.id]?.eq == nil)
            } else {
                EqualizerReset.all(eq, send)
            }
        }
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
    func load(_ coefficients: [Float]) {}
    func stop() {}
    func watch(_ changed: @escaping () -> Void) {}
    func unwatch() {}
}
