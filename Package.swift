// swift-tools-version: 6.4

import PackageDescription

let package = Package(
    name: "sync",
    platforms: [
        .macOS(.v27),
        .iOS(.v27),
        .tvOS(.v27),
        .watchOS(.v27),
        .visionOS(.v27),
    ],
    products: [
        .library(name: "Sync", targets: ["Sync"]),
        .library(name: "Sync SQLite", targets: ["Sync SQLite"]),
        .library(name: "Sync Test Support", targets: ["Sync Test Support"]),
    ],
    traits: [
        .trait(name: "SQLite", description: "Sync SQLite: the tables of a SQLite database as a local store")
    ],
    dependencies: [
        .package(url: "https://github.com/rule-codes/byte", branch: "main"),
        .package(url: "https://github.com/rule-codes/cardinal", branch: "main"),
        .package(url: "https://github.com/rule-codes/clock", branch: "main"),
        .package(url: "https://github.com/rule-codes/graph", branch: "main", traits: ["Algorithms"]),
        .package(url: "https://github.com/rule-codes/ietf-rfc-9562", branch: "main"),
        .package(url: "https://github.com/rule-codes/index", branch: "main"),
        .package(url: "https://github.com/rule-codes/interface", branch: "main"),
        .package(url: "https://github.com/rule-codes/iso-9075-2", branch: "main"),
        .package(url: "https://github.com/rule-codes/iso-9075-3", branch: "main", traits: ["Interface"]),
        .package(url: "https://github.com/rule-codes/nist-fips-180", branch: "main"),
        .package(url: "https://github.com/rule-codes/path", branch: "main"),
        .package(url: "https://github.com/rule-codes/random", branch: "main"),
        .package(url: "https://github.com/rule-codes/source", branch: "main"),
        .package(url: "https://github.com/rule-codes/sql", branch: "main"),
        .package(url: "https://github.com/rule-codes/sqlite", branch: "main", traits: ["SQL"]),
        .package(url: "https://github.com/rule-codes/tagged", branch: "main"),
        .package(url: "https://github.com/rule-codes/time", branch: "main"),
        .package(url: "https://github.com/rule-codes/standard-library-extensions", branch: "main"),
    ],
    targets: [
        .target(
            name: "Sync",
            dependencies: [
                .product(name: "Byte", package: "byte"),
                .product(name: "Cardinal", package: "cardinal"),
                .product(name: "Interface", package: "interface"),
                .product(name: "NIST FIPS 180", package: "nist-fips-180"),
                .product(name: "Tagged", package: "tagged"),
                .product(name: "Time", package: "time"),
            ]
        ),
        .target(
            name: "Sync SQLite",
            dependencies: [
                .target(name: "Sync"),
                .product(name: "Graph", package: "graph", condition: .when(traits: ["SQLite"])),
                .product(name: "IETF RFC 9562", package: "ietf-rfc-9562", condition: .when(traits: ["SQLite"])),
                .product(name: "Index", package: "index", condition: .when(traits: ["SQLite"])),
                .product(name: "ISO 9075-2", package: "iso-9075-2", condition: .when(traits: ["SQLite"])),
                .product(name: "ISO 9075-3", package: "iso-9075-3", condition: .when(traits: ["SQLite"])),
                .product(name: "NIST FIPS 180", package: "nist-fips-180", condition: .when(traits: ["SQLite"])),
                .product(name: "Path", package: "path", condition: .when(traits: ["SQLite"])),
                .product(name: "SQL", package: "sql", condition: .when(traits: ["SQLite"])),
                .product(name: "SQL Macros", package: "sql", condition: .when(traits: ["SQLite"])),
                .product(name: "SQLite", package: "sqlite", condition: .when(traits: ["SQLite"])),
                .product(name: "SQLite SQL", package: "sqlite", condition: .when(traits: ["SQLite"])),
            ]
        ),
        .target(
            name: "Sync Test Support",
            dependencies: [
                .target(name: "Sync"),
                .target(name: "Sync SQLite", condition: .when(traits: ["SQLite"])),
                .product(name: "Byte Test Support", package: "byte"),
            ]
        ),
        .testTarget(
            name: "Sync Tests",
            dependencies: [
                .target(name: "Sync"),
                .target(name: "Sync Test Support"),
                .product(name: "Clock Concurrency", package: "clock"),
                .product(name: "Interface", package: "interface"),
                .product(name: "Source", package: "source"),
                .product(name: "Time", package: "time"),
                .product(name: "Random", package: "random"),
            ]
        ),
        .testTarget(
            name: "Sync SQLite Tests",
            dependencies: [
                .target(name: "Sync"),
                .target(name: "Sync SQLite"),
                .target(name: "Sync Test Support"),
                .product(name: "Byte", package: "byte"),
                .product(name: "IETF RFC 9562", package: "ietf-rfc-9562", condition: .when(traits: ["SQLite"])),
                .product(name: "ISO 9075-2", package: "iso-9075-2", condition: .when(traits: ["SQLite"])),
                .product(name: "ISO 9075-3", package: "iso-9075-3", condition: .when(traits: ["SQLite"])),
                .product(name: "Path", package: "path", condition: .when(traits: ["SQLite"])),
                .product(name: "SQL", package: "sql", condition: .when(traits: ["SQLite"])),
                .product(name: "SQL Macros", package: "sql", condition: .when(traits: ["SQLite"])),
                .product(name: "SQLite", package: "sqlite", condition: .when(traits: ["SQLite"])),
                .product(name: "SQLite SQL", package: "sqlite", condition: .when(traits: ["SQLite"])),
                .product(name: "Time", package: "time"),
                .product(name: "Random", package: "random"),
                .product(name: "Standard Library Extensions Test Support", package: "standard-library-extensions", condition: .when(traits: ["SQLite"])),
            ]
        ),
    ],
    swiftLanguageModes: [.v6]
)

for target in package.targets where ![.system, .binary, .plugin, .macro].contains(target.type) {
    target.swiftSettings =
        (target.swiftSettings ?? []) + [
            .strictMemorySafety(),
            .enableUpcomingFeature("ExistentialAny"),
            .enableUpcomingFeature("InternalImportsByDefault"),
            .enableUpcomingFeature("MemberImportVisibility"),
            .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
            .enableUpcomingFeature("InferIsolatedConformances"),
            .enableExperimentalFeature("Lifetimes"),
            .treatAllWarnings(as: .error),
        ]
}
