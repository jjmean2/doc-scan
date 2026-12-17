// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "doc-scan",
    platforms: [.macOS(.v13)],  // CIDocumentEnhancer는 macOS 13+
    products: [
        .executable(name: "doc-scan", targets: ["DocScan"])
    ],
    targets: [
        .executableTarget(name: "DocScan")
    ]
)
