import AVFoundation
import MediaToolbox
import Synchronization
import TVPlayerKit

/// The gain of a player's sound, raised through a `PeakLimiter`. Set it from any thread, also while sound plays.
public final class SoundLevel: Sendable {
    private let factor = Atomic<Float>(1)

    public init() {}

    var gain: Float { factor.load(ordering: .relaxed) }

    public func set(decibels: Double) {
        factor.store(Float(pow(10, decibels / 20)), ordering: .relaxed)
    }

    /// Makes an item play at this level. Replaces its `audioMix`.
    @MainActor
    public func apply(to item: AVPlayerItem) {
        let context = Unmanaged.passRetained(LimiterTap(level: self))
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0, clientInfo: context.toOpaque(),
            init: { _, context, storage in storage.pointee = context },
            finalize: { Unmanaged<LimiterTap>.fromOpaque(MTAudioProcessingTapGetStorage($0)).release() },
            prepare: { LimiterTap.of($0).prepare($2.pointee, frames: $1) },
            unprepare: { LimiterTap.of($0).unprepare() },
            process: { tap, frames, _, buffers, framesOut, flags in
                guard MTAudioProcessingTapGetSourceAudio(tap, frames, buffers, flags, nil, framesOut) == noErr else { return }
                LimiterTap.of(tap).process(buffers, frames: framesOut.pointee, flags: flags.pointee)
            }
        )
        var tap: MTAudioProcessingTap?
        guard MTAudioProcessingTapCreate(nil, &callbacks, kMTAudioProcessingTapCreationFlag_PreEffects, &tap) == noErr else {
            return context.release()
        }
        let parameters = AVMutableAudioMixInputParameters()
        // The mix of all tracks. An HLS track of its own never reaches a tap.
        parameters.trackID = kCMPersistentTrackID_Invalid
        parameters.audioTapProcessor = tap
        let mix = AVMutableAudioMix()
        mix.inputParameters = [parameters]
        item.audioMix = mix
    }
}

private final class LimiterTap {
    private let level: SoundLevel
    private var limiter: PeakLimiter?
    /// The sound to change. After a seek, the system can hand out its own buffer again with what was left in it.
    private var copy = UnsafeMutableRawBufferPointer(start: nil, count: 0)

    init(level: SoundLevel) { self.level = level }

    deinit { copy.deallocate() }

    static func of(_ tap: MTAudioProcessingTap) -> LimiterTap {
        Unmanaged<LimiterTap>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
    }

    func prepare(_ format: AudioStreamBasicDescription, frames: CMItemCount) {
        unprepare()
        limiter = PeakLimiter(format)
        copy = .allocate(byteCount: frames * Int(format.mChannelsPerFrame) * MemoryLayout<Float>.size, alignment: 16)
    }

    func unprepare() {
        limiter = nil
        copy.deallocate()
        copy = UnsafeMutableRawBufferPointer(start: nil, count: 0)
    }

    func process(_ list: UnsafeMutablePointer<AudioBufferList>, frames: Int, flags: MTAudioProcessingTapFlags) {
        guard let limiter else { return }
        let buffers = UnsafeMutableAudioBufferListPointer(list)
        guard buffers.reduce(0, { $0 + Int($1.mDataByteSize) }) <= copy.count else { return }
        var used = 0
        for i in buffers.indices {
            let size = Int(buffers[i].mDataByteSize)
            guard let data = buffers[i].mData, size > 0 else { return }
            let own = copy.baseAddress! + used
            own.copyMemory(from: data, byteCount: size)
            buffers[i].mData = own
            used += size
        }
        if flags & kMTAudioProcessingTapFlag_StartOfStream != 0 { limiter.reset() }
        limiter.process(list, frames: frames, gain: level.gain)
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
