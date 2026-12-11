// swift-tools-version:6.1
import PackageDescription

let package = Package(
    name: "FridayChat",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [.library(name: "FridayChat", targets: ["FridayChat"])],
    targets: [
        .target(name: "FridayChat", exclude: ["Released/gateway.txt.sig", "Released/context.txt.sig"], resources: [.copy("WebAssets"), .copy("Fonts"), .copy("Released/gateway.txt"), .copy("Released/context.txt")]),
        .testTarget(name: "FridayChatTests", dependencies: ["FridayChat"]),
    ],
    swiftLanguageModes: [.v5]
)
