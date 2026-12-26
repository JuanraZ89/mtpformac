// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "MTPforMac",
    platforms: [.macOS(.v15)],
    dependencies: [.package(url: "https://github.com/sparkle-project/Sparkle", from: "2.10.1")],
    targets: [
        .target(name: "Lingo"),
        .target(name: "MTPforMacUI", dependencies: ["Lingo"]),
        .target(name: "USBBridge", linkerSettings: [.linkedFramework("IOKit"), .linkedFramework("IOUSBHost")]),
        .target(name: "MCPKit"),
        .target(name: "MTPKit", dependencies: ["USBBridge", "Lingo"]),
        .executableTarget(name: "MTPforMacCLI", dependencies: ["MTPKit"]),
        .executableTarget(
            name: "MTPforMac",
            dependencies: ["MTPKit", "MCPKit", "MTPforMacUI", .product(name: "Sparkle", package: "Sparkle")],
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        ),

        .testTarget(name: "LingoTests", dependencies: ["Lingo"]),
        .testTarget(name: "MCPKitTests", dependencies: ["MCPKit"]),
        .testTarget(name: "MTPKitTests", dependencies: ["MTPKit"]),
    ],
    swiftLanguageModes: [.v5]
)
