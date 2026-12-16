// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Pano",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [.library(name: "PanoCore", targets: ["PanoCore"])],
    targets: [
        .target(name: "PanoCore", swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(
            name: "Pano",
            dependencies: ["PanoCore"],
            swiftSettings: [.swiftLanguageMode(.v5), .defaultIsolation(MainActor.self)]
        ),
        .testTarget(name: "PanoCoreTests", dependencies: ["PanoCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
