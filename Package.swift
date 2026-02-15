// swift-tools-version: 6.2
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "Iffer",
    platforms: [
        .macOS(.v13),
    ],
    targets: [
        .target(
            name: "IfferCore"
        ),
        .executableTarget(
            name: "Iffer",
            dependencies: ["IfferCore"],
            resources: [.process("Resources")]
        ),
        .testTarget(
            name: "IfferCoreTests",
            dependencies: ["IfferCore"]
        ),
    ]
)
