// swift-tools-version: 6.0
// StandardKit — the Apple-framework layer of STANDARD (SwiftUI, SwiftData, EventKit,
// HealthKit, WidgetKit, ActivityKit). Domain rules live in StandardCore.
import PackageDescription

let package = Package(
    name: "StandardKit",
    platforms: [.iOS(.v18)],
    products: [
        .library(name: "StandardDesign", targets: ["StandardDesign"]),
        .library(name: "StandardShared", targets: ["StandardShared"]),
        .library(name: "StandardData", targets: ["StandardData"]),
        .library(name: "StandardIntegrations", targets: ["StandardIntegrations"]),
        .library(name: "StandardFeatures", targets: ["StandardFeatures"]),
    ],
    dependencies: [
        .package(path: "../StandardCore"),
    ],
    targets: [
        // Tokens and components; no data access.
        .target(name: "StandardDesign", dependencies: [.product(name: "StandardCore", package: "StandardCore")]),
        // App Group files (widget snapshot, intent queue, focus state) and Live Activity attributes.
        // Used by the app and the widget extension; deliberately free of SwiftData.
        .target(name: "StandardShared", dependencies: [.product(name: "StandardCore", package: "StandardCore")]),
        .target(name: "StandardData", dependencies: [
            .product(name: "StandardCore", package: "StandardCore"), "StandardShared",
        ]),
        .target(name: "StandardIntegrations", dependencies: [
            .product(name: "StandardCore", package: "StandardCore"), "StandardShared", "StandardData",
        ]),
        .target(name: "StandardFeatures", dependencies: [
            .product(name: "StandardCore", package: "StandardCore"), "StandardDesign", "StandardShared", "StandardData",
            "StandardIntegrations",
        ]),
    ],
    // Swift 5 language mode until the UI layer has been compiled and audited for Swift 6
    // strict concurrency in Xcode (StandardCore already builds in Swift 6 mode).
    swiftLanguageModes: [.v5]
)
