import AppKit
import AudioToolbox
import CoreAudio
import Darwin
import SwiftUI

// Volume mixer (Utilities › Volume mixer): the apps making sound now, the
// output's volume and mute, and a Mute per app. Apps are Core Audio's
// process objects (`kAudioHardwarePropertyProcessObjectList`) that are
// running output, grouped under the app they belong to (a browser's helper
// processes under the browser). An app is muted with a process tap whose
// mute behaviour is `muted` (macOS 14.2+): it exists only while that app is
// muted, so nothing processes audio for the others, and it is private to
// LiteNotch, so it goes when LiteNotch does. The tap is read by a private
// aggregate device whose IOProc plays it to the output at a gain
// (`CoreAudioMixer.scale`): 0 for a muted app (a tap with no device
// reading it muted nothing), the level for an app below 100 %; at 100 %
// and not muted there is none, so nothing runs. Changes come from property
// listeners, held only while the page or its card is on screen or a tap
// exists; never a timer.

/// A Core Audio client process.
public struct AudioProcess: Equatable, Sendable {
    public var object: AudioObjectID
    public var pid: pid_t
    public var bundleID: String
    /// Sending audio to an output now.
    public var playing: Bool
}

/// A running app as `NSRunningApplication` names it.
public struct AppIdentity: Equatable, Sendable {
    public var pid: pid_t
    public var bundleID: String
    public var name: String
    /// A Dock app (`.regular`), as opposed to a helper or a daemon.
    public var regular: Bool
}

/// One row: an app and every process of its that Core Audio knows.
public struct MixerApp: Equatable, Identifiable, Sendable {
    /// The app's bundle id, or `pid:N` without one.
    public var id: String
    public var name: String
    public var pid: pid_t
    public var objects: [AudioObjectID]
    public var playing: Bool
}

public enum MixerText {
    /// The id of the output's own row (↑ ↓ and Space reach it too).
    public static let outputRow = "output"
    /// The microphone's row (the default input device).
    public static let inputRow = "input"
    public static let noInputVolume = "This microphone has no volume macOS can set."
    public static let inputFailed = "Could not change the microphone."
    public static let privacyURL = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture")!
    public static let explain =
        "Muting an app uses macOS's system audio recording. macOS asks once; LiteNotch only silences the app and never records or keeps any sound."
    public static let denied =
        "Allow LiteNotch under Privacy & Security › Screen & System Audio Recording."
    public static let tooOld = "Muting an app needs macOS 14.2 or later."

    /// The processes grouped under their apps, LiteNotch's own left out, by name.
    /// The owner is the process itself if it is a Dock app, else the app whose
    /// bundle id is a prefix of the process's (`com.google.Chrome.helper`), else
    /// the nearest Dock app among its parents, else the process alone.
    public static func group(
        _ procs: [AudioProcess], own: pid_t, identity: (pid_t) -> AppIdentity?, parent: (pid_t) -> pid_t?,
        apps: [AppIdentity]
    ) -> [MixerApp] {
        var rows: [String: MixerApp] = [:]
        for p in procs where p.pid != own {
            let o = owner(p, identity: identity, parent: parent, apps: apps)
            guard o.pid != own else { continue }
            let key = o.bundleID.isEmpty ? "pid:\(o.pid)" : o.bundleID
            var row = rows[key] ?? MixerApp(id: key, name: clean(o.name), pid: o.pid, objects: [], playing: false)
            row.objects.append(p.object)
            row.playing = row.playing || p.playing
            rows[key] = row
        }
        return rows.values.map {
            var r = $0; r.objects.sort(); return r
        }
        .sorted { ($0.name.lowercased(), $0.id) < ($1.name.lowercased(), $1.id) }
    }

    static func owner(
        _ p: AudioProcess, identity: (pid_t) -> AppIdentity?, parent: (pid_t) -> pid_t?, apps: [AppIdentity]
    ) -> AppIdentity {
        let me = identity(p.pid)
        if let me, me.regular { return me }
        let bundle = p.bundleID.isEmpty ? (me?.bundleID ?? "") : p.bundleID
        if let a = apps.filter({ $0.regular && !$0.bundleID.isEmpty && bundle.hasPrefix($0.bundleID + ".") })
            .max(by: { $0.bundleID.count < $1.bundleID.count })
        {
            return a
        }
        var pid = p.pid
        for _ in 0..<8 {
            guard let up = parent(pid), up > 1, up != pid else { break }
            pid = up
            if let a = identity(pid), a.regular { return a }
        }
        let name = me?.name ?? (bundle.isEmpty ? "Process \(p.pid)" : bundle)
        return AppIdentity(pid: p.pid, bundleID: bundle, name: name.isEmpty ? "Process \(p.pid)" : name, regular: false)
    }

    /// An app names itself, so it is cleaned like a device name, and never empty.
    public static func clean(_ s: String) -> String {
        let c = AudioText.clean(s)
        return c.isEmpty ? "Unnamed app" : c
    }

    public static func clamp(_ v: Float) -> Float { v.isFinite ? min(max(v, 0), 1) : 0 }

    public static func percent(_ v: Float) -> String { "\(Int((clamp(v) * 100).rounded()))%" }

    /// A slider level to an amplitude gain: squared, so the slider's middle
    /// sounds about half as loud rather than barely quieter.
    public static func gain(_ level: Float) -> Float {
        let l = clamp(level)
        return l * l
    }

    /// An app needs the scaling tap only below full level and while not muted
    /// (a mute tap silences it already).
    public static func needsScale(_ level: Float, muted: Bool) -> Bool { !muted && clamp(level) < 1 }

    /// Most apps remembered (`settings.mixer.apps`); the core keeps the same cap.
    public static let maxSaved = 50
}

public enum MixerError: Error, Equatable {
    /// macOS refused (the audio recording permission, most likely).
    case refused(OSStatus)
    case unsupported
}

/// Core Audio and the running apps; a fake stands in for it in tests.
public protocol MixerSystem: AnyObject {
    var ownPID: pid_t { get }
    func processes() -> [AudioProcess]
    func identity(_ pid: pid_t) -> AppIdentity?
    func parent(_ pid: pid_t) -> pid_t?
    func runningApps() -> [AppIdentity]
    func icon(_ pid: pid_t) -> NSImage?
    func outputDevice() -> AudioObjectID?
    func outputName() -> String?
    /// 0...1, nil when the device has no volume.
    func volume() -> Float?
    func setVolume(_ v: Float)
    func outputMuted() -> Bool?
    func setOutputMuted(_ on: Bool)
    /// The default input device (the microphone).
    func inputDevice() -> AudioObjectID?
    func inputName() -> String?
    /// 0...1; nil when the device has no volume macOS can set.
    func inputVolume() -> Float?
    /// False when macOS refused.
    func setInputVolume(_ v: Float) -> Bool
    func inputMuted() -> Bool?
    func setInputMuted(_ on: Bool) -> Bool
    /// A tap that silences these processes and plays them again to the
    /// output at `gain`; its id. Mute is this at gain 0: a tap's mute holds
    /// only while a running device reads the tap, so a bare tap muted nothing.
    func scale(_ objects: [AudioObjectID], gain: Float) throws -> AudioObjectID
    func setGain(_ tap: AudioObjectID, _ gain: Float)
    func unscale(_ tap: AudioObjectID)
    /// Calls `changed` on the main queue when processes, the output or its volume change.
    func watch(_ changed: @escaping () -> Void)
    func unwatch()
}

/// What the user set for one app; the defaults are 100 %, unmuted.
public struct AppPref: Equatable {
    public var level: Float = 1
    public var muted = false
    public var isDefault: Bool { level >= 1 && !muted }
}

@MainActor
public final class VolumeMixer: ObservableObject {
    /// Every app with a Core Audio process, playing (or set) first, then by name.
    @Published public private(set) var apps: [MixerApp] = []
    /// The silent ones are shown too ("Show all").
    @Published public var showAll = false
    @Published public private(set) var volume: Float?
    @Published public private(set) var outputMuted = false
    @Published public private(set) var outputName: String?
    /// The microphone: nil name when there is no input device.
    @Published public private(set) var inputName: String?
    @Published public private(set) var inputVolume: Float?
    @Published public private(set) var inputMuted = false
    /// What each app is set to, by app id (bundle id, or `pid:N` kept for this run only).
    @Published public private(set) var prefs: [String: AppPref] = [:]
    /// What went wrong last, shown on the page; nil when all is well.
    @Published public private(set) var problem: String?
    /// The last mute was refused: the card says the permission is needed.
    @Published public private(set) var needsPermission = false
    /// The app waiting for the user to read `MixerText.explain` before its first mute.
    @Published public var pendingMute: String?
    /// Called with the list to save in `settings.mixer.apps` after the user changes an app.
    public var onSave: (([MixerAppSetting]) -> Void)?

    private struct Tap {
        var tap: AudioObjectID
        var objects: [AudioObjectID]
        var gain: Float
    }
    private let system: MixerSystem
    private let defaults: UserDefaults
    /// Gain-0 taps of muted apps; `scalers`, of apps below 100 %.
    private var taps: [String: Tap] = [:]
    private var scalers: [String: Tap] = [:]
    /// App ids by their last change, oldest first: the order they are saved in.
    private var order: [String] = []
    private var saved: [MixerAppSetting] = []
    private var viewers = 0
    private var watching = false
    private var device: AudioObjectID?
    private var readOnce = false
    static let explainedKey = "mixerExplained"

    public init(system: MixerSystem, defaults: UserDefaults = .standard) {
        self.system = system
        self.defaults = defaults
    }

    public var explained: Bool { defaults.bool(forKey: Self.explainedKey) }

    /// App ids set to muted.
    public var muted: Set<String> { Set(prefs.filter { $0.value.muted }.keys) }
    /// Each app's own level, 0...1, for the apps not at 100 %.
    public var levels: [String: Float] { prefs.compactMapValues { $0.level < 1 ? $0.level : nil } }

    /// The page or its card came on screen.
    public func show() {
        viewers += 1
        read()
    }

    /// It went away; listening stops unless an app is set.
    public func hide() {
        viewers = max(0, viewers - 1)
        updateWatch()
    }

    public var listening: Bool { watching }

    public func icon(_ app: MixerApp) -> NSImage? { system.icon(app.pid) }

    /// What was saved (`settings.mixer.apps`), from every view model; acts only on a change.
    public func load(_ list: [MixerAppSetting]) {
        guard list != saved else { return }
        saved = list
        // This run's `pid:` choices are never saved, so they stay.
        prefs = prefs.filter { $0.key.hasPrefix("pid:") }
        order = order.filter { $0.hasPrefix("pid:") }
        for s in list where !s.bundleId.isEmpty {
            prefs[s.bundleId] = AppPref(level: MixerText.clamp(Float(s.level) / 100), muted: s.muted)
            order.append(s.bundleId)
        }
        if readOnce { read() }
    }

    func read() {
        let all = MixerText.group(
            system.processes(), own: system.ownPID, identity: system.identity, parent: system.parent, apps: system.runningApps())
        let now = system.outputDevice()
        // Through no output at all too (nil), so AirPods connecting after it count.
        let moved = readOnce && now != device
        device = now
        readOnce = true
        for id in Set(taps.keys).union(scalers.keys) where !all.contains(where: { $0.id == id }) {
            // The app quit: its taps go, what it was set to stays.
            if let t = taps.removeValue(forKey: id) { system.unscale(t.tap) }
            if let t = scalers.removeValue(forKey: id) { system.unscale(t.tap) }
        }
        for app in all { reconcile(app, remake: moved) }
        apps = all.filter(isUp) + all.filter { !isUp($0) }
        volume = system.volume().map(MixerText.clamp)
        outputMuted = system.outputMuted() ?? false
        outputName = system.outputName().map(AudioText.clean)
        inputName = system.inputDevice() == nil ? nil : system.inputName().map(AudioText.clean) ?? "Microphone"
        inputVolume = inputName == nil ? nil : system.inputVolume().map(MixerText.clamp)
        inputMuted = inputName == nil ? false : system.inputMuted() ?? false
        updateWatch()
    }

    /// Makes the app's taps match what it is set to. Nothing runs for an
    /// app until it plays (or already has a tap); a refused mute is undone.
    private func reconcile(_ app: MixerApp, remake: Bool = false) {
        let id = app.id
        let live = app.playing || taps[id] != nil || scalers[id] != nil
        var p = prefs[id] ?? AppPref()
        if let t = taps[id], !(p.muted && live) || remake || t.objects != app.objects {
            system.unscale(t.tap)
            taps[id] = nil
        }
        if p.muted && live && taps[id] == nil {
            do {
                taps[id] = Tap(tap: try system.scale(app.objects, gain: 0), objects: app.objects, gain: 0)
            } catch {
                fail(app.name, error)
                p.muted = false
                set(id, p, save: true)
            }
        }
        let want = live && MixerText.needsScale(p.level, muted: p.muted)
        if let s = scalers[id], !want || remake || s.objects != app.objects {
            system.unscale(s.tap)
            scalers[id] = nil
        }
        guard want else { return }
        let gain = MixerText.gain(p.level)
        if let s = scalers[id] {
            if s.gain != gain {
                system.setGain(s.tap, gain)
                scalers[id]?.gain = gain
            }
        } else {
            do {
                scalers[id] = Tap(tap: try system.scale(app.objects, gain: gain), objects: app.objects, gain: gain)
            } catch {
                fail(app.name, error, verb: "change the volume of")
            }
        }
    }

    private func fail(_ name: String, _ error: Error, verb: String = "mute") {
        if case MixerError.unsupported = error {
            problem = MixerText.tooOld
        } else {
            needsPermission = true
            problem = "Could not \(verb) \(name). " + MixerText.denied
        }
    }

    /// Records a choice; saved (bundle ids only, newest last, at most
    /// `MixerText.maxSaved`) when `save`.
    private func set(_ id: String, _ p: AppPref, save: Bool) {
        prefs[id] = p.isDefault ? nil : p
        order.removeAll { $0 == id }
        if !p.isDefault { order.append(id) }
        guard save else { return }
        let list = order.filter { !$0.hasPrefix("pid:") }.compactMap { id in
            prefs[id].map { MixerAppSetting(bundleId: id, level: Int(($0.level * 100).rounded()), muted: $0.muted) }
        }
        saved = Array(list.suffix(MixerText.maxSaved))
        onSave?(saved)
    }

    /// The user changed an app: record, save, apply.
    private func change(_ id: String, any: Bool = false, _ edit: (inout AppPref) -> Void) {
        let app = apps.first(where: { $0.id == id })
        guard app != nil || (any && prefs[id] != nil) else { return }
        var p = prefs[id] ?? AppPref()
        edit(&p)
        problem = nil
        set(id, p, save: true)
        if let app { reconcile(app) }
        if problem == nil { needsPermission = false }
        updateWatch()
    }

    /// An app's own level, 1 when not set.
    public func level(_ id: String) -> Float { prefs[id]?.level ?? 1 }

    /// Set an app's level; the scaling tap comes and goes with it.
    public func setLevel(_ id: String, _ v: Float) {
        let l = MixerText.clamp(v)
        change(id) { $0.level = l }
    }

    /// Back to 100 %, unmuted; the saved entry goes.
    public func reset(_ id: String) { change(id, any: true) { $0 = AppPref() } }

    /// Told the processes with a mixer tap whenever that set changes (the equalizer leaves them out).
    public var onTaps: (([AudioObjectID]) -> Void)? {
        didSet { onTaps?(tapped) }
    }
    private var tapped: [AudioObjectID] { (taps.values.flatMap(\.objects) + scalers.values.flatMap(\.objects)).sorted() }
    private var lastTapped: [AudioObjectID] = []

    private func updateWatch() {
        if tapped != lastTapped {
            lastTapped = tapped
            onTaps?(lastTapped)
        }
        // Something set: listen, so the app is caught when it starts playing.
        let want = viewers > 0 || !taps.isEmpty || !scalers.isEmpty || !prefs.isEmpty
        guard want != watching else { return }
        watching = want
        if want {
            system.watch { [weak self] in MainActor.assumeIsolated { self?.read() } }
        } else {
            system.unwatch()
        }
    }

    /// Mute or unmute; the first mute ever waits for `confirmMute`.
    public func toggle(_ id: String) {
        if id == MixerText.outputRow { return setOutputMuted(!outputMuted) }
        if id == MixerText.inputRow { return setInputMuted(!inputMuted) }
        if muted.contains(id) { return setMuted(id, false) }
        guard explained else {
            pendingMute = id
            return
        }
        setMuted(id, true)
    }

    public func confirmMute() {
        defaults.set(true, forKey: Self.explainedKey)
        if let id = pendingMute { setMuted(id, true) }
        pendingMute = nil
    }

    public func setMuted(_ id: String, _ on: Bool) {
        guard (prefs[id]?.muted ?? false) != on else { return }
        change(id) { $0.muted = on }
    }

    public func setVolume(_ v: Float) {
        let c = MixerText.clamp(v)
        system.setVolume(c)
        volume = c
    }

    public func setOutputMuted(_ on: Bool) {
        system.setOutputMuted(on)
        outputMuted = system.outputMuted() ?? on
    }

    public func setInputVolume(_ v: Float) {
        let c = MixerText.clamp(v)
        guard system.setInputVolume(c) else {
            problem = MixerText.inputFailed
            return
        }
        inputVolume = c
    }

    public func setInputMuted(_ on: Bool) {
        if !system.setInputMuted(on) { problem = MixerText.inputFailed }
        inputMuted = system.inputMuted() ?? false
    }

    /// LiteNotch quits: every tap goes, the listeners too.
    public func stop() {
        for t in taps.values { system.unscale(t.tap) }
        for t in scalers.values { system.unscale(t.tap) }
        taps = [:]
        scalers = [:]
        viewers = 0
        prefs = [:]
        updateWatch()
    }

    /// Above the fold: playing, tapped or set.
    private func isUp(_ a: MixerApp) -> Bool { a.playing || taps[a.id] != nil || scalers[a.id] != nil || prefs[a.id] != nil }

    /// The app rows on the page: those above the fold, and the rest with Show all.
    public var shown: [MixerApp] { showAll ? apps : apps.filter(isUp) }
    /// Silent apps behind the fold.
    public var folded: Int { apps.count - apps.filter(isUp).count }

    /// The rows ↑ ↓ walk: the output, the microphone, then each app shown.
    public var rowIDs: [String] { [MixerText.outputRow] + (inputName == nil ? [] : [MixerText.inputRow]) + shown.map(\.id) }

    /// The overview card's figure and line.
    public var summary: (String, String) {
        if needsPermission { return ("\u{2013}", "Permission needed") }
        let playing = apps.filter(\.playing).count
        let mutedNow = apps.filter { muted.contains($0.id) }.count
        let value = outputMuted ? "Muted" : volume.map(MixerText.percent) ?? "\u{2013}"
        switch (playing, mutedNow) {
        case (0, 0): return (value, "Nothing playing")
        case (_, 0): return (value, playing == 1 ? "1 app playing" : "\(playing) apps playing")
        case (_, let m): return (value, m == 1 ? "1 app muted" : "\(m) apps muted")
        }
    }
}

/// Core Audio itself.
public final class CoreAudioMixer: MixerSystem {
    private var listeners: [(AudioObjectID, AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []
    private var perObject: [(AudioObjectID, AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []

    public init() {}

    public var ownPID: pid_t { getpid() }

    static let system = AudioObjectID(kAudioObjectSystemObject)

    static func address(
        _ s: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: s, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    static func value<T>(_ id: AudioObjectID, _ addr: AudioObjectPropertyAddress, _ initial: T) -> T? {
        var a = addr
        var v = initial
        var size = UInt32(MemoryLayout<T>.size)
        return AudioObjectGetPropertyData(id, &a, 0, nil, &size, &v) == noErr ? v : nil
    }

    static func string(_ id: AudioObjectID, _ addr: AudioObjectPropertyAddress) -> String? {
        var a = addr
        var s: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &a, 0, nil, &size, &s) == noErr else { return nil }
        return s?.takeRetainedValue() as String?
    }

    private func objects() -> [AudioObjectID] {
        var a = Self.address(kAudioHardwarePropertyProcessObjectList)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(Self.system, &a, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(Self.system, &a, 0, nil, &size, &ids) == noErr else { return [] }
        return ids
    }

    public func processes() -> [AudioProcess] {
        objects().compactMap { id in
            guard let pid = Self.value(id, Self.address(kAudioProcessPropertyPID), pid_t(0)), pid > 0 else { return nil }
            return AudioProcess(
                object: id, pid: pid, bundleID: Self.string(id, Self.address(kAudioProcessPropertyBundleID)) ?? "",
                playing: Self.value(id, Self.address(kAudioProcessPropertyIsRunningOutput), UInt32(0)) == 1)
        }
    }

    private static func identity(_ a: NSRunningApplication) -> AppIdentity {
        AppIdentity(
            pid: a.processIdentifier, bundleID: a.bundleIdentifier ?? "", name: a.localizedName ?? "",
            regular: a.activationPolicy == .regular)
    }

    public func identity(_ pid: pid_t) -> AppIdentity? { NSRunningApplication(processIdentifier: pid).map(Self.identity) }

    public func parent(_ pid: pid_t) -> pid_t? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
        return info.kp_eproc.e_ppid
    }

    public func runningApps() -> [AppIdentity] {
        NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.map(Self.identity)
    }

    public func icon(_ pid: pid_t) -> NSImage? { NSRunningApplication(processIdentifier: pid)?.icon }

    public func outputDevice() -> AudioObjectID? {
        Self.value(Self.system, Self.address(kAudioHardwarePropertyDefaultOutputDevice), AudioObjectID(0))
            .flatMap { $0 == 0 ? nil : $0 }
    }

    public func outputName() -> String? { outputDevice().flatMap { Self.string($0, Self.address(kAudioObjectPropertyName)) } }

    private static let volumeAddress = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyScopeOutput)
    private static let muteAddress = address(kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput)

    public func volume() -> Float? { outputDevice().flatMap { Self.value($0, Self.volumeAddress, Float32(0)) } }

    public func setVolume(_ v: Float) {
        guard let d = outputDevice() else { return }
        var a = Self.volumeAddress
        var x = Float32(MixerText.clamp(v))
        AudioObjectSetPropertyData(d, &a, 0, nil, UInt32(MemoryLayout<Float32>.size), &x)
    }

    public func outputMuted() -> Bool? { outputDevice().flatMap { Self.value($0, Self.muteAddress, UInt32(0)) }.map { $0 != 0 } }

    public func inputDevice() -> AudioObjectID? {
        Self.value(Self.system, Self.address(kAudioHardwarePropertyDefaultInputDevice), AudioObjectID(0))
            .flatMap { $0 == 0 ? nil : $0 }
    }

    public func inputName() -> String? { inputDevice().flatMap { Self.string($0, Self.address(kAudioObjectPropertyName)) } }

    private static let inputVolumeAddress = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyScopeInput)
    private static let inputMuteAddress = address(kAudioDevicePropertyMute, kAudioDevicePropertyScopeInput)

    private static func settable(_ d: AudioObjectID, _ addr: AudioObjectPropertyAddress) -> Bool {
        var a = addr
        var can: DarwinBoolean = false
        return AudioObjectHasProperty(d, &a) && AudioObjectIsPropertySettable(d, &a, &can) == noErr && can.boolValue
    }

    public func inputVolume() -> Float? {
        guard let d = inputDevice(), Self.settable(d, Self.inputVolumeAddress) else { return nil }
        return Self.value(d, Self.inputVolumeAddress, Float32(0))
    }

    public func setInputVolume(_ v: Float) -> Bool {
        guard let d = inputDevice() else { return false }
        var a = Self.inputVolumeAddress
        var x = Float32(MixerText.clamp(v))
        return AudioObjectSetPropertyData(d, &a, 0, nil, UInt32(MemoryLayout<Float32>.size), &x) == noErr
    }

    public func inputMuted() -> Bool? {
        inputDevice().flatMap { Self.value($0, Self.inputMuteAddress, UInt32(0)) }.map { $0 != 0 }
    }

    public func setInputMuted(_ on: Bool) -> Bool {
        guard let d = inputDevice() else { return false }
        var a = Self.inputMuteAddress
        var x: UInt32 = on ? 1 : 0
        return AudioObjectSetPropertyData(d, &a, 0, nil, UInt32(MemoryLayout<UInt32>.size), &x) == noErr
    }

    public func setOutputMuted(_ on: Bool) {
        guard let d = outputDevice() else { return }
        var a = Self.muteAddress
        var x: UInt32 = on ? 1 : 0
        AudioObjectSetPropertyData(d, &a, 0, nil, UInt32(MemoryLayout<UInt32>.size), &x)
    }

    private func destroyTap(_ tap: AudioObjectID) {
        if #available(macOS 14.2, *) { AudioHardwareDestroyProcessTap(tap) }
    }

    /// A scaling tap's parts, by tap id.
    private struct Scaler {
        var aggregate: AudioObjectID
        var proc: AudioDeviceIOProcID
        /// Written on the main thread, read by the IOProc: a plain aligned Float.
        var gain: UnsafeMutablePointer<Float>
    }
    private var scalers: [AudioObjectID: Scaler] = [:]

    /// Realtime: no allocation, lock or runtime call. Copies the tap's input
    /// buffers to the output buffers times the gain, silence where there is none.
    private static let scaleProc: AudioDeviceIOProc = { _, _, input, _, output, _, client in
        guard let client else { return noErr }
        let g = client.assumingMemoryBound(to: Float.self).pointee
        let ins = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        let outs = UnsafeMutableAudioBufferListPointer(output)
        // shortcut: buffers are paired in order as Float32; a device whose layout differs from the tap's stereo mix plays it unmatched.
        for i in 0..<outs.count {
            guard let o = outs[i].mData else { continue }
            let on = Int(outs[i].mDataByteSize) / MemoryLayout<Float>.size
            let dst = o.assumingMemoryBound(to: Float.self)
            var n = 0
            if i < ins.count, let src = ins[i].mData?.assumingMemoryBound(to: Float.self) {
                n = min(on, Int(ins[i].mDataByteSize) / MemoryLayout<Float>.size)
                for k in 0..<n { dst[k] = src[k] * g }
            }
            if n < on { (dst + n).update(repeating: 0, count: on - n) }
        }
        return noErr
    }

    public func scale(_ objects: [AudioObjectID], gain: Float) throws -> AudioObjectID {
        guard #available(macOS 14.2, *) else { throw MixerError.unsupported }
        guard let out = outputDevice(), let outUID = Self.string(out, Self.address(kAudioDevicePropertyDeviceUID)) else {
            throw MixerError.refused(kAudioHardwareBadDeviceError)
        }
        let d = CATapDescription(stereoMixdownOfProcesses: objects)
        d.muteBehavior = .muted
        d.isPrivate = true
        d.name = "LiteNotch volume"
        var tap = AudioObjectID(kAudioObjectUnknown)
        var status = AudioHardwareCreateProcessTap(d, &tap)
        guard status == noErr, tap != kAudioObjectUnknown else { throw MixerError.refused(status) }
        let desc: [String: Any] = [
            kAudioAggregateDeviceNameKey: "LiteNotch volume",
            kAudioAggregateDeviceUIDKey: "dev.litenotch.volume.\(UUID().uuidString)",
            kAudioAggregateDeviceMainSubDeviceKey: outUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outUID]],
            kAudioAggregateDeviceTapListKey: [
                [kAudioSubTapUIDKey: d.uuid.uuidString, kAudioSubTapDriftCompensationKey: true]
            ],
        ]
        var agg = AudioObjectID(kAudioObjectUnknown)
        status = AudioHardwareCreateAggregateDevice(desc as CFDictionary, &agg)
        guard status == noErr, agg != kAudioObjectUnknown else {
            AudioHardwareDestroyProcessTap(tap)
            throw MixerError.refused(status)
        }
        let g = UnsafeMutablePointer<Float>.allocate(capacity: 1)
        g.initialize(to: MixerText.clamp(gain))
        var proc: AudioDeviceIOProcID?
        status = AudioDeviceCreateIOProcID(agg, Self.scaleProc, g, &proc)
        if status == noErr, let proc {
            status = AudioDeviceStart(agg, proc)
            if status == noErr {
                scalers[tap] = Scaler(aggregate: agg, proc: proc, gain: g)
                return tap
            }
            AudioDeviceDestroyIOProcID(agg, proc)
        }
        AudioHardwareDestroyAggregateDevice(agg)
        AudioHardwareDestroyProcessTap(tap)
        g.deallocate()
        throw MixerError.refused(status)
    }

    public func setGain(_ tap: AudioObjectID, _ gain: Float) { scalers[tap]?.gain.pointee = MixerText.clamp(gain) }

    public func unscale(_ tap: AudioObjectID) {
        guard let s = scalers.removeValue(forKey: tap) else { return }
        // Stop returns once the IOProc is no longer running, so the gain can go after it.
        AudioDeviceStop(s.aggregate, s.proc)
        AudioDeviceDestroyIOProcID(s.aggregate, s.proc)
        AudioHardwareDestroyAggregateDevice(s.aggregate)
        destroyTap(tap)
        s.gain.deallocate()
    }

    private func listen(
        _ id: AudioObjectID, _ addr: AudioObjectPropertyAddress,
        into list: inout [(AudioObjectID, AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)],
        _ block: @escaping AudioObjectPropertyListenerBlock
    ) {
        var a = addr
        if AudioObjectAddPropertyListenerBlock(id, &a, .main, block) == noErr { list.append((id, addr, block)) }
    }

    private static func drop(_ list: inout [(AudioObjectID, AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)]) {
        for (id, addr, block) in list {
            var a = addr
            AudioObjectRemovePropertyListenerBlock(id, &a, .main, block)
        }
        list = []
    }

    /// Each process's "running output" and the output's volume and mute; renewed
    /// when the process list or the default output changes.
    private func watchObjects(_ changed: @escaping () -> Void) {
        Self.drop(&perObject)
        for id in objects() {
            listen(id, Self.address(kAudioProcessPropertyIsRunningOutput), into: &perObject) { _, _ in changed() }
        }
        if let d = outputDevice() {
            for addr in [Self.volumeAddress, Self.muteAddress] { listen(d, addr, into: &perObject) { _, _ in changed() } }
        }
        if let d = inputDevice() {
            for addr in [Self.inputVolumeAddress, Self.inputMuteAddress] { listen(d, addr, into: &perObject) { _, _ in changed() } }
        }
    }

    public func watch(_ changed: @escaping () -> Void) {
        unwatch()
        watchObjects(changed)
        for sel in [
            kAudioHardwarePropertyProcessObjectList, kAudioHardwarePropertyDefaultOutputDevice, kAudioHardwarePropertyDefaultInputDevice,
        ] {
            listen(Self.system, Self.address(sel), into: &listeners) { [weak self] _, _ in
                self?.watchObjects(changed)
                changed()
            }
        }
    }

    public func unwatch() {
        Self.drop(&perObject)
        Self.drop(&listeners)
    }
}

/// The mixer page: the output first, then each app making sound.
struct MixerRows: View {
    @ObservedObject var mixer: VolumeMixer
    var selected: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let id = mixer.pendingMute { explain(id) }
            if let p = mixer.problem { problem(p) }
            outputRow
            if let name = mixer.inputName {
                Hairline()
                inputRow(name)
            }
            if mixer.shown.isEmpty {
                Hairline()
                VStack(alignment: .leading, spacing: 0) { EmptyRowText(title: "Nothing is playing.") }
                    .frame(minHeight: MacPane.stripHeight)
            }
            ForEach(mixer.shown) { app in
                Hairline()
                appRow(app)
            }
            if mixer.folded > 0 {
                Hairline()
                HStack {
                    TextPill(
                        title: mixer.showAll ? "Show fewer" : "Show all (\(mixer.folded) silent)", height: NControl.small
                    ) { mixer.showAll.toggle() }
                    Spacer(minLength: 0)
                }
                .frame(minHeight: MacPane.stripHeight)
            }
        }
        .onAppear { mixer.show() }
        .onDisappear { mixer.hide() }
    }

    private var outputRow: some View {
        HStack(spacing: NSpace.m) {
            muteButton(MixerText.outputRow, on: mixer.outputMuted, name: "the output")
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: "Output").nfont(.body).foregroundStyle(NT.text1).lineLimit(1)
                if let n = mixer.outputName { Text(verbatim: n).nfont(.caption).foregroundStyle(NT.text3).lineLimit(1) }
            }
            .fixedSize()
            Spacer(minLength: NSpace.m)
            if let v = mixer.volume {
                Slider(value: Binding(get: { Double(v) }, set: { mixer.setVolume(Float($0)) }), in: 0...1)
                    .controlSize(.mini).tint(NT.accent)
                    .accessibilityLabel(Text(verbatim: "Output volume"))
                Text(verbatim: MixerText.percent(v)).nfont(.caption).monospacedDigit().foregroundStyle(NT.text2)
                    .frame(width: 32, alignment: .trailing)
            }
        }
        .frame(minHeight: MacPane.stripHeight)
        .keySelected(selected == MixerText.outputRow)
    }

    private func inputRow(_ name: String) -> some View {
        HStack(spacing: NSpace.m) {
            IconButton(
                symbol: mixer.inputMuted ? "mic.slash.fill" : "mic.fill",
                label: mixer.inputMuted ? "Unmute the microphone" : "Mute the microphone",
                size: NGlyph.small, tint: mixer.inputMuted ? NT.accentText : NT.text2, frame: 22, selected: mixer.inputMuted
            ) { mixer.toggle(MixerText.inputRow) }
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: "Microphone").nfont(.body).foregroundStyle(NT.text1).lineLimit(1)
                Text(verbatim: mixer.inputVolume == nil ? MixerText.noInputVolume : name).nfont(.caption).foregroundStyle(NT.text3)
                    .lineLimit(1)
            }
            Spacer(minLength: NSpace.m)
            if let v = mixer.inputVolume {
                Slider(value: Binding(get: { Double(v) }, set: { mixer.setInputVolume(Float($0)) }), in: 0...1)
                    .controlSize(.mini).tint(NT.accent)
                    .accessibilityLabel(Text(verbatim: "Microphone volume"))
                Text(verbatim: MixerText.percent(v)).nfont(.caption).monospacedDigit().foregroundStyle(NT.text2)
                    .frame(width: 32, alignment: .trailing)
            }
        }
        .frame(minHeight: MacPane.stripHeight)
        .keySelected(selected == MixerText.inputRow)
    }

    private func appRow(_ app: MixerApp) -> some View {
        let on = mixer.muted.contains(app.id)
        return HStack(spacing: NSpace.m) {
            muteButton(app.id, on: on, name: app.name)
            Group {
                if let icon = mixer.icon(app) {
                    Image(nsImage: icon).resizable()
                } else {
                    Image(systemName: "app").glyph(NGlyph.large).foregroundStyle(NT.text3)
                }
            }
            .frame(width: 20, height: 20).accessibilityHidden(true)
            VText(app.name).nfont(.body).foregroundStyle(on ? NT.text3 : NT.text1).lineLimit(1)
            Spacer(minLength: NSpace.m)
            let level = mixer.level(app.id)
            Slider(value: Binding(get: { Double(level) }, set: { mixer.setLevel(app.id, Float($0)) }), in: 0...1)
                .controlSize(.mini).tint(NT.accent).disabled(on)
                .accessibilityLabel(Text(verbatim: "\(app.name) volume"))
            Text(verbatim: MixerText.percent(level)).nfont(.caption).monospacedDigit().foregroundStyle(NT.text2)
                .frame(width: 32, alignment: .trailing)
            if mixer.prefs[app.id] != nil {
                IconButton(symbol: "arrow.counterclockwise", label: "Reset \(app.name)", size: NGlyph.small, frame: 22) {
                    mixer.reset(app.id)
                }
                .help("Back to 100 %, unmuted, and forget it")
            }
        }
        .frame(minHeight: MacPane.stripHeight)
        .keySelected(selected == app.id)
        .accessibilityElement(children: .contain)
    }

    private func muteButton(_ id: String, on: Bool, name: String) -> some View {
        IconButton(
            symbol: on ? "speaker.slash.fill" : "speaker.wave.2.fill", label: on ? "Unmute \(name)" : "Mute \(name)",
            size: NGlyph.small, tint: on ? NT.accentText : NT.text2, frame: 22, selected: on
        ) { mixer.toggle(id) }
    }

    private func explain(_ id: String) -> some View {
        VStack(alignment: .leading, spacing: NSpace.s) {
            Text(verbatim: MixerText.explain).nfont(.caption).foregroundStyle(NT.text2).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: NSpace.s) {
                TextPill(title: "Mute", height: NControl.small) { mixer.confirmMute() }
                TextPill(title: "Cancel", height: NControl.small) { mixer.pendingMute = nil }
            }
        }
        .padding(.vertical, NSpace.m)
    }

    private func problem(_ text: String) -> some View {
        HStack(spacing: NSpace.s) {
            Text(verbatim: text).nfont(.caption).foregroundStyle(NT.deny).lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
            if mixer.needsPermission {
                TextPill(title: "Open", height: NControl.small) { NSWorkspace.shared.open(MixerText.privacyURL) }
            }
        }
        .padding(.vertical, NSpace.m)
    }
}

/// Two apps for the snapshots; nothing is read or set.
final class StandInMixer: MixerSystem {
    var procs: [AudioProcess] = [
        AudioProcess(object: 10, pid: 101, bundleID: "com.apple.Music", playing: true),
        AudioProcess(object: 11, pid: 102, bundleID: "com.google.Chrome", playing: true),
        AudioProcess(object: 12, pid: 103, bundleID: "com.google.Chrome.helper", playing: true),
    ]
    var ids: [pid_t: AppIdentity] = [
        101: AppIdentity(pid: 101, bundleID: "com.apple.Music", name: "Music", regular: true),
        102: AppIdentity(pid: 102, bundleID: "com.google.Chrome", name: "Google Chrome", regular: true),
    ]
    var vol: Float? = 0.62
    var outMuted = false
    var refuse = false
    var nextTap: AudioObjectID = 500
    init() {}
    var ownPID: pid_t { 1 }
    func processes() -> [AudioProcess] { procs }
    func identity(_ pid: pid_t) -> AppIdentity? { ids[pid] }
    func parent(_ pid: pid_t) -> pid_t? { nil }
    func runningApps() -> [AppIdentity] { Array(ids.values) }
    func icon(_ pid: pid_t) -> NSImage? { nil }
    func outputDevice() -> AudioObjectID? { 1 }
    func outputName() -> String? { "MacBook Pro Speakers" }
    func volume() -> Float? { vol }
    func setVolume(_ v: Float) { vol = v }
    func outputMuted() -> Bool? { outMuted }
    func setOutputMuted(_ on: Bool) { outMuted = on }
    var micVol: Float? = 0.7
    var micMuted = false
    func inputDevice() -> AudioObjectID? { 2 }
    func inputName() -> String? { "MacBook Pro Microphone" }
    func inputVolume() -> Float? { micVol }
    func setInputVolume(_ v: Float) -> Bool {
        micVol = v
        return true
    }
    func inputMuted() -> Bool? { micMuted }
    func setInputMuted(_ on: Bool) -> Bool {
        micMuted = on
        return true
    }
    func scale(_ objects: [AudioObjectID], gain: Float) throws -> AudioObjectID {
        if refuse { throw MixerError.refused(-1) }
        nextTap += 1
        return nextTap
    }
    func setGain(_ tap: AudioObjectID, _ gain: Float) {}
    func unscale(_ tap: AudioObjectID) {}
    func watch(_ changed: @escaping () -> Void) {}
    func unwatch() {}
}
