import Foundation
import Testing
@testable import LighthouseSDK

@Suite("MetricKit 진단 → 크래시 보고")
struct DiagnosticTests {
    /// api/examples/crash-report.json 의 diagnostic (MXCrashDiagnostic.jsonRepresentation() 모양)
    static func diagnosticJSON() throws -> Data {
        let data = try ContractTests.exampleValue("crash-report")
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        return try JSONSerialization.data(withJSONObject: try #require(object["diagnostic"]))
    }

    @Test("진단의 메타데이터로 앱 버전·OS·칩·시그널을 채운다")
    func readsMetadata() throws {
        let current = AppInfo(bundleID: "com.sonbumsu.padmac", version: "0.2.0", build: "0.2.0",
                              platform: .macOS, osVersion: "27.0.0", architecture: .x86_64)
        let at = Date(timeIntervalSince1970: 1_800_000_000)
        let report = try CrashReport.fromDiagnostic(try Self.diagnosticJSON(), kind: .crash, occurredAt: at,
                                                    installID: UUID(), currentApp: current)
        // 크래시는 업데이트 전 버전에서 났다
        #expect(report.app.version == "0.1.0")
        #expect(report.app.build == "0.1.0")
        #expect(report.app.osVersion == "26.6.2")
        #expect(report.app.architecture == .arm64) // arm64e
        #expect(report.app.bundleID == current.bundleID)
        #expect(report.signal == 11)
        #expect(report.exceptionType == 1)
        #expect(report.exceptionCode == 0)
        #expect(report.occurredAt == at)
    }

    @Test("같은 진단은 같은 id (MetricKit이 다시 넘겨도 서버가 한 번만 센다)")
    func stableID() throws {
        let json = try Self.diagnosticJSON()
        let make = { (kind: CrashKind) in
            try CrashReport.fromDiagnostic(json, kind: kind, occurredAt: Date(), installID: UUID(), currentApp: .fixture())
        }
        #expect(try make(.crash).id == make(.crash).id)
        #expect(try make(.crash).id != make(.hang).id)
    }

    @Test("만든 보고가 서버 명세 모양 그대로 인코딩된다")
    func encodesLikeSpec() throws {
        let report = try CrashReport.fromDiagnostic(try Self.diagnosticJSON(), kind: .crash, occurredAt: Date(),
                                                    installID: UUID(), currentApp: .fixture())
        let object = try #require(try JSONSerialization.jsonObject(with: Lighthouse.makeEncoder().encode(report)) as? [String: Any])
        for key in ["id", "installID", "app", "occurredAt", "kind", "diagnostic"] {
            #expect(object[key] != nil, "\(key)가 없어요")
        }
    }

    @Test("OS 버전 문자열에서 숫자만", arguments: [
        ("macOS 26.6.2 (25G72)", "26.6.2"), ("iPhone OS 18.1 (22B83)", "18.1"), ("26.0", "26.0"),
    ])
    func osVersion(_ input: String, _ expected: String) {
        #expect(CrashReport.versionNumber(in: input) == expected)
    }

    @Test("메타데이터가 없으면 지금 앱 정보를 쓴다")
    func missingMetadata() throws {
        let report = try CrashReport.fromDiagnostic(Data(#"{"callStackTree":{}}"#.utf8), kind: .hang,
                                                    occurredAt: Date(), installID: UUID(), currentApp: .fixture())
        #expect(report.app == .fixture())
        #expect(report.signal == nil)
    }
}

@Suite("새 버전 확인")
struct UpdateCheckTests {
    static func releaseJSON() throws -> Data { try ContractTests.exampleValue("release-info") }

    @Test("새 버전이 있으면 정보를 준다, 질의에 플랫폼·칩·지금 버전을 담는다")
    func newer() async throws {
        let transport = FakeTransport([.status(200, body: try Self.releaseJSON())])
        let release = try await makeClient(transport).latestRelease(for: .fixture())
        #expect(release?.version != nil)

        let url = try #require(transport.requests.first?.url)
        let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        #expect(components.path == "/v1/apps/com.sonbumsu.padmac/releases/latest")
        let query = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        #expect(query == ["platform": "macOS", "architecture": "arm64", "currentVersion": "0.1.0"])
        #expect(transport.requests.first?.httpMethod == "GET")
    }

    @Test("이미 최신이면 nil")
    func upToDate() async throws {
        #expect(try await makeClient(FakeTransport([.status(204)])).latestRelease(for: .fixture()) == nil)
    }

    @Test("오류 응답", arguments: [
        (401, UpdateCheckError.unauthorized), (404, .appNotRegistered), (500, .unexpectedStatus(500)),
    ])
    func errors(_ status: Int, _ expected: UpdateCheckError) async {
        await #expect(throws: expected) {
            try await makeClient(FakeTransport([.status(status)])).latestRelease(for: .fixture())
        }
    }

    @Test("이 OS에서 설치할 수 있는지", arguments: [
        ("14.0", "26.0.0", true), ("26.0", "26.0.0", true), ("26.1", "26.0.9", false),
        ("13", "13.0.1", true), ("이상한값", "26.0.0", true),
    ])
    func supportsOS(_ minimum: String, _ current: String, _ expected: Bool) throws {
        var release = try Lighthouse.makeDecoder().decode(ReleaseInfo.self, from: try Self.releaseJSON())
        release.minimumOSVersion = minimum
        #expect(release.supports(osVersion: current) == expected)
    }
}

@Suite("응답 분류")
struct UploadResultTests {
    @Test("상태 코드별로 지울지 다시 보낼지", arguments: [
        (202, UploadResult.accepted), (400, .rejected), (413, .rejected), (401, .unauthorized),
        (500, .retryLater(after: nil)), (503, .retryLater(after: nil)), (429, .retryLater(after: nil)),
    ])
    func classify(_ status: Int, _ expected: UploadResult) {
        let response = HTTPURLResponse(url: URL(string: "https://x")!, statusCode: status, httpVersion: nil, headerFields: nil)!
        #expect(APIClient.classify(response) == expected)
    }
}
