// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "InkReaderCore",
    platforms: [
        .iOS(.v17),
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "InkReaderCore",
            targets: ["InkReaderCore"]
        )
    ],
    targets: [
        .target(
            name: "InkReaderCore",
            dependencies: []
        ),
        .testTarget(
            name: "InkReaderCoreTests",
            dependencies: ["InkReaderCore"]
        )
    ]
)
