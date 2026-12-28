import CoreAudio
import XCTest

@testable import LiteNotchUI

final class FakeAudio: AudioSystem {
    var list: [AudioDevice] = []
    var out: AudioObjectID?
    var inp: AudioObjectID?
    var changed: (() -> Void)?
    func devices() -> [AudioDevice] { list }
    func current(output: Bool) -> AudioObjectID? { output ? out : inp }
    func setCurrent(_ id: AudioObjectID, output: Bool) { if output { out = id } else { inp = id } }
    var recording = false
    func micInUse() -> Bool { recording }
    func watch(_ changed: @escaping () -> Void) { self.changed = changed }
    func unwatch() { changed = nil }
}

final class AudioDeviceTests: XCTestCase {
    static let speakers = AudioDevice(id: 1, name: "MacBook Pro Speakers", output: true, input: false, hidden: false)
    static let mic = AudioDevice(id: 2, name: "MacBook Pro Microphone", output: false, input: true, hidden: false)
    static let pods = AudioDevice(id: 3, name: "AirPods Pro", output: true, input: true, hidden: false)
    static let zoom = AudioDevice(id: 4, name: "ZoomAudioDevice", output: true, input: true, hidden: true)

    func testPickersListRealDevicesOfTheirDirection() {
        let all = [Self.speakers, Self.mic, Self.pods, Self.zoom]
        XCTAssertEqual(AudioText.choices(all, output: true, current: 1).map(\.id), [1, 3])
        XCTAssertEqual(AudioText.choices(all, output: false, current: 2).map(\.id), [2, 3])
        XCTAssertEqual(AudioText.choices(all, output: true, current: 4).map(\.id), [1, 3, 4], "a virtual one in use shows")
    }

    func testHeadphonesHaveTheirOwnSymbol() {
        XCTAssertEqual(AudioText.symbol("AirPods Pro"), "airpods")
        XCTAssertEqual(AudioText.symbol("Sony WH-1000XM5 Headphones"), "headphones")
        XCTAssertEqual(AudioText.symbol("MacBook Pro Speakers"), "speaker.wave.2.fill")
    }

    @MainActor func testChangesAreReportedAndPickingSetsTheDefault() {
        let fake = FakeAudio()
        fake.list = [Self.speakers, Self.mic, Self.pods]
        fake.out = 1
        fake.inp = 2
        var said: [String] = []
        let d = AudioDevices(system: fake) { said.append($0) }
        d.start()
        XCTAssertEqual(said, ["MacBook Pro Speakers"])
        fake.out = 3
        fake.changed?()
        XCTAssertEqual(said.last, "AirPods Pro")
        d.pick(2, output: false)
        XCTAssertEqual(fake.inp, 2)
        d.pick(1, output: true)
        XCTAssertEqual(d.output, 1)
        XCTAssertEqual(said.last, "MacBook Pro Speakers")
        d.stop()
        XCTAssertNil(fake.changed)
    }

    func testTheCommandIsWhatTheCoreReads() throws {
        let json = ShellCommand.audioOutput(name: "AirPods Pro").encode()
        let d = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        XCTAssertEqual(d["cmd"] as? String, "audio_output")
        XCTAssertEqual(d["name"] as? String, "AirPods Pro")
        XCTAssertTrue(PeekKind.sound.isNudge)
    }

    func testTheRealSystemAnswersWithoutCrashing() {
        let s = CoreAudioSystem()
        let all = s.devices()
        if let out = s.current(output: true) { XCTAssertTrue(all.contains { $0.id == out }) }
    }
}

final class MicInUseTests: XCTestCase {
    @MainActor func testTheMicIsReportedOnceEachTimeItChanges() throws {
        let fake = FakeAudio()
        var said: [Bool] = []
        let d = AudioDevices(system: fake, report: { _ in }, reportMic: { said.append($0) })
        d.start()
        fake.changed?()
        fake.recording = true
        fake.changed?()
        fake.changed?()
        fake.recording = false
        fake.changed?()
        XCTAssertEqual(said, [false, true, false])
        let json = ShellCommand.micInUse(true).encode()
        let o = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        XCTAssertEqual(o["cmd"] as? String, "mic_in_use")
        XCTAssertEqual(o["on"] as? Bool, true)
    }

    func testTheRealMicAnswers() { _ = CoreAudioSystem().micInUse() }
}

final class AudioNameTests: XCTestCase {
    func testADeviceCannotHideOrReverseItsName() {
        let n = AudioText.clean("Air\u{202E}Pods\n\u{0007}Pro " + String(repeating: "x", count: 100))
        XCTAssertFalse(n.contains("\u{202E}"))
        XCTAssertFalse(n.contains("\n"))
        XCTAssertEqual(n.count, 60)
    }
}
