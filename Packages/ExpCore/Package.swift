// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "ExpCore",
    platforms: [
        .iOS(.v18),
        .macOS(.v15),
    ],
    products: [
        .library(
            name: "ExpCore",
            targets: ["ExpCore"]
        ),
    ],
    targets: [
        .target(
            name: "ExpCore",
            swiftSettings: [
                .swiftLanguageMode(.v6),
            ]
        ),
        .testTarget(
            name: "ExpCoreTests",
            dependencies: ["ExpCore"],
            swiftSettings: [
                .swiftLanguageMode(.v6),
            ]
        ),
    ]
)
