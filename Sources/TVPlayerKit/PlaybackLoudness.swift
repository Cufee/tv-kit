import Foundation

/// One fixed gain per video, so that videos and apps play at a similar volume with their dynamics kept.
///
/// Give a video its gain once and keep it through stalls, retries and seeks. Apply a raise with `PeakLimiter`:
/// most quiet videos have a few short peaks that would clip.
public enum PlaybackLoudness {
    /// In LUFS.
    public static let target = -20.0
    /// The true peak a raised video may reach, in dBTP.
    public static let ceiling = -1.0
    /// Quieter than any film we measured needs. Beyond this, a video is mostly near silence or noise.
    static let highestGain = 15.0

    /// The gain in dB for a video of this integrated loudness in LUFS.
    public static func gain(for loudness: Double) -> Double {
        // Silence has no loudness.
        loudness.isFinite ? min(target - loudness, highestGain) : 0
    }

    /// The gain in dB where no `PeakLimiter` can be used: a video is raised only as far as its true peak allows.
    /// - Parameter peak: In dBTP. Nil when unknown: the video isn't raised.
    public static func gain(for loudness: Double, peak: Double?) -> Double {
        min(gain(for: loudness), peak.map { max(0, ceiling - $0) } ?? 0)
    }
}
