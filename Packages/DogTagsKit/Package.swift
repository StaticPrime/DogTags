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
        .target(name: "DogTagsKit", resources: [.copy("Resources/Printers"), .copy("Resources/Wallet")]),
        .target(name: "PuggleUpdate"),
        // Stands in for a card printer on the network, for trying DogTags' own drivers without one.
        .executableTarget(name: "virtual-card-printer", dependencies: ["DogTagsKit"]),
        .testTarget(name: "DogTagsKitTests", dependencies: ["DogTagsKit"]),
        .testTarget(name: "PuggleUpdateTests", dependencies: ["PuggleUpdate"]),
    ]
)
