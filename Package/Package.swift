// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Lefteye",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "LefteyeCore", targets: ["LefteyeCore"]),
        .library(name: "LefteyeUI", targets: ["LefteyeUI"]),
        .library(name: "LefteyeCommand", targets: ["LefteyeCommand"]),
        .executable(name: "page-snapshot", targets: ["PageSnapshot"]),
    ],
    dependencies: [
        .package(url: "https://github.com/swiftlang/swift-markdown.git", exact: "0.9.0"),
    ],
    targets: [
        .target(
            name: "LefteyeCore",
            dependencies: [.product(name: "Markdown", package: "swift-markdown")]
        ),
        .target(name: "LefteyeUI", dependencies: ["LefteyeCore"], resources: [.process("Resources")]),
        .target(name: "LefteyeCommand"),
        .executableTarget(name: "PageSnapshot", dependencies: ["LefteyeCore", "LefteyeUI"]),
        .testTarget(
            name: "LefteyeCoreTests",
            dependencies: ["LefteyeCore", .product(name: "Markdown", package: "swift-markdown")],
            resources: [.copy("Fixtures")]
        ),
        .testTarget(
            name: "LefteyeUITests",
            dependencies: ["LefteyeCore", "LefteyeUI", .product(name: "Markdown", package: "swift-markdown")],
            resources: [.copy("Fixtures")]
        ),
        .testTarget(name: "LefteyeCommandTests", dependencies: ["LefteyeCommand", "LefteyeCore"]),
    ]
)
