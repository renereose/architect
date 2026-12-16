// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Architect",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/migueldeicaza/SwiftTerm", from: "1.2.0")
    ],
    targets: [
        .executableTarget(name: "Architect", dependencies: ["SwiftTerm"], path: "Sources/Architect",
                          resources: [.copy("Resources/monaco")])
    ]
)
