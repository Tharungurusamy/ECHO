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
            name: "EchoPresence",
            path: "Sources/EchoPresence"
        ),
        .executableTarget(
            name: "EchoApp",
            dependencies: ["EchoPresence"],
            path: "Sources/EchoApp"
        ),
        .testTarget(
            name: "EchoPresenceTests",
            dependencies: ["EchoPresence"],
            path: "Tests/EchoPresenceTests"
        ),
        .testTarget(
            name: "EchoAppTests",
            dependencies: ["EchoApp", "EchoPresence"],
            path: "Tests/EchoAppTests"
        )
    ]
)
