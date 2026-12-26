// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Loadlings",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "LoadlingsCore", targets: ["LoadlingsCore"]),
        .executable(name: "loadlings", targets: ["loadlings"]),
    ],
    targets: [
        .target(name: "LoadlingsCore"),
        .executableTarget(name: "loadlings", dependencies: ["LoadlingsCore"]),
        .executableTarget(name: "LoadlingsApp", dependencies: ["LoadlingsCore"]),
        .testTarget(name: "LoadlingsTests", dependencies: ["LoadlingsCore", "LoadlingsApp"]),
    ]
)
