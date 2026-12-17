import Foundation
import Observation

/// The one line of status the player shows while the viewer waits: what is happening, and any figures
/// the app or the engine reported about it, such as "Buffering" and "42%".
public struct PlaybackWaitStatus: Equatable, Sendable {
    public let title: String
    public let detail: String?
    /// More lines the loading screen shows under the status, smaller, such as a remuxer's progress.
    public let notes: [String]

    public init(title: String, detail: String?, notes: [String] = []) {
        self.title = title
        self.detail = detail
        self.notes = notes
    }
}

/// Shows something only once a wait has outlasted `delay`, so a quick start or a brief stall never
/// flashes an indicator. Once shown it stays for at least `minimumVisible`, so it cannot blink either.
@MainActor
@Observable
public final class DelayedReveal {
    public private(set) var isVisible = false

    private let delay: Double
    private let minimumVisible: Double
    private var isWaiting = false
    private var shownAt: Date?
    private var task: Task<Void, Never>?

    public init(delay: Double, minimumVisible: Double = 0) {
        self.delay = delay
        self.minimumVisible = minimumVisible
    }

    public func update(waiting: Bool) {
        guard waiting != isWaiting else { return }
        isWaiting = waiting
        task?.cancel()
        if waiting {
            guard !isVisible else { return }
            task = Task { @MainActor [weak self, delay] in
                try? await Task.sleep(for: .seconds(delay))
                guard let self, !Task.isCancelled, self.isWaiting else { return }
                self.isVisible = true
                self.shownAt = Date()
            }
        } else if isVisible {
            let remaining = minimumVisible - Date().timeIntervalSince(shownAt ?? .distantPast)
            guard remaining > 0 else {
                isVisible = false
                return
            }
            task = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(remaining))
                guard let self, !Task.isCancelled, !self.isWaiting else { return }
                self.isVisible = false
            }
        }
    }

    public func reset() {
        task?.cancel()
        task = nil
        isWaiting = false
        isVisible = false
        shownAt = nil
    }
}
