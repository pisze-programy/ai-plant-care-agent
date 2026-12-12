// swift-tools-version: 6.2
import PackageDescription

let strictConcurrencySettings: [SwiftSetting] = [
    .enableUpcomingFeature("StrictConcurrency"),
    .swiftLanguageMode(.v6)
]

let package = Package(
    name: "SaviaFeatures",
    defaultLocalization: "en",
    platforms: [
        .iOS(.v26),
        .macOS(.v26)
    ],
    products: [
        .library(name: "SaviaFeatures", targets: ["SaviaFeatures"])
    ],
    dependencies: [
        .package(name: "SaviaCore", path: ".."),
        .package(url: "https://github.com/pointfreeco/swift-composable-architecture.git", from: "1.26.0"),
        .package(url: "https://github.com/pointfreeco/swift-dependencies.git", from: "1.17.0"),
        .package(url: "https://github.com/pointfreeco/swift-sharing.git", from: "2.10.0"),
        .package(url: "https://github.com/pointfreeco/swift-clocks.git", from: "1.1.0")
    ],
    targets: [
        .target(
            name: "SaviaFeatures",
            dependencies: [
                .product(name: "CoreDomain", package: "SaviaCore"),
                .product(name: "CorePersistence", package: "SaviaCore"),
                .product(name: "SaviaMedia", package: "SaviaCore"),
                .product(name: "CoreSync", package: "SaviaCore"),
                .product(name: "CoreNotifications", package: "SaviaCore"),
                .product(name: "DesignSystem", package: "SaviaCore"),
                .product(name: "ComposableArchitecture", package: "swift-composable-architecture"),
                .product(name: "Dependencies", package: "swift-dependencies"),
                .product(name: "Sharing", package: "swift-sharing"),
                .product(name: "Clocks", package: "swift-clocks")
            ],
            path: "Sources/SaviaFeatures",
            resources: [.process("Resources")],
            swiftSettings: strictConcurrencySettings
        ),
        .testTarget(
            name: "SaviaFeaturesTests",
            dependencies: [
                "SaviaFeatures",
                .product(name: "CoreDomain", package: "SaviaCore"),
                .product(name: "CorePersistence", package: "SaviaCore"),
                .product(name: "SaviaMedia", package: "SaviaCore"),
                .product(name: "CoreSync", package: "SaviaCore"),
                .product(name: "CoreNotifications", package: "SaviaCore"),
                .product(name: "DesignSystem", package: "SaviaCore"),
                .product(name: "ComposableArchitecture", package: "swift-composable-architecture"),
                .product(name: "Dependencies", package: "swift-dependencies"),
                .product(name: "Sharing", package: "swift-sharing"),
                .product(name: "Clocks", package: "swift-clocks")
            ],
            path: "Tests/SaviaFeaturesTests",
            swiftSettings: strictConcurrencySettings
        )
    ]
)
