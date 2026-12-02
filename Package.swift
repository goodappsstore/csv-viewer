// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "CSVViewer",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "CSVViewer", targets: ["CSVViewer"])
    ],
    targets: [
        .executableTarget(
            name: "CSVViewer",
            path: "Sources/CSVViewer"
        )
    ]
)
