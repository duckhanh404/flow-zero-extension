// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "FlowZero",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "FlowZeroCore", targets: ["FlowZeroCore"]),
        .executable(name: "FlowZeroApp", targets: ["FlowZeroApp"])
    ],
    targets: [
        .target(
            name: "FlowZeroCore",
            dependencies: []
        ),
        .executableTarget(
            name: "FlowZeroApp",
            dependencies: ["FlowZeroCore"]
        ),
        .testTarget(
            name: "FlowZeroCoreTests",
            dependencies: ["FlowZeroCore"],
            resources: [
                .copy("Fixtures")
            ]
        )
    ]
)
