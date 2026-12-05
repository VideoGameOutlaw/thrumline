// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "thrumline",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "Thrumline", targets: ["Thrumline"]),
        .executable(name: "thrumline", targets: ["ThrumlineCLI"]),
        .executable(name: "thrumline-check", targets: ["ThrumlineCheck"]),
    ],
    targets: [
        .target(name: "Thrumline"),
        .executableTarget(name: "ThrumlineCLI", dependencies: ["Thrumline"]),
        .executableTarget(name: "ThrumlineCheck", dependencies: ["Thrumline"]),
        .testTarget(name: "ThrumlineTests", dependencies: ["Thrumline"]),
    ],
    swiftLanguageModes: [.v6]
)
