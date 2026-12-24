import CoreAudio
import SwiftUI

// Speaker and microphone (persona review, Dec 2026: 4 of 5 wanted the
// picker, 4 the peek on a new speaker). Public CoreAudio calls only, no
// permission; the lists are read on CoreAudio's own change notices, never
// on a timer. Aggregate and virtual devices (Zoom, Teams, BlackHole) are
// left out of the pickers.

public struct AudioDevice: Equatable, Identifiable, Sendable {
    public var id: AudioObjectID
    public var name: String
    public var output: Bool
    public var input: Bool
    /// Aggregate or virtual: shown only if it is the current one.
    public var hidden: Bool
}

public enum AudioText {
    /// Headphones by name, else a speaker.
    public static func symbol(_ name: String) -> String {
        let n = name.lowercased()
        if n.contains("airpods") { return "airpods" }
        if n.contains("headphone") || n.contains("beats") || n.contains("buds") { return "headphones" }
        return "speaker.wave.2.fill"
    }

    /// A device names itself (Bluetooth), so its name is cleaned like a
    /// shared calendar's: marks shown as U+FFFD, control characters as spaces, 60 chars.
    public static func clean(_ s: String) -> String {
        let marked = ApprovalPresentation.visible(s)
        let line = String(
            String.UnicodeScalarView(
                marked.unicodeScalars.map { CharacterSet.controlCharacters.contains($0) ? " " : $0 }))
        return String(line.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(60))
    }

    /// What a picker lists: real devices of that direction, plus the current one.
    public static func choices(_ all: [AudioDevice], output: Bool, current: AudioObjectID?) -> [AudioDevice] {
        all.filter { (output ? $0.output : $0.input) && (!$0.hidden || $0.id == current) }
    }
}

/// The system's devices; a fake stands in for it in tests.
public protocol AudioSystem: AnyObject {
    func devices() -> [AudioDevice]
    func current(output: Bool) -> AudioObjectID?
    func setCurrent(_ id: AudioObjectID, output: Bool)
    /// Some input device is running (any app recording).
    func micInUse() -> Bool
    /// Calls `changed` on the main queue when the list or a default changes.
    func watch(_ changed: @escaping () -> Void)
    func unwatch()
}

@MainActor
public final class AudioDevices: ObservableObject {
    @Published public private(set) var all: [AudioDevice] = []
    @Published public private(set) var output: AudioObjectID?
    @Published public private(set) var input: AudioObjectID?
    private let system: AudioSystem
    private let report: (String) -> Void
    private let reportMic: (Bool) -> Void
    private var mic: Bool?
    private var started = false

    /// `report` gets the output device's name whenever it may have changed
    /// (the core ignores the same name again).
    public init(system: AudioSystem, report: @escaping (String) -> Void, reportMic: @escaping (Bool) -> Void = { _ in }) {
        self.system = system
        self.report = report
        self.reportMic = reportMic
    }

    public func start() {
        guard !started else { return }
        started = true
        system.watch { [weak self] in MainActor.assumeIsolated { self?.read() } }
        read()
    }

    public func stop() {
        system.unwatch()
        started = false
    }

    public func choices(output: Bool) -> [AudioDevice] {
        AudioText.choices(all, output: output, current: output ? self.output : input)
    }

    public func name(_ id: AudioObjectID?) -> String? { all.first { $0.id == id }?.name }

    public func pick(_ id: AudioObjectID, output: Bool) {
        system.setCurrent(id, output: output)
        read()
    }

    func read() {
        all = system.devices()
        output = system.current(output: true)
        input = system.current(output: false)
        if let n = name(output) { report(n) }
        let on = system.micInUse()
        if on != mic {
            mic = on
            reportMic(on)
        }
    }
}

/// CoreAudio itself.
public final class CoreAudioSystem: AudioSystem {
    private var listeners: [(AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []
    /// One per input device, on whether it is running; renewed when the list changes.
    private var running: [(AudioObjectID, AudioObjectPropertyListenerBlock)] = []
    private static let runningAddress = address(kAudioDevicePropertyDeviceIsRunningSomewhere)

    public init() {}

    private static func address(
        _ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    )
        -> AudioObjectPropertyAddress
    {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static func value<T>(_ id: AudioObjectID, _ addr: AudioObjectPropertyAddress, _ initial: T) -> T? {
        var a = addr
        var v = initial
        var size = UInt32(MemoryLayout<T>.size)
        return AudioObjectGetPropertyData(id, &a, 0, nil, &size, &v) == noErr ? v : nil
    }

    private static func hasStreams(_ id: AudioObjectID, _ scope: AudioObjectPropertyScope) -> Bool {
        var a = address(kAudioDevicePropertyStreams, scope)
        var size: UInt32 = 0
        return AudioObjectGetPropertyDataSize(id, &a, 0, nil, &size) == noErr && size > 0
    }

    public func devices() -> [AudioDevice] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var a = Self.address(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &a, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &a, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap { id in
            var na = Self.address(kAudioObjectPropertyName)
            var name: Unmanaged<CFString>?
            var nsize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            guard AudioObjectGetPropertyData(id, &na, 0, nil, &nsize, &name) == noErr,
                let n = name?.takeRetainedValue() as String?
            else { return nil }
            let transport = Self.value(id, Self.address(kAudioDevicePropertyTransportType), UInt32(0)) ?? 0
            return AudioDevice(
                id: id, name: AudioText.clean(n), output: Self.hasStreams(id, kAudioObjectPropertyScopeOutput),
                input: Self.hasStreams(id, kAudioObjectPropertyScopeInput),
                hidden: transport == kAudioDeviceTransportTypeAggregate || transport == kAudioDeviceTransportTypeVirtual)
        }
    }

    private static func defaultAddress(output: Bool) -> AudioObjectPropertyAddress {
        address(output ? kAudioHardwarePropertyDefaultOutputDevice : kAudioHardwarePropertyDefaultInputDevice)
    }

    public func current(output: Bool) -> AudioObjectID? {
        Self.value(AudioObjectID(kAudioObjectSystemObject), Self.defaultAddress(output: output), AudioObjectID(0))
            .flatMap { $0 == 0 ? nil : $0 }
    }

    public func setCurrent(_ id: AudioObjectID, output: Bool) {
        var a = Self.defaultAddress(output: output)
        var v = id
        AudioObjectSetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, UInt32(MemoryLayout<AudioObjectID>.size), &v)
    }

    public func micInUse() -> Bool {
        devices().contains { $0.input && Self.value($0.id, Self.runningAddress, UInt32(0)) == 1 }
    }

    private func watchRunning(_ changed: @escaping () -> Void) {
        unwatchRunning()
        for d in devices() where d.input {
            var a = Self.runningAddress
            let block: AudioObjectPropertyListenerBlock = { _, _ in changed() }
            if AudioObjectAddPropertyListenerBlock(d.id, &a, .main, block) == noErr { running.append((d.id, block)) }
        }
    }

    private func unwatchRunning() {
        for (id, block) in running {
            var a = Self.runningAddress
            AudioObjectRemovePropertyListenerBlock(id, &a, .main, block)
        }
        running = []
    }

    public func watch(_ changed: @escaping () -> Void) {
        unwatch()
        watchRunning(changed)
        for sel in [
            kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultOutputDevice,
            kAudioHardwarePropertyDefaultInputDevice,
        ] {
            var a = Self.address(sel)
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                if sel == kAudioHardwarePropertyDevices { self?.watchRunning(changed) }
                changed()
            }
            if AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &a, .main, block) == noErr {
                listeners.append((a, block))
            }
        }
    }

    public func unwatch() {
        unwatchRunning()
        for (addr, block) in listeners {
            var a = addr
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &a, .main, block)
        }
        listeners = []
    }
}

/// Speaker and microphone, the Utilities tab's first group (and Settings ›
/// Utilities while the tab is off, so they are never out of reach).
struct AudioGroup: View {
    let devices: AudioDevices

    var body: some View {
        VStack(alignment: .leading, spacing: NSpace.s) {
            SectionLabel(text: "Audio")
            AudioRows(devices: devices)
        }
    }
}

/// Speaker and microphone, each with its picker, a line between.
struct AudioRows: View {
    let devices: AudioDevices

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            row("Speaker", output: true)
            Hairline()
            row("Microphone", output: false)
        }
    }

    private func row(_ title: String, output: Bool) -> some View {
        HStack(spacing: NSpace.m) {
            Text(verbatim: title).nfont(.body).foregroundStyle(NT.text1).lineLimit(1).fixedSize()
            Spacer(minLength: NSpace.m)
            AudioDevicePicker(devices: devices, output: output)
        }
        .frame(minHeight: NControl.small)
    }
}

/// The current device, a menu of the others.
struct AudioDevicePicker: View {
    @ObservedObject var devices: AudioDevices
    let output: Bool

    var body: some View {
        let current = output ? devices.output : devices.input
        Menu {
            ForEach(devices.choices(output: output)) { d in
                Button(d.id == current ? "\u{2713} \(d.name)" : d.name) { devices.pick(d.id, output: output) }
            }
        } label: {
            HStack(spacing: NSpace.xs) {
                Text(verbatim: devices.name(current) ?? "None").nfont(.body).foregroundStyle(NT.text1).lineLimit(1)
                Image(systemName: "chevron.up.chevron.down").glyph(NGlyph.tiny).foregroundStyle(NT.text3)
            }
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityLabel(Text(verbatim: output ? "Speaker" : "Microphone"))
    }
}
