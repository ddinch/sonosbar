// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SonosBar",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .library(name: "SonosCore", targets: ["SonosCore"]),
        .executable(name: "SonosBar", targets: ["SonosBarApp"]),
    ],
    targets: [
        .target(
            name: "SonosCore",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .executableTarget(
            name: "SonosBarApp",
            dependencies: ["SonosCore"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .testTarget(
            name: "SonosCoreTests",
            dependencies: ["SonosCore"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
    ]
)
