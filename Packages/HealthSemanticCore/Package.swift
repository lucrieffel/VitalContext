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
        .library(name: "InferenceKit", targets: ["InferenceKit"]),
        .library(name: "SemanticLayerKit", targets: ["SemanticLayerKit"])
    ],
    targets: [
        .target(name: "HealthDataKit"),
        // SemanticKit depends on SemanticLayerKit so makeContextBuilder can return the
        // fact-pack builder. Same-package target dependency, so no cycle and nothing to link
        // in the Xcode project: the app already links SemanticKit.
        .target(name: "SemanticKit", dependencies: ["HealthDataKit", "SemanticLayerKit"]),
        .target(name: "SyntheticSource", dependencies: ["HealthDataKit"]),
        .target(name: "InferenceKit", dependencies: ["HealthDataKit"]),
        .target(name: "SemanticLayerKit", dependencies: ["HealthDataKit"]),
        .testTarget(
            name: "HealthSemanticCoreTests",
            dependencies: ["HealthDataKit", "SemanticKit", "SyntheticSource", "InferenceKit", "SemanticLayerKit"]
        )
    ]
)
