import AppKit
import SwiftUI
import XCTest

@testable import LiteNotchUI

private final class FakeVolume: VolumeControl {
    var state: VolumeState?
    var writable = true
    var writes: [VolumeState] = []
    var changed: (() -> Void)?
    var watches = 0
    var unwatches = 0
    init(_ s: VolumeState?) { state = s }
    func read() -> VolumeState? { state }
    func write(_ s: VolumeState) -> Bool {
        guard writable, state != nil else { return false }
        writes.append(s)
        state = s
        return true
    }
    func watch(_ changed: @escaping () -> Void) {
        watches += 1
        self.changed = changed
    }
    func unwatch() {
        unwatches += 1
        changed = nil
    }
}

private final class FakeBrightness: BrightnessControl {
    var value: Float?
    var writable = true
    init(_ v: Float?) { value = v }
    func read() -> Float? { value }
    func write(_ v: Float) -> Bool {
        guard writable else { return false }
        value = v
        return true
    }
}

private final class FakeKeys: MediaKeySource {
    var works = true
    var starts = 0
    var stops = 0
    var handle: ((MediaKeyPress, NSEvent.ModifierFlags) -> Bool)?
    func start(_ handle: @escaping (MediaKeyPress, NSEvent.ModifierFlags) -> Bool) -> Bool {
        starts += 1
        guard works else { return false }
        self.handle = handle
        return true
    }
    func stop() {
        stops += 1
        handle = nil
    }
}

/// Key data as the system sends it: key, state (0xA down, 0xB up), repeat.
private func data1(_ key: Int, down: Bool = true, repeats: Bool = false) -> Int {
    key << 16 | (down ? 0xA : 0xB) << 8 | (repeats ? 1 : 0)
}

final class MediaKeyDecodeTests: XCTestCase {
    func testEachKeyDecodes() {
        let keys: [(Int, MediaKey)] = [(0, .volumeUp), (1, .volumeDown), (2, .brightnessUp), (3, .brightnessDown), (7, .mute)]
        for (code, key) in keys {
            XCTAssertEqual(MediaKeys.decode(subtype: 8, data1: data1(code)), MediaKeyPress(key: key, down: true, isRepeat: false))
            XCTAssertEqual(
                MediaKeys.decode(subtype: 8, data1: data1(code, down: false)), MediaKeyPress(key: key, down: false, isRepeat: false))
            XCTAssertEqual(
                MediaKeys.decode(subtype: 8, data1: data1(code, repeats: true)), MediaKeyPress(key: key, down: true, isRepeat: true))
        }
    }

    func testOtherKeysSubtypesAndGarbageAreNotOurs() {
        // Play/pause (16), next (17), illumination (21), caps lock (4).
        for code in [4, 5, 6, 16, 17, 19, 20, 21, 0xFFFF] {
            XCTAssertNil(MediaKeys.decode(subtype: 8, data1: data1(code)), "key \(code)")
        }
        for subtype: Int16 in [0, 1, 7, 9, -1] {
            XCTAssertNil(MediaKeys.decode(subtype: subtype, data1: data1(0)), "subtype \(subtype)")
        }
        XCTAssertNil(MediaKeys.decode(subtype: 8, data1: 0), "no state")
        XCTAssertNil(MediaKeys.decode(subtype: 8, data1: 0 << 16 | 0xC << 8), "unknown state")
        XCTAssertNil(MediaKeys.decode(subtype: 8, data1: -1))
        // Bits above 32 are ignored, as the system's data1 is 32 bits.
        XCTAssertEqual(MediaKeys.decode(subtype: 8, data1: 1 << 40 | data1(1))?.key, .volumeDown)
    }

    func testOnlyTheDisabledEventsReenableTheTap() {
        XCTAssertTrue(MediaKeys.reenables(.tapDisabledByTimeout))
        XCTAssertTrue(MediaKeys.reenables(.tapDisabledByUserInput))
        XCTAssertFalse(MediaKeys.reenables(.keyDown))
        XCTAssertFalse(MediaKeys.reenables(CGEventType(rawValue: 14)!))
    }
}

final class LevelStepTests: XCTestCase {
    func testSixteenStepsAndFineSteps() {
        XCTAssertEqual(LevelStep.step(0.5, up: true, fine: false), 0.5625)
        XCTAssertEqual(LevelStep.step(0.5, up: false, fine: false), 0.4375)
        XCTAssertEqual(LevelStep.step(0.5, up: true, fine: true), 0.515625)
        XCTAssertEqual(LevelStep.step(0.5, up: false, fine: true), 0.484375)
        // Off the grid: up to the next mark, down to the previous.
        XCTAssertEqual(LevelStep.step(0.52, up: true, fine: false), 0.5625)
        XCTAssertEqual(LevelStep.step(0.52, up: false, fine: false), 0.5)
        var v: Float = 0
        for _ in 0..<16 { v = LevelStep.step(v, up: true, fine: false) }
        XCTAssertEqual(v, 1)
    }

    func testClampsAtBothEnds() {
        XCTAssertEqual(LevelStep.step(1, up: true, fine: false), 1)
        XCTAssertEqual(LevelStep.step(0, up: false, fine: false), 0)
        XCTAssertEqual(LevelStep.step(0.01, up: false, fine: false), 0)
        XCTAssertEqual(LevelStep.step(0.99, up: true, fine: true), 1)
        XCTAssertEqual(LevelStep.step(-3, up: true, fine: false), 0)
        XCTAssertEqual(LevelStep.step(7, up: false, fine: false), 1)
    }

    func testMuteRules() {
        let on = VolumeState(level: 0.5, muted: false)
        XCTAssertEqual(LevelStep.apply(.mute, to: on, fine: false), VolumeState(level: 0.5, muted: true))
        let muted = VolumeState(level: 0.5, muted: true)
        XCTAssertEqual(LevelStep.apply(.mute, to: muted, fine: false), on)
        XCTAssertEqual(LevelStep.apply(.volumeUp, to: muted, fine: false), VolumeState(level: 0.5625, muted: false), "up unmutes")
        XCTAssertEqual(
            LevelStep.apply(.volumeDown, to: VolumeState(level: 0.0625, muted: false), fine: false), VolumeState(level: 0, muted: true),
            "reaching 0 mutes")
        XCTAssertEqual(LevelStep.apply(.brightnessUp, to: on, fine: false), on)
    }

    func testPercentAndSymbols() {
        XCTAssertEqual(LevelStep.percent(0.5625), 56)
        XCTAssertEqual(LevelStep.percent(2), 100)
        XCTAssertEqual(LevelStep.percent(-1), 0)
        XCTAssertEqual(LevelText.percent("48%"), 48)
        XCTAssertEqual(LevelText.percent("garbage"), 0)
        XCTAssertEqual(LevelText.percent("500%"), 100)
        XCTAssertEqual(LevelText.symbol(title: "Brightness", value: "0%"), "sun.max.fill")
        XCTAssertEqual(LevelText.symbol(title: "Muted", value: "80%"), "speaker.slash.fill")
        XCTAssertEqual(LevelText.symbol(title: "Volume", value: "0%"), "speaker.fill")
        XCTAssertEqual(LevelText.symbol(title: "Volume", value: "20%"), "speaker.wave.1.fill")
        XCTAssertEqual(LevelText.symbol(title: "Volume", value: "50%"), "speaker.wave.2.fill")
        XCTAssertEqual(LevelText.symbol(title: "Volume", value: "100%"), "speaker.wave.3.fill")
    }

    func testTheCommandIsTheCoresShape() throws {
        let json = ShellCommand.level(kind: "volume", pct: 140, muted: true).encode()
        let d = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        XCTAssertEqual(d["cmd"] as? String, "level")
        XCTAssertEqual(d["kind"] as? String, "volume")
        XCTAssertEqual(d["pct"] as? Int, 100, "clamped before it leaves")
        XCTAssertEqual(d["muted"] as? Bool, true)
        XCTAssertTrue(PeekKind.level.isNudge)
    }
}

@MainActor
final class LevelHUDTests: XCTestCase {
    private var trusted = true
    private var prompts = 0
    /// The controller holds the model weakly, as the app does.
    private var kept: [AppModel] = []
    private var huds: [LevelHUD] = []
    private let down = { (key: MediaKey) in MediaKeyPress(key: key, down: true, isRepeat: false) }

    private func make(
        on: Bool = true, volume: VolumeState? = VolumeState(level: 0.5, muted: false), brightness: Float? = 0.5
    ) throws -> (AppModel, MockBridge, LevelHUD, FakeVolume, FakeBrightness, FakeKeys) {
        let bridge = MockBridge()
        let model = AppModel(bridge: bridge)
        kept.append(model)
        var vm = try fixture("idle")
        vm.settings.peek.levelHud = on
        model.apply(vm)
        let v = FakeVolume(volume)
        let b = FakeBrightness(brightness)
        let k = FakeKeys()
        let hud = LevelHUD(
            model: model, volume: v, brightness: b, keys: k,
            isTrusted: { [unowned self] in self.trusted }, promptForTrust: { [unowned self] in self.prompts += 1 })
        hud.start()
        huds.append(hud)
        return (model, bridge, hud, v, b, k)
    }

    private func levels(_ bridge: MockBridge) -> [[String: AnyHashable]] {
        bridge.sent.compactMap { s in
            guard let d = try? JSONSerialization.jsonObject(with: Data(s.utf8)) as? [String: AnyHashable], d["cmd"] == AnyHashable("level")
            else {
                return nil
            }
            return d
        }
    }

    private func setOn(_ on: Bool, _ model: AppModel) throws {
        var vm = try XCTUnwrap(model.view)
        vm.settings.peek.levelHud = on
        model.apply(vm)
    }

    func testOffTakesNoKeysAndWatchesNothing() throws {
        let (model, bridge, hud, v, _, k) = try make(on: false)
        XCTAssertEqual(k.starts, 0)
        XCTAssertEqual(v.watches, 0)
        XCTAssertEqual(prompts, 0)
        XCTAssertFalse(model.levelHudNeedsAccess)
        XCTAssertFalse(hud.handle(down(.volumeUp), []), "nothing swallowed")
        XCTAssertTrue(levels(bridge).isEmpty)
    }

    func testVolumeKeysApplyAndReport() throws {
        let (_, bridge, hud, v, _, k) = try make()
        XCTAssertEqual(k.starts, 1)
        XCTAssertEqual(k.handle?(down(.volumeUp), []), true)
        XCTAssertEqual(v.state, VolumeState(level: 0.5625, muted: false))
        XCTAssertTrue(hud.handle(down(.mute), []))
        XCTAssertEqual(v.state?.muted, true)
        XCTAssertTrue(hud.handle(MediaKeyPress(key: .mute, down: true, isRepeat: true), []), "a held mute swallowed")
        XCTAssertEqual(v.state?.muted, true, "but not toggled again")
        XCTAssertTrue(hud.handle(MediaKeyPress(key: .volumeDown, down: false, isRepeat: false), []), "key up swallowed")
        XCTAssertEqual(v.writes.count, 2, "key up does nothing")
        XCTAssertTrue(hud.handle(down(.volumeDown), [.shift, .option]))
        XCTAssertEqual(v.state, VolumeState(level: 0.546875, muted: false), "fine step unmutes")
        let sent = levels(bridge)
        XCTAssertEqual(sent.map { $0["pct"] }, [56, 56, 55])
        XCTAssertEqual(sent.map { $0["muted"] }, [false, true, false])
        XCTAssertEqual(sent.first?["kind"], "volume")
    }

    func testAtFullVolumeUpStillShowsTheLevel() throws {
        let (_, bridge, hud, v, _, _) = try make(volume: VolumeState(level: 1, muted: false))
        XCTAssertTrue(hud.handle(down(.volumeUp), []))
        XCTAssertTrue(v.writes.isEmpty, "nothing to change")
        XCTAssertEqual(levels(bridge).last?["pct"], 100)
    }

    /// Reported: sometimes macOS's own overlay showed instead of the notch.
    /// The tap ran on the main run loop, so a busy main thread timed it out
    /// and macOS got the key. The tap's thread must decide alone, with the
    /// main thread blocked, and the level reach the core afterwards.
    func testAKeyIsTakenWhileTheMainThreadIsBusy() throws {
        let (model, bridge, hud, v, b, _) = try make()
        let done = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var took: [Bool] = []
        DispatchQueue.global().async {
            took.append(hud.handle(MediaKeyPress(key: .volumeUp, down: true, isRepeat: false), []))
            took.append(hud.handle(MediaKeyPress(key: .brightnessDown, down: true, isRepeat: false), []))
            took.append(hud.handle(MediaKeyPress(key: .volumeUp, down: true, isRepeat: false), [.command]))
            done.signal()
        }
        // The main thread is blocked here, as by a long render.
        XCTAssertEqual(done.wait(timeout: .now() + 2), .success, "decided without the main thread")
        XCTAssertEqual(took, [true, true, false], "ours taken, Command left to macOS")
        XCTAssertEqual(v.state?.level, 0.5625)
        XCTAssertEqual(b.value, 0.4375)
        XCTAssertTrue(levels(bridge).isEmpty, "the core hears on the main thread")
        let sent = expectation(description: "levels")
        DispatchQueue.main.async { sent.fulfill() }
        wait(for: [sent], timeout: 2)
        XCTAssertEqual(levels(bridge).map { $0["kind"] }, ["volume", "brightness"])

        try setOn(false, model)
        XCTAssertFalse(hud.handle(MediaKeyPress(key: .volumeUp, down: true, isRepeat: false), []), "off: macOS's")
    }

    func testBrightnessKeys() throws {
        let (_, bridge, hud, _, b, _) = try make(brightness: 0)
        XCTAssertTrue(hud.handle(down(.brightnessDown), []), "at 0, still ours")
        XCTAssertTrue(hud.handle(down(.brightnessUp), []))
        XCTAssertEqual(b.value, 0.0625)
        XCTAssertTrue(hud.handle(MediaKeyPress(key: .brightnessUp, down: true, isRepeat: true), []), "held: repeats step")
        XCTAssertEqual(b.value, 0.125)
        XCTAssertEqual(levels(bridge).map { $0["kind"] }, ["brightness", "brightness", "brightness"])
        XCTAssertEqual(levels(bridge).map { $0["pct"] }, [0, 6, 13])
    }

    func testOtherModifiersLeaveTheKeyToMacOS() throws {
        let (_, bridge, hud, v, _, _) = try make()
        for mods: NSEvent.ModifierFlags in [[.option], [.command], [.control], [.shift], [.shift, .option, .command]] {
            XCTAssertFalse(hud.handle(down(.volumeUp), mods), "\(mods)")
        }
        XCTAssertTrue(hud.handle(down(.volumeUp), [.capsLock, .function]), "lock and fn do not count")
        XCTAssertEqual(v.writes.count, 1)
        XCTAssertEqual(levels(bridge).count, 1)
    }

    func testNoDeviceOrNoDisplayServicesLeavesTheKeyToMacOS() throws {
        let (_, bridge, hud, _, _, _) = try make(volume: nil, brightness: nil)
        for key in [MediaKey.volumeUp, .volumeDown, .mute, .brightnessUp, .brightnessDown] {
            XCTAssertFalse(hud.handle(down(key), []), "\(key)")
            XCTAssertFalse(hud.handle(MediaKeyPress(key: key, down: false, isRepeat: false), []), "\(key) up")
        }
        XCTAssertTrue(levels(bridge).isEmpty)
    }

    func testAFailedWriteLeavesTheKeyToMacOS() throws {
        let (_, bridge, hud, v, b, _) = try make()
        v.writable = false
        b.writable = false
        XCTAssertFalse(hud.handle(down(.volumeUp), []))
        XCTAssertFalse(hud.handle(down(.brightnessUp), []))
        XCTAssertTrue(levels(bridge).isEmpty)
    }

    func testChangesElsewhereAreShownOnlyWhileOn() throws {
        let (model, bridge, _, v, _, k) = try make()
        XCTAssertEqual(v.watches, 1)
        v.state = VolumeState(level: 0.25, muted: false)
        v.changed?()
        XCTAssertEqual(levels(bridge).last?["pct"], 25)
        try setOn(false, model)
        XCTAssertEqual(v.unwatches, 1)
        XCTAssertEqual(k.stops, 1)
        XCTAssertNil(k.handle)
        let count = levels(bridge).count
        v.changed?()
        XCTAssertEqual(levels(bridge).count, count)
    }

    func testWithoutPermissionAsksOnceAndTakesNothing() throws {
        trusted = false
        let (model, _, hud, v, _, k) = try make()
        XCTAssertEqual(k.starts, 0, "no tap without Accessibility")
        XCTAssertEqual(v.watches, 1, "the volume listener needs no permission")
        XCTAssertTrue(model.levelHudNeedsAccess)
        XCTAssertEqual(prompts, 1)
        model.panelOpened.send()
        XCTAssertEqual(prompts, 1, "asks once on its own")
        hud.askAgain()
        XCTAssertEqual(prompts, 2, "and again after a reset")
        trusted = true
        model.panelOpened.send()
        XCTAssertEqual(k.starts, 1, "granted: the panel opening starts it")
        XCTAssertFalse(model.levelHudNeedsAccess)
        trusted = false
        hud.refresh()
        XCTAssertEqual(k.stops, 1, "revoked: stops taking keys")
        XCTAssertTrue(model.levelHudNeedsAccess)
    }

    func testATapThatCannotBeMadeIsTriedAgainLater() throws {
        let bridge = MockBridge()
        let model = AppModel(bridge: bridge)
        var vm = try fixture("idle")
        vm.settings.peek.levelHud = true
        let k = FakeKeys()
        k.works = false
        let hud = LevelHUD(
            model: model, volume: FakeVolume(nil), brightness: FakeBrightness(nil), keys: k, isTrusted: { true },
            promptForTrust: {})
        hud.start()
        model.apply(vm)
        XCTAssertEqual(k.starts, 1)
        XCTAssertFalse(hud.tapping)
        k.works = true
        model.panelOpened.send()
        XCTAssertEqual(k.starts, 2)
        XCTAssertTrue(hud.tapping)
        hud.stop()
        XCTAssertEqual(k.stops, 1)
    }

    /// The real tap's event path, fed synthetic events (no tap is created).
    func testTheTapSwallowsOnlyWhatItsHandlerTakes() throws {
        let tap = SessionKeyTap()
        var seen: [MediaKeyPress] = []
        tap.handle = { press, _ in
            seen.append(press)
            return press.key != .brightnessUp
        }
        func cg(_ subtype: Int16, _ d: Int) throws -> CGEvent {
            let ns = try XCTUnwrap(
                NSEvent.otherEvent(
                    with: .systemDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                    subtype: subtype, data1: d, data2: -1))
            return try XCTUnwrap(ns.cgEvent)
        }
        let sys = try XCTUnwrap(CGEventType(rawValue: 14))
        XCTAssertNil(tap.event(sys, try cg(8, data1(0))), "volume up swallowed")
        XCTAssertNotNil(tap.event(sys, try cg(8, data1(2))), "handler said no")
        XCTAssertNotNil(tap.event(sys, try cg(8, data1(16))), "play/pause passes")
        XCTAssertNotNil(tap.event(sys, try cg(7, data1(0))), "another subtype passes")
        XCTAssertNotNil(tap.event(.tapDisabledByTimeout, try cg(8, data1(0))), "disabled: passes, no tap to re-enable")
        XCTAssertEqual(seen.map(\.key), [.volumeUp, .brightnessUp])
        tap.stop()
        XCTAssertNil(tap.handle)
        XCTAssertNotNil(tap.event(sys, try cg(8, data1(0))), "stopped: nothing swallowed")
    }

    func testDisplayServicesFailsSoft() {
        let none = DisplayServicesBrightness(symbol: { _ in nil }, display: { 1 })
        XCTAssertNil(none.read())
        XCTAssertFalse(none.write(0.5))
        let real = DisplayServicesBrightness(
            symbol: { name in
                let h = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)
                return h.flatMap { dlsym($0, name) }
            }, display: { nil })
        XCTAssertNil(real.read(), "no built-in display: nothing read")
        XCTAssertFalse(real.write(0.5), "and nothing written")
    }

    func testTheValueDrawsInsideItsWidth() throws {
        for name in ["peek-level", "peek-level-muted", "peek-level-brightness"] {
            let c = try fixture(name).compact
            XCTAssertEqual(c.peek, .level)
            let w = NSHostingController(rootView: LevelValue(compact: c).fixedSize())
                .sizeThatFits(in: CGSize(width: 1000, height: 100)).width
            XCTAssertLessThanOrEqual(w, NotchGeometry.levelWidth + 0.5, name)
        }
    }
}
