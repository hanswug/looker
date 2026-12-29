// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Looker",
    platforms: [.macOS("27.0")],
    targets: [
        .executableTarget(
            name: "Looker",
            linkerSettings: [.linkedFramework("Carbon"), .linkedFramework("WebKit")]),
        .testTarget(name: "LookerTests", dependencies: ["Looker"]),
    ]
)
