import CAudioEQ
import Foundation
import XCTest

@testable import LiteNotchUI

/// The C chain's limiter (`lneq.c`): true peak at -1 dBTP, look-ahead, release,
/// the clipper as a backstop, and what it costs.
final class LimiterTests: XCTestCase {
    private func chain(rate: Double = 48000, bands: [Int]? = nil, gain: Float = 1) throws -> OpaquePointer {
        let e = try XCTUnwrap(lneq_new())
        lneq_set_rate(e, rate)
        if let bands {
            EQMath.coefficients(bands, rate: rate, match: false).withUnsafeBufferPointer { lneq_load(e, $0.baseAddress) }
        }
        lneq_set_gain(e, gain)
        return e
    }

    /// Interleaved, in blocks of 512 frames, as a device would.
    private func run(_ e: OpaquePointer, _ x: [Float], channels: Int) -> [Float] {
        var out = x
        let block = 512 * channels
        out.withUnsafeMutableBufferPointer { b in
            var i = 0
            while i < b.count {
                let n = min(block, b.count - i)
                lneq_process(e, b.baseAddress! + i, UInt32(n / channels), UInt32(channels))
                i += n
            }
        }
        return out
    }

    private func sine(_ f: Double, amp: Double, seconds: Double = 1, rate: Double = 48000, channels: Int = 2, phase: Double = 0.3)
        -> [Float]
    {
        let n = Int(seconds * rate)
        var x = [Float](repeating: 0, count: n * channels)
        for i in 0..<n {
            let v = Float(amp * sin(2 * .pi * f * Double(i) / rate + phase))
            for c in 0..<channels { x[i * channels + c] = v }
        }
        return x
    }

    /// An independent true-peak meter: 4x with a 129-tap Kaiser-windowed sinc, per channel.
    private func truePeakDB(_ x: [Float], channels: Int) -> Double {
        let half = 64
        let beta = 8.0
        func i0(_ v: Double) -> Double {
            var s = 1.0
            var t = 1.0
            for k in 1..<30 {
                t *= (v / 2) / Double(k)
                s += t * t
            }
            return s
        }
        let taps: [Double] = (0...(2 * half)).map { m in
            let d = Double(m - half) / 4
            let sinc = d == 0 ? 1 : sin(.pi * d) / (.pi * d)
            let r = Double(m - half) / Double(half)
            return sinc * i0(beta * (1 - r * r).squareRoot()) / i0(beta)
        }
        var peak = 0.0
        let n = x.count / channels
        for c in 0..<channels {
            let s = (0..<n).map { Double(x[$0 * channels + c]) }
            for i in 20..<(n - 20) {
                peak = max(peak, abs(s[i]))
                for p in 1..<4 {
                    var acc = 0.0
                    var norm = 0.0
                    for k in -16...16 {
                        let m = half + 4 * k - p
                        guard m >= 0, m < taps.count else { continue }
                        acc += s[i + k] * taps[m]
                        norm += taps[m]
                    }
                    peak = max(peak, abs(acc / norm))
                }
            }
        }
        return 20 * log10(peak)
    }

    func testAFullScaleSineAndOneSixDBOverStayUnderTheCeiling() throws {
        for amp in [1.0, 2.0] {
            for f in [997.0, 12000] {
                let e = try chain()
                defer { lneq_free(e) }
                let out = run(e, sine(f, amp: amp), channels: 2)
                XCTAssertLessThanOrEqual(truePeakDB(Array(out.suffix(48000)), channels: 2), -1 + 0.3, "\(f) Hz at \(amp)")
                XCTAssertEqual(lneq_clip_count(e), 0, "the clipper never had to act")
            }
        }
    }

    func testAQuietSignalPassesUnchangedButForTheDelay() throws {
        let e = try chain()
        defer { lneq_free(e) }
        let x = sine(440, amp: 0.4)
        let out = run(e, x, channels: 2)
        let d = Int(lneq_latency(e))
        XCTAssertEqual(d, 72 + 5, "1.5 ms at 48 kHz, plus the interpolator's centre")
        XCTAssertEqual(Array(out[(2 * d)...]), Array(x[..<(x.count - 2 * d)]), "bit-identical, delayed")
        XCTAssertTrue(out[..<(2 * d)].allSatisfy { $0 == 0 })
    }

    func testTheGainRecoversWithinTheRelease() throws {
        let e = try chain()
        defer { lneq_free(e) }
        let loud = sine(1000, amp: 2, seconds: 0.2)
        let quiet = sine(1000, amp: 0.25, seconds: 0.5)
        let out = run(e, loud + quiet, channels: 2)
        let d = Int(lneq_latency(e))
        // 300 ms after the loud part ends (three release times) the quiet part plays at its own level.
        let at = (Int(0.2 * 48000) + d + Int(0.3 * 48000)) * 2
        let window = out[at..<(at + 960)].map(abs).max() ?? 0
        XCTAssertEqual(window, 0.25, accuracy: 0.01)
    }

    func testSilenceAndNonFiniteInput() throws {
        let e = try chain()
        defer { lneq_free(e) }
        XCTAssertTrue(run(e, [Float](repeating: 0, count: 4096), channels: 2).allSatisfy { $0 == 0 })
        var x = sine(440, amp: 0.5, seconds: 0.05)
        x[100] = .nan
        x[201] = .infinity
        x[302] = -.infinity
        let out = run(e, x, channels: 2)
        XCTAssertTrue(out.allSatisfy { $0.isFinite && abs($0) <= 1 })
    }

    func testMonoStereoAndManyChannels() throws {
        for channels in [1, 2, 6, 20] {
            let e = try chain()
            defer { lneq_free(e) }
            let out = run(e, sine(1000, amp: 2, seconds: 0.25, channels: channels), channels: channels)
            XCTAssertTrue(out.allSatisfy { abs($0) <= 1 }, "\(channels) channels")
            let first16 = min(channels, 16)
            XCTAssertLessThanOrEqual(truePeakDB(Array(out.suffix(4800 * channels)), channels: channels), first16 == channels ? -0.7 : 0.1)
        }
    }

    func testARateChangeResetsTheState() throws {
        let e = try chain()
        defer { lneq_free(e) }
        _ = run(e, sine(1000, amp: 2, seconds: 0.1), channels: 2)
        lneq_set_rate(e, 96000)
        XCTAssertEqual(lneq_latency(e), 72 + 5, "picked up on the audio thread, at the next buffer")
        let out = run(e, [Float](repeating: 0, count: 1024), channels: 2)
        XCTAssertEqual(lneq_latency(e), 144 + 5)
        XCTAssertTrue(out.allSatisfy { $0 == 0 }, "nothing of before comes out after the reset")
    }

    func testLoudNoiseForTenSecondsStaysBounded() throws {
        let e = try chain(bands: EqPreset.bassBoost.gains, gain: MixerText.gain(1.2))
        defer { lneq_free(e) }
        var rng = SystemRandomNumberGenerator()
        let x = (0..<(480_000 * 2)).map { _ in Float.random(in: -4...4, using: &rng) }  // about +12 dB over full scale
        let out = run(e, x, channels: 2)
        XCTAssertTrue(out.allSatisfy { $0.isFinite && abs($0) < 1 })
    }

    // MARK: Cost

    /// ns per frame of 48 kHz stereo in 512-frame buffers, for each stage, before and after the optimizations.
    func testWhatTheChainCosts() throws {
        func ns(_ limiter: Int32, optimize: Int32, bands: [Int], match: Bool, amp: Double) throws -> Double {
            let e = try XCTUnwrap(lneq_new())
            defer { lneq_free(e) }
            EQMath.coefficients(bands, rate: 48000, match: match).withUnsafeBufferPointer { lneq_load(e, $0.baseAddress) }
            lneq_bench_mode(e, limiter, optimize)
            let src = sine(997, amp: amp, seconds: 512.0 / 48000)
            var buf = src
            let rounds = 2000
            let t = DispatchTime.now().uptimeNanoseconds
            for _ in 0..<rounds {
                // A fresh block each time: the output fed back would fade into denormals.
                buf.withUnsafeMutableBufferPointer { b in
                    src.withUnsafeBufferPointer { b.baseAddress!.update(from: $0.baseAddress!, count: $0.count) }
                    lneq_process(e, b.baseAddress, 512, 2)
                }
            }
            return Double(DispatchTime.now().uptimeNanoseconds - t) / Double(rounds * 512)
        }
        var lines: [String] = []
        let bass = EqPreset.bassBoost.gains
        for (name, opt) in [("before", Int32(0)), ("after", 1)] {
            for amp in [0.3, 1.0] {
                let rows: [(String, Double)] = [
                    ("EQ only", try ns(0, optimize: opt, bands: bass, match: false, amp: amp)),
                    ("EQ + compensation", try ns(0, optimize: opt, bands: bass, match: true, amp: amp)),
                    ("+ limiter, sample peak", try ns(1, optimize: opt, bands: bass, match: true, amp: amp)),
                    ("+ true peak", try ns(2, optimize: opt, bands: bass, match: true, amp: amp)),
                ]
                for (stage, v) in rows {
                    // One core: 48000 frames a second.
                    lines.append(String(format: "%@ amp %.1f %@: %.1f ns/frame, %.3f %% of a core", name, amp, stage, v, v * 48000 / 1e7))
                }
            }
        }
        print("LIMITER-BENCH\n" + lines.joined(separator: "\n"))
    }
}
