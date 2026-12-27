// swift-tools-version: 6.0
import PackageDescription

let v5: [SwiftSetting] = [.swiftLanguageMode(.v5)]
let package = Package(
    name: "KeyProxy",
    defaultLocalization: "ru",
    platforms: [.macOS("26.0")],
    targets: [
        .target(name: "Shared", swiftSettings: v5),
        .executableTarget(name: "Helper", dependencies: ["Shared"], swiftSettings: v5),
        .target(name: "UI", dependencies: ["Shared"], swiftSettings: v5),
        .executableTarget(name: "App", dependencies: ["UI"]),
        // Not in the package: draws every screen to image files, and speaks to the helper in tests/mac.sh.
        .executableTarget(name: "Render", dependencies: ["UI"]),
        .executableTarget(name: "TestClient", dependencies: ["UI"], path: "tests/client", swiftSettings: v5),
        .testTarget(name: "KeyProxyTests", dependencies: ["Shared", "Helper", "UI"], swiftSettings: v5),
    ]
)
