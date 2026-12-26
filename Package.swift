// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "WhoBrokeMyMac",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "WhoBrokeMyMacCore", targets: ["WhoBrokeMyMacCore"]),
        .executable(name: "whobrokemymac", targets: ["whobrokemymac"]),
    ],
    targets: [
        .target(name: "WhoBrokeMyMacCore"),
        .executableTarget(name: "whobrokemymac", dependencies: ["WhoBrokeMyMacCore"]),
        .executableTarget(name: "WhoBrokeMyMacApp", dependencies: ["WhoBrokeMyMacCore"]),
        .testTarget(name: "WhoBrokeMyMacTests", dependencies: ["WhoBrokeMyMacCore", "WhoBrokeMyMacApp"]),
    ]
)
