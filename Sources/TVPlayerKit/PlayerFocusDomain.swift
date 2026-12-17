/// Who owns remote input right now.
public enum PlayerFocusDomain: Equatable, Sendable {
    /// Nothing on screen is focusable (video, Skip pill, Up Next, loading): the host handles every press.
    case host
    /// The HUD, a panel, or the error card is up: the focus engine drives the SwiftUI controls.
    case overlay
}
