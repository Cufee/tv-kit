#if os(macOS)
import AVFoundation
import TVPlayerSound
import XCTest

final class MPVSoundTests: XCTestCase {
    func testEveryRendererPlaysAtTheLevel() throws {
        MPVSound.start()
        MPVSound.level.set(decibels: 6)
        let renderers = [AVSampleBufferAudioRenderer(), AVSampleBufferAudioRenderer()]
        var played = renderers.map { _ in [Float]() }
        for piece in 0..<2 {
            for (i, renderer) in renderers.enumerated() {
                let sound = try sound(level: i == 0 ? 0.1 : 0.2, frames: 4800, at: piece * 4800)
                renderer.enqueue(sound)
                played[i] += try XCTUnwrap(sound.dataBuffer).dataBytes().withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
            }
        }
        for (samples, level) in zip(played, [Float(0.1), 0.2]) {
            XCTAssertEqual(samples.count, 2 * 2 * 4800)
            XCTAssertEqual(samples[..<400], ArraySlice(repeating: 0, count: 400), "the limiter's delay")
            for sample in samples[600...] { XCTAssertEqual(sample, level * 1.9953, accuracy: 0.001) }
        }
    }

    private func sound(level: Float, frames: Int, at time: Int) throws -> CMSampleBuffer {
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48000, channels: 2, interleaved: true)!
        let data = try CMBlockBuffer(length: frames * 8, flags: .assureMemoryNow)
        try data.withUnsafeMutableBytes { _ = $0.bindMemory(to: Float.self).initialize(repeating: level) }
        return try CMSampleBuffer(dataBuffer: data, formatDescription: format.formatDescription, numSamples: frames,
                                  presentationTimeStamp: CMTime(value: CMTimeValue(time), timescale: 48000), packetDescriptions: [])
    }
}
#endif
