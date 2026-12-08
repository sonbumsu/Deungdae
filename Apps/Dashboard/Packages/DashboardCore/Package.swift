// swift-tools-version: 6.0
import PackageDescription

// 대시보드 앱과 위젯이 같이 쓰는 코드. 화면(SwiftUI)은 앱 쪽에 있고, 여기는 맥에서 `swift test`로 시험할 수 있는 것만.
// - LighthouseAPI: api/openapi.yaml에서 만든 클라이언트 (scripts/generate-dashboard-client.sh, D1·D8)
// - DashboardCore: 모델 · 서버 통신 · SwiftData 캐시 · 화면 상태 (docs/ARCHITECTURE.md D12)
let package = Package(
    name: "DashboardCore",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "DashboardCore", targets: ["DashboardCore"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-openapi-runtime.git", from: "1.13.0"),
        .package(url: "https://github.com/apple/swift-openapi-urlsession.git", from: "1.1.0"),
    ],
    targets: [
        .target(
            name: "LighthouseAPI",
            dependencies: [.product(name: "OpenAPIRuntime", package: "swift-openapi-runtime")]
        ),
        .target(
            name: "DashboardCore",
            dependencies: [
                "LighthouseAPI",
                .product(name: "OpenAPIRuntime", package: "swift-openapi-runtime"),
                .product(name: "OpenAPIURLSession", package: "swift-openapi-urlsession"),
            ]
        ),
        .testTarget(name: "DashboardCoreTests", dependencies: ["DashboardCore", "LighthouseAPI"]),
    ]
)
