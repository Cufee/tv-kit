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
}

#if os(macOS)
/// Reaches the sound that mpv's `avfoundation` output enqueues.
private let limitEnqueuedSound: Void = {
    let selector = #selector(AVSampleBufferAudioRenderer.enqueue(_:))
    guard let method = class_getInstanceMethod(AVSampleBufferAudioRenderer.self, selector) else { return }
    typealias Enqueue = @convention(c) (AVSampleBufferAudioRenderer, Selector, CMSampleBuffer) -> Void
    let enqueue = unsafeBitCast(method_getImplementation(method), to: Enqueue.self)
    let replacement: @convention(block) (AVSampleBufferAudioRenderer, CMSampleBuffer) -> Void = { renderer, sound in
        LimitedRenderer.of(renderer).process(sound)
        enqueue(renderer, selector, sound)
    }
    method_setImplementation(method, imp_implementationWithBlock(replacement))
}()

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

    func process(_ sound: CMSampleBuffer) {
        guard let format = sound.formatDescription, let description = format.audioStreamBasicDescription,
              let data = sound.dataBuffer else { return }
        if format != self.format {
            self.format = format
            limiter = PeakLimiter(description)
        }
        // After a seek or a stop, mpv starts at another time.
        if !end.isValid || abs((sound.presentationTimeStamp - end).seconds) > 0.001 { limiter?.reset() }
        end = sound.presentationTimeStamp + CMTime(value: CMTimeValue(sound.numSamples), timescale: CMTimeScale(description.mSampleRate))
        try? data.withUnsafeMutableBytes { bytes in
            var buffers = AudioBufferList(mNumberBuffers: 1, mBuffers: .init(
                mNumberChannels: description.mChannelsPerFrame, mDataByteSize: UInt32(bytes.count), mData: bytes.baseAddress))
            limiter?.process(&buffers, frames: sound.numSamples, gain: MPVSound.level.gain)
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
