# TV Kit

SwiftUI components for tvOS 27 and macOS 26. **TVUIKit** provides focusable cards, shelves, grids and buttons. **TVPlayerKit** adds a full-screen player with remote controls, scrubbing, track selection and Up Next. You supply the media engine. Neither product has external dependencies.

| Browse a shelf | Pause on the timeline |
| --- | --- |
| ![Coral Ridge focused on the Daybreak shelf](Docs/shelves.jpg) | ![Coral Ridge paused with its playback controls visible](Docs/player.jpg) |

## Add the package

In Xcode, choose **File → Add Package Dependencies** and enter `https://github.com/Cufee/tv-kit.git`. Select **Exact Version** `0.3.25`. Link `TVUIKit` for browsing or `TVPlayerKit` for both. Importing `TVPlayerKit` also imports `TVUIKit`.

With Swift Package Manager, set `platforms: [.tvOS("27.0"), .macOS("26.0")]` in your manifest, keeping the platforms you support. Add this entry to your package’s `dependencies`:

```swift
.package(url: "https://github.com/Cufee/tv-kit.git", exact: "0.3.25")
```

Then add the product to your app target’s `dependencies`:

```swift
.product(name: "TVPlayerKit", package: "tv-kit")
```

For tvOS Match Content, add `-Wl,-needed_framework,AVKit` to the app target’s **Other Linker Flags**. This keeps the `UIWindow` display manager available at runtime.

## Try the example

[Horizons](Example/Sources/Horizons.swift) draws its own landscapes. Its [demo session](Example/Sources/DemoSession.swift) uses a clock instead of decoding video, so you can try the controls offline.

From the repository root, use [XcodeGen](https://github.com/yonaskolb/XcodeGen) and Xcode 27:

```sh
xcodegen generate --spec Example/project.yml
open Example/Horizons.xcodeproj
```

Run **Horizons** on a tvOS simulator. Select a card, pause, then press Right to preview a seek. Select plays from the preview. Back cancels it.

## Connect a player

Implement [PlayerEngine](Sources/TVPlayerKit/PlayerEngine.swift) for the video surface, tracks and transport. Expose it from an observable [PlayerSession](Sources/TVPlayerKit/PlayerSession.swift) with the current title and app actions. For a single video, set `hasEpisodes` and `canChangeSource` to `false`:

```swift
import SwiftUI
import TVPlayerKit

struct WatchView: View {
    let session: any PlayerSession

    var body: some View {
        PlayerScreen(session: session) { _, _ in
            EmptyView() // App-specific panels
        } overlay: { _ in
            EmptyView() // Optional captions above the video
        }
    }
}
```

On tvOS the player handles remote input. On macOS, supply `\.playerHost` to route keys to the player and `\.tvFocusBridge` to connect your focus system. Run `swift test` on macOS to test both products.

### Headphone removal on tvOS

Keep a [HeadphonePlayback](Sources/TVPlayerKit/HeadphonePlayback.swift) per engine. Start it with each load, call `cancelResume()` on explicit Play or Pause (even if already paused), and `stop()` when replacing or closing the player. Supply playback intent through loading and buffering. A zero AVPlayer rate alone cannot distinguish a viewer pause from a system pause. Keep the app's remote commands, but remove separate interruption and route transport handlers.

The kit requests an audio interruption at disconnect and pauses the engine on route loss. Automatic return requires the same active load and the original headphone outputs, with no speaker mixed in. An output override or leaving the app cancels the return. Ordinary interruptions still require a system recommendation to resume on the unchanged route.

Keep a separate `HeadphonePlayback` running `startPauseOnly(onPause:)` across automatic replacements. Call `recheckRoute()` after activating audio, before reading the pause flag for the new load. If the headphones changed, it calls your pause handler synchronously, even when the notification is still queued. It never activates audio or resumes playback. Call `stop()` when closing the player.

tvOS doesn't expose an in-ear sensor to media apps. It can send ordinary Play and Pause commands without identifying their source. If the headphones stay connected and send no command, interruption or route change, the app cannot detect removal. Bluetooth ports can also represent speakers, so the kit matches output identifiers rather than assuming any newly connected Bluetooth device is safe.

## License

[MIT](LICENSE)
