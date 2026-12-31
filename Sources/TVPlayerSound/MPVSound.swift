import AudioToolbox
import AVFoundation
import Synchronization
import TVPlayerKit

/// The level of what libmpv plays. The mpv we link has no limiter, so this one sits between mpv and the system.
///
/// Set mpv's options `audio-format` to `float`, or lossless sound plays as it is, and on the Mac `ao` to
/// `avfoundation`. Leave its `volume-gain` at 0. All players share the level.
public enum MPVSound {
    public static let level = SoundLevel()

    /// Call before mpv plays.
    public static func start() {
        #if os(macOS)
        limitEnqueuedSound
        #endif
    }

    #if os(macOS)
    private static let voiceStage = Mutex(VoiceStage())

    /// Plays the people in the video equally loud. Nil, the default, plays them as they are. mpv hands sound over up to
    /// 2 seconds early, so a change is heard that much later. Needs `playing(at:rate:)`.
    public static var voices: VoiceLeveler? {
        get { voiceStage.withLock { $0.leveler } }
        set { voiceStage.withLock { $0.leveler = newValue } }
    }

    /// Call before mpv loads, seeks or changes the audio track, with the time in the video where it will go on.
    /// Otherwise the first 2 seconds play with the gains of another moment.
    ///
    /// - Parameter rate: mpv's `speed`. Nil when it stays.
    public static func seeking(to time: Double, rate: Double? = nil) {
        voiceStage.withLock { $0.seeking(to: time, rate: rate) }
    }

    /// Call after each start and seek, and a few times a second while mpv plays.
    ///
    /// - Parameters:
    ///   - time: mpv's `audio-pts`, read just before.
    ///   - rate: mpv's `speed`.
    public static func playing(at time: Double, rate: Double) {
        voiceStage.withLock { $0.playing(at: time, rate: rate) }
    }

    fileprivate static func levelVoices(in samples: UnsafeMutableBufferPointer<Float>, channels: Int, sampleRate: Double,
                                        at time: CMTime, goesOn: Bool, on timebase: CMTimebase) -> Bool {
        voiceStage.withLock {
            $0.process(samples, channels: channels, sampleRate: sampleRate, at: time, goesOn: goesOn, on: timebase)
        }
    }
    #endif
}

#if os(macOS)
/// Reaches the sound that mpv's `avfoundation` output enqueues.
private let limitEnqueuedSound: Void = {
    let selector = #selector(AVSampleBufferAudioRenderer.enqueue(_:))
    guard let method = class_getInstanceMethod(AVSampleBufferAudioRenderer.self, selector) else { return }
    typealias Enqueue = @convention(c) (AVSampleBufferAudioRenderer, Selector, CMSampleBuffer) -> Void
    let enqueue = unsafeBitCast(method_getImplementation(method), to: Enqueue.self)
    let replacement: @convention(block) (AVSampleBufferAudioRenderer, CMSampleBuffer) -> Void = { renderer, sound in
        LimitedRenderer.of(renderer).process(sound, for: renderer)
        enqueue(renderer, selector, sound)
    }
    method_setImplementation(method, imp_implementationWithBlock(replacement))
}()

/// Follows a leveler's gains through the sound that mpv hands over.
struct VoiceStage {
    var leveler: VoiceLeveler?
    /// Where in the video the sound goes on after the next break. It stays until the player is there, or for 5 seconds
    /// of sound, because the break of an earlier seek can come first.
    private var announced: (time: Double, rate: Double?)?
    /// The first break since the announcement.
    private var brokeAt: CMTime?

    /// The next sound's time in the video.
    private var next: Double?
    private var end = CMTime.zero
    private var rate = 1.0
    private var timebase: CMTimebase?
    private var decibels: Float = 0

    mutating func seeking(to time: Double, rate: Double?) {
        guard time.isFinite else { return }
        announced = (time, rate.flatMap { $0 > 0 ? $0 : nil })
        brokeAt = nil
    }

    mutating func playing(at time: Double, rate: Double) {
        // While the clock stands still, so does the video, but its time may be on its way somewhere else.
        guard let timebase, timebase.rate != 0, time.isFinite, rate > 0 else { return }
        self.rate = rate
        if brokeAt != nil, let announced, abs(time - announced.time) < 1 { self.announced = nil }
        let place = time + (end - timebase.time).seconds * rate
        // mpv's own time is this uneven.
        if next.map({ abs($0 - place) > 0.03 }) ?? true { next = place }
    }

    /// Returns whether it can have raised the sound.
    mutating func process(_ samples: UnsafeMutableBufferPointer<Float>, channels: Int, sampleRate: Double,
                          at time: CMTime, goesOn: Bool, on timebase: CMTimebase) -> Bool {
        let frames = samples.count / channels
        if !goesOn {
            decibels = 0
            brokeAt = brokeAt ?? time
            next = announced?.time ?? next
            rate = announced?.rate ?? rate
        } else if let brokeAt, (time - brokeAt).seconds > 5 {
            announced = nil
        }
        self.timebase = timebase
        end = time + CMTime(seconds: Double(frames) / sampleRate, preferredTimescale: 1_000_000_000)
        defer { if let start = next { next = start + Double(frames) / sampleRate * rate } }
        guard leveler != nil || decibels != 0 else { return false }

        let step = max(1, Int(sampleRate * SpeechTimeline.frame))
        if !goesOn { decibels = gain(at: 0, sampleRate) }
        var from = pow(10, decibels / 20)
        for start in stride(from: 0, to: frames, by: step) {
            let count = min(step, frames - start), wanted = gain(at: start + count, sampleRate)
            decibels = min(max(wanted, decibels - Self.fastest), decibels + Self.fastest)
            let to = pow(10, decibels / 20)
            for frame in 0..<count {
                let factor = from + (to - from) * Float(frame) / Float(count)
                for channel in 0..<channels { samples[(start + frame) * channels + channel] *= factor }
            }
            from = to
        }
        return true
    }

    /// dB for each step of 10 ms. It spreads a jump, as when the leveler changes.
    private static let fastest: Float = 3

    private func gain(at frame: Int, _ sampleRate: Double) -> Float {
        guard let leveler else { return 0 }
        // Where nothing was read, the last gain stays.
        guard let next, let gain = leveler.gain(at: next + Double(frame) / sampleRate * rate) else { return decibels }
        return gain
    }
}

/// Lives as long as its renderer. mpv enqueues on one queue per renderer.
private final class LimitedRenderer {
    private nonisolated(unsafe) static var key = 0

    static func of(_ renderer: AVSampleBufferAudioRenderer) -> LimitedRenderer {
        if let known = objc_getAssociatedObject(renderer, &key) as? LimitedRenderer { return known }
        let new = LimitedRenderer()
        objc_setAssociatedObject(renderer, &key, new, .OBJC_ASSOCIATION_RETAIN)
        return new
    }

    private var format: CMFormatDescription?
    private var limiter: PeakLimiter?
    private var end = CMTime.invalid

    func process(_ sound: CMSampleBuffer, for renderer: AVSampleBufferAudioRenderer) {
        guard let format = sound.formatDescription, let description = format.audioStreamBasicDescription,
              let data = sound.dataBuffer else { return }
        if format != self.format {
            self.format = format
            limiter = PeakLimiter(description)
        }
        // After a seek or a stop, mpv starts at another time.
        let start = sound.presentationTimeStamp, goesOn = end.isValid && abs((start - end).seconds) <= 0.001
        if !goesOn { limiter?.reset() }
        end = start + CMTime(value: CMTimeValue(sound.numSamples), timescale: CMTimeScale(description.mSampleRate))
        guard let limiter else { return }
        try? data.withUnsafeMutableBytes { bytes in
            let changesVoices = MPVSound.levelVoices(
                in: bytes.bindMemory(to: Float.self), channels: Int(description.mChannelsPerFrame),
                sampleRate: description.mSampleRate, at: start, goesOn: goesOn, on: renderer.timebase)
            var buffers = AudioBufferList(mNumberBuffers: 1, mBuffers: .init(
                mNumberChannels: description.mChannelsPerFrame, mDataByteSize: UInt32(bytes.count), mData: bytes.baseAddress))
            limiter.process(&buffers, frames: sound.numSamples, gain: MPVSound.level.gain, isRaised: changesVoices)
        }
    }
}
#else
/// The render callback that mpv's `audiounit` output gave an audio unit, and the limiter for what it renders.
private final class LimitedCallback: @unchecked Sendable {
    private let render: AURenderCallback
    private let context: UnsafeMutableRawPointer
    private let limiter: PeakLimiter
    private let level = MPVSound.level
    private var end: Float64 = -1

    init?(_ callback: AURenderCallbackStruct, format: AudioStreamBasicDescription) {
        guard let render = callback.inputProc, let context = callback.inputProcRefCon,
              let limiter = PeakLimiter(format) else { return nil }
        self.render = render
        self.context = context
        self.limiter = limiter
    }

    var limited: AURenderCallbackStruct {
        AURenderCallbackStruct(inputProc: { this, flags, time, bus, frames, buffers in
            Unmanaged<LimitedCallback>.fromOpaque(this).takeUnretainedValue()
                .process(flags, time, bus, frames, buffers)
        }, inputProcRefCon: Unmanaged.passUnretained(self).toOpaque())
    }

    private func process(_ flags: UnsafeMutablePointer<AudioUnitRenderActionFlags>, _ time: UnsafePointer<AudioTimeStamp>,
                         _ bus: UInt32, _ frames: UInt32, _ buffers: UnsafeMutablePointer<AudioBufferList>?) -> OSStatus {
        let status = render(context, flags, time, bus, frames, buffers)
        guard status == noErr, let buffers else { return status }
        if time.pointee.mSampleTime != end { limiter.reset() }
        end = time.pointee.mSampleTime + Float64(frames)
        limiter.process(buffers, frames: Int(frames), gain: level.gain)
        return noErr
    }
}

/// By the address of their audio unit.
private let limitedCallbacks = Mutex<[Int: LimitedCallback]>([:])

/// Apple's functions under the names of the ones below.
private enum System {
    typealias SetProperty = @convention(c) (AudioUnit, AudioUnitPropertyID, AudioUnitScope, AudioUnitElement, UnsafeRawPointer?, UInt32) -> OSStatus
    typealias Dispose = @convention(c) (AudioComponentInstance) -> OSStatus
    static let setProperty = unsafeBitCast(next("AudioUnitSetProperty"), to: SetProperty.self)
    static let dispose = unsafeBitCast(next("AudioComponentInstanceDispose"), to: Dispose.self)

    private static func next(_ name: String) -> UnsafeMutableRawPointer {
        let RTLD_NEXT = UnsafeMutableRawPointer(bitPattern: -1)
        return dlsym(RTLD_NEXT, name)!
    }
}

/// libmpv is linked into the app, so it calls this one.
@_cdecl("AudioUnitSetProperty")
func setAudioUnitProperty(_ unit: AudioUnit, _ property: AudioUnitPropertyID, _ scope: AudioUnitScope, _ element: AudioUnitElement,
                          _ data: UnsafeRawPointer?, _ size: UInt32) -> OSStatus {
    var format = AudioStreamBasicDescription()
    var formatSize = UInt32(MemoryLayout.size(ofValue: format))
    guard property == kAudioUnitProperty_SetRenderCallback, let data,
          AudioUnitGetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, element, &format, &formatSize) == noErr,
          let limited = LimitedCallback(data.load(as: AURenderCallbackStruct.self), format: format) else {
        return System.setProperty(unit, property, scope, element, data, size)
    }
    // The unit may render with the last one until it has this one.
    let last = limitedCallbacks.withLock { $0.updateValue(limited, forKey: Int(bitPattern: unit)) }
    var callback = limited.limited
    return withExtendedLifetime(last) { System.setProperty(unit, property, scope, element, &callback, size) }
}

@_cdecl("AudioComponentInstanceDispose")
func disposeAudioComponentInstance(_ unit: AudioComponentInstance) -> OSStatus {
    // Until this returns, the unit may still render. Afterwards, a new unit may get the same address.
    let limited = limitedCallbacks.withLock { $0.removeValue(forKey: Int(bitPattern: unit)) }
    return withExtendedLifetime(limited) { System.dispose(unit) }
}
#endif

extension PeakLimiter {
    /// Nil for sound that isn't float samples.
    convenience init?(_ format: AudioStreamBasicDescription) {
        guard format.mFormatID == kAudioFormatLinearPCM, format.mFormatFlags & kAudioFormatFlagIsFloat != 0,
              format.mBitsPerChannel == 32 else { return nil }
        self.init(sampleRate: format.mSampleRate, channels: Int(format.mChannelsPerFrame))
    }
}
