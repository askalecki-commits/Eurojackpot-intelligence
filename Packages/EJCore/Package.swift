// swift-tools-version:5.9
// EJCore – czysta logika domenowa EuroJackpot Intelligence (bez zależności od UIKit/SwiftUI).
// Kompiluje się na iOS 17+, macOS 14+ oraz (z założenia) na Linuksie z Foundation.
import PackageDescription

let package = Package(
    name: "EJCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "EJCore", targets: ["EJCore"])
    ],
    targets: [
        .target(name: "EJCore", path: "Sources/EJCore"),
        .testTarget(name: "EJCoreTests", dependencies: ["EJCore"], path: "Tests/EJCoreTests")
    ]
)
