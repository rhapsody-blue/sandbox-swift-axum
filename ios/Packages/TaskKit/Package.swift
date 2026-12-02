// swift-tools-version: 6.0
import PackageDescription

// UI-independent code of the iOS app: models, the API client, form
// validation, and the @Observable view models. It also builds for macOS so
// `swift test` runs without a simulator.
let package = Package(
    name: "TaskKit",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "TaskKit", targets: ["TaskKit"])
    ],
    targets: [
        .target(name: "TaskKit"),
        .testTarget(name: "TaskKitTests", dependencies: ["TaskKit"]),
    ]
)
