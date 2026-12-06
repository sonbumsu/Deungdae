// swift-tools-version: 6.0
import PackageDescription

// 등대 서버. Sources/App/Generated는 api/openapi.yaml에서 만든 코드다 (scripts/generate-server.sh, docs/ARCHITECTURE.md D8).
let package = Package(
    name: "LighthouseServer",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/vapor/vapor.git", from: "4.122.0"),
        .package(url: "https://github.com/vapor/fluent.git", from: "4.13.0"),
        .package(url: "https://github.com/vapor/fluent-postgres-driver.git", from: "2.14.0"),
        .package(url: "https://github.com/apple/swift-openapi-runtime.git", from: "1.13.0"),
        .package(url: "https://github.com/swift-server/swift-openapi-vapor.git", from: "1.2.0"),
        // 빌드에는 쓰지 않고, 명세에서 코드를 만들 때만 `swift run swift-openapi-generator`로 쓴다.
        .package(url: "https://github.com/apple/swift-openapi-generator.git", from: "1.14.0"),
    ],
    targets: [
        .executableTarget(
            name: "App",
            dependencies: [
                .product(name: "Vapor", package: "vapor"),
                .product(name: "Fluent", package: "fluent"),
                .product(name: "FluentPostgresDriver", package: "fluent-postgres-driver"),
                .product(name: "OpenAPIRuntime", package: "swift-openapi-runtime"),
                .product(name: "OpenAPIVapor", package: "swift-openapi-vapor"),
            ]
        ),
        .testTarget(
            name: "AppTests",
            dependencies: [
                .target(name: "App"),
                .product(name: "VaporTesting", package: "vapor"),
            ]
        ),
    ]
)
