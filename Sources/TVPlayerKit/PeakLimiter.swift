import AudioToolbox
import Foundation

/// Raises or lowers sound, and holds what it raises at `PlaybackLoudness.ceiling`.
///
/// It sees a peak coming, turns all channels down together just before it, and lets go within a few tenths of a
/// second. Sound that isn't raised is never limited: a gain of 1 passes every sample as it is, only `latency` late.
/// Samples that aren't numbers, as from a damaged file, become silence.
///
/// Call `process` and `reset` from one thread at a time. They don't allocate or lock, so an audio thread can.
public final class PeakLimiter: @unchecked Sendable {
    /// Frames that the output is late by.
    public let latency: Int

    private let firstBuffer = MemoryLayout<AudioBufferList>.offset(of: \.mBuffers)!

    private let channels: Int
    private let state: UnsafeMutablePointer<State>

    public init(sampleRate: Double, channels: Int) {
        let attack = max(1, Int((sampleRate * 0.005).rounded()))
        self.channels = channels
        latency = attack + Interpolation.reach - 1
        state = .allocate(capacity: 1)
        state.initialize(to: State(attack: attack, latency: latency, channels: channels, glide: Int(sampleRate / 2),
                                     release: 1 - exp(-1 / (sampleRate * 0.1))))
    }

    deinit {
        state.pointee.deallocate()
        state.deallocate()
    }

    /// Forgets the held sound, as after a seek. The next gain applies at once.
    @_noLocks
    public func reset() {
        state.pointee.clear()
    }

    /// Changes float samples in place, interleaved or not. Another number of channels passes as it is.
    ///
    /// - Parameters:
    ///   - gain: As a factor. A change is spread over half a second, so that no step is heard.
    ///   - isRaised: Whether the sound was raised before. Otherwise its peaks stay when the gain doesn't raise it.
    @_noLocks
    public func process(_ list: UnsafeMutablePointer<AudioBufferList>, frames: Int, gain: Float, isRaised: Bool = false) {
        var s = state.pointee
        var found = 0
        // The type for walking a list, UnsafeMutableAudioBufferListPointer, isn't known not to lock.
        let buffers = (UnsafeMutableRawPointer(list) + firstBuffer).assumingMemoryBound(to: AudioBuffer.self)
        for index in 0..<Int(list.pointee.mNumberBuffers) {
            let buffer = buffers[index]
            guard let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { return }
            let stride = Int(buffer.mNumberChannels)
            guard found + stride <= channels else { return }
            for channel in 0..<stride {
                s.samples[found] = data + channel
                s.strides[found] = stride
                found += 1
            }
        }
        guard found == channels else { return }
        s.aim(at: gain)
        for _ in 0..<frames { s.step(isRaised) }
        state.pointee = s
    }
}

/// Everything lives in memory of its own, so that the audio thread never touches the allocator or Swift's arrays.
private struct State {
    /// Full scale of `reduction`. Whole numbers add up exactly, so a window without a peak gives back exactly 1.
    static let one: Int64 = 1 << 30

    let attack: Int, latency: Int, channels: Int, glide: Int
    let release: Double
    let ceiling = Float(pow(10, PlaybackLoudness.ceiling / 20))

    let samples: UnsafeMutablePointer<UnsafeMutablePointer<Float>>
    let strides: UnsafeMutablePointer<Int>

    /// The raised sound on its way out, one frame after another.
    let held: UnsafeMutablePointer<Float>
    var heldAt = 0
    /// Each channel's newest samples, written twice so that a run of them is never split.
    let recent: UnsafeMutablePointer<Float>
    var recentAt = 0

    /// How many frames a level counts. Longer than half a wave of the deepest bass, which would be distorted if the
    /// gain recovered between its peaks.
    let hold: Int
    /// The lowest of the last `hold` levels: a queue of candidates, each lower than the ones before it.
    let lows: UnsafeMutablePointer<(level: Int64, frame: Int)>
    var lowsStart = 0, lowsCount = 0
    var frame = 0
    /// The last `attack` levels after release. Their mean ramps down to a peak in time for it.
    let levels: UnsafeMutablePointer<Int64>
    var levelsAt = 0
    var level = one
    var sum: Int64

    var gain: Float = 1, target: Float = 1, slope: Float = 0
    var slopeLeft = 0
    var isFresh = true

    init(attack: Int, latency: Int, channels: Int, glide: Int, release: Double) {
        self.attack = attack
        hold = attack * 4 + 1
        self.latency = latency
        self.channels = channels
        self.glide = glide
        self.release = release
        samples = .allocate(capacity: channels)
        strides = .allocate(capacity: channels)
        held = .allocate(capacity: latency * channels)
        recent = .allocate(capacity: 2 * Interpolation.taps * channels)
        lows = .allocate(capacity: hold)
        levels = .allocate(capacity: attack)
        sum = Int64(attack) * Self.one
        clear()
    }

    func deallocate() {
        samples.deallocate()
        strides.deallocate()
        held.deallocate()
        recent.deallocate()
        lows.deallocate()
        levels.deallocate()
    }

    mutating func clear() {
        held.update(repeating: 0, count: latency * channels)
        recent.update(repeating: 0, count: 2 * Interpolation.taps * channels)
        levels.update(repeating: Self.one, count: attack)
        lowsCount = 0
        level = Self.one
        sum = Int64(attack) * Self.one
        isFresh = true
    }

    mutating func aim(at gain: Float) {
        guard gain != target || isFresh else { return }
        target = gain
        if isFresh {
            self.gain = gain
            slopeLeft = 0
            isFresh = false
        } else {
            slope = (gain - self.gain) / Float(glide)
            slopeLeft = glide
        }
    }

    /// One frame in, and the one from `latency` frames ago out.
    mutating func step(_ isRaised: Bool) {
        if slopeLeft > 0 {
            slopeLeft -= 1
            gain = slopeLeft == 0 ? target : gain + slope
        }
        var peak: Float = 0
        for channel in 0..<channels {
            let raised = samples[channel].pointee * gain
            let sample = raised.isFinite ? raised : 0
            let old = held + heldAt * channels + channel
            let history = recent + channel * 2 * Interpolation.taps + recentAt
            history[0] = sample
            history[Interpolation.taps] = sample
            if gain > 1 || isRaised { peak = max(peak, Interpolation.peak(of: history + 1)) }
            samples[channel].pointee = old.pointee
            old.pointee = sample
        }
        heldAt = heldAt + 1 == latency ? 0 : heldAt + 1
        recentAt = recentAt + 1 == Interpolation.taps ? 0 : recentAt + 1

        follow(peak > ceiling ? Int64(ceiling / peak * Float(Self.one)) : Self.one)
        let isQuiet = sum == Int64(attack) * Self.one
        let factor = Float(Double(sum) / Double(Int64(attack) * Self.one))
        for channel in 0..<channels {
            if !isQuiet { samples[channel].pointee *= factor }
            samples[channel] += strides[channel]
        }
    }

    private mutating func follow(_ wanted: Int64) {
        if lowsCount > 0, lows[lowsStart].frame <= frame - hold {
            lowsStart = (lowsStart + 1) % hold
            lowsCount -= 1
        }
        while lowsCount > 0, lows[(lowsStart + lowsCount - 1) % hold].level >= wanted { lowsCount -= 1 }
        lows[(lowsStart + lowsCount) % hold] = (wanted, frame)
        lowsCount += 1
        frame += 1

        // The 1 takes the level all the way back.
        let released = level + Int64(Double(Self.one - level) * release) + 1
        level = min(lows[lowsStart].level, released)
        sum += level - levels[levelsAt]
        levels[levelsAt] = level
        levelsAt = levelsAt + 1 == attack ? 0 : levelsAt + 1
    }
}

/// Finds the peak between samples, with the filter of ITU-R BS.1770-4 for four times the rate.
private enum Interpolation {
    static let taps = 12
    /// How many samples after a peak it is found.
    static let reach = 6

    /// The highest level around the middle of `taps` samples.
    @inline(__always)
    static func peak(of samples: UnsafeMutablePointer<Float>) -> Float {
        // One lane for each of the four points in time.
        var points = SIMD4<Float>(0.0017089843750, -0.0291748046875, -0.0189208984375, -0.0083007812500) * samples[0]
        points += SIMD4(0.0109863281250, 0.0292968750000, 0.0330810546875, 0.0148925781250) * samples[1]
        points += SIMD4(-0.0196533203125, -0.0517578125000, -0.0582275390625, -0.0266113281250) * samples[2]
        points += SIMD4(0.0332031250000, 0.0891113281250, 0.1015625000000, 0.0476074218750) * samples[3]
        points += SIMD4(-0.0594482421875, -0.1665039062500, -0.2003173828125, -0.1022949218750) * samples[4]
        points += SIMD4(0.1373291015625, 0.4650878906250, 0.7797851562500, 0.9721679687500) * samples[5]
        points += SIMD4(0.9721679687500, 0.7797851562500, 0.4650878906250, 0.1373291015625) * samples[6]
        points += SIMD4(-0.1022949218750, -0.2003173828125, -0.1665039062500, -0.0594482421875) * samples[7]
        points += SIMD4(0.0476074218750, 0.1015625000000, 0.0891113281250, 0.0332031250000) * samples[8]
        points += SIMD4(-0.0266113281250, -0.0582275390625, -0.0517578125000, -0.0196533203125) * samples[9]
        points += SIMD4(0.0148925781250, 0.0330810546875, 0.0292968750000, 0.0109863281250) * samples[10]
        points += SIMD4(-0.0083007812500, -0.0189208984375, -0.0291748046875, 0.0017089843750) * samples[11]
        return max(max(points.max(), -points.min()), max(abs(samples[5]), abs(samples[6])))
    }
}
