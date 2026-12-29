// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "wi-browser",
    platforms: [.macOS(.v26)],
    dependencies: [
        .package(url: "https://github.com/modelcontextprotocol/swift-sdk.git", .upToNextMajor(from: "1.0.0"))
    ],
    targets: [
        .target(name: "WiProtocol"),
        // 아이콘은 scripts/bundle.sh가 넣는다.
        .executableTarget(name: "WiBrowser", dependencies: ["WiProtocol"], exclude: ["AppIcon.icon"]),
        .executableTarget(
            name: "wi-mcp",
            dependencies: ["WiProtocol", .product(name: "MCP", package: "swift-sdk")]),
        .testTarget(name: "WiBrowserTests", dependencies: ["WiBrowser", "WiProtocol"]),
    ]
)
