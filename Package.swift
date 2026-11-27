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
        .executableTarget(
            name: "spool",
            dependencies: [
                "SpoolKit",
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
            ]
        ),
        .testTarget(
            name: "SpoolKitTests",
            dependencies: ["SpoolKit"],
            resources: [.copy("Fixtures")]
        ),
    ],
    swiftLanguageModes: [.v6]
)
