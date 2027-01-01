// swift-tools-version: 6.2
import PackageDescription

let settings: [SwiftSetting] = [
    .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
    .treatAllWarnings(as: .error),
]

let package = Package(
    name: "scanner",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "scanner", targets: ["scanner"]),
        .library(name: "ScannerCore", targets: ["ScannerCore"]),
    ],
    dependencies: [
        .package(url: "https://github.com/swiftlang/swift-syntax.git", from: "604.0.0"),
    ],
    targets: [
        .target(
            name: "ScannerCore",
            dependencies: [
                .product(name: "SwiftSyntax", package: "swift-syntax"),
                .product(name: "SwiftParser", package: "swift-syntax"),
                .product(name: "SwiftOperators", package: "swift-syntax"),
            ],
            swiftSettings: settings
        ),
        .executableTarget(name: "scanner", dependencies: ["ScannerCore"], swiftSettings: settings),
        .testTarget(name: "ScannerCoreTests", dependencies: ["ScannerCore"], swiftSettings: settings),
    ],
    swiftLanguageModes: [.v6]
)
