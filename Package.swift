// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "ECHO",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .executable(name: "EchoApp", targets: ["EchoApp"])
    ],
    targets: [
        .target(
            name: "EchoBehaviour",
            path: "Sources/EchoBehaviour"
        ),
        .target(
            name: "EchoBridge",
            dependencies: ["EchoBehaviour"],
            path: "Sources/EchoBridge"
        ),
        .target(
            name: "EchoPlatform",
            path: "Sources/EchoPlatform",
            linkerSettings: [
                .linkedFramework("Security"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("Vision"),
                .linkedFramework("ImageIO"),
                .linkedFramework("UniformTypeIdentifiers"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("Carbon"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("Speech"),
                .linkedFramework("ServiceManagement"),
            ]
        ),
        .target(
            name: "EchoPresence",
            dependencies: ["EchoBehaviour"],
            path: "Sources/EchoPresence"
        ),
        .executableTarget(
            name: "EchoApp",
            dependencies: ["EchoPresence", "EchoBehaviour", "EchoBridge", "EchoPlatform"],
            path: "Sources/EchoApp",
            linkerSettings: [
                .linkedFramework("WebKit"),
            ]
        ),
        .testTarget(
            name: "EchoBehaviourTests",
            dependencies: ["EchoBehaviour"],
            path: "Tests/EchoBehaviourTests"
        ),
        .testTarget(
            name: "EchoBridgeTests",
            dependencies: ["EchoBridge", "EchoBehaviour"],
            path: "Tests/EchoBridgeTests"
        ),
        .testTarget(
            name: "EchoPresenceTests",
            dependencies: ["EchoPresence", "EchoBehaviour"],
            path: "Tests/EchoPresenceTests"
        ),
        .testTarget(
            name: "EchoPlatformTests",
            dependencies: ["EchoPlatform"],
            path: "Tests/EchoPlatformTests"
        ),
        .testTarget(
            name: "EchoAppTests",
            dependencies: ["EchoApp", "EchoPresence", "EchoBehaviour", "EchoBridge", "EchoPlatform"],
            path: "Tests/EchoAppTests"
        )
    ]
)
