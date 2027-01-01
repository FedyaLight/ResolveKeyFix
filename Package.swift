// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ResolveKeyFix",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "ResolveKeyFix", targets: ["ResolveKeyFix"])
    ],
    targets: [
        .target(
            name: "ResolveKeyFixCore",
            path: "Sources/ResolveKeyFixCore"
        ),
        .executableTarget(
            name: "ResolveKeyFix",
            dependencies: ["ResolveKeyFixCore"],
            path: "Sources/ResolveKeyFix"
        ),
        .testTarget(
            name: "ResolveKeyFixTests",
            dependencies: ["ResolveKeyFixCore"],
            path: "Tests/ResolveKeyFixTests"
        )
    ]
)
