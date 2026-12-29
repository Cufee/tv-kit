// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TVUIKit",
    platforms: [.tvOS("27.0"), .macOS("26.0")],
    products: [
        // Styling tokens, the focus vocabulary, buttons, artwork, and the shared primitives.
        .library(name: "TVUIKit", targets: ["TVUIKit"]),
        // The full-screen player, built on TVUIKit.
        .library(name: "TVPlayerKit", targets: ["TVPlayerKit"]),
        // Plays sound at a set level through TVPlayerKit's limiter. On tvOS it replaces `AudioUnitSetProperty` in
        // the app, to reach libmpv.
        .library(name: "TVPlayerSound", targets: ["TVPlayerSound"]),
    ],
    targets: [
        .target(name: "TVUIKit"),
        .target(name: "TVPlayerKit", dependencies: ["TVUIKit"]),
        .target(name: "TVPlayerSound", dependencies: ["TVPlayerKit"]),
        .testTarget(name: "TVUIKitTests", dependencies: ["TVUIKit"]),
        .testTarget(name: "TVPlayerKitTests", dependencies: ["TVPlayerKit"]),
        .testTarget(name: "TVPlayerSoundTests", dependencies: ["TVPlayerSound"]),
    ]
)
