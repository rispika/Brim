// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "Brim",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Brim", targets: ["Brim"]),
        .library(name: "BrimWidget", targets: ["BrimWidget"]),
        .library(name: "BrimCore", targets: ["BrimCore"]),
    ],
    targets: [
        .target(name: "BrimCore"),
        .target(name: "BrimWidget", dependencies: ["BrimCore"]),
        .executableTarget(name: "Brim", dependencies: ["BrimCore"]),
        .testTarget(name: "BrimTests", dependencies: ["Brim", "BrimCore", "BrimWidget"]),
        .testTarget(name: "BrimCoreTests", dependencies: ["BrimCore"]),
    ],
    swiftLanguageModes: [.v6]
)
