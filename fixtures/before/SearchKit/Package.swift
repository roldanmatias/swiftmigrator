// swift-tools-version: 5.9
// "Before" fixture: a Combine-based listings search in Swift 5 mode (minimal checking).
import PackageDescription

let package = Package(
    name: "SearchKit",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [.library(name: "SearchKit", targets: ["SearchKit"])],
    targets: [
        .target(name: "SearchKit"),
        .testTarget(name: "SearchKitTests", dependencies: ["SearchKit"]),
    ]
)
