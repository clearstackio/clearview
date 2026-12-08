// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ClearViewCore",
    platforms: [
        .macOS(.v14),
        .iOS(.v17)
    ],
    products: [
        .library(
            name: "ClearViewCore",
            targets: ["ClearViewCore"]
        )
    ],
    dependencies: [
        .package(url: "https://github.com/orlandos-nl/Citadel.git", exact: "0.12.1")
    ],
    targets: [
        .target(
            name: "ClearViewCore",
            dependencies: [
                .product(name: "Citadel", package: "Citadel")
            ]
        ),
        .testTarget(
            name: "ClearViewCoreTests",
            dependencies: ["ClearViewCore"]
        )
    ]
)
