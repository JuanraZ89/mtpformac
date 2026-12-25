// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Airlock",
    platforms: [.macOS(.v15)],
    dependencies: [.package(url: "https://github.com/sparkle-project/Sparkle", from: "2.10.1")],
    targets: [
        .target(name: "Lingo"),
        .target(name: "AirlockUI", dependencies: ["Lingo"]),
        .target(name: "USBBridge", linkerSettings: [.linkedFramework("IOKit"), .linkedFramework("IOUSBHost")]),
        .target(name: "MTPKit", dependencies: ["USBBridge", "Lingo"]),
        .executableTarget(name: "AirlockCLI", dependencies: ["MTPKit"]),
        .executableTarget(
            name: "Airlock",
            dependencies: ["MTPKit", "AirlockUI", .product(name: "Sparkle", package: "Sparkle")],
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        ),

        .testTarget(name: "LingoTests", dependencies: ["Lingo"]),
        .testTarget(name: "MTPKitTests", dependencies: ["MTPKit"]),
    ],
    swiftLanguageModes: [.v5]
)
