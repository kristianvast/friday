// swift-tools-version:6.1
import PackageDescription

let package = Package(
    name: "Friday",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/FluidInference/FluidAudio.git", from: "0.18.4", traits: ["TTS", "Diarizer"]),
        .package(url: "https://github.com/apple/swift-crypto.git", from: "3.0.0"),
        .package(path: "FridayChat"),
        .package(path: "Vendor/WebRTCAEC3"),
    ],
    targets: [
        .target(
            name: "FridayUI",
            dependencies: [.product(name: "FridayChat", package: "FridayChat")],
            path: "Sources/FridayUI",
            exclude: ["AGENTS.md"],
            resources: [.copy("InkEngine"), .copy("VoicePreviews")]
        ),
        .executableTarget(name: "IslandDemo", dependencies: ["FridayUI", .product(name: "FridayChat", package: "FridayChat")], path: "Sources/IslandDemo"),
        .executableTarget(
            name: "Friday",
            dependencies: ["FridayUI", .product(name: "FluidAudio", package: "FluidAudio"), .product(name: "FridayChat", package: "FridayChat"), .product(name: "WebRTCAEC3", package: "WebRTCAEC3"), .product(name: "Crypto", package: "swift-crypto")],
            path: "Sources/Friday",
            exclude: ["AGENTS.md"],
            resources: [.copy("ClaudeConnector")],
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        .testTarget(
            name: "FridayUITests",
            dependencies: ["FridayUI"],
            path: "Tests/FridayUITests"
        ),
    ],
    swiftLanguageModes: [.v5]
)
