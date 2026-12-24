// swift-tools-version: 6.3

import PackageDescription

// GeneaLogicKit, for a package that depends on this repository by URL: SwiftPM looks for the
// manifest at the root. It repeats `GeneaLogicKit/Package.swift`, where the reasons are,
// without the test targets and with `GeneaLogicKit/` in front of each path. Work on the engine
// with that one. A change to either is a change to both; `RootManifestTests` compares them.
let package = Package(
    name: "GeneaLogicKit",
    platforms: [.macOS(.v26), .iOS(.v26)],
    products: [
        .library(
            name: "GeneaLogicModel",
            targets: ["GeneaLogicModel"]
        ),
        .library(
            name: "GeneaLogicArchive",
            targets: ["GeneaLogicArchive"]
        ),
        .library(
            name: "GeneaLogicExtract",
            targets: ["GeneaLogicExtract"]
        ),
        .library(
            name: "GeneaLogicMatch",
            targets: ["GeneaLogicMatch"]
        ),
        .library(
            name: "GeneaLogicSample",
            targets: ["GeneaLogicSample"]
        ),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-crypto.git", from: "5.1.2")
    ],
    targets: [
        .target(
            name: "GeneaLogicModel",
            path: "GeneaLogicKit/Sources/GeneaLogicModel"
        ),
        .target(
            name: "GeneaLogicCSQLite",
            path: "GeneaLogicKit/Sources/CSQLite",
            cSettings: [
                .define("SQLITE_ENABLE_FTS5"),
                .define("SQLITE_THREADSAFE", to: "1"),
                .define("SQLITE_DQS", to: "0"),
                .disableWarning("everything"),
            ]
        ),
        .target(
            name: "GeneaLogicArchive",
            dependencies: [
                "GeneaLogicModel",
                "GeneaLogicCSQLite",
                "GeneaLogicMatch",
                .product(name: "Crypto", package: "swift-crypto"),
            ],
            path: "GeneaLogicKit/Sources/GeneaLogicArchive",
            resources: [
                .copy("Resources/genealogic-archive-1.0.md")
            ]
        ),
        .target(
            name: "GeneaLogicExtract",
            dependencies: ["GeneaLogicModel"],
            path: "GeneaLogicKit/Sources/GeneaLogicExtract"
        ),
        .target(
            name: "GeneaLogicMatch",
            dependencies: ["GeneaLogicModel"],
            path: "GeneaLogicKit/Sources/GeneaLogicMatch"
        ),
        .target(
            name: "GeneaLogicSample",
            dependencies: ["GeneaLogicArchive", "GeneaLogicModel"],
            path: "GeneaLogicKit/Sources/GeneaLogicSample",
            resources: [
                .copy("Resources/pages")
            ]
        ),
    ],
    swiftLanguageModes: [.v6]
)
