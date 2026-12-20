// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "HarnessKit",
    platforms: [.macOS(.v15), .iOS(.v18)],
    products: [.library(name: "HarnessKit", targets: ["HarnessKit"])],
    targets: [
        .target(name: "HarnessKit"),
        .testTarget(name: "HarnessKitTests", dependencies: ["HarnessKit"]),
    ]
)
