@testable import App
import Fluent
import Foundation
import Testing
import VaporTesting

/// 모든 서버 테스트는 같은 테스트 DB를 비우고 다시 쓰므로 하나씩 차례로 돌린다.
/// 하위 스위트는 `extension ServerTests`에 둔다.
@Suite(.serialized)
struct ServerTests {}

enum TestSupport {
    static let adminToken = String(repeating: "t", count: 40)
    static let padmacKey = "lh_test_padmac"
    static let otherKey = "lh_test_other"

    /// 기본값은 Server/compose.yaml의 PostgreSQL. CI는 TEST_DATABASE_URL로 바꾼다.
    static func settings(ingestRequestsPerMinute: Int = 10_000, maxRequestBodyBytes: Int = 1 << 20) -> Settings {
        Settings(
            databaseURL: ProcessInfo.processInfo.environment["TEST_DATABASE_URL"]
                ?? "postgres://lighthouse:lighthouse@localhost:5432/lighthouse_test",
            adminToken: adminToken,
            ingestRequestsPerMinute: ingestRequestsPerMinute,
            maxRequestBodyBytes: maxRequestBodyBytes
        )
    }

    /// 등대/ (이 파일에서 네 단계 위)
    static let repoRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    /// api/examples/<name>.json 의 "value" — SDK 테스트와 같은 예시를 서버에도 그대로 보낸다.
    static func example(_ name: String) throws -> ByteBuffer {
        let url = repoRoot.appendingPathComponent("api/examples/\(name).json")
        let object = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
        return ByteBuffer(data: try JSONSerialization.data(withJSONObject: object["value"]!))
    }

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    static func json(_ value: some Encodable) throws -> ByteBuffer {
        ByteBuffer(data: try encoder.encode(value))
    }

    static func ingestHeaders(_ key: String = padmacKey) -> HTTPHeaders {
        ["X-Lighthouse-Key": key, "Content-Type": "application/json"]
    }

    static var adminHeaders: HTTPHeaders {
        ["Authorization": "Bearer \(adminToken)", "Content-Type": "application/json"]
    }
}

/// 테스트 DB를 비우고 스키마를 다시 만든 뒤, 패드맥과 다른 앱 하나를 등록한 서버로 `body`를 돌린다.
func withServer(
    _ settings: Settings = TestSupport.settings(),
    _ body: (Application) async throws -> Void
) async throws {
    try await withApp(configure: { app in
        try await configure(app, settings: settings)
        try await app.autoRevert()
        try await app.autoMigrate()
        try await RegisteredApp(bundleID: "com.sonbumsu.padmac", name: "패드맥", ingestKey: TestSupport.padmacKey)
            .create(on: app.db)
        try await RegisteredApp(bundleID: "com.sonbumsu.veil", name: "베일", ingestKey: TestSupport.otherKey)
            .create(on: app.db)
    }, body)
}

extension TestingHTTPResponse {
    func decode<T: Decodable>(_ type: T.Type) throws -> T {
        try TestSupport.decoder.decode(T.self, from: Data(buffer: body))
    }

    /// 명세의 Error 응답에서 code
    var errorCode: String? {
        try? decode(Components.Schemas._Error.self).code
    }
}

extension Components.Schemas.AppInfo {
    static func padmac(version: String = "0.1.0", os: String = "26.6.2", architecture: Components.Schemas.Architecture = .arm64) -> Self {
        .init(bundleID: "com.sonbumsu.padmac", version: version, build: version, platform: .macOS, osVersion: os, architecture: architecture)
    }
}
