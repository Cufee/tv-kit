import Accelerate
import Foundation

/// Integrated loudness and true peak by ITU-R BS.1770-4, of a whole video or of excerpts from it.
public struct LoudnessMeter: Sendable {
    /// What a channel's sound counts for.
    public enum Channel: Sendable {
        case front
        /// The only channel, played by two speakers.
        case both
        /// Beside or behind the listener. With pairs at both places, only the one at the sides.
        case surround
        case lowFrequency

        var weight: Double {
            switch self {
            case .front: 1
            case .both: 2
            case .surround: 1.41
            case .lowFrequency: 0
            }
        }
    }

    private let weights: [Double]
    private let hop: Int
    private let shelf: Biquad
    private let highPass: Biquad
    private var state: [(Biquad.State, Biquad.State)]
    private var frames = 0
    private var energy = 0.0
    /// The last four tenths of a second, which make one block.
    private var hops: [Double] = []
    private var blocks: [Double] = []
    private var peak: Float = 0
    /// Each channel's last samples, which the next ones are interpolated with.
    private var tails: [[Float]]

    public init(sampleRate: Double, channels: [Channel]) {
        weights = channels.map(\.weight)
        hop = Int((sampleRate / 10).rounded())
        shelf = .shelf(sampleRate)
        highPass = .highPass(sampleRate)
        state = Array(repeating: (.init(), .init()), count: channels.count)
        tails = Array(repeating: [], count: channels.count)
    }

    /// Adds interleaved samples.
    public mutating func add(_ samples: UnsafeBufferPointer<Float>) {
        // A damaged file can decode to samples that would spoil the filters for good.
        let samples = samples.map { $0.isFinite ? $0 : 0 }
        findPeak(samples)
        var i = 0
        while i + weights.count <= samples.count {
            for channel in weights.indices where weights[channel] > 0 {
                let x = shelf.run(Double(samples[i + channel]), &state[channel].0)
                let y = highPass.run(x, &state[channel].1)
                energy += weights[channel] * y * y
            }
            i += weights.count
            frames += 1
            if frames == hop { endHop() }
        }
    }

    /// What follows doesn't continue what came before: no block may span both.
    public mutating func endExcerpt() {
        state = Array(repeating: (.init(), .init()), count: weights.count)
        tails = Array(repeating: [], count: weights.count)
        frames = 0
        energy = 0
        hops = []
    }

    /// In LUFS; nil when nothing was louder than BS.1770's silence gate.
    public var integrated: Double? {
        let audible = blocks.filter { $0 > Self.energy(-70) }
        guard !audible.isEmpty else { return nil }
        let gate = Self.mean(audible) / 10
        return Self.loudness(Self.mean(audible.filter { $0 > gate }))
    }

    /// The highest level between or at the samples of any channel, in dBTP; nil when all were zero.
    ///
    /// Excerpts miss the peak of the whole video: add a margin before you raise it by this.
    public var truePeak: Double? { peak > 0 ? 20 * log10(Double(peak)) : nil }

    private mutating func findPeak(_ samples: [Float]) {
        let frames = samples.count / weights.count
        for channel in weights.indices {
            let signal = tails[channel] + (0..<frames).map { samples[$0 * weights.count + channel] }
            peak = max(peak, vDSP.maximumMagnitude(signal))
            if signal.count >= Self.interpolators[0].count {
                for interpolator in Self.interpolators {
                    // vDSP leaves out the last position, hence the zero.
                    peak = max(peak, vDSP.maximumMagnitude(vDSP.convolve(signal + [0], withKernel: interpolator)))
                }
            }
            tails[channel] = signal.suffix(Self.interpolators[0].count - 1)
        }
    }

    /// BS.1770's two filters as b0, b1, b2, a1 and a2 each, for vDSP.
    package static func weighting(sampleRate: Double) -> [Double] {
        [Biquad.shelf(sampleRate), .highPass(sampleRate)].flatMap { [$0.b0, $0.b1, $0.b2, $0.a1, $0.a2] }
    }

    /// The standard's filter for four times the rate, one row per phase.
    private static let interpolators: [[Float]] = {
        let first: [Float] = [0.0017089843750, 0.0109863281250, -0.0196533203125, 0.0332031250000, -0.0594482421875, 0.1373291015625,
                              0.9721679687500, -0.1022949218750, 0.0476074218750, -0.0266113281250, 0.0148925781250, -0.0083007812500]
        let second: [Float] = [-0.0291748046875, 0.0292968750000, -0.0517578125000, 0.0891113281250, -0.1665039062500, 0.4650878906250,
                               0.7797851562500, -0.2003173828125, 0.1015625000000, -0.0582275390625, 0.0330810546875, -0.0189208984375]
        return [first, second, second.reversed(), first.reversed()]
    }()

    private mutating func endHop() {
        hops.append(energy / Double(hop))
        if hops.count > 4 { hops.removeFirst() }
        if hops.count == 4 { blocks.append(Self.mean(hops)) }
        frames = 0
        energy = 0
    }

    private static func mean(_ values: [Double]) -> Double { values.reduce(0, +) / Double(values.count) }
    private static func loudness(_ energy: Double) -> Double { -0.691 + 10 * log10(energy) }
    private static func energy(_ loudness: Double) -> Double { pow(10, (loudness + 0.691) / 10) }
}

/// The standard lists coefficients for 48 kHz only. These are its two filters at any rate.
private struct Biquad {
    var b0, b1, b2, a1, a2: Double

    struct State { var z1 = 0.0, z2 = 0.0 }

    func run(_ x: Double, _ s: inout State) -> Double {
        let y = b0 * x + s.z1
        s.z1 = b1 * x - a1 * y + s.z2
        s.z2 = b2 * x - a2 * y
        return y
    }

    static func shelf(_ rate: Double) -> Biquad {
        let k = tan(.pi * 1681.974450955533 / rate), q = 0.7071752369554196
        let high = pow(10, 3.999843853973347 / 20), band = pow(high, 0.4996667741545416)
        let a0 = 1 + k / q + k * k
        return Biquad(b0: (high + band * k / q + k * k) / a0, b1: 2 * (k * k - high) / a0, b2: (high - band * k / q + k * k) / a0,
                      a1: 2 * (k * k - 1) / a0, a2: (1 - k / q + k * k) / a0)
    }

    static func highPass(_ rate: Double) -> Biquad {
        let k = tan(.pi * 38.13547087602444 / rate), q = 0.5003270373238773
        let a0 = 1 + k / q + k * k
        return Biquad(b0: 1, b1: -2, b2: 1, a1: 2 * (k * k - 1) / a0, a2: (1 - k / q + k * k) / a0)
    }
}
