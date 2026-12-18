// swift-tools-version: 6.0
// App-side helpers for the iPhone app: open the export the user picked,
// unzip it on the device, and run the core scanner over it.
// Kept in a small package (not inside the Xcode project) so it can be
// tested with `swift test` on a Mac. Apple platforms only (uses Compression).
import PackageDescription

let package = Package(
    name: "ExportImportKit",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "ExportImportKit", targets: ["ExportImportKit"])
    ],
    dependencies: [
        // The core package at the repository root. Its code is not changed here.
        .package(name: "AIDataOwnershipCore", path: "../..")
    ],
    targets: [
        .target(
            name: "ExportImportKit",
            dependencies: [.product(name: "AIDataOwnershipCore", package: "AIDataOwnershipCore")]
        ),
        .testTarget(
            name: "ExportImportKitTests",
            dependencies: ["ExportImportKit"],
            // Fake sample exports only (never real conversations).
            resources: [.copy("Fixtures")]
        ),
    ]
)
