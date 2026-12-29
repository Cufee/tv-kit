import TVPlayerKit
import XCTest

final class PlaybackLoudnessTests: XCTestCase {
    func testVideosMeetAtTheTarget() {
        for (loudness, gain) in [(-14.0, -6.0), (-20, 0), (-26, 6), (-60, 12), (-.infinity, 0), (.nan, 0)] {
            XCTAssertEqual(PlaybackLoudness.gain(for: loudness), gain, "\(loudness) LUFS")
        }
    }

    /// EBU Tech 3341's cases 1, 3 and 4, shortened: 1 kHz in both channels, which reads as many LUFS as it has dBFS.
    func testMeterReadsTheEBUsTones() throws {
        for (tones, expected) in [
            ([(-23.0, 3.0)], -23.0),
            ([(-36, 2), (-23, 12), (-36, 2)], -23),
            ([(-72, 2), (-36, 2), (-23, 12), (-36, 2), (-72, 2)], -23),
        ] {
            for rate in [44100.0, 48000] {
                var meter = LoudnessMeter(sampleRate: rate, channels: [.front, .front])
                for (level, seconds) in tones { add(level, seconds, rate, to: &meter) }
                XCTAssertEqual(try XCTUnwrap(meter.integrated), expected, accuracy: 0.1)
            }
        }
    }

    func testMeterWeighsChannels() throws {
        func loudness(_ channel: LoudnessMeter.Channel) -> Double? {
            var meter = LoudnessMeter(sampleRate: 48000, channels: [channel])
            add(-20, 5, 48000, to: &meter, channels: 1)
            return meter.integrated
        }
        let front = try XCTUnwrap(loudness(.front))
        XCTAssertEqual(front, -23, accuracy: 0.1)
        XCTAssertEqual(try XCTUnwrap(loudness(.surround)) - front, 1.5, accuracy: 0.02)
        XCTAssertEqual(try XCTUnwrap(loudness(.both)) - front, 3, accuracy: 0.02)
        XCTAssertNil(loudness(.lowFrequency))
    }

    /// Excerpts of 0.3 s hold no whole block, and may not make one together.
    func testNoBlockSpansTwoExcerpts() {
        var meter = LoudnessMeter(sampleRate: 48000, channels: [.front, .front])
        for _ in 0..<10 {
            add(-23, 0.3, 48000, to: &meter)
            meter.endExcerpt()
        }
        XCTAssertNil(meter.integrated)
    }

    func testADamagedSampleCostsOnlyItself() throws {
        for damage in [Float.nan, .infinity] {
            var meter = LoudnessMeter(sampleRate: 48000, channels: [.front, .front])
            add(-23, 1, 48000, to: &meter)
            [damage, damage].withUnsafeBufferPointer { meter.add($0) }
            add(-23, 5, 48000, to: &meter)
            XCTAssertEqual(try XCTUnwrap(meter.integrated), -23, accuracy: 0.1)
        }
    }

    private func add(_ level: Double, _ seconds: Double, _ rate: Double, to meter: inout LoudnessMeter, channels: Int = 2) {
        let peak = pow(10, level / 20)
        // A tenth of a second holds whole periods, so it can repeat.
        var samples: [Float] = []
        for i in 0..<Int(rate / 10) {
            let sample = Float(peak * sin(2 * .pi * 1000 * Double(i) / rate))
            for _ in 0..<channels { samples.append(sample) }
        }
        for _ in 0..<Int((seconds * 10).rounded()) { samples.withUnsafeBufferPointer { meter.add($0) } }
    }
}
