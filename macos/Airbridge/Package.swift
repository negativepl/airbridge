// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Airbridge",
    platforms: [
        .macOS("26.0")
    ],
    products: [
        .executable(name: "AirbridgeApp", targets: ["AirbridgeApp"]),
        .executable(name: "AirbridgeWidget", targets: ["AirbridgeWidget"]),
        .library(name: "Protocol", targets: ["Protocol"]),
        .library(name: "Networking", targets: ["Networking"]),
        .library(name: "Clipboard", targets: ["Clipboard"]),
        .library(name: "Pairing", targets: ["Pairing"]),
        // Named "AirbridgeSecurity" to avoid collision with Apple's Security.framework
        .library(name: "AirbridgeSecurity", targets: ["AirbridgeSecurity"]),
        .library(name: "Mirror", targets: ["Mirror"]),
    ],
    targets: [
        // MARK: - Executable

        .executableTarget(
            name: "AirbridgeApp",
            dependencies: [
                "Protocol",
                "Networking",
                "Clipboard",
                "Pairing",
                "AirbridgeSecurity",
                "Mirror",
                "BatteryWidgetUI",
                "LiveActivityUI",
            ],
            path: "Sources/AirbridgeApp",
            // Icon design sources kept in-repo but not bundled by SwiftPM:
            // the runtime icon ships as AppIcon.icns (declared below). The .svg
            // is the source artwork; .xcassets is only compiled by Xcode (actool),
            // not by `swift build`, so leaving them undeclared triggers the
            // "unhandled files" warning — exclude them explicitly.
            exclude: [
                "Resources/AppIcon.svg",
                "Assets.xcassets"
            ],
            resources: [
                .copy("Resources/airdrop.mp3"),
                .copy("Resources/AppIcon.icns"),
                .copy("Resources/logo_negative.png"),
                .copy("Resources/logo_claude.png"),
                .copy("Resources/logo_airbridge.png")
            ]
        ),

        // The widget extension's executable. scripts/embed-widget.sh wraps it
        // into the app's PlugIns/AirbridgeWidget.appex. An extension starts in
        // Foundation's NSExtensionMain, not in its own main.
        .executableTarget(
            name: "AirbridgeWidget",
            dependencies: ["BatteryWidgetUI", "LiveActivityUI"],
            path: "Sources/AirbridgeWidget",
            swiftSettings: [.unsafeFlags(["-application-extension"])],
            linkerSettings: [.unsafeFlags(["-Xlinker", "-e", "-Xlinker", "_NSExtensionMain", "-Xlinker", "-application_extension"])]
        ),

        // MARK: - Library Targets

        // What the widget shows, shared with the app that provides it.
        .target(
            name: "BatteryWidgetUI",
            path: "Sources/BatteryWidgetUI"
        ),

        // The phone's Live Updates as Live Activities: shared the same way.
        .target(
            name: "LiveActivityUI",
            dependencies: ["BatteryWidgetUI"],
            path: "Sources/LiveActivityUI"
        ),

        .target(
            name: "Protocol",
            path: "Sources/Protocol"
        ),

        .target(
            name: "Networking",
            dependencies: ["Protocol"],
            path: "Sources/Networking"
        ),

        .target(
            name: "Clipboard",
            dependencies: ["Protocol"],
            path: "Sources/Clipboard"
        ),

        .target(
            name: "Pairing",
            dependencies: ["Protocol", "Networking", "AirbridgeSecurity"],
            path: "Sources/Pairing"
        ),

        .target(
            name: "AirbridgeSecurity",
            path: "Sources/AirbridgeSecurity"
        ),

        .target(
            name: "CVirtualDisplay",
            path: "Sources/CVirtualDisplay"
        ),

        .target(
            name: "Mirror",
            dependencies: ["CVirtualDisplay"],
            path: "Sources/Mirror"
        ),

        // MARK: - Test Targets

        .testTarget(
            name: "ProtocolTests",
            dependencies: ["Protocol"],
            path: "Tests/ProtocolTests"
        ),

        .testTarget(
            name: "NetworkingTests",
            // AirbridgeSecurity: tests start the servers with a throwaway
            // TLS identity from TLSIdentityManager (see TLSTestSupport).
            dependencies: ["Networking", "AirbridgeSecurity"],
            path: "Tests/NetworkingTests"
        ),

        .testTarget(
            name: "ClipboardTests",
            dependencies: ["Clipboard"],
            path: "Tests/ClipboardTests"
        ),

        .testTarget(
            name: "PairingTests",
            dependencies: ["Pairing"],
            path: "Tests/PairingTests"
        ),

        .testTarget(
            name: "AirbridgeSecurityTests",
            dependencies: ["AirbridgeSecurity"],
            path: "Tests/AirbridgeSecurityTests"
        ),

        .testTarget(
            name: "MirrorTests",
            dependencies: ["Mirror"],
            path: "Tests/MirrorTests"
        ),

        .testTarget(
            name: "IntegrationTests",
            dependencies: ["Networking", "Protocol", "Clipboard", "AirbridgeSecurity", "Mirror", "AirbridgeApp"],
            path: "Tests/IntegrationTests"
        ),

        .testTarget(
            name: "AirbridgeAppTests",
            dependencies: ["AirbridgeApp", "BatteryWidgetUI", "LiveActivityUI"],
            path: "Tests/AirbridgeAppTests"
        ),
    ],
    swiftLanguageModes: [.v6]
)
