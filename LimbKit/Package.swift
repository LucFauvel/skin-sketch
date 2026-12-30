// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "LimbKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "LimbKit", targets: ["LimbKit"])],
    targets: [
        // Unwrapping is a tight numeric loop; unoptimised it takes many seconds on a phone.
        .target(name: "LimbKit", swiftSettings: [.unsafeFlags(["-O"], .when(configuration: .debug))]),
        .testTarget(name: "LimbKitTests", dependencies: ["LimbKit"], resources: [.copy("Fixtures")]),
    ]
)
