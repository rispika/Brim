// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "Brim",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Brim", targets: ["Brim"]),
        .library(name: "BrimCore", targets: ["BrimCore"]),
    ],
    targets: [
        .target(name: "BrimCore"),
        .executableTarget(name: "Brim", dependencies: ["BrimCore"]),
        .testTarget(name: "BrimTests", dependencies: ["Brim", "BrimCore"]),
        .testTarget(name: "BrimCoreTests", dependencies: ["BrimCore"]),
    ],
    swiftLanguageModes: [.v6]
)
