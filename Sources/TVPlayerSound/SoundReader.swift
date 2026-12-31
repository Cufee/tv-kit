import Accelerate
import AVFoundation
import SoundAnalysis
import TVPlayerKit

/// Turns the sound of one uninterrupted stretch into levels and kinds of sound.
struct SoundReader {
    private let sampleRate: Double
    private let channels: Int
    private let start: Double
    /// BS.1770's two filters, one pair for each channel.
    private var filters: [vDSP.Biquad<Double>]
    private let classifier: SoundClassifier?
    /// Weighted energies that don't fill a frame yet.
    private var rest: [Double] = []
    private var samplesRead = 0
    private var framesRead = 0

    init(start: Double, sampleRate: Double, channels: Int) {
        self.start = start
        self.sampleRate = sampleRate
        self.channels = channels
        filters = (0..<channels).compactMap { _ in
            vDSP.Biquad(coefficients: LoudnessMeter.weighting(sampleRate: sampleRate), channelCount: 1, sectionCount: 2, ofType: Double.self)
        }
        classifier = SoundClassifier(sampleRate: sampleRate)
    }

    func goesOn(at time: Double, sampleRate: Double, channels: Int) -> Bool {
        sampleRate == self.sampleRate && channels == self.channels
            && abs(start + Double(samplesRead) / sampleRate - time) < 0.05
    }

    /// The frames that are complete now. Nil when there is none.
    mutating func read(_ samples: UnsafeBufferPointer<Float>, into speech: inout SpeechTimeline) -> Range<Int>? {
        let count = samples.count / channels
        guard count > 0, filters.count == channels else { return nil }
        var energy = [Double](repeating: 0, count: count), mono = [Float](repeating: 0, count: count)
        for channel in 0..<channels {
            let signal = (0..<count).map { i -> Float in
                let sample = samples[i * channels + channel]
                // A damaged sample, whose energy would drown everything.
                return abs(sample) < 100 ? sample : 0
            }
            vDSP.add(mono, signal, result: &mono)
            let weighted = filters[channel].apply(input: vDSP.floatToDouble(signal))
            vDSP.add(energy, vDSP.square(weighted), result: &energy)
        }
        // One channel plays from two speakers.
        if channels == 1 { vDSP.multiply(2, energy, result: &energy) }
        samplesRead += count

        rest += energy
        let first = Int((start / SpeechTimeline.frame).rounded()) + framesRead
        var levels: [Float] = [], used = 0
        while true {
            // Not every rate has whole frames.
            let length = edge(framesRead + 1) - edge(framesRead)
            guard rest.count - used >= length else { break }
            levels.append(Float(vDSP.mean(rest[used..<used + length])))
            used += length
            framesRead += 1
        }
        rest.removeFirst(used)
        speech.set(levels, from: first)
        for (center, kinds) in classifier?.classify(mono) ?? [] {
            speech.set(kinds, at: start + center, isFirst: center < 0.75)
        }
        let known = max(0, first)..<max(0, first + levels.count)
        speech.holdKinds(in: known)
        return known.isEmpty ? nil : known
    }

    /// The first sample of a frame.
    private func edge(_ frame: Int) -> Int { Int((Double(frame) * sampleRate * SpeechTimeline.frame).rounded()) }
}

/// Apple's sound classifier, which is part of the system.
private final class SoundClassifier: NSObject, SNResultsObserving {
    private let analyzer: SNAudioStreamAnalyzer
    private let format: AVAudioFormat
    private var position: AVAudioFramePosition = 0
    private var results: [(center: Double, kinds: SoundKinds)] = []

    init?(sampleRate: Double) {
        guard let request = try? SNClassifySoundRequest(classifierIdentifier: .version1),
              let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1) else { return nil }
        self.format = format
        analyzer = SNAudioStreamAnalyzer(format: format)
        super.init()
        request.windowDuration = CMTime(value: 1, timescale: 1)
        request.overlapFactor = 0.5
        guard (try? analyzer.add(request, withObserver: self)) != nil else { return nil }
    }

    /// The kinds of sound around some moments, in seconds since the first sample.
    func classify(_ samples: [Float]) -> [(center: Double, kinds: SoundKinds)] {
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)) else { return [] }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
        results = []
        analyzer.analyze(buffer, atAudioFramePosition: position)
        position += AVAudioFramePosition(samples.count)
        return results
    }

    func request(_ request: any SNRequest, didProduce result: any SNResult) {
        guard let result = result as? SNClassificationResult else { return }
        func confidence(_ names: String...) -> Float {
            Float(names.compactMap { result.classification(forIdentifier: $0)?.confidence }.max() ?? 0)
        }
        results.append((result.timeRange.start.seconds + result.timeRange.duration.seconds / 2, SoundKinds(
            speech: confidence("speech"), music: confidence("music", "singing"), laughter: confidence("laughter", "chuckle_chortle"))))
    }
}
