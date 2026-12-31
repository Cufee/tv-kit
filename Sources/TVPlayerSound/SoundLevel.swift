import Foundation
import Synchronization

/// The gain of mpv's sound, raised through a `PeakLimiter`. Set it from any thread, also while sound plays.
public final class SoundLevel: Sendable {
    private let factor = Atomic<Float>(1)

    var gain: Float { factor.load(ordering: .relaxed) }

    public func set(decibels: Double) {
        factor.store(Float(pow(10, decibels / 20)), ordering: .relaxed)
    }
}
