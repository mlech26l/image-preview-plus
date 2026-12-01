// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "ImagePreviewPlus",
    platforms: [
        .macOS(.v26)
    ],
    products: [
        .library(
            name: "ImagePreviewPlusCore",
            targets: ["ImagePreviewPlusCore"]
        ),
        .executable(
            name: "ImagePreviewPlus",
            targets: ["ImagePreviewPlus"]
        )
    ],
    targets: [
        .target(
            name: "ImagePreviewPlusCore",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .executableTarget(
            name: "ImagePreviewPlus",
            dependencies: ["ImagePreviewPlusCore"],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .testTarget(
            name: "ImagePreviewPlusCoreTests",
            dependencies: ["ImagePreviewPlusCore"],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        )
    ]
)
