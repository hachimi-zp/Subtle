// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Subtle",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .library(name: "SubtleCore", targets: ["SubtleCore"]),
        .executable(name: "Subtle", targets: ["Subtle"])
    ],
    targets: [
        .target(
            name: "SubtleCore",
            path: "Sources/Subtle",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .executableTarget(
            name: "Subtle",
            dependencies: ["SubtleCore"],
            path: "Sources/SubtleMain",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .executableTarget(
            name: "SubtleSelfTest",
            dependencies: ["SubtleCore"],
            path: "Sources/SubtleSelfTest",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        )
    ]
)
