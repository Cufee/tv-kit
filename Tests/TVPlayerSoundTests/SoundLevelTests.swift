import AVFoundation
import TVPlayerSound
import XCTest

final class SoundLevelTests: XCTestCase {
    @MainActor
    func testAnItemPlaysAtTheLevel() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).caf")
        defer { try? FileManager.default.removeItem(at: url) }
        let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!
        let sound = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48000)!
        sound.frameLength = 48000
        for channel in 0..<2 { sound.floatChannelData![channel].initialize(repeating: channel == 0 ? 0.1 : -0.2, count: 48000) }
        try AVAudioFile(forWriting: url, settings: format.settings).write(from: sound)

        let item = AVPlayerItem(url: url), level = SoundLevel()
        level.set(decibels: 6)
        level.apply(to: item)
        let reader = try AVAssetReader(asset: item.asset)
        let tracks = try await item.asset.loadTracks(withMediaType: .audio)
        let output = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMIsFloatKey: true, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsNonInterleaved: false,
        ])
        // Unlike a player, a reader calls a tap only for a track by its ID.
        let parameters = AVMutableAudioMixInputParameters(track: tracks[0])
        parameters.audioTapProcessor = try XCTUnwrap(item.audioMix?.inputParameters.first?.audioTapProcessor)
        let mix = AVMutableAudioMix()
        mix.inputParameters = [parameters]
        output.audioMix = mix
        reader.add(output)
        XCTAssertTrue(reader.startReading())
        var played: [Float] = []
        while let buffer = output.copyNextSampleBuffer() {
            played += try XCTUnwrap(buffer.dataBuffer).dataBytes().withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        }
        XCTAssertEqual(played.count, 2 * 48000)
        for i in stride(from: 1000, to: played.count, by: 2) {
            XCTAssertEqual(played[i], 0.1 * 1.9953, accuracy: 0.001)
            XCTAssertEqual(played[i + 1], -0.2 * 1.9953, accuracy: 0.001)
        }
    }
}
