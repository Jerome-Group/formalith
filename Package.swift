// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Formalith",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "Vault", targets: ["Vault"]),
        .executable(name: "Formalith", targets: ["Formalith"])
    ],
    targets: [
        .target(name: "Vault"),
        .target(name: "Engines"),
        .target(name: "Providers"),
        .executableTarget(name: "Formalith", dependencies: ["Vault", "Engines", "Providers"]),
        .testTarget(name: "VaultTests", dependencies: ["Vault"]),
        .testTarget(name: "EnginesTests", dependencies: ["Engines"]),
        .testTarget(name: "ProvidersTests", dependencies: ["Providers"]),
        .testTarget(name: "FormalithTests", dependencies: ["Formalith", "Vault"])
    ],
    swiftLanguageModes: [.v5]
)
