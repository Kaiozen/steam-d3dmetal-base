// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "SteamD3DMetalLauncher",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "SteamD3DMetalLauncher", targets: ["SteamD3DMetalLauncher"])
    ],
    targets: [
        .executableTarget(
            name: "SteamD3DMetalLauncher",
            path: "Sources/SteamD3DMetalLauncher",
            resources: [.process("Resources")]
        )
    ]
)
