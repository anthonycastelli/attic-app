// swift-tools-version: 6.2
import PackageDescription

/// Networking, accounts and sync logic run in the app and in the File Provider
/// extension, off the main actor, so AtticKit stays nonisolated by default.
let modelSettings: [SwiftSetting] = [
    .swiftLanguageMode(.v6),
    .enableUpcomingFeature("ExistentialAny"),
]

/// View code is main-actor by definition, matching the app target.
let viewSettings: [SwiftSetting] = [
    .defaultIsolation(MainActor.self),
    .enableUpcomingFeature("InferIsolatedConformances"),
    .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
    .swiftLanguageMode(.v6),
]

let package = Package(
    name: "AtticKit",
    defaultLocalization: "en",
    platforms: [
        .iOS(.v26),
        .macOS(.v26),
    ],
    products: [
        // The API client, accounts, connection switching and sync bookkeeping. No UI.
        .library(name: "AtticKit", targets: ["AtticKit"]),
        // Views shared by the Mac app, the iPhone app and the extensions.
        .library(name: "AtticUI", targets: ["AtticUI"]),
        // Fixtures for previews and tests.
        .library(name: "AtticSampleData", targets: ["AtticSampleData"]),
    ],
    dependencies: [
        // The models the server speaks, from the repository next to this one.
        .package(path: "../../../AtticAPI"),
        // The house's shared onboarding, settings and buttons. Tracks main so every
        // app picks up the latest.
        .package(url: "https://github.com/anthonycastelli/housekit.git", branch: "main"),
    ],
    targets: [
        .target(
            name: "AtticKit",
            dependencies: [.product(name: "AtticAPI", package: "AtticAPI")],
            // Its own strings: package code names `bundle: .module`, or they'd resolve
            // against the app and never translate.
            resources: [.process("Resources")],
            swiftSettings: modelSettings,
        ),
        .target(
            name: "AtticUI",
            dependencies: [
                "AtticKit",
                .product(name: "HouseKit", package: "housekit"),
            ],
            resources: [.process("Resources")],
            swiftSettings: viewSettings,
        ),
        .target(
            name: "AtticSampleData",
            dependencies: ["AtticKit", .product(name: "AtticAPI", package: "AtticAPI")],
            swiftSettings: modelSettings,
        ),
        .testTarget(
            name: "AtticKitTests",
            dependencies: ["AtticKit", "AtticSampleData"],
            swiftSettings: modelSettings,
        ),
    ],
)
