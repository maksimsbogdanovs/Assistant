// swift-tools-version: 6.2
import PackageDescription

// Wraps FluidAudio, which runs the speech models on the iPhone itself.
let package = Package(
    name: "RecallSpeech",
    platforms: [.iOS(.v18), .macOS(.v14)],
    products: [.library(name: "RecallSpeech", targets: ["RecallSpeech"])],
    dependencies: [
        .package(path: "../RecallKit"),
        // Only speech recognition and speaker separation; text-to-speech is left out of the build.
        .package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.18.8", traits: ["Diarizer"]),
    ],
    targets: [
        .target(
            name: "RecallSpeech",
            dependencies: ["RecallKit", .product(name: "FluidAudio", package: "FluidAudio")],
            swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "RecallSpeechTests", dependencies: ["RecallSpeech"]),
    ]
)
