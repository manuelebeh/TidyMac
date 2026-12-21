// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "TidyMac",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "TidyCore", targets: ["TidyCore"]),
        .executable(name: "TidyMac", targets: ["TidyMac"]),
        // Copied into the app as `tidymac`. SwiftPM cannot build it under that name: on a disk that ignores case it
        // would be the same file as `TidyMac`.
        .executable(name: "tidymac-cli", targets: ["tidymac-cli"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-argument-parser", .upToNextMinor(from: "1.8.2")),
    ],
    targets: [
        .target(name: "TidyCore"),
        .executableTarget(name: "TidyMac", dependencies: ["TidyCore"]),
        .target(name: "TidyCLI", dependencies: ["TidyCore", .product(name: "ArgumentParser", package: "swift-argument-parser")]),
        .executableTarget(name: "tidymac-cli", dependencies: ["TidyCLI"]),
        .testTarget(name: "TidyCoreTests", dependencies: ["TidyCore"]),
        .testTarget(name: "TidyMacTests", dependencies: ["TidyMac", "TidyCore"]),
        .testTarget(name: "TidyCLITests", dependencies: ["TidyCLI", "TidyCore", "tidymac-cli"]),
    ]
)
