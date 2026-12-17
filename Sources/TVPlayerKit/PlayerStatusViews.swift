import SwiftUI
import TVUIKit

// MARK: - Loading, buffering & errors

/// The still of the video being started, dimmed. It fills the screen while there is no picture, so the
/// viewer is looking at what they chose rather than at black.
struct PlayerBackdrop: View {
    let artwork: TVArtwork?

    var body: some View {
        ZStack {
            Color.black

            if let artwork, artwork.url != nil {
                TVArtworkView(TVArtworkRequest(artwork: artwork, maxPixelSize: 1920, placeholderSymbol: nil))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
                    // Stills are small and banners are cropped hard to fill a TV; softened, they read as a
                    // backdrop and can't be mistaken for a frozen picture.
                    .blur(radius: artwork.isStill ? 5 : 36)
                    .opacity(0.5)
                    .id(artwork.url)
                    .transition(.opacity)
            }

            LinearGradient(
                stops: [
                    .init(color: .black.opacity(0.30), location: 0),
                    .init(color: .clear, location: 0.30),
                    .init(color: .black.opacity(0.30), location: 0.58),
                    .init(color: .black.opacity(0.88), location: 1),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.35), value: artwork?.url)
    }
}

/// Titles where the player's controls will show them, with one line of what is happening. The line and
/// the Back hint appear only once the wait is long enough to need explaining.
struct LoadingContext: View {
    let titles: PlayerTitles
    let status: PlaybackWaitStatus
    let showsStatus: Bool
    var showsChangeSourceHint: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            PlayerTitleLines(titles: titles)

            HStack(spacing: 16) {
                ProgressView()
                    .tint(.white)
                    .scaleEffect(0.8)
                    .frame(width: 34, height: 34)

                // Fixed size: a longer line replaces a shorter one whole, never clipped part-way.
                Text(status.title)
                    .foregroundStyle(.white.opacity(0.92))
                    .contentTransition(.opacity)
                    .fixedSize()
                if let detail = status.detail {
                    Text(detail)
                        .foregroundStyle(.white.opacity(0.6))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .fixedSize()
                }

                Spacer(minLength: 40)

                if showsChangeSourceHint {
                    Text("Select to change source  ·  Back to cancel")
                        .foregroundStyle(.white.opacity(0.72))
                        .accessibilityIdentifier("player.changeSourcePrompt")
                } else {
                    Text("Back to cancel")
                        .foregroundStyle(.white.opacity(0.5))
                }
            }
            .font(.system(size: 25, weight: .medium))
            .lineLimit(1)
            // Same height as the timeline, so the titles sit where the controls will show them.
            .frame(height: 68, alignment: .top)
            .opacity(showsStatus ? 1 : 0)
            .animation(.easeInOut(duration: 0.25), value: status)
            .accessibilityHidden(!showsStatus)

            if showsStatus, !status.notes.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(status.notes.enumerated()), id: \.offset) { _, note in
                        Text(note)
                    }
                }
                .font(.system(size: 23, weight: .medium))
                .foregroundStyle(.white.opacity(0.55))
                .lineLimit(1)
                .padding(.top, -12)
                .transition(.opacity)
            }
        }
        .padding(.horizontal, TVStyle.edge)
        .padding(.bottom, PlayerLayout.bottomInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
    }
}

/// A stall after playback began. Small and in the middle, where a frozen picture is being looked at.
struct BufferingPill: View {
    let status: PlaybackWaitStatus

    var body: some View {
        HStack(spacing: 16) {
            ProgressView()
                .tint(.white)
                .scaleEffect(0.8)
                .frame(width: 34, height: 34)
            Text(status.title)
                .foregroundStyle(.white)
                .fixedSize()
            if let detail = status.detail {
                Text(detail)
                    .foregroundStyle(.white.opacity(0.66))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .fixedSize()
            }
        }
        .font(.system(size: 27, weight: .semibold))
        .lineLimit(1)
        .padding(.leading, 24)
        .padding(.trailing, 32)
        .frame(height: 70)
        .glassEffect(.regular, in: Capsule())
        .animation(.easeInOut(duration: 0.25), value: status)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("player.buffering")
    }
}

struct ErrorOverlay: View {
    let model: PlayerUIModel
    let message: String
    @FocusState private var focus: Target?

    private enum Target { case retry, changeSource, close }

    private var session: any PlayerSession { model.session }

    var body: some View {
        ZStack {
            Color.black.opacity(0.6).ignoresSafeArea()

            VStack(spacing: 16) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 52, weight: .regular))
                    .foregroundStyle(.white.opacity(0.8))
                    .padding(.bottom, 4)
                Text(session.errorTitle)
                    .font(.system(size: 40, weight: .semibold))
                    .foregroundStyle(.white)
                if let context = session.errorContext {
                    Text(context)
                        .font(.system(size: 25, weight: .medium))
                        .foregroundStyle(.white.opacity(0.6))
                        .lineLimit(1)
                        .frame(maxWidth: 780)
                        .padding(.top, -6)
                        .padding(.bottom, 6)
                }
                Text(message)
                    .font(.system(size: 27))
                    .foregroundStyle(.white.opacity(0.72))
                    .multilineTextAlignment(.center)
                    .lineSpacing(4)
                    .frame(maxWidth: 780)
                if let detail = session.errorDetail {
                    Text(detail)
                        .font(.system(size: 23))
                        .foregroundStyle(.white.opacity(0.45))
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .frame(maxWidth: 780)
                }

                HStack(spacing: 30) {
                    Button("Try Again") {
                        session.retry()
                    }
                    .tvButtonStyle(TVPillButtonStyle(isPrimary: true))
                    .tvFocused($focus, equals: .retry)

                    if session.canChangeSource {
                        Button(session.changeSourceTitle) {
                            model.requestChangeSource(from: .error)
                        }
                        .tvButtonStyle(TVPillButtonStyle())
                        .tvFocused($focus, equals: .changeSource)
                        .accessibilityIdentifier("player.error.changeSource")
                    }

                    Button("Close") {
                        session.closePlayer()
                    }
                    .tvButtonStyle(TVPillButtonStyle())
                    .tvFocused($focus, equals: .close)
                }
                .padding(.top, 22)
            }
            .padding(56)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 36, style: .continuous))
        }
        .defaultFocus($focus, .retry, priority: .userInitiated)
        .onAppear { focus = .retry }
    }
}

// MARK: - Up Next

struct UpNextCard: View {
    let model: PlayerUIModel
    let upNext: PlayerUpNext

    var body: some View {
        HStack(spacing: 26) {
            TVArtworkView(TVArtworkRequest(artwork: upNext.artwork, maxPixelSize: 640, placeholderSymbol: "play.rectangle"))
                .frame(width: 272, height: 153)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

            VStack(alignment: .leading, spacing: 0) {
                Text(model.isAskingStillWatching ? "STILL WATCHING?" : "UP NEXT")
                    .font(.system(size: 23, weight: .bold))
                    .tracking(2)
                    .foregroundStyle(.white.opacity(0.66))
                    .padding(.bottom, 6)

                Text(upNext.title)
                    .font(.system(size: 29, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .frame(width: 400, alignment: .leading)
                    .padding(.bottom, 16)

                HStack(spacing: 18) {
                    #if os(macOS)
                    // A pointer clicks the card's actions; on tvOS the remote's Select and Back do.
                    Button(action: model.playNextNow) { playPill }
                        .buttonStyle(.plain)
                    Button("Cancel", action: model.dismissUpNext)
                        .buttonStyle(.plain)
                        .font(.system(size: 23, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 22)
                        .frame(height: 58)
                        .glassEffect(.regular.interactive(), in: Capsule())
                    #else
                    playPill

                    Text(model.stillWatchingAsked ? "Back to stop" : upNext.backHint)
                        .font(.system(size: 23, weight: .medium))
                        .foregroundStyle(.white.opacity(0.6))
                    #endif
                }
            }
        }
        .padding(22)
        .padding(.trailing, 8)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 30, style: .continuous))
    }

    private var playPill: some View {
        Label(playLabel, systemImage: "play.fill")
            .font(.system(size: 27, weight: .semibold).monospacedDigit())
            .foregroundStyle(.black)
            .padding(.horizontal, 26)
            .frame(height: 58)
            .background(Capsule().fill(.white))
            .contentShape(Capsule())
    }

    private var playLabel: String {
        if !model.stillWatchingAsked, let seconds = model.countdownSeconds { return "Play in \(seconds)" }
        return "Play Next"
    }
}
