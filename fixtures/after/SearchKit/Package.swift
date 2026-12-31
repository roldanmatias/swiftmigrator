// swift-tools-version: 6.2
// "After" fixture: SearchKit in Swift 6 language mode. Combine is gone from the module.
import PackageDescription

let package = Package(
    name: "SearchKit",
    platforms: [.macOS(.v14), .iOS(.v17)],   // @Observable needs macOS 14 / iOS 17 (already required)
    products: [.library(name: "SearchKit", targets: ["SearchKit"])],
    targets: [
        .target(
            name: "SearchKit",
            swiftSettings: [
                .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
                .treatAllWarnings(as: .error),
            ]
        ),
        .testTarget(name: "SearchKitTests", dependencies: ["SearchKit"]),
    ],
    swiftLanguageModes: [.v6]
)
