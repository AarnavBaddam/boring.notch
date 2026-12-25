// swift-tools-version:5.10
import PackageDescription
let package = Package(
    name: "boringNotch", platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/ChimeHQ/AsyncXPCConnection", exact: "1.3.0"),
        .package(url: "https://github.com/sindresorhus/Defaults", exact: "9.0.6"),
        .package(url: "https://github.com/sindresorhus/KeyboardShortcuts", exact: "2.4.0"),
        .package(url: "https://github.com/sindresorhus/LaunchAtLogin-Modern", exact: "1.1.0"),
        .package(url: "https://github.com/airbnb/lottie-spm.git", exact: "4.5.2"),
        .package(url: "https://github.com/TheBoredTeam/MacroVisionKit", exact: "0.2.0"),
        .package(url: "https://github.com/Lakr233/SkyLightWindow", exact: "1.0.0"),
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.8.0"),
        .package(url: "https://github.com/apple/swift-collections.git", exact: "1.3.0"),
        .package(url: "https://github.com/siteline/swiftui-introspect", exact: "1.3.0"),
    ],
    targets: [
        .executableTarget(name: "boringNotch", dependencies: [
            "AsyncXPCConnection", "Defaults", "KeyboardShortcuts", "MacroVisionKit", "SkyLightWindow", "Sparkle",
            .product(name: "LaunchAtLogin", package: "LaunchAtLogin-Modern"),
            .product(name: "Lottie", package: "lottie-spm"),
            .product(name: "Collections", package: "swift-collections"),
            .product(name: "SwiftUIIntrospect", package: "swiftui-introspect"),
        ], path: "Sources/App"),
        .executableTarget(name: "BoringNotchXPCHelper", path: "Sources/Helper"),
    ],
    swiftLanguageVersions: [.v5]
)
