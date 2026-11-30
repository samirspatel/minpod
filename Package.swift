// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Minpod",
    platforms: [
        .macOS(.v14)
    ],
    targets: [
        .executableTarget(
            name: "Minpod",
            dependencies: ["MinpodKit", "MinpodUI"],
            path: "Sources/Minpod"
        ),
        .executableTarget(
            name: "MinpodDoctor",
            dependencies: ["MinpodKit"],
            path: "Sources/MinpodDoctor"
        ),
        .target(
            name: "MinpodKit",
            path: "Sources/MinpodKit"
        ),
        .target(
            name: "MinpodUI",
            dependencies: ["MinpodKit"],
            path: "Sources/MinpodUI"
        ),
        .testTarget(
            name: "MinpodKitTests",
            dependencies: ["MinpodKit"],
            path: "Tests/MinpodKitTests"
        ),
        .testTarget(
            name: "MinpodUITests",
            dependencies: ["MinpodUI"],
            path: "Tests/MinpodUITests"
        ),
    ]
)
