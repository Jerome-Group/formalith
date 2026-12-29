// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Formalith",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "Vault", targets: ["Vault"]),
        .executable(name: "Formalith", targets: ["Formalith"])
    ],
    dependencies: [.package(url: "https://github.com/weichsel/ZIPFoundation.git", exact: "0.9.21")],
    targets: [
        .target(name: "Vault"),
        .target(name: "Engines"),
        .target(name: "Providers"),
        .executableTarget(name: "Formalith", dependencies: ["Vault", "Engines", "Providers", "ZIPFoundation"]),
        .testTarget(name: "VaultTests", dependencies: ["Vault"]),
        .testTarget(name: "EnginesTests", dependencies: ["Engines"]),
        .testTarget(name: "ProvidersTests", dependencies: ["Providers"]),
        .testTarget(name: "FormalithTests", dependencies: ["Formalith", "Vault"])
    ],
    swiftLanguageModes: [.v5]
)
