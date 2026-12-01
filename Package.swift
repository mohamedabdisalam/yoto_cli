// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "spool",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "spool", targets: ["spool"]),
        .library(name: "SpoolKit", targets: ["SpoolKit"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-argument-parser", from: "1.5.0"),
    ],
    targets: [
        .target(name: "SpoolKit"),
        .target(
            name: "SpoolCLI",
            dependencies: [
                "SpoolKit",
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
            ]
        ),
        .executableTarget(
            name: "spool",
            dependencies: ["SpoolCLI"]
        ),
        .testTarget(
            name: "SpoolKitTests",
            dependencies: ["SpoolKit"],
            resources: [.copy("Fixtures")]
        ),
        .testTarget(
            name: "SpoolLiveTests",
            dependencies: ["SpoolKit"]
        ),
        .testTarget(
            name: "SpoolCLITests",
            dependencies: [
                "SpoolCLI",
                "SpoolKit",
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
            ]
        ),
    ],
    swiftLanguageModes: [.v6]
)
