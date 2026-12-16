// swift-tools-version: 6.2
// The `dlskit` command-line tool: DLSCore's importers, analyzers, quality report,
// replicate statistics and exports, for scripts and pipelines (docs/cli.md).
// It is a separate package so the app never resolves the argument parser, and it
// uses DLSCore only, so it builds and is tested on Linux as well as macOS.
import PackageDescription

let package = Package(
    name: "DLSCLI",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "dlskit", targets: ["dlskit"])
    ],
    dependencies: [
        .package(path: "../DLSCore"),
        // Subcommands, options and help text. The same reviewed revision SpectrumKit
        // pins (1.7.1).
        .package(url: "https://github.com/apple/swift-argument-parser.git", revision: "626b5b7b2f45e1b0b1c6f4a309296d1d21d7311b")
    ],
    targets: [
        // Every command lives in the library so tests can parse and run them in
        // process; the executable only calls `DLSKitCommand.main()`.
        .target(
            name: "DLSCLIKit",
            dependencies: [
                .product(name: "DLSWorkspace", package: "DLSCore"),
                .product(name: "DLSAnalysis", package: "DLSCore"),
                .product(name: "ArgumentParser", package: "swift-argument-parser")
            ]
        ),
        .executableTarget(
            name: "dlskit",
            dependencies: ["DLSCLIKit"]
        ),
        .testTarget(
            name: "DLSCLITests",
            dependencies: ["DLSCLIKit"]
        )
    ]
)
