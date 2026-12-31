import Foundation
import Synchronization

/// Works out how to play the people in a video equally loud, from sound read ahead of playback.
///
/// Give it a track's decoded sound with `add`, in pieces of any length and order, and set it as `MPVSound.voices`.
/// It keeps one gain for as long as somebody speaks at about the same level, and changes it in the gap before the
/// next person's first word. Music, laughter and long pauses aren't raised.
///
/// Read well ahead of the viewer: where nothing was read yet, the last gain stays.
public final class VoiceLeveler: @unchecked Sendable {
    private let loudness: Double?
    /// Guards the four below.
    private let lock = NSLock()
    private var speech = SpeechTimeline()
    private var reader: SoundReader?
    /// Read, but not in the curve yet.
    private var fresh: Range<Int>?
    private var target: Double?
    private let curve = Mutex(GainCurve())

    /// - Parameter loudness: The whole track's, in LUFS: the level the voices meet at. Without it, that of what was
    ///   read so far.
    public init(loudness: Double? = nil) {
        self.loudness = loudness.flatMap { $0.isFinite ? $0 : nil }
    }

    /// Reads a piece of the track. Call it from a background thread.
    ///
    /// - Parameters:
    ///   - samples: Interleaved.
    ///   - time: The first sample's, in seconds as the player counts them.
    public func add(_ samples: UnsafeBufferPointer<Float>, at time: Double, sampleRate: Double, channels: Int) {
        guard channels > 0, sampleRate >= 8000, time.isFinite else { return }
        lock.withLock {
            if reader?.goesOn(at: time, sampleRate: sampleRate, channels: channels) != true {
                update()
                reader = SoundReader(start: time, sampleRate: sampleRate, channels: channels)
            }
            guard let read = reader?.read(samples, into: &speech) else { return }
            fresh = (fresh?.lowerBound ?? read.lowerBound)..<read.upperBound
            if fresh!.count >= SpeechTimeline.second { update() }
        }
    }

    private func update() {
        guard let fresh, let wanted = loudness ?? speech.loudness() else { return }
        self.fresh = nil
        var ranges = [fresh]
        if target.map({ abs($0 - wanted) >= 0.5 }) ?? true {
            // The rest of the curve leads to another level.
            target = wanted
            ranges = speech.minutes()
        }
        for range in ranges {
            let piece = speech.gains(around: range, target: target!)
            curve.withLock { $0.replace(with: piece) }
        }
    }

    /// The gain in dB at a time in the video. Nil where nothing was read yet.
    func gain(at time: Double) -> Float? {
        curve.withLock { $0.gain(at: time) }
    }
}

/// Gains in dB, one for each frame of the video.
struct GainCurve {
    struct Piece {
        let start: Int
        var gains: [Float]
        /// Whether the curve goes on before and after.
        let continues: (before: Bool, after: Bool)
    }

    private var gains: [Float] = []

    mutating func replace(with piece: Piece) {
        let end = piece.start + piece.gains.count
        if gains.count < end { gains += Array(repeating: .nan, count: end - gains.count) }
        let fade = min(SpeechTimeline.second, piece.gains.count / 2)
        for (i, gain) in piece.gains.enumerated() {
            let old = gains[piece.start + i]
            var share: Float = 1
            if piece.continues.before, i < fade { share = Float(i) / Float(fade) }
            if piece.continues.after, piece.gains.count - i <= fade { share = Float(piece.gains.count - i) / Float(fade) }
            gains[piece.start + i] = old.isNaN ? gain : old + (gain - old) * share
        }
    }

    func gain(at time: Double) -> Float? {
        let place = time / SpeechTimeline.frame
        guard place > -100, place < Double(gains.count) else { return nil }
        let i = max(0, Int(place)), gain = gains[i]
        guard !gain.isNaN else { return nil }
        let next = i + 1 < gains.count && !gains[i + 1].isNaN ? gains[i + 1] : gain
        return gain + (next - gain) * Float(max(0, place - Double(i)))
    }
}
