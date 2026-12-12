// swift-tools-version: 6.2
import PackageDescription

let strictConcurrencySettings: [SwiftSetting] = [
    .enableUpcomingFeature("StrictConcurrency"),
    .swiftLanguageMode(.v6)
]

let package = Package(
    name: "SaviaCore",
    defaultLocalization: "en",
    platforms: [
        .iOS(.v26),
        .macOS(.v26)
    ],
    products: [
        .library(name: "CoreDomain", targets: ["CoreDomain"]),
        .library(name: "CorePersistence", targets: ["CorePersistence"]),
        .library(name: "SaviaMedia", targets: ["SaviaMedia"]),
        .library(name: "CoreSync", targets: ["CoreSync"]),
        .library(name: "CoreNotifications", targets: ["CoreNotifications"]),
        .library(name: "DesignSystem", targets: ["DesignSystem"])
    ],
    dependencies: [
        .package(url: "https://github.com/pointfreeco/swift-composable-architecture.git", from: "1.26.0"),
        .package(url: "https://github.com/pointfreeco/swift-dependencies.git", from: "1.17.0"),
        .package(url: "https://github.com/pointfreeco/swift-sharing.git", from: "2.10.0"),
        .package(url: "https://github.com/pointfreeco/swift-clocks.git", from: "1.1.0"),
        .package(url: "https://github.com/groue/GRDB.swift.git", from: "7.12.0"),
        .package(url: "https://github.com/pointfreeco/sqlite-data.git", from: "1.13.0")
    ],
    targets: [
        .target(
            name: "CoreDomain",
            dependencies: [],
            path: "CoreDomain/Sources/CoreDomain",
            swiftSettings: strictConcurrencySettings
        ),
        .testTarget(
            name: "CoreDomainTests",
            dependencies: ["CoreDomain"],
            path: "CoreDomain/Tests/CoreDomainTests",
            swiftSettings: strictConcurrencySettings
        ),
        .target(
            name: "CorePersistence",
            dependencies: [
                "CoreDomain",
                .product(name: "GRDB", package: "GRDB.swift"),
                .product(name: "SQLiteData", package: "sqlite-data"),
                .product(name: "Dependencies", package: "swift-dependencies"),
                .product(name: "DependenciesMacros", package: "swift-dependencies")
            ],
            path: "CorePersistence/Sources/CorePersistence",
            swiftSettings: strictConcurrencySettings
        ),
        .testTarget(
            name: "CorePersistenceTests",
            dependencies: [
                "CorePersistence",
                "CoreDomain",
                .product(name: "Dependencies", package: "swift-dependencies")
            ],
            path: "CorePersistence/Tests/CorePersistenceTests",
            swiftSettings: strictConcurrencySettings
        ),
        .target(
            name: "SaviaMedia",
            dependencies: [
                "CoreDomain",
                .product(name: "Dependencies", package: "swift-dependencies"),
                .product(name: "DependenciesMacros", package: "swift-dependencies")
            ],
            path: "SaviaMedia/Sources/SaviaMedia",
            swiftSettings: strictConcurrencySettings
        ),
        .testTarget(
            name: "SaviaMediaTests",
            dependencies: ["SaviaMedia", "CoreDomain"],
            path: "SaviaMedia/Tests/SaviaMediaTests",
            swiftSettings: strictConcurrencySettings
        ),
        .target(
            name: "CoreSync",
            dependencies: [
                "CoreDomain",
                "CorePersistence",
                .product(name: "Dependencies", package: "swift-dependencies"),
                .product(name: "DependenciesMacros", package: "swift-dependencies"),
                .product(name: "Clocks", package: "swift-clocks")
            ],
            path: "CoreSync/Sources/CoreSync",
            swiftSettings: strictConcurrencySettings
        ),
        .testTarget(
            name: "CoreSyncTests",
            dependencies: [
                "CoreSync",
                "CoreDomain",
                "CorePersistence",
                .product(name: "Clocks", package: "swift-clocks"),
                .product(name: "Dependencies", package: "swift-dependencies")
            ],
            path: "CoreSync/Tests/CoreSyncTests",
            swiftSettings: strictConcurrencySettings
        ),
        .target(
            name: "CoreNotifications",
            dependencies: [
                "CoreDomain",
                "CorePersistence",
                "CoreSync",
                .product(name: "Dependencies", package: "swift-dependencies"),
                .product(name: "DependenciesMacros", package: "swift-dependencies")
            ],
            path: "CoreNotifications/Sources/CoreNotifications",
            swiftSettings: strictConcurrencySettings
        ),
        .testTarget(
            name: "CoreNotificationsTests",
            dependencies: [
                "CoreNotifications",
                "CoreDomain",
                "CorePersistence",
                "CoreSync",
                .product(name: "Dependencies", package: "swift-dependencies")
            ],
            path: "CoreNotifications/Tests/CoreNotificationsTests",
            swiftSettings: strictConcurrencySettings
        ),
        .target(
            name: "DesignSystem",
            dependencies: [
                "CoreDomain"
            ],
            path: "DesignSystem/Sources/DesignSystem",
            resources: [
                .process("Resources")
            ],
            swiftSettings: strictConcurrencySettings
        ),
        .testTarget(
            name: "DesignSystemTests",
            dependencies: ["DesignSystem", "CoreDomain"],
            path: "DesignSystem/Tests/DesignSystemTests",
            swiftSettings: strictConcurrencySettings
        )
    ]
)
