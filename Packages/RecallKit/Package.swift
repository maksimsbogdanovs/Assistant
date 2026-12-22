// swift-tools-version: 6.0
import PackageDescription

// Everything here is plain Foundation: no microphone, no UI. That keeps it testable with `swift test`.
let package = Package(
    name: "RecallKit",
    platforms: [.iOS(.v18), .macOS(.v14)],
    products: [.library(name: "RecallKit", targets: ["RecallKit"])],
    targets: [
        .target(name: "RecallKit"),
        .testTarget(name: "RecallKitTests", dependencies: ["RecallKit"]),
    ]
)
