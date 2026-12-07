// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "PhotoTriage",
    platforms: [.macOS(.v13)],
    targets: [
        // 판정 로직 (CLI와 앱이 공유)
        .target(name: "PhotoCore", path: "Sources/PhotoCore"),
        // 터미널 도구
        .executableTarget(name: "PhotoTriage", dependencies: ["PhotoCore"], path: "Sources/PhotoTriage"),
        // 맥용 SwiftUI 앱
        .executableTarget(name: "PhotoTriageApp", dependencies: ["PhotoCore"], path: "Sources/PhotoTriageApp"),
    ]
)
