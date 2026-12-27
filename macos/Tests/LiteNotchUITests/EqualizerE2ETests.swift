import CoreAudio
import Darwin
import XCTest

@testable import LiteNotchUI

/// The real equalizer over a quiet `afplay`: started, a preset loaded, a
/// band moved, stopped, and this process's CPU while it runs. Skipped unless
/// `LITENOTCH_EQ_E2E=1`; needs the audio recording permission for the app
/// that runs the tests, and plays a quiet sound.
@MainActor
final class EqualizerE2ETests: XCTestCase {
    private func cpuSeconds() -> Double {
        var u = rusage()
        getrusage(RUSAGE_SELF, &u)
        return Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6
    }

    func testTheRealEqualizerAndItsCost() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LITENOTCH_EQ_E2E"] == "1")
        let play = Process()
        play.executableURL = URL(fileURLWithPath: "/usr/bin/afplay")
        play.arguments = ["-v", "0.05", try MixerE2ETests.tone(secs: 50).path]
        try play.run()
        defer { play.terminate() }
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        let sys = CoreAudioEqualizer()
        let base0 = cpuSeconds()
        RunLoop.current.run(until: Date().addingTimeInterval(5))
        let idle = (cpuSeconds() - base0) / 5 * 100
        let rate = try sys.start(excluding: [])
        XCTAssertGreaterThan(rate, 0)
        sys.load(EQMath.coefficients(EqPreset.loudness.gains, rate: rate, match: true))
        sys.limiterMode(0)
        let b0 = cpuSeconds()
        RunLoop.current.run(until: Date().addingTimeInterval(10))
        let noLimiter = (cpuSeconds() - b0) / 10 * 100
        sys.limiterMode(2)
        let t0 = cpuSeconds()
        RunLoop.current.run(until: Date().addingTimeInterval(10))
        let on = (cpuSeconds() - t0) / 10 * 100
        print("EQ_E2E without the limiter \(String(format: "%.2f", noLimiter)) %")
        sys.load(EQMath.coefficients([12, 0, 0, 0, 0, 0, 0, 0, 0, -12], rate: rate))
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        sys.stop()
        print("EQ_E2E rate \(rate) cpu idle \(String(format: "%.2f", idle)) % on \(String(format: "%.2f", on)) %")
    }
}
