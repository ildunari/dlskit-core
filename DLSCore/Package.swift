// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "DLSCore",
    platforms: [
        .macOS(.v15),
        .iOS(.v18),
    ],
    products: [
        .library(name: "DLSParser", targets: ["DLSParser"]),
        .library(name: "ZetasizerDLS", targets: ["ZetasizerDLS"]),
        .executable(name: "dls-import", targets: ["dls-import"]),
        .library(name: "DLSAnalysis", targets: ["DLSAnalysis"]),
        .library(name: "DLSPlot", targets: ["DLSPlot"]),
        .library(name: "DLSWorkspace", targets: ["DLSWorkspace"]),
    ],
    targets: [
        .target(name: "DLSParser", dependencies: ["ZetasizerDLS"]),
        .target(name: "ZetasizerDLS"),
        .executableTarget(name: "dls-import", dependencies: ["ZetasizerDLS"]),
        .target(name: "DLSAnalysis"),
        .target(name: "DLSPlot", dependencies: ["DLSAnalysis"]),
        .target(name: "DLSWorkspace", dependencies: ["DLSParser", "DLSAnalysis", "DLSPlot"]),
        .testTarget(name: "DLSAnalysisTests", dependencies: ["DLSAnalysis"]),
        .testTarget(
            name: "DLSPlotTests",
            dependencies: ["DLSPlot", "DLSAnalysis"]
        ),
    ]
)
