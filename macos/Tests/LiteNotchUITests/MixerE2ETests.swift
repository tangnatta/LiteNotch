import CoreAudio
import Darwin
import XCTest

@testable import LiteNotchUI

/// The real Core Audio scaler on a quiet `afplay`: made, its gain moved,
/// removed, and this process's CPU while it runs. Skipped unless
/// `LITENOTCH_MIXER_E2E=1`; needs the audio recording permission for the
/// app that runs the tests, and plays a quiet sound.
@MainActor
final class MixerE2ETests: XCTestCase {
    private func cpuSeconds() -> Double {
        var u = rusage()
        getrusage(RUSAGE_SELF, &u)
        return Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6
    }

    /// A quiet 440 Hz mono WAV, one process playing it the whole time.
    static func tone(secs: Int) throws -> URL {
        let rate = 44100
        let n = rate * secs
        var d = Data()
        func le<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        d.append(contentsOf: Array("RIFF".utf8)); le(UInt32(36 + n * 2))
        d.append(contentsOf: Array("WAVEfmt ".utf8)); le(UInt32(16)); le(UInt16(1)); le(UInt16(1))
        le(UInt32(rate)); le(UInt32(rate * 2)); le(UInt16(2)); le(UInt16(16))
        d.append(contentsOf: Array("data".utf8)); le(UInt32(n * 2))
        for i in 0..<n { le(Int16(sin(Double(i) * 2 * .pi * 440 / Double(rate)) * 3000)) }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("litenotch-mixer-e2e.wav")
        try d.write(to: url)
        return url
    }

    func testScalingARealAppAndItsCost() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LITENOTCH_MIXER_E2E"] == "1")
        let play = Process()
        play.executableURL = URL(fileURLWithPath: "/usr/bin/afplay")
        play.arguments = ["-v", "0.05", try Self.tone(secs: 55).path]
        try play.run()
        defer { play.terminate() }
        let sys = CoreAudioMixer()
        var objects: [AudioObjectID] = []
        for _ in 0..<50 where objects.isEmpty {
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
            let kids = sys.processes().filter { $0.pid == play.processIdentifier }
            objects = kids.map(\.object)
        }
        XCTAssertFalse(objects.isEmpty, "afplay showed up in Core Audio")
        let base0 = cpuSeconds()
        RunLoop.current.run(until: Date().addingTimeInterval(5))
        let idle = (cpuSeconds() - base0) / 5 * 100
        let tap = try sys.scale(objects, gain: MixerText.gain(0.5), eq: nil)
        let t0 = cpuSeconds()
        RunLoop.current.run(until: Date().addingTimeInterval(10))
        let scaled = (cpuSeconds() - t0) / 10 * 100
        sys.setGain(tap, 0)
        sys.unscale(tap)
        // Its own EQ in the same path, at full level.
        let own = try sys.scale(objects, gain: 1, eq: EqPreset.loudness.gains)
        let e0 = cpuSeconds()
        RunLoop.current.run(until: Date().addingTimeInterval(10))
        let withEQ = (cpuSeconds() - e0) / 10 * 100
        sys.unscale(own)
        // 120 % with Bass boost: gain over unity, the limiter working.
        let loud = try sys.scale(objects, gain: MixerText.gain(1.2), eq: EqPreset.bassBoost.gains)
        let l0 = cpuSeconds()
        RunLoop.current.run(until: Date().addingTimeInterval(10))
        print("MIXER_E2E cpu 120 % Bass boost \(String(format: "%.2f", (cpuSeconds() - l0) / 10 * 100)) %")
        sys.unscale(loud)
        print("MIXER_E2E cpu own EQ \(String(format: "%.2f", withEQ)) %")
        // Mute is the same device at gain 0; it must start without an error.
        let mute = try sys.scale(objects, gain: 0, eq: nil)
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        sys.unscale(mute)
        print("MIXER_E2E cpu idle \(String(format: "%.2f", idle)) % scaled \(String(format: "%.2f", scaled)) %")
    }
}
