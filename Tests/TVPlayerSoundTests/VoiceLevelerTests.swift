#if os(macOS)
import AVFoundation
import TVPlayerSound
import XCTest

final class VoiceLevelerTests: XCTestCase {
    private static let rate = 48000
    private static let sentences = Result { try ["The harbour was quiet when the last boat came in this evening.",
                                                 "Nobody expected the weather to change as quickly as it did today."].map(speech) }

    override func setUp() {
        MPVSound.start()
        MPVSound.level.set(decibels: 0)
    }

    override func tearDown() { MPVSound.voices = nil }

    /// A loud and a quiet person take turns, over a little noise.
    private func conversation() throws -> (sound: [Float], turns: [Range<Int>]) {
        let sentences = try Self.sentences.get()
        var sound = noise(count: Self.rate / 2), turns: [Range<Int>] = []
        for i in 0..<10 {
            let factor: Float = i % 2 == 0 ? 0.8 : 0.16
            turns.append(sound.count..<sound.count + sentences[i % 2].count)
            sound += sentences[i % 2].map { $0 * factor }
            sound += noise(count: Self.rate / 2)
        }
        return (sound, turns)
    }

    func testPeopleMeetAndPausesStay() throws {
        let (sound, turns) = try conversation()
        XCTAssertGreaterThan(difference(sound, turns), 12)
        MPVSound.voices = leveler(sound, pieces: [0..<sound.count])
        MPVSound.seeking(to: 0)
        let played = try play(sound, at: 0)
        XCTAssertLessThan(difference(played, turns), 1.5)
        // From the first word on.
        for turn in turns {
            let start = turn.prefix(Self.rate / 2), rest = turn.dropFirst(Self.rate / 2)
            XCTAssertEqual(level(played, start) - level(sound, start), level(played, rest) - level(sound, rest), accuracy: 1)
        }
        // A pause isn't raised for the quiet person who speaks next.
        for (loud, quiet) in zip(turns, turns.dropFirst()).enumerated().filter({ $0.offset % 2 == 0 }).map(\.element) {
            let pause = loud.upperBound + Self.rate / 10..<quiet.lowerBound - Self.rate / 5
            XCTAssertLessThan(level(played, pause) - level(sound, pause), 2)
        }
        // Between samples, a peak can be higher.
        XCTAssertLessThanOrEqual(played.map(abs).max()!, 0.892)
    }

    func testTheOrderOfPiecesDoesNotMatter() throws {
        let (talk, turns) = try conversation()
        let sound = talk + [Float](repeating: 0, count: 2 * Self.rate), third = talk.count / 3
        var damaged = sound
        damaged[third] = 1e30
        // The end is silent, so its level says nothing yet.
        MPVSound.voices = leveler(damaged, pieces: [talk.count..<sound.count, 0..<third, 2 * third..<talk.count, third..<2 * third])
        MPVSound.seeking(to: 0)
        XCTAssertLessThan(difference(try play(sound, at: 0), turns), 1.5)
    }

    func testOnlyWhatWasReadIsLeveledAndOffIsAsItWas() throws {
        let (talk, turns) = try conversation()
        let renderer = AVSampleBufferAudioRenderer(), sound = talk.map { $0 * 1.2 }
        MPVSound.voices = VoiceLeveler()
        XCTAssertEqual(difference(try play(talk, at: 0, on: renderer), turns), difference(talk, turns), accuracy: 0.1)
        MPVSound.voices = leveler(sound, pieces: [0..<sound.count])
        MPVSound.seeking(to: 0)
        _ = try play(Array(sound[..<turns[1].upperBound]), at: 100, on: renderer)
        MPVSound.voices = nil
        let played = try play(sound, at: 200, on: renderer), delay = 245
        for i in stride(from: 0, to: sound.count - delay, by: 97) { XCTAssertEqual(played[i + delay], sound[i], accuracy: 1e-6) }
    }

    func testMusicStays() throws {
        // Chords that swell by 15 dB.
        let sound = (0..<20 * Self.rate).map { i -> Float in
            let time = Double(i) / Double(Self.rate), root = [220.0, 174.6, 261.6, 196.0][Int(time) % 4]
            let chord = [1, 1.25, 1.5, 2, 3].reduce(0) { $0 + sin(2 * .pi * root * $1 * time) / $1 }
            return Float(chord * exp(-2 * time.truncatingRemainder(dividingBy: 1)) * 0.25 * pow(10, -0.375 + 0.375 * sin(time)))
        }
        MPVSound.voices = leveler(sound, pieces: [0..<sound.count])
        MPVSound.seeking(to: 0)
        let played = try play(sound, at: 0)
        for second in 0..<19 {
            let part = second * Self.rate..<(second + 1) * Self.rate
            XCTAssertEqual(level(played, part), level(sound, part), accuracy: 0.5)
        }
    }

    /// The gains belong to times in the video, whatever the renderer's clock shows.
    func testFollowsThePlayersTime() throws {
        let (sound, turns) = try conversation()
        MPVSound.voices = leveler(sound, pieces: [0..<sound.count])
        let renderer = AVSampleBufferAudioRenderer(), clock = AVSampleBufferRenderSynchronizer()
        clock.addRenderer(renderer)
        renderer.volume = 0
        clock.setRate(1, time: CMTime(value: 100, timescale: 1))
        MPVSound.seeking(to: 500)
        // Handed over a second early.
        _ = try play([Float](repeating: 0, count: Self.rate / 10), at: 100.9, on: renderer)
        MPVSound.playing(at: clock.currentTime().seconds - 101, rate: 1)
        XCTAssertLessThan(difference(try play(sound, at: 101, on: renderer), turns), 1.5)
    }

    func testTheLastOfTwoQuickSeeksCounts() throws {
        let (sound, turns) = try conversation()
        MPVSound.voices = leveler(sound, pieces: [0..<sound.count])
        let renderer = AVSampleBufferAudioRenderer(), clock = AVSampleBufferRenderSynchronizer()
        clock.addRenderer(renderer)
        renderer.volume = 0
        clock.setRate(1, time: .zero)
        MPVSound.seeking(to: 300)
        MPVSound.seeking(to: 0)
        // Still the first seek's sound.
        _ = try play([Float](repeating: 0, count: Self.rate / 10), at: 1, on: renderer)
        MPVSound.playing(at: 300, rate: 1)
        XCTAssertLessThan(difference(try play(sound, at: 2, on: renderer), turns), 1.5)
    }

    /// As when the network stalls long after a load.
    func testAnotherBreakGoesOnWhereTheSoundWas() throws {
        let (sound, turns) = try conversation()
        MPVSound.voices = leveler(sound, pieces: [0..<sound.count])
        let renderer = AVSampleBufferAudioRenderer(), half = turns[5].lowerBound
        MPVSound.seeking(to: 0)
        let played = try play(Array(sound[..<half]), at: 0, on: renderer) + play(Array(sound[half...]), at: 1000, on: renderer)
        XCTAssertLessThan(difference(played, turns), 1.5)
    }

    // MARK: -

    private static func speech(_ text: String) throws -> [Float] {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        let say = Process()
        say.executableURL = URL(filePath: "/usr/bin/say")
        say.arguments = ["-o", url.path, "--data-format=LEF32@\(rate)", text]
        try say.run()
        say.waitUntilExit()
        let file = try AVAudioFile(forReading: url)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: buffer)
        let samples = UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength))
        let first = samples.firstIndex { abs($0) > 0.02 }!, last = samples.lastIndex { abs($0) > 0.02 }!, peak = samples.map(abs).max()!
        return samples[first...last].map { $0 / peak }
    }

    private func noise(count: Int) -> [Float] { (0..<count).map { _ in Float.random(in: -0.001...0.001) } }

    private func leveler(_ sound: [Float], pieces: [Range<Int>]) -> VoiceLeveler {
        let leveler = VoiceLeveler()
        for piece in pieces {
            sound[piece].withUnsafeBufferPointer {
                leveler.add($0, at: Double(piece.lowerBound) / Double(Self.rate), sampleRate: Double(Self.rate), channels: 1)
            }
        }
        return leveler
    }

    private func level(_ sound: [Float], _ part: Range<Int>) -> Double {
        10 * log10(Double(sound[part].reduce(0) { $0 + $1 * $1 }) / Double(part.count) + 1e-12)
    }

    /// Between the two people, in dB.
    private func difference(_ sound: [Float], _ turns: [Range<Int>]) -> Double {
        let levels = turns.map { level(sound, $0) }
        let sums = [0, 1].map { person in stride(from: person, to: levels.count, by: 2).reduce(0) { $0 + levels[$1] } }
        return (sums[0] - sums[1]) / Double(levels.count / 2)
    }

    private func play(_ sound: [Float], at time: Double, on renderer: AVSampleBufferAudioRenderer = .init()) throws -> [Float] {
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(Self.rate), channels: 1, interleaved: true)!
        var played: [Float] = []
        for start in stride(from: 0, to: sound.count, by: 4800) {
            let part = Array(sound[start..<min(sound.count, start + 4800)])
            let data = try CMBlockBuffer(length: part.count * 4, flags: .assureMemoryNow)
            try data.withUnsafeMutableBytes { _ = $0.bindMemory(to: Float.self).update(from: part) }
            let buffer = try CMSampleBuffer(
                dataBuffer: data, formatDescription: format.formatDescription, numSamples: part.count,
                presentationTimeStamp: CMTime(value: CMTimeValue(Int(time * Double(Self.rate)) + start), timescale: CMTimeScale(Self.rate)),
                packetDescriptions: [])
            renderer.enqueue(buffer)
            played += try data.dataBytes().withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        }
        return played
    }
}
#endif
