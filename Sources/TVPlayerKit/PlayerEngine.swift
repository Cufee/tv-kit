import Foundation
#if canImport(UIKit)
import AVKit
import UIKit
/// The view an engine draws its video into.
public typealias PlayerSurfaceView = UIView
#else
import AppKit
public typealias PlayerSurfaceView = NSView
#endif

public enum PlaybackStatus: Equatable, Sendable {
    case idle
    case loading
    case playing
    case paused
    case buffering
    case ended
    case failed(String)
}

public struct MediaTrack: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let languageCode: String?
    public let isSelected: Bool
    public let isSubtitle: Bool
    /// A subtitle track that only translates foreign dialogue and signs ("Foreign Parts Only").
    public let isForced: Bool

    public init(id: String, title: String, languageCode: String?, isSelected: Bool, isSubtitle: Bool, isForced: Bool = false) {
        self.id = id
        self.title = title
        self.languageCode = languageCode
        self.isSelected = isSelected
        self.isSubtitle = isSubtitle
        self.isForced = isForced
    }
}

/// What the player UI needs from a video engine. Each app keeps its own engine (libmpv, AVPlayer) and
/// conforms it to this protocol; conforming classes are `@Observable`, so views read these directly.
@MainActor
public protocol PlayerEngine: AnyObject {
    var status: PlaybackStatus { get }
    var currentTime: Double { get }
    /// The length the timeline shows.
    var displayDuration: Double { get }
    var isPaused: Bool { get }
    var eofReached: Bool { get }
    /// True from a load until the first frame of that video is on screen. The loading screen lasts
    /// exactly this long, so it must not turn false on a position read before a frame is drawn.
    var isAwaitingFirstFrame: Bool { get }
    var audioTracks: [MediaTrack] { get }
    var subtitleTracks: [MediaTrack] { get }
    /// While `status` is `.buffering`: how full the buffer is toward resuming, 0–100, if known.
    var bufferingPercent: Int? { get }
    #if os(tvOS)
    /// Refresh rate and dynamic range of the loaded video, for tvOS "Match Content". Nil until known.
    var preferredDisplayCriteria: AVDisplayCriteria? { get }
    #endif

    /// A new view that renders this engine's video. Called once per player presentation.
    func makeVideoSurface() -> PlayerSurfaceView
    func play()
    func pause()
    func togglePlayPause()
    func seek(to seconds: Double)
    /// A seek made by skipping a marked intro or outro, not by the viewer.
    func seekForSkip(to seconds: Double)
    func seekRelative(by deltaSeconds: Double)
    func selectAudioTrack(id: String)
    func selectSubtitleTrack(id: String?)
    /// Lifts subtitles above the player's controls while they are on screen, as the system player does.
    func setSubtitlesRaised(_ raised: Bool)
    /// Draws the paused frame again with the subtitles where they are now.
    func redrawSubtitles()
}

public extension PlayerEngine {
    var bufferingPercent: Int? { nil }
    #if os(tvOS)
    var preferredDisplayCriteria: AVDisplayCriteria? { nil }
    #endif
    func seekForSkip(to seconds: Double) { seek(to: seconds) }
    func setSubtitlesRaised(_ raised: Bool) {}
    func redrawSubtitles() {}
}
