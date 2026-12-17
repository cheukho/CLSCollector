// swift-tools-version: 5.9

import PackageDescription

let package = Package(
    name: "CLSCollector",
    platforms: [
        .macOS(.v12)
    ],
    products: [
        .executable(name: "cls-collector", targets: ["CLSCollector"])
    ],
    targets: [
        .systemLibrary(
            name: "CSQLite",
            pkgConfig: "sqlite3",
            providers: [
                .brew(["sqlite3"]),
                .apt(["libsqlite3-dev"])
            ]
        ),
        .executableTarget(
            name: "CLSCollector",
            dependencies: ["CSQLite"],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("ApplicationServices")
            ]
        ),
        .testTarget(
            name: "CLSCollectorTests",
            dependencies: ["CLSCollector"]
        )
    ]
)
