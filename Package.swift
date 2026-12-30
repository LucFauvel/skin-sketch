// swift-tools-version: 5.9
// Only for building with xtool on Linux (dev/ios). Xcode and CI use project.yml.
import PackageDescription

let package = Package(
    name: "SkinSketch",
    platforms: [.iOS(.v17)],
    products: [.library(name: "SkinSketch", targets: ["SkinSketch"])],
    dependencies: [.package(path: "LimbKit")],
    targets: [
        .target(name: "SkinSketch", dependencies: ["LimbKit"], path: "App", exclude: ["Assets.xcassets"]),
    ]
)
