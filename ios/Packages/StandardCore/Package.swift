// swift-tools-version: 6.0
// StandardCore — pure Swift domain logic for STANDARD.
// No Apple-only frameworks: this package builds and tests on Linux.
import PackageDescription

let package = Package(
    name: "StandardCore",
    platforms: [.iOS(.v18), .macOS(.v15), .watchOS(.v11)],
    products: [
        .library(name: "StandardCore", targets: ["StandardCore"]),
    ],
    targets: [
        .target(
            name: "StandardCore",
            resources: [.copy("Resources/tool-catalog.json")]
        ),
        .testTarget(
            name: "StandardCoreTests",
            dependencies: ["StandardCore"],
            resources: [.copy("Fixtures/read-parity.json")]
        ),
    ]
)
