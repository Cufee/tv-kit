/// One fixed gain per video, so that videos and apps play at the same loudness without compression.
///
/// Give a video its gain once and keep it through stalls, retries, seeks and output changes.
public enum PlaybackLoudness {
    /// EBU R128's programme loudness, in LUFS.
    public static let target = -23.0

    /// The gain in dB for a video of this integrated loudness in LUFS. It only turns down: without the
    /// true peak of the whole file, a boost could clip.
    public static func gain(for loudness: Double) -> Double {
        min(0, target - loudness)
    }
}
