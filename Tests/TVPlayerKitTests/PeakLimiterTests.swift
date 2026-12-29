import AudioToolbox
import TVPlayerKit
import XCTest

final class PeakLimiterTests: XCTestCase {
    func testSoundThatIsNotRaisedOnlyComesLater() {
        // Peaks above the ceiling included: they were in the video.
        let sound = noise(level: 1.2, seconds: 0.3)
        for gain: Float in [1, 0.4] {
            let limiter = PeakLimiter(sampleRate: 48000, channels: 1)
            let output = run(limiter, [sound], gain: gain)[0]
            XCTAssertEqual(limiter.latency, 245)
            XCTAssertEqual(Array(output[..<245]), Array(repeating: 0, count: 245))
            XCTAssertEqual(Array(output[245...]), sound.dropLast(245).map { $0 * gain })
        }
    }

    func testRaisedPeaksStayBelowTheCeiling() {
        for rate in [44100.0, 48000, 96000] {
            // A quarter of the rate, where samples miss a sine's top by 3 dB, and noise with single spikes.
            let sine = (0..<Int(rate / 4)).map { i in
                Float((i / 4000).isMultiple(of: 2) ? 0.02 : 0.7) * Float(sin(.pi / 2 * Double(i) + .pi / 4))
            }
            var spiky = noise(level: 0.1, seconds: rate / 192000)
            for i in stride(from: 500, to: spiky.count, by: 3701) { spiky[i] = i.isMultiple(of: 2) ? 0.9 : -0.6 }
            for sound in [sine, spiky] {
                let output = run(PeakLimiter(sampleRate: rate, channels: 1), [sound], gain: 4)[0]
                let peak = 20 * log10(truePeak(output))
                XCTAssertLessThan(peak, -0.9)
                XCTAssertGreaterThan(peak, -1.6)
            }
        }
    }

    func testAPeakIsLimitedOnlyAroundIt() {
        var sound = noise(level: 0.05, seconds: 3)
        sound[24000] = 0.9
        let limiter = PeakLimiter(sampleRate: 48000, channels: 1)
        let output = Array(run(limiter, [sound], gain: 4)[0].dropFirst(limiter.latency))
        XCTAssertEqual(Array(output[..<23700]), sound[..<23700].map { $0 * 4 })
        XCTAssertLessThan(abs(output[23990]), abs(sound[23990] * 4) * 0.3)
        // Held for 15 ms. The release leaves a third after 100 ms more, and nothing at all after two seconds.
        XCTAssertEqual(output[29520] / (sound[29520] * 4), 1 - 0.75 * exp(-1), accuracy: 0.02)
        XCTAssertEqual(Array(output[130_000...]), sound[130_000..<output.count].map { $0 * 4 })
    }

    func testBassIsTurnedDownWithoutDistortion() {
        let sine = (0..<96000).map { Float(0.4 * sin(2 * .pi * 30 * Double($0) / 48000)) }
        let output = run(PeakLimiter(sampleRate: 48000, channels: 1), [sine], gain: 4)[0]
        for i in 48000..<96000 { XCTAssertEqual(output[i], sine[i - 245] * 0.8913 / 0.4, accuracy: 0.002) }
    }

    func testASuddenDropInGainLetsNoPeakThrough() {
        var sound = Array(repeating: Float(0), count: 2000)
        // Between samples, the top is 3 dB higher.
        for i in 0..<4 { sound[996 + i] = i % 4 < 2 ? 0.6 : -0.6 }
        let limiter = PeakLimiter(sampleRate: 48000, channels: 1)
        let start = run(limiter, [Array(sound[..<1000])], gain: 4)[0]
        XCTAssertLessThan(20 * log10(truePeak(start + run(limiter, [Array(sound[1000...])], gain: 0.5)[0])), -0.8)
    }

    func testChannelsAreTurnedDownTogetherInAnyLayoutAndAnyPieces() {
        var left = noise(level: 0.1, seconds: 0.5)
        let right = left.map { $0 * -0.5 }, centre = left.map { $0 * 0.25 }
        left[9000] = 0.8
        let expected = run(PeakLimiter(sampleRate: 48000, channels: 3), [left, right, centre], gain: 5)
        for i in 9300..<9400 {
            XCTAssertEqual(expected[1][i], expected[0][i] * -0.5, accuracy: 1e-5)
            XCTAssertLessThan(abs(expected[2][i]), abs(centre[i - 245] * 5) * 0.6)
        }
        for piece in [1, 7, 480, 5000] {
            XCTAssertEqual(run(PeakLimiter(sampleRate: 48000, channels: 3), [left, right, centre], gain: 5, piece: piece), expected)
            XCTAssertEqual(run(PeakLimiter(sampleRate: 48000, channels: 3), [left, right, centre], gain: 5, piece: piece, interleaved: true), expected)
        }
        // The wrong number of channels passes.
        XCTAssertEqual(run(PeakLimiter(sampleRate: 48000, channels: 2), [left, right, centre], gain: 5), [left, right, centre])
    }

    func testAnotherGainComesInSmoothlyAndAtOnceAfterAReset() {
        let limiter = PeakLimiter(sampleRate: 48000, channels: 1)
        let sound = Array(repeating: Float(0.1), count: 1000)
        XCTAssertEqual(run(limiter, [sound], gain: 1)[0].last, 0.1)
        let raised = run(limiter, [sound], gain: 3)[0]
        XCTAssertEqual(raised.last!, 0.3, accuracy: 1e-6)
        XCTAssertLessThan(zip(raised, raised.dropFirst()).map { $1 - $0 }.max()!, 0.001)
        limiter.reset()
        let fresh = run(limiter, [sound], gain: 2)[0]
        XCTAssertEqual(fresh[limiter.latency - 1], 0)
        XCTAssertEqual(fresh[limiter.latency], 0.2)
    }

    func testADamagedSampleCostsOnlyItself() {
        for damage in [Float.nan, .infinity] {
            var sound = noise(level: 0.1, seconds: 0.2)
            sound[3000] = damage
            sound[2996] = 0.9
            let output = run(PeakLimiter(sampleRate: 48000, channels: 1), [sound], gain: 2)[0]
            XCTAssertEqual(output[2996 + 245], 0.8913, accuracy: 0.01)
            XCTAssertEqual(output[3000 + 245], 0)
            XCTAssertTrue(output.allSatisfy(\.isFinite))
        }
    }

    private func run(_ limiter: PeakLimiter, _ channels: [[Float]], gain: Float, piece: Int = 512, interleaved: Bool = false) -> [[Float]] {
        var output = channels.map { _ in [Float]() }
        for start in stride(from: 0, to: channels[0].count, by: piece) {
            let frames = min(piece, channels[0].count - start)
            var planes = channels.map { Array($0[start..<start + frames]) }
            if interleaved { planes = [(0..<frames).flatMap { i in planes.map { $0[i] } }] }
            let list = AudioBufferList.allocate(maximumBuffers: planes.count)
            for i in planes.indices {
                let data = UnsafeMutableBufferPointer<Float>.allocate(capacity: planes[i].count)
                _ = data.initialize(from: planes[i])
                list[i] = AudioBuffer(mNumberChannels: UInt32(planes[i].count / frames), mDataByteSize: UInt32(planes[i].count * 4), mData: data.baseAddress)
            }
            limiter.process(list.unsafeMutablePointer, frames: frames, gain: gain)
            for i in channels.indices {
                let data = list[interleaved ? 0 : i].mData!.assumingMemoryBound(to: Float.self)
                output[i] += (0..<frames).map { interleaved ? data[$0 * channels.count + i] : data[$0] }
            }
            for buffer in list { buffer.mData?.deallocate() }
            free(list.unsafeMutablePointer)
        }
        return output
    }

    private func noise(level: Float, seconds: Double) -> [Float] {
        var seed: UInt64 = 1
        return (0..<Int(48000 * seconds)).map { _ in
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return (Float(seed >> 40) / Float(1 << 23) - 1) * level
        }
    }

    /// By sinc interpolation at eight times the rate, unlike the limiter's own short filter.
    private func truePeak(_ samples: [Float]) -> Double {
        let reach = 24
        var peak = 0.0
        for phase in 0..<8 {
            let kernel = (-reach..<reach).map { k -> Double in
                let t = Double(k) + 1 - Double(phase) / 8
                let window = 0.5 + 0.5 * cos(.pi * t / Double(reach + 1))
                return (t == 0 ? 1 : sin(.pi * t) / (.pi * t)) * window
            }
            for i in reach..<(samples.count - reach) {
                var sum = 0.0
                for k in 0..<(2 * reach) { sum += Double(samples[i - reach + 1 + k]) * kernel[k] }
                peak = max(peak, abs(sum))
            }
        }
        return peak
    }
}
