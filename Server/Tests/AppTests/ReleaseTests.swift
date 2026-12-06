@testable import App
import Testing
import VaporTesting

extension ServerTests {
    @Suite("릴리스 등록 · 새 버전 확인")
    struct Releases {
        static let latestPath = "/v1/apps/com.sonbumsu.padmac/releases/latest"
        static let releasesPath = "/v1/apps/com.sonbumsu.padmac/releases"

        static func release(_ version: String, architectures: [Components.Schemas.Architecture] = [.arm64, .x8664]) -> Components.Schemas.ReleaseInfo {
            .init(
                version: version, build: version, publishedAt: Date(), minimumOSVersion: "13.0",
                architectures: architectures,
                downloadURL: "https://github.com/sonbumsu/PadMac/releases/download/v\(version)/PadMac.zip",
                sha256: String(repeating: "a", count: 64))
        }

        static func register(_ app: Application, _ info: Components.Schemas.ReleaseInfo) async throws -> TestingHTTPResponse {
            try await app.testing().sendRequest(.POST, releasesPath, headers: TestSupport.adminHeaders, body: try TestSupport.json(info))
        }

        static func latest(_ app: Application, current: String, architecture: String = "arm64", platform: String = "macOS") async throws -> TestingHTTPResponse {
            try await app.testing().sendRequest(
                .GET, "\(latestPath)?platform=\(platform)&architecture=\(architecture)&currentVersion=\(current)",
                headers: TestSupport.ingestHeaders())
        }

        @Test("관리자 토큰이 없거나 틀리면 401")
        func adminTokenRequired() async throws {
            try await withServer { app in
                let body = try TestSupport.example("release-info")
                let none = try await app.testing().sendRequest(.POST, Self.releasesPath, headers: ["Content-Type": "application/json"], body: body)
                #expect(none.status == .unauthorized)
                #expect(none.errorCode == "invalid_token")

                let wrong = try await app.testing().sendRequest(
                    .POST, Self.releasesPath,
                    headers: ["Authorization": "Bearer \(String(repeating: "x", count: 40))", "Content-Type": "application/json"], body: body)
                #expect(wrong.status == .unauthorized)

                // 수집용 키로는 관리 API를 못 쓴다
                let ingestKey = try await app.testing().sendRequest(.POST, Self.releasesPath, headers: TestSupport.ingestHeaders(), body: body)
                #expect(ingestKey.status == .unauthorized)
            }
        }

        @Test("예시 릴리스를 등록하고, 같은 버전은 409")
        func registerExample() async throws {
            try await withServer { app in
                let created = try await app.testing().sendRequest(
                    .POST, Self.releasesPath, headers: TestSupport.adminHeaders, body: try TestSupport.example("release-info"))
                #expect(created.status == .created)
                #expect(try created.decode(Components.Schemas.ReleaseInfo.self).version == "0.2.0")

                let again = try await app.testing().sendRequest(
                    .POST, Self.releasesPath, headers: TestSupport.adminHeaders, body: try TestSupport.example("release-info"))
                #expect(again.status == .conflict)
                #expect(again.errorCode == "release_exists")
            }
        }

        @Test("등록되지 않은 앱이면 404")
        func unknownApp() async throws {
            try await withServer { app in
                let res = try await app.testing().sendRequest(
                    .POST, "/v1/apps/com.example.nope/releases", headers: TestSupport.adminHeaders, body: try TestSupport.example("release-info"))
                #expect(res.status == .notFound)
                #expect(res.errorCode == "app_not_found")
            }
        }

        @Test("형식이 틀린 릴리스는 400", arguments: [
            ("1.0-beta", "a", "https://x.com/a.zip", "invalid_version"),
            ("1.0.0", "A", "https://x.com/a.zip", "invalid_sha256"),
            ("1.0.0", "a", "http://x.com/a.zip", "invalid_download_url"),
        ])
        func invalidRelease(version: String, shaChar: String, url: String, code: String) async throws {
            try await withServer { app in
                var info = Self.release(version)
                info.sha256 = String(repeating: shaChar, count: 64)
                info.downloadURL = url
                let res = try await Self.register(app, info)
                #expect(res.status == .badRequest)
                #expect(res.errorCode == code)
            }
        }

        @Test("지금보다 새 버전이 있으면 200, 최신이면 204")
        func latestRelease() async throws {
            try await withServer { app in
                #expect(try await Self.latest(app, current: "0.1.0").status == .noContent) // 릴리스 없음

                _ = try await Self.register(app, Self.release("0.9.0"))
                _ = try await Self.register(app, Self.release("0.10.0")) // 문자열로는 "0.9.0"보다 작다

                let newer = try await Self.latest(app, current: "0.1.0")
                #expect(newer.status == .ok)
                #expect(try newer.decode(Components.Schemas.ReleaseInfo.self).version == "0.10.0")

                #expect(try await Self.latest(app, current: "0.10.0").status == .noContent)
                #expect(try await Self.latest(app, current: "0.10").status == .noContent) // 0.10 == 0.10.0
                #expect(try await Self.latest(app, current: "0.1.0", platform: "iOS").status == .noContent)
            }
        }

        @Test("기기의 칩을 지원하는 릴리스만 알려 준다")
        func architectureFilter() async throws {
            try await withServer { app in
                _ = try await Self.register(app, Self.release("1.0.0"))
                _ = try await Self.register(app, Self.release("2.0.0", architectures: [.arm64]))

                let intel = try await Self.latest(app, current: "0.1.0", architecture: "x86_64")
                #expect(try intel.decode(Components.Schemas.ReleaseInfo.self).version == "1.0.0")
                let appleSilicon = try await Self.latest(app, current: "0.1.0", architecture: "arm64")
                #expect(try appleSilicon.decode(Components.Schemas.ReleaseInfo.self).version == "2.0.0")
            }
        }

        @Test("다른 앱의 키로는 404")
        func otherAppsKey() async throws {
            try await withServer { app in
                let res = try await app.testing().sendRequest(
                    .GET, "\(Self.latestPath)?platform=macOS&architecture=arm64&currentVersion=0.1.0",
                    headers: TestSupport.ingestHeaders(TestSupport.otherKey))
                #expect(res.status == .notFound)
            }
        }
    }
}

@Suite("버전 비교")
struct AppVersionTests {
    @Test func ordering() throws {
        let v = { (s: String) in try #require(AppVersion(s)) }
        #expect(try v("0.10.0") > v("0.9.0"))
        #expect(try v("1.2") == v("1.2.0"))
        #expect(try v("2") > v("1.99.99"))
        #expect(AppVersion("1.0-beta") == nil)
        #expect(AppVersion("") == nil)
        #expect(AppVersion("1..0") == nil)
    }
}
