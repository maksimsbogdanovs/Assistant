// swift-tools-version: 6.2
import PackageDescription

// Runs the speech models on the iPhone itself: FluidAudio while listening, whisper.cpp for Latvian afterwards.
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
            dependencies: ["RecallKit", .product(name: "FluidAudio", package: "FluidAudio"), "whisper"],
            swiftSettings: [.swiftLanguageMode(.v5)]),
        // Runs the Latvian model, which only exists in whisper.cpp's format.
        .binaryTarget(
            name: "whisper",
            url: "https://github.com/ggml-org/whisper.cpp/releases/download/v1.9.2/whisper-v1.9.2-xcframework.zip",
            checksum: "af74fed13ea7f2d5ca2a39d9f58ec177713fafd7cab63aef4e27b79f3ceca80b"),
        .testTarget(name: "RecallSpeechTests", dependencies: ["RecallSpeech"]),
    ]
)
