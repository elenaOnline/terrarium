// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Clowder",
    platforms: [
        .macOS("26.0")
    ],
    products: [
        .executable(name: "Terrarium", targets: ["Clowder"])
    ],
    targets: [
        .executableTarget(
            name: "Clowder",
            path: "Sources/Clowder",
            resources: [
                .copy("Resources/Fonts")
            ],
            swiftSettings: [
                // Pragmatic: a small read-only utility app. Swift 5 language mode keeps
                // the cross-actor scanning ergonomics simple while still building on the
                // 6.3 toolchain and targeting macOS 26 (Liquid Glass) APIs.
                .swiftLanguageMode(.v5)
            ]
        )
    ]
)
