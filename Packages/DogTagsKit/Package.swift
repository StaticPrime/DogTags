// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DogTagsKit",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "DogTagsKit", targets: ["DogTagsKit"]),
        // Keeping the app up to date: shared by the app and its update installer service.
        .library(name: "PuggleUpdate", targets: ["PuggleUpdate"]),
    ],
    targets: [
        .target(name: "DogTagsKit", resources: [.copy("Resources/Printers")]),
        .target(name: "PuggleUpdate"),
        .testTarget(name: "DogTagsKitTests", dependencies: ["DogTagsKit"]),
        .testTarget(name: "PuggleUpdateTests", dependencies: ["PuggleUpdate"]),
    ]
)
