import AVFoundation
import Synchronization
import TVPlayerKit

/// The gain of mpv's sound, raised through a `PeakLimiter`. Set it from any thread, also while sound plays.
public final class SoundLevel: Sendable {
    private let factor = Atomic<Float>(1)

    var gain: Float { factor.load(ordering: .relaxed) }

    public func set(decibels: Double) {
        factor.store(Float(pow(10, decibels / 20)), ordering: .relaxed)
    }
}

extension PeakLimiter {
    /// Nil for sound that isn't float samples.
    convenience init?(_ format: AudioStreamBasicDescription) {
        guard format.mFormatID == kAudioFormatLinearPCM, format.mFormatFlags & kAudioFormatFlagIsFloat != 0,
              format.mBitsPerChannel == 32 else { return nil }
        self.init(sampleRate: format.mSampleRate, channels: Int(format.mChannelsPerFrame))
    }
}
