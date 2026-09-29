// swift-tools-version: 6.0
import PackageDescription

// A console driver for VitalContext's HealthSemanticCore. It lives OUTSIDE the cloned repo
// and references the package by path, so the teammate's working tree is never touched.
let package = Package(
    name: "VCConsole",
    products: [
        .executable(name: "vc-console", targets: ["VCConsole"])
    ],
    // A path dependency on the package in this same repo, so the console always exercises the
    // code on the branch it was checked out with. There is no second copy to drift.
    dependencies: [
        .package(path: "../../Packages/HealthSemanticCore")
    ],
    targets: [
        .executableTarget(
            name: "VCConsole",
            dependencies: [
                .product(name: "HealthDataKit", package: "HealthSemanticCore"),
                .product(name: "SemanticKit", package: "HealthSemanticCore"),
                .product(name: "SyntheticSource", package: "HealthSemanticCore"),
                .product(name: "InferenceKit", package: "HealthSemanticCore"),
                .product(name: "SemanticLayerKit", package: "HealthSemanticCore")
            ]
        )
    ]
)
