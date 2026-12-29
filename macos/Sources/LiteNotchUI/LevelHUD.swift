import AppKit
import Combine
import SwiftUI

// Volume and brightness in the notch (`settings.peek.level_hud`), in place
// of macOS's own overlay. A session event tap sees the media keys (needs
// Accessibility); the shell applies the change itself and tells the core,
// which shows `PeekKind::Level` until 1.5 s after the last change. Without
// the permission, or if the tap cannot be made, the keys go to macOS as
// before. Volume changed elsewhere (Control Centre) arrives through a
// CoreAudio listener; nothing polls.

/// A volume or brightness key.
public enum MediaKey: Equatable, Sendable {
    case volumeUp, volumeDown, mute, brightnessUp, brightnessDown

    var isVolume: Bool { self == .volumeUp || self == .volumeDown || self == .mute }
    var isUp: Bool { self == .volumeUp || self == .brightnessUp }
}

/// One media key event decoded from an `NSEvent.systemDefined`.
public struct MediaKeyPress: Equatable, Sendable {
    public var key: MediaKey
    public var down: Bool
    public var isRepeat: Bool
}

public enum MediaKeys {
    /// `NX_SUBTYPE_AUX_CONTROL_BUTTONS`: the special keys' subtype.
    static let auxSubtype: Int16 = 8
    /// `NX_SYSDEFINED`, the event type the keys arrive as.
    static let sysDefined: UInt32 = 14

    /// `data1` holds the key (`NX_KEYTYPE_*`) in bits 16-31, the state
    /// (0xA down, 0xB up) in bits 8-15 and the repeat flag in bit 0. Any
    /// other key, state or subtype is not ours: nil.
    public static func decode(subtype: Int16, data1: Int) -> MediaKeyPress? {
        guard subtype == auxSubtype else { return nil }
        let bits = data1 & 0xFFFF_FFFF
        let state = (bits >> 8) & 0xFF
        guard state == 0xA || state == 0xB else { return nil }
        let key: MediaKey
        switch bits >> 16 {
        case 0: key = .volumeUp  // NX_KEYTYPE_SOUND_UP
        case 1: key = .volumeDown  // NX_KEYTYPE_SOUND_DOWN
        case 2: key = .brightnessUp  // NX_KEYTYPE_BRIGHTNESS_UP
        case 3: key = .brightnessDown  // NX_KEYTYPE_BRIGHTNESS_DOWN
        case 7: key = .mute  // NX_KEYTYPE_MUTE
        default: return nil
        }
        return MediaKeyPress(key: key, down: state == 0xA, isRepeat: bits & 1 == 1)
    }

    /// The system turns a tap off when it is slow or on some input; it must
    /// be turned on again or the keys would stop reaching anyone's overlay.
    public static func reenables(_ type: CGEventType) -> Bool {
        type == .tapDisabledByTimeout || type == .tapDisabledByUserInput
    }
}

public struct VolumeState: Equatable, Sendable {
    /// 0...1.
    public var level: Float
    public var muted: Bool
    public init(level: Float, muted: Bool) {
        self.level = level
        self.muted = muted
    }
}

/// The step maths, as macOS does it: 16 steps, a quarter of one with
/// Shift-Option.
public enum LevelStep {
    public static let coarse: Float = 1 / 16
    public static let fine: Float = 1 / 64

    /// One step up or down from `v`, on the step grid, within 0...1.
    public static func step(_ v: Float, up: Bool, fine: Bool) -> Float {
        let s = fine ? Self.fine : coarse
        let at = v / s
        // A hair of slack so 0.5 is on the grid despite float error.
        let n = up ? (at + 0.01).rounded(.down) + 1 : (at - 0.01).rounded(.up) - 1
        return min(max(n * s, 0), 1)
    }

    /// A key applied to the volume: up or down unmutes, reaching 0 mutes,
    /// mute toggles.
    public static func apply(_ key: MediaKey, to s: VolumeState, fine: Bool) -> VolumeState {
        switch key {
        case .mute: return VolumeState(level: s.level, muted: !s.muted)
        case .volumeUp, .volumeDown:
            let level = step(s.level, up: key == .volumeUp, fine: fine)
            return VolumeState(level: level, muted: level == 0)
        case .brightnessUp, .brightnessDown: return s
        }
    }

    public static func percent(_ v: Float) -> Int { Int((min(max(v, 0), 1) * 100).rounded()) }
}

public enum LevelText {
    /// The symbol for the level peek: a sun, a muted speaker, or a speaker
    /// with as many waves as the level.
    public static func symbol(title: String, value: String) -> String {
        if title == "Brightness" { return "sun.max.fill" }
        if title == "Muted" { return "speaker.slash.fill" }
        switch percent(value) {
        case 0: return "speaker.fill"
        case ..<34: return "speaker.wave.1.fill"
        case ..<67: return "speaker.wave.2.fill"
        default: return "speaker.wave.3.fill"
        }
    }

    /// `48%` → 48; anything else 0.
    public static func percent(_ value: String) -> Int {
        min(max(Int(value.dropLast(value.hasSuffix("%") ? 1 : 0)) ?? 0, 0), 100)
    }
}

/// The bar and the percent, on the text side of the level peek.
struct LevelValue: View {
    let compact: CompactView

    var body: some View {
        let pct = LevelText.percent(compact.value)
        let muted = compact.title == "Muted"
        HStack(spacing: NotchGeometry.pairGap) {
            ZStack(alignment: .leading) {
                Capsule().fill(NT.text3)
                Capsule().fill(muted ? NT.text3 : NT.accentText)
                    .frame(width: NotchGeometry.levelBar * CGFloat(pct) / 100)
            }
            .frame(width: NotchGeometry.levelBar, height: NotchGeometry.levelBarHeight)
            // One short move per change, nothing that runs on.
            .animation(NMotion.fast, value: pct)
            Text(verbatim: compact.value)
                .font(NType.emphasis.font).monospacedDigit()
                .foregroundStyle(muted ? NT.text2 : NT.text1)
                .frame(width: NotchGeometry.levelPercentWidth, alignment: .trailing)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(compact.title) \(compact.value)"))
    }
}

// MARK: The system, behind protocols (fakes in tests)

/// The default output device's volume. Nil when there is no device or it
/// has no volume control: the keys then go to macOS.
public protocol VolumeControl: AnyObject {
    func read() -> VolumeState?
    func write(_ s: VolumeState) -> Bool
    /// `changed` on the main queue when the volume or mute changes, from
    /// anywhere; follows the default device.
    func watch(_ changed: @escaping () -> Void)
    func unwatch()
}

/// The built-in display's brightness, 0...1. Nil without one.
public protocol BrightnessControl: AnyObject {
    func read() -> Float?
    func write(_ v: Float) -> Bool
}

/// The event tap. `handle` returns true to swallow the key.
public protocol MediaKeySource: AnyObject {
    func start(_ handle: @escaping (MediaKeyPress, NSEvent.ModifierFlags) -> Bool) -> Bool
    func stop()
}

// MARK: The controller

@MainActor
public final class LevelHUD {
    private weak var model: AppModel?
    // Used from the tap's own thread too (`handle`); CoreAudio and
    // DisplayServices may be called from any thread.
    nonisolated(unsafe) private let volume: VolumeControl
    nonisolated(unsafe) private let brightness: BrightnessControl
    private let on = LockedFlag()
    private let keys: MediaKeySource
    private let isTrusted: () -> Bool
    private let promptForTrust: () -> Void
    private var cancellables: Set<AnyCancellable> = []
    var wanted: Bool {
        get { on.value }
        set { on.value = newValue }
    }
    private(set) var tapping = false
    private var watching = false
    private var prompted = false

    public convenience init(model: AppModel) {
        self.init(
            model: model, volume: CoreAudioVolume(), brightness: DisplayServicesBrightness(),
            keys: SessionKeyTap(), isTrusted: { AXIsProcessTrusted() },
            promptForTrust: {
                let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
                _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
            })
    }

    init(
        model: AppModel, volume: VolumeControl, brightness: BrightnessControl, keys: MediaKeySource,
        isTrusted: @escaping () -> Bool, promptForTrust: @escaping () -> Void
    ) {
        self.model = model
        self.volume = volume
        self.brightness = brightness
        self.keys = keys
        self.isTrusted = isTrusted
        self.promptForTrust = promptForTrust
    }

    /// Follows the setting; looks at the permission again when the panel opens.
    public func start() {
        guard cancellables.isEmpty, let model else { return }
        model.$view
            .map { $0?.settings.peek.levelHud ?? false }
            .removeDuplicates()
            .sink { [weak self] on in
                MainActor.assumeIsolated {
                    self?.wanted = on
                    self?.refresh()
                }
            }
            .store(in: &cancellables)
        model.panelOpened
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.refresh() } }
            .store(in: &cancellables)
    }

    public func stop() {
        cancellables.removeAll()
        wanted = false
        refresh()
    }

    /// "Reset and ask again" cleared the entry: ask once more.
    public func askAgain() {
        prompted = false
        refresh()
    }

    func refresh() {
        guard wanted else {
            if tapping { keys.stop() }
            if watching { volume.unwatch() }
            tapping = false
            watching = false
            setNeeded(false)
            return
        }
        if !watching {
            watching = true
            volume.watch { [weak self] in MainActor.assumeIsolated { self?.reportVolume() } }
        }
        guard isTrusted() else {
            if tapping { keys.stop() }
            tapping = false
            setNeeded(true)
            if !prompted {
                prompted = true
                promptForTrust()
            }
            return
        }
        setNeeded(false)
        if !tapping {
            tapping = keys.start { [weak self] press, flags in self?.handle(press, flags) ?? false }
        }
    }

    /// What to do with a key: true when it was applied here and macOS must
    /// not see it. Anything that cannot be done here is left to macOS.
    /// Runs on the tap's thread, never waiting for the main one.
    nonisolated func handle(_ press: MediaKeyPress, _ flags: NSEvent.ModifierFlags) -> Bool {
        guard on.value else { return false }
        let mods = flags.intersection([.shift, .option, .command, .control])
        // Option alone opens the Sound or Displays settings; Command and
        // Control mean something to other apps.
        let fine = mods == [.shift, .option]
        guard mods.isEmpty || fine else { return false }
        if press.key.isVolume {
            guard let now = volume.read() else { return false }
            guard press.down else { return true }
            if press.key == .mute && press.isRepeat { return true }
            let next = LevelStep.apply(press.key, to: now, fine: fine)
            guard next == now || volume.write(next) else { return false }
            post(.level(kind: "volume", pct: LevelStep.percent(next.level), muted: next.muted))
            return true
        }
        guard let now = brightness.read() else { return false }
        guard press.down else { return true }
        let next = LevelStep.step(now, up: press.key.isUp, fine: fine)
        guard next == now || brightness.write(next) else { return false }
        post(.level(kind: "brightness", pct: LevelStep.percent(next), muted: false))
        return true
    }

    /// The volume changed somewhere (Control Centre, another app, our own key).
    func reportVolume() {
        guard wanted, let s = volume.read() else { return }
        send(.level(kind: "volume", pct: LevelStep.percent(s.level), muted: s.muted))
    }

    private func send(_ c: ShellCommand) { model?.send(c) }

    nonisolated private func post(_ c: ShellCommand) {
        if Thread.isMainThread {
            MainActor.assumeIsolated { send(c) }
        } else {
            DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.send(c) } }
        }
    }

    private func setNeeded(_ v: Bool) {
        if model?.levelHudNeedsAccess != v { model?.levelHudNeedsAccess = v }
    }
}

final class LockedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false
    var value: Bool {
        get { lock.withLock { flag } }
        set { lock.withLock { flag = newValue } }
    }
}

/// A session event tap on the special keys only (`NX_SYSDEFINED`), on a
/// thread of its own. Needs Accessibility; without it `start` returns false.
/// Not on the main run loop: whenever the main thread was busy (SwiftUI
/// drawing the peek, a resize) the system timed the tap out and gave that
/// key to macOS, whose own overlay then showed instead of the notch.
public final class SessionKeyTap: MediaKeySource, @unchecked Sendable {
    private let lock = NSLock()
    private var tap: CFMachPort?
    private var loop: CFRunLoop?
    private var _handle: ((MediaKeyPress, NSEvent.ModifierFlags) -> Bool)?
    var handle: ((MediaKeyPress, NSEvent.ModifierFlags) -> Bool)? {
        get { lock.withLock { _handle } }
        set { lock.withLock { _handle = newValue } }
    }

    public init() {}

    public func start(_ handle: @escaping (MediaKeyPress, NSEvent.ModifierFlags) -> Bool) -> Bool {
        stop()
        self.handle = handle
        guard
            let tap = CGEvent.tapCreate(
                tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                eventsOfInterest: CGEventMask(1) << CGEventMask(MediaKeys.sysDefined),
                callback: { _, type, event, refcon in
                    guard let refcon else { return Unmanaged.passUnretained(event) }
                    let me = Unmanaged<SessionKeyTap>.fromOpaque(refcon).takeUnretainedValue()
                    return me.event(type, event)
                },
                userInfo: Unmanaged.passUnretained(self).toOpaque())
        else {
            self.handle = nil
            return false
        }
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        let ready = DispatchSemaphore(value: 0)
        let thread = Thread { [self] in
            let rl = CFRunLoopGetCurrent()
            CFRunLoopAddSource(rl, source, .commonModes)
            lock.withLock { loop = rl }
            ready.signal()
            CFRunLoopRun()  // returns once `stop` invalidates the tap and stops it
        }
        thread.name = "LiteNotch media keys"
        thread.qualityOfService = .userInteractive
        thread.start()
        ready.wait()
        CGEvent.tapEnable(tap: tap, enable: true)
        lock.withLock { self.tap = tap }
        return true
    }

    public func stop() {
        let (tap, loop) = lock.withLock { () -> (CFMachPort?, CFRunLoop?) in
            defer {
                self.tap = nil
                self.loop = nil
                _handle = nil
            }
            return (self.tap, self.loop)
        }
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let loop { CFRunLoopStop(loop) }
    }

    func event(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)
        if MediaKeys.reenables(type) {
            if let tap = lock.withLock({ self.tap }) { CGEvent.tapEnable(tap: tap, enable: true) }
            return pass
        }
        guard type.rawValue == MediaKeys.sysDefined, let ns = NSEvent(cgEvent: event),
            let press = MediaKeys.decode(subtype: ns.subtype.rawValue, data1: ns.data1)
        else { return pass }
        return handle?(press, ns.modifierFlags) == true ? nil : pass
    }
}
