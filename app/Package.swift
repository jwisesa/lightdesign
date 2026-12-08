// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "SetLight",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "SetLightCore"),
        .target(name: "SetLightRender", dependencies: ["SetLightCore"]),
        .executableTarget(name: "SetLightApp", dependencies: ["SetLightCore", "SetLightRender"]),
        .testTarget(name: "SetLightCoreTests", dependencies: ["SetLightCore"]),
        .testTarget(name: "SetLightAppTests", dependencies: ["SetLightApp", "SetLightRender", "SetLightCore"]),
        .testTarget(name: "SetLightRenderTests", dependencies: ["SetLightRender", "SetLightCore"]),
    ]
)
