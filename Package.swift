// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "suRemover",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "RemoverCore", targets: ["RemoverCore"]),
        .executable(name: "suremover", targets: ["suremover"]),
    ],
    targets: [
        // All the logic. The future SwiftUI app will use this same library.
        .target(name: "RemoverCore"),
        // Thin command-line front end.
        .executableTarget(name: "suremover", dependencies: ["RemoverCore"]),
        // The SwiftUI window. scripts/build-app.sh wraps it in an .app bundle.
        .executableTarget(name: "suRemoverApp", dependencies: ["RemoverCore"]),
        .testTarget(name: "RemoverCoreTests", dependencies: ["RemoverCore"]),
        .testTarget(name: "suRemoverAppTests", dependencies: ["suRemoverApp"]),
    ]
)
