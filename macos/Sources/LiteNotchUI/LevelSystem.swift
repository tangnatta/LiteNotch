import AudioToolbox
import CoreAudio
import CoreGraphics
import Foundation

// MARK: The real system

/// The default output device through CoreAudio's public calls.
public final class CoreAudioVolume: VolumeControl {
    private var device: AudioObjectID?
    private var deviceListener: AudioObjectPropertyListenerBlock?
    private var levelListener: AudioObjectPropertyListenerBlock?
    private var changed: (() -> Void)?

    public init() {}

    private static func address(
        _ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }
    private static let defaultOutput = address(kAudioHardwarePropertyDefaultOutputDevice)
    private static let volume = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyScopeOutput)
    private static let mute = address(kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput)

    private static func get<T>(_ id: AudioObjectID, _ addr: AudioObjectPropertyAddress, _ initial: T) -> T? {
        var a = addr
        var v = initial
        var size = UInt32(MemoryLayout<T>.size)
        return AudioObjectGetPropertyData(id, &a, 0, nil, &size, &v) == noErr ? v : nil
    }

    private static func set<T>(_ id: AudioObjectID, _ addr: AudioObjectPropertyAddress, _ value: T) -> Bool {
        var a = addr
        var settable: DarwinBoolean = false
        guard AudioObjectHasProperty(id, &a), AudioObjectIsPropertySettable(id, &a, &settable) == noErr, settable.boolValue
        else { return false }
        var v = value
        return AudioObjectSetPropertyData(id, &a, 0, nil, UInt32(MemoryLayout<T>.size), &v) == noErr
    }

    private static func current() -> AudioObjectID? {
        guard let id = get(AudioObjectID(kAudioObjectSystemObject), defaultOutput, AudioObjectID(0)), id != 0 else { return nil }
        return id
    }

    public func read() -> VolumeState? {
        guard let id = Self.current(), let level = Self.get(id, Self.volume, Float32(0)) else { return nil }
        let muted = (Self.get(id, Self.mute, UInt32(0)) ?? 0) != 0
        return VolumeState(level: level, muted: muted)
    }

    public func write(_ s: VolumeState) -> Bool {
        guard let id = Self.current() else { return false }
        let level = Self.set(id, Self.volume, Float32(s.level))
        // Some devices have no mute; the level alone then says it.
        _ = Self.set(id, Self.mute, UInt32(s.muted ? 1 : 0))
        return level
    }

    public func watch(_ changed: @escaping () -> Void) {
        unwatch()
        self.changed = changed
        let onDevice: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.follow() }
        var a = Self.defaultOutput
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &a, .main, onDevice)
        deviceListener = onDevice
        follow()
    }

    public func unwatch() {
        if let block = deviceListener {
            var a = Self.defaultOutput
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &a, .main, block)
        }
        deviceListener = nil
        dropLevelListener()
        changed = nil
    }

    /// Listens to the current default device's volume and mute. A new
    /// device is not news by itself (the speaker peek says that).
    private func follow() {
        dropLevelListener()
        guard let id = Self.current() else { return }
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.changed?() }
        for addr in [Self.volume, Self.mute] {
            var a = addr
            AudioObjectAddPropertyListenerBlock(id, &a, .main, block)
        }
        device = id
        levelListener = block
    }

    private func dropLevelListener() {
        if let id = device, let block = levelListener {
            for addr in [Self.volume, Self.mute] {
                var a = addr
                AudioObjectRemovePropertyListenerBlock(id, &a, .main, block)
            }
        }
        device = nil
        levelListener = nil
    }
}

/// The built-in display's brightness through the private DisplayServices
/// framework (no public call sets it). Missing framework or symbols, or no
/// built-in display: nil, and the keys stay macOS's.
public final class DisplayServicesBrightness: BrightnessControl {
    typealias Get = @convention(c) (UInt32, UnsafeMutablePointer<Float>) -> Int32
    typealias Set = @convention(c) (UInt32, Float) -> Int32
    private let getter: Get?
    private let setter: Set?
    private let display: () -> UInt32?

    public convenience init() {
        let handle = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)
        self.init(symbol: { name in handle.flatMap { dlsym($0, name) } }, display: Self.builtIn)
    }

    init(symbol: (String) -> UnsafeMutableRawPointer?, display: @escaping () -> UInt32?) {
        getter = symbol("DisplayServicesGetBrightness").map { unsafeBitCast($0, to: Get.self) }
        setter = symbol("DisplayServicesSetBrightness").map { unsafeBitCast($0, to: Set.self) }
        self.display = display
    }

    static func builtIn() -> UInt32? {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(16, &ids, &count) == .success else { return nil }
        return ids.prefix(Int(count)).first { CGDisplayIsBuiltin($0) != 0 }
    }

    public func read() -> Float? {
        guard let getter, setter != nil, let id = display() else { return nil }
        var v: Float = 0
        return getter(id, &v) == 0 ? min(max(v, 0), 1) : nil
    }

    public func write(_ v: Float) -> Bool {
        guard let setter, let id = display() else { return false }
        return setter(id, min(max(v, 0), 1)) == 0
    }
}
