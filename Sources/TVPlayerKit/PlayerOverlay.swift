import SwiftUI
import TVUIKit

/// Everything drawn over the video, in one stack whose order is the order of importance.
struct PlayerOverlay<Panel: View, AppOverlay: View>: View {
    let model: PlayerUIModel
    let panel: (PlayerPanel, PlayerUIModel) -> Panel
    let appOverlay: (PlayerUIModel) -> AppOverlay

    private var session: any PlayerSession { model.session }

    var body: some View {
        ZStack {
            // The still stands in for the picture whenever there is none: before the first frame, behind
            // an error, or when Change Source is opened before the first frame.
            if model.showsLoadingScreen || ((model.mode == .error || model.activePanel == .sources) && !model.videoHasPlayed) {
                PlayerBackdrop(artwork: session.backdrop)
                    .transition(.opacity)
            }

            appOverlay(model)

            if model.showsHUD, let titles = session.playingTitles {
                PlayerHUD(model: model, titles: titles)
                    .transition(.opacity)
            }

            if model.mode == .skipPillVisible, let pill = skipPill {
                // Not focusable: Select is routed straight to "skip" while this is the only prompt on screen.
                PlayerPromptPill(title: pill.title, symbol: pill.symbol)
                    .modifier(BottomTrailing())
                    .transition(.opacity.combined(with: .move(edge: .trailing)))
            }

            if model.mode == .upNextVisible, let next = session.upNext {
                UpNextCard(model: model, upNext: next)
                    .modifier(BottomTrailing())
                    .transition(.opacity.combined(with: .move(edge: .trailing)))
            }

            if model.bufferingReveal.isVisible, model.mode != .loading, model.mode != .error, model.mode != .panelOpen {
                BufferingPill(status: model.bufferingStatus)
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }

            if model.showsStallChangeSourcePrompt {
                // Not focusable so Back still exits immediately during a stall; Select opens Change Source.
                PlayerPromptPill(title: session.changeSourceTitle, symbol: "arrow.triangle.2.circlepath")
                    .accessibilityIdentifier("player.changeSourcePrompt")
                    .modifier(BottomTrailing())
                    .transition(.opacity.combined(with: .move(edge: .trailing)))
            }

            if let stats = session.statsLine, model.mode != .loading {
                Text(stats)
                    .font(.system(size: 21, weight: .medium).monospaced())
                    .foregroundStyle(.white.opacity(0.9))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 10))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .padding(.top, 60)
                    .padding(.trailing, TVStyle.edge)
            }

            if model.showsLoadingScreen {
                LoadingContext(
                    titles: session.startingTitles,
                    status: model.loadingStatus,
                    showsStatus: model.loadingReveal.isVisible,
                    showsChangeSourceHint: model.showsLoadingChangeSourcePrompt
                )
                .transition(.opacity)
            }

            if model.mode == .loading {
                // UI tests wait on this to know when the first frame is up; it is there for the whole wait,
                // including the part where nothing is drawn yet.
                Color.clear
                    .frame(width: 1, height: 1)
                    .accessibilityElement()
                    .accessibilityIdentifier("player.loading")
                    .accessibilityLabel("Loading")
            }

            if model.mode == .error, let message = model.errorMessage {
                ErrorOverlay(model: model, message: message)
                    .transition(.opacity)
            }

            if let open = model.activePanel {
                PanelScrim()
                Group {
                    switch open {
                    case .options(let column):
                        OptionsPanel(model: model, initialColumn: column)
                    case .episodes, .sources, .custom:
                        panel(open, model)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            }

            // A chip never covers the error card: the card says what happened, and its buttons need the room.
            if let chip = model.chip, model.mode != .error {
                PlayerChip(chip: chip)
                    .transition(.opacity.combined(with: .scale(scale: 0.94)))
            }
        }
        // Lay everything out against the screen itself so margins match the rest of the app (80 pt).
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.22), value: model.mode)
        // The loading screen gives way to the first frame a little slower than controls come and go.
        .animation(.easeInOut(duration: 0.4), value: model.showsLoadingScreen)
        .animation(.easeInOut(duration: 0.3), value: model.loadingReveal.isVisible)
        .animation(.easeInOut(duration: 0.25), value: model.bufferingReveal.isVisible)
        .animation(.easeInOut(duration: 0.25), value: model.showsStallChangeSourcePrompt)
        .animation(.easeInOut(duration: 0.25), value: model.showsLoadingChangeSourcePrompt)
        .animation(.easeInOut(duration: 0.22), value: model.activePanel)
        .animation(.easeOut(duration: 0.15), value: model.chip)
    }
}

extension PlayerOverlay {
    /// The skip prompt, or after an automatic skip the pill that undoes it.
    var skipPill: (title: String, symbol: String)? {
        if let skip = model.activeSkipInterval { return (skip.title, skip.symbol) }
        if let undo = model.undoSkipTitle { return (undo, "backward.end.fill") }
        return nil
    }
}

private struct BottomTrailing: ViewModifier {
    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            .padding(.trailing, TVStyle.edge)
            .padding(.bottom, PlayerLayout.promptBottom)
    }
}

/// The dark gradient a panel rises over.
struct PanelScrim: View {
    var body: some View {
        LinearGradient(
            stops: [
                .init(color: .black.opacity(0.20), location: 0),
                .init(color: .black.opacity(0.35), location: 0.40),
                .init(color: .black.opacity(0.80), location: 0.64),
                .init(color: .black.opacity(0.90), location: 1),
            ],
            startPoint: .top,
            endPoint: .bottom
        )
        .ignoresSafeArea()
        .transition(.opacity)
    }
}

/// A white pill that looks like a focused button: a prompt answered with Select.
public struct PlayerPromptPill: View {
    let title: String
    let symbol: String

    public init(title: String, symbol: String) {
        self.title = title
        self.symbol = symbol
    }

    public var body: some View {
        Label(title, systemImage: symbol)
            .font(.system(size: 29, weight: .semibold))
            .foregroundStyle(.black)
            .padding(.horizontal, 34)
            .frame(height: 70)
            .background(Capsule().fill(.white))
            .shadow(color: .black.opacity(0.45), radius: 22, y: 12)
    }
}

/// "+10 s", "2×", "Speed 1.5×": a glass capsule in the middle of the screen.
struct PlayerChip: View {
    let chip: PlayerUIModel.Chip

    var body: some View {
        HStack(spacing: 14) {
            if let symbol = chip.symbol {
                Image(systemName: symbol)
            }
            Text(chip.text)
                .monospacedDigit()
        }
        .font(.system(size: 34, weight: .semibold))
        .foregroundStyle(.white)
        .padding(.horizontal, 34)
        .padding(.vertical, 18)
        .glassEffect(.regular, in: Capsule())
    }
}

/// The player's own positions on the 1920 × 1080 screen.
public enum PlayerLayout {
    /// The system player's track sits at y ≈ 905 on the 1080 pt screen; this inset puts ours there.
    public static let bottomInset: CGFloat = 120
    /// Where the prompt pills and the Up Next card sit above the bottom edge.
    public static let promptBottom: CGFloat = 72
}
