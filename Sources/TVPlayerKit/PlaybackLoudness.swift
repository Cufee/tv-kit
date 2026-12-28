/// One fixed gain per video, so that videos and apps play at a similar volume with their dynamics unchanged.
///
/// Give a video its gain once and keep it through stalls, retries and seeks.
public enum PlaybackLoudness {
    /// In LUFS. Louder, and more quiet videos would reach their peaks before the target.
    public static let target = -20.0
    /// The true peak a raised video may reach, in dBTP.
    public static let ceiling = -1.0

    /// The gain in dB for a video of this integrated loudness in LUFS.
    ///
    /// A video is raised only as far as its true peak allows, so one with high peaks stays a little quieter.
    /// - Parameter peak: In dBTP. Nil when unknown: the video isn't raised.
    public static func gain(for loudness: Double, peak: Double?) -> Double {
        // Silence has no loudness.
        guard loudness.isFinite else { return 0 }
        let gain = target - loudness
        guard gain > 0 else { return gain }
        guard let peak else { return 0 }
        return min(gain, max(0, ceiling - peak))
    }
}
