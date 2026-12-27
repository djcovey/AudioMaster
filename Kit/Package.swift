// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AudioMasterKit",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [.library(name: "AudioMasterKit", targets: ["AudioMasterKit"])],
    targets: [
        .target(name: "AudioMasterKit"),
        .testTarget(name: "AudioMasterKitTests", dependencies: ["AudioMasterKit"]),
    ]
)
