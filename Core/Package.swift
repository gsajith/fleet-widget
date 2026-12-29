// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "FleetCore",
    platforms: [.macOS(.v26)],
    products: [.library(name: "FleetCore", targets: ["FleetCore"])],
    targets: [
        .target(name: "FleetCore"),
        .testTarget(name: "FleetCoreTests", dependencies: ["FleetCore"]),
    ]
)
