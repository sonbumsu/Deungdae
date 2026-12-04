// swift-tools-version: 6.0
import PackageDescription

// 외부 의존성 0개 (docs/ARCHITECTURE.md D2): Sources/LighthouseSDK 폴더를 swiftc에 그대로 넘겨도 빌드돼야 한다.
let package = Package(
    name: "LighthouseSDK",
    platforms: [.macOS(.v13), .iOS(.v16)],
    products: [
        .library(name: "LighthouseSDK", targets: ["LighthouseSDK"]),
    ],
    targets: [
        .target(name: "LighthouseSDK"),
        .testTarget(name: "LighthouseSDKTests", dependencies: ["LighthouseSDK"]),
    ]
)
