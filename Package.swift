// swift-tools-version: 6.0
// The Swift package that holds all of the app's logic ("the brain").
// It depends only on Foundation, so it builds on Linux and Apple platforms.
import PackageDescription

let package = Package(
    name: "AIDataOwnershipCore",
    products: [
        .library(name: "AIDataOwnershipCore", targets: ["AIDataOwnershipCore"])
    ],
    targets: [
        .target(name: "AIDataOwnershipCore"),
        .testTarget(
            name: "AIDataOwnershipCoreTests",
            dependencies: ["AIDataOwnershipCore"],
            // Fake sample exports used by tests (never real conversations).
            resources: [.copy("Fixtures")]
        ),
    ]
)
