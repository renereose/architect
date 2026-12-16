// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Architect",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/migueldeicaza/SwiftTerm", from: "1.99.6")  // 1.99 added the GPU renderer
    ],
    targets: [
        .executableTarget(name: "Architect", dependencies: ["SwiftTerm"], path: "Sources/Architect",
                          resources: [.copy("Resources/monaco")])
    ]
)
