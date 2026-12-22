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
        .library(name: "Sync Test Support", targets: ["Sync Test Support"]),
    ],
    dependencies: [
        .package(url: "https://github.com/rule-codes/byte", branch: "main"),
        .package(url: "https://github.com/rule-codes/cardinal", branch: "main"),
        .package(url: "https://github.com/rule-codes/interface", branch: "main"),
        .package(url: "https://github.com/rule-codes/nist-fips-180-4", branch: "main"),
        .package(url: "https://github.com/rule-codes/source", branch: "main"),
        .package(url: "https://github.com/rule-codes/tagged", branch: "main"),
        .package(url: "https://github.com/rule-codes/time", branch: "main"),
    ],
    targets: [
        .target(
            name: "Sync",
            dependencies: [
                .product(name: "Byte", package: "byte"),
                .product(name: "Cardinal", package: "cardinal"),
                .product(name: "Interface", package: "interface"),
                .product(name: "NIST FIPS 180-4", package: "nist-fips-180-4"),
                .product(name: "Tagged", package: "tagged"),
                .product(name: "Time", package: "time"),
            ]
        ),
        .target(
            name: "Sync Test Support",
            dependencies: [
                .target(name: "Sync"),
                .product(name: "Byte", package: "byte"),
                .product(name: "NIST FIPS 180-4", package: "nist-fips-180-4"),
                .product(name: "Time", package: "time"),
            ]
        ),
        .testTarget(
            name: "Sync Tests",
            dependencies: [
                .target(name: "Sync"),
                .target(name: "Sync Test Support"),
                .product(name: "Interface", package: "interface"),
                .product(name: "Source", package: "source"),
                .product(name: "Time", package: "time"),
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
