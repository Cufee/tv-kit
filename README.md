# TV Kit

SwiftUI components for tvOS 27 and macOS 26. **TVUIKit** provides focusable cards, shelves, grids and buttons. **TVPlayerKit** adds a full-screen player with remote controls, scrubbing, track selection and Up Next. You supply the media engine. No product has external dependencies.

| Browse a shelf | Pause on the timeline |
| --- | --- |
| ![Coral Ridge focused on the Daybreak shelf](Docs/shelves.jpg) | ![Coral Ridge paused with its playback controls visible](Docs/player.jpg) |

## Add the package

In Xcode, choose **File → Add Package Dependencies** and enter `https://github.com/Cufee/tv-kit.git`. Select **Exact Version** `0.5.0`. Link `TVUIKit` for browsing or `TVPlayerKit` for both. Importing `TVPlayerKit` also imports `TVUIKit`.

With Swift Package Manager, set `platforms: [.tvOS("27.0"), .macOS("26.0")]` in your manifest, keeping the platforms you support. Add this entry to your package’s `dependencies`:

```swift
.package(url: "https://github.com/Cufee/tv-kit.git", exact: "0.5.0")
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

The player handles remote input on tvOS, and on a Mac inside `TVAppWindow`. Run `swift test` on macOS to test the products.

### Play every video at a similar volume

[PlaybackLoudness](Sources/TVPlayerKit/PlaybackLoudness.swift) turns a video's loudness in LUFS into one fixed gain in dB towards −20 LUFS. Set it once per video and keep it through stalls, retries and seeks.

Most quiet videos have a few short peaks that would clip when raised. Link `TVPlayerSound` to apply the gain and turn only those peaks down, to −1 dBTP:

```swift
import TVPlayerSound

let level = SoundLevel()
level.apply(to: playerItem)                                             // AVPlayer
level.set(decibels: PlaybackLoudness.gain(for: loudness))

MPVSound.start()                                                        // libmpv, before it plays
MPVSound.level.set(decibels: PlaybackLoudness.gain(for: loudness))
```

For libmpv, set `audio-format` to `float`, and on the Mac `ao` to `avfoundation`. On tvOS the product replaces `AudioUnitSetProperty` and `AudioComponentInstanceDispose` for the whole app, to reach a statically linked libmpv.

For another engine, pass its float samples through a [PeakLimiter](Sources/TVPlayerKit/PeakLimiter.swift) on the audio thread. Its output is late by `latency` frames, about 5 ms.

If your source doesn't state a loudness, measure it with [LoudnessMeter](Sources/TVPlayerKit/LoudnessMeter.swift), which takes decoded samples. For a long video, 24 excerpts of 5 seconds spread over its length give the loudness within 2 dB. Call `endExcerpt()` after each.

### Play everyone in a video equally loud

On the Mac, `TVPlayerSound` can bring a quiet guest and a loud host to the same level in libmpv. Pauses, laughter and music aren't raised. Decode the sound ahead of the viewer, about 30 seconds or more, and give it to a [VoiceLeveler](Sources/TVPlayerSound/VoiceLeveler.swift) in pieces of any length and order:

```swift
let voices = VoiceLeveler(loudness: loudness)   // of this audio track
voices.add(samples, at: 0, sampleRate: 48_000, channels: 2)   // from a background thread

MPVSound.voices = voices                        // nil turns it off
MPVSound.seeking(to: start)                     // just before each load and seek
MPVSound.playing(at: audioPTS, rate: speed)     // after each start and seek, and about 4 times a second
```

libmpv hands sound over up to 2 seconds early, so a change is heard that much later. To show the Level Voices switch in the player's options, return its state from `levelsVoices` in your `PlayerSession` and handle `setLevelsVoices(_:)`. The kit doesn't remember the choice.

## Run on a Mac connected to a TV

On macOS the kit draws tvOS's controls at tvOS's sizes, for a Mac that fills a 1920 × 1080 point display and is used with a remote. Open the window from your app delegate instead of a SwiftUI scene:

```swift
func applicationDidFinishLaunching(_ notification: Notification) {
    TVAppWindow.open { RootView() }
}
```

`TVAppWindow` covers the display, moves focus, and reads presses as keys: arrows, Return for Select, Escape for Back, Space for Play/Pause, and Menu (key code 110) for holding Select. Back at the root quits the app. Before opening the page a launcher’s link asks for, call `TVAppWindow.dismissPresentations()`, or an open sheet or menu covers it.

SwiftUI's own focus, navigation and presentation modifiers don't work with a remote on macOS. Use these in shared views. On tvOS each one is the system's own.

| Instead of | Use |
| --- | --- |
| `.font(.body)` and the other text styles | `.font(.tv(.body))` |
| `buttonStyle`, `focused` | `tvButtonStyle`, `tvFocused` |
| `focusSection` | `tvFocusRow`, `tvFocusSection` |
| `defaultFocus(_:_:priority:)` | `tvDefaultFocus(_:_:)` |
| `onExitCommand`, `onMoveCommand`, `onPlayPauseCommand` | `tvExitCommand`, `tvMoveCommand`, `tvPlayPauseCommand` |
| `NavigationStack`, `TabView`, `List` | `TVNavigationStack`, `TVTabView`, `TVList` |
| `fullScreenCover`, `sheet`, `alert`, `confirmationDialog` | `tvCover`, `tvSheet`, `tvAlert`, `tvConfirm` |
| `contextMenu`, `Menu` | `tvContextMenu`, `TVMenu` |
| `searchable`, `TextField`, `SecureField` | `tvSearchable`, `TVTextField` |
| `Picker` with `.segmented` | `TVSegmentedPicker` |
| `glassEffect` | `tvGlass(in:)` |

Put `tvFocusRow()` around each row of a page, such as its buttons or its season tabs. Focus moves only to what lies straight above or below the focused control, on both platforms. A row spans the page, so Up and Down stop at it from every column, even when its controls are all off to one side. `TVShelf` and `TVFocusGrid` rows already do this. `tvFocusSection()` covers only the size of its content, for groups side by side.

Keep sign-ins in a [TVSecretFile](Sources/TVUIKit/Mac/TVSecretFile.swift) if the app isn't signed for a developer team. The Keychain asks for permission again after each update of such an app, in a dialog a remote can't answer.

### Headphone removal on tvOS

Keep a [HeadphonePlayback](Sources/TVPlayerKit/HeadphonePlayback.swift) per engine. Start it with each load, call `cancelResume()` on explicit Play or Pause (even if already paused), and `stop()` when replacing or closing the player. Supply playback intent through loading and buffering. A zero AVPlayer rate alone cannot distinguish a viewer pause from a system pause. Keep the app's remote commands, but remove separate interruption and route transport handlers.

The kit requests an audio interruption at disconnect and pauses the engine on route loss. Automatic return requires the same active load and the original headphone outputs, with no speaker mixed in. An output override or leaving the app cancels the return. Ordinary interruptions still require a system recommendation to resume on the unchanged route.

Keep a separate `HeadphonePlayback` running `startPauseOnly(onPause:)` across automatic replacements. Call `recheckRoute()` after activating audio, before reading the pause flag for the new load. If the headphones changed, it calls your pause handler synchronously, even when the notification is still queued. It never activates audio or resumes playback. Call `stop()` when closing the player.

tvOS doesn't expose an in-ear sensor to media apps. It can send ordinary Play and Pause commands without identifying their source. If the headphones stay connected and send no command, interruption or route change, the app cannot detect removal. Bluetooth ports can also represent speakers, so the kit matches output identifiers rather than assuming any newly connected Bluetooth device is safe.

## License

[MIT](LICENSE)
