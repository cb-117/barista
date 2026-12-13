// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Barista",
    platforms: [.macOS(.v13), .iOS(.v18)],
    products: [
        .executable(name: "BaristaApp", targets: ["Barista"]),
        .executable(name: "barista", targets: ["BaristaCLI"]),
        .executable(name: "BaristaLauncher", targets: ["BaristaLauncher"]),
        // For the widget extension's Xcode project (Widgets/project.yml).
        .library(name: "BaristaCore", targets: ["BaristaCore"]),
        // Platform-free models shared with the iPhone app (mobile/ios).
        .library(name: "BaristaShared", targets: ["BaristaShared"])
    ],
    targets: [
        .target(name: "BaristaShared"),
        .target(name: "BaristaCore", dependencies: ["BaristaShared"]),
        .executableTarget(name: "Barista", dependencies: ["BaristaCore"]),
        .executableTarget(name: "BaristaCLI", dependencies: ["BaristaCore"]),
        .executableTarget(name: "BaristaLauncher"),
        .executableTarget(name: "BaristaChecks", dependencies: ["BaristaCore"], path: "Tests/BaristaTests")
    ]
)
