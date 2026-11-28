// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Vane",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "VaneCore", targets: ["VaneCore"]),
        .executable(name: "Vane", targets: ["Vane"]),
        .executable(name: "vane-cli", targets: ["VaneCLI"])
    ],
    targets: [
        .target(
            name: "VaneCore",
            path: "Sources/VaneCore",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .executableTarget(
            name: "Vane",
            dependencies: ["VaneCore"],
            path: "Sources/Vane",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("Carbon"),
                .linkedFramework("CoreImage"),
                .linkedFramework("ServiceManagement")
            ]
        ),
        .executableTarget(
            name: "VaneCLI",
            dependencies: ["VaneCore"],
            path: "Sources/VaneCLI",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .executableTarget(
            name: "VaneTests",
            dependencies: ["VaneCore"],
            path: "Tests/VaneCoreTests",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        )
    ]
)
