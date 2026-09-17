// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "HealthSemanticCore",
    platforms: [
        .macOS(.v15),
        .iOS(.v18)
    ],
    products: [
        .library(name: "HealthDataKit", targets: ["HealthDataKit"]),
        .library(name: "SemanticKit", targets: ["SemanticKit"]),
        .library(name: "SyntheticSource", targets: ["SyntheticSource"]),
        .library(name: "InferenceKit", targets: ["InferenceKit"])
    ],
    targets: [
        .target(name: "HealthDataKit"),
        .target(name: "SemanticKit", dependencies: ["HealthDataKit"]),
        .target(name: "SyntheticSource", dependencies: ["HealthDataKit"]),
        .target(name: "InferenceKit", dependencies: ["HealthDataKit"]),
        .testTarget(
            name: "HealthSemanticCoreTests",
            dependencies: ["HealthDataKit", "SemanticKit", "SyntheticSource", "InferenceKit"]
        )
    ]
)
