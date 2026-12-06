@testable import App
import Testing
import VaporTesting

extension ServerTests {
    @Suite("관리 API: 앱 목록 · 요약")
    struct Admin {
        /// 설치 3개: A(0.2.0, 오늘·어제), B(0.1.0, 오늘), C(0.2.0, Intel, 3일 전). A는 크래시 1번, B는 멈춤 1번.
        static func seed(_ app: Application) async throws {
            let day: TimeInterval = 86_400
            let now = Date()
            let a = UUID().uuidString, b = UUID().uuidString, c = UUID().uuidString
            let batches: [(String, Components.Schemas.AppInfo, [Date])] = [
                (a, .padmac(version: "0.1.0"), [now.addingTimeInterval(-1 * day - 60)]),
                (a, .padmac(version: "0.2.0"), [now.addingTimeInterval(-60)]),
                (b, .padmac(version: "0.1.0", os: "15.7"), [now.addingTimeInterval(-60), now.addingTimeInterval(-61)]),
                (c, .padmac(version: "0.2.0", architecture: .x8664), [now.addingTimeInterval(-3 * day)]),
            ]
            for (install, info, dates) in batches {
                let batch = Components.Schemas.EventBatch(
                    installID: install, app: info,
                    events: dates.map { .init(id: UUID().uuidString, _type: .launch, occurredAt: $0) })
                let res = try await app.testing().sendRequest(.POST, "/v1/events", headers: TestSupport.ingestHeaders(), body: try TestSupport.json(batch))
                #expect(res.status == .accepted)
            }
            for (install, kind) in [(a, Components.Schemas.CrashKind.crash), (b, .hang)] {
                let report = Components.Schemas.CrashReport(
                    id: UUID().uuidString, installID: install, app: .padmac(version: "0.2.0"),
                    occurredAt: now.addingTimeInterval(-30), kind: kind,
                    diagnostic: .init(additionalProperties: try .init(unvalidatedValue: ["callStackTree": [String: String]()])))
                let res = try await app.testing().sendRequest(.POST, "/v1/crashes", headers: TestSupport.ingestHeaders(), body: try TestSupport.json(report))
                #expect(res.status == .accepted)
            }
            _ = try await ServerTests.Releases.register(app, ServerTests.Releases.release("0.10.0"))
            _ = try await ServerTests.Releases.register(app, ServerTests.Releases.release("0.9.0"))
        }

        @Test("앱 목록: 30일 활성 설치, 7일 크래시, 최신 버전")
        func listApps() async throws {
            try await withServer { app in
                try await Self.seed(app)
                let res = try await app.testing().sendRequest(.GET, "/v1/apps", headers: TestSupport.adminHeaders)
                #expect(res.status == .ok)
                let apps = try res.decode([Components.Schemas.AppOverview].self)
                #expect(apps.map(\.name) == ["베일", "패드맥"])

                let padmac = try #require(apps.first { $0.bundleID == "com.sonbumsu.padmac" })
                #expect(padmac.activeInstalls30d == 3)
                #expect(padmac.crashesLast7d == 2) // 크래시 + 멈춤
                #expect(padmac.latestVersion == "0.10.0")

                let veil = try #require(apps.first { $0.bundleID == "com.sonbumsu.veil" })
                #expect(veil.activeInstalls30d == 0)
                #expect(veil.latestVersion == nil)
            }
        }

        @Test("요약: 날마다 설치 수, 분포는 설치마다 최근 버전, 크래시 없는 비율")
        func summary() async throws {
            try await withServer { app in
                try await Self.seed(app)
                let res = try await app.testing().sendRequest(.GET, "/v1/apps/com.sonbumsu.padmac/summary?days=7", headers: TestSupport.adminHeaders)
                #expect(res.status == .ok)
                let summary = try res.decode(Components.Schemas.AppSummary.self)

                #expect(summary.days == 7)
                #expect(summary.dailyActiveInstalls.count == 7)
                #expect(summary.dailyActiveInstalls.map(\.count).reduce(0, +) == 4) // A 2일 + B 1일 + C 1일
                #expect(summary.dailyActiveInstalls.map(\.date) == summary.dailyActiveInstalls.map(\.date).sorted())

                // A는 0.1.0 → 0.2.0으로 업데이트했으므로 0.2.0으로만 센다
                #expect(summary.versions.map { "\($0.key)=\($0.count)" } == ["0.2.0=2", "0.1.0=1"])
                #expect(summary.architectures.map { "\($0.key)=\($0.count)" } == ["arm64=2", "x86_64=1"])
                #expect(summary.osVersions.map { "\($0.key)=\($0.count)" } == ["26.6.2=2", "15.7=1"])

                // 크래시는 A만 (B의 멈춤은 빼고 센다) → 3개 중 2개
                #expect(abs(summary.crashFreeInstallRate - 2.0 / 3.0) < 0.0001)
            }
        }

        @Test("데이터가 없으면 0으로 채우고 크래시 없는 비율은 1")
        func emptySummary() async throws {
            try await withServer { app in
                let res = try await app.testing().sendRequest(.GET, "/v1/apps/com.sonbumsu.veil/summary", headers: TestSupport.adminHeaders)
                let summary = try res.decode(Components.Schemas.AppSummary.self)
                #expect(summary.days == 30)
                #expect(summary.dailyActiveInstalls.count == 30)
                #expect(summary.dailyActiveInstalls.allSatisfy { $0.count == 0 })
                #expect(summary.versions.isEmpty)
                #expect(summary.crashFreeInstallRate == 1)
            }
        }

        @Test("없는 앱의 요약은 404")
        func unknownApp() async throws {
            try await withServer { app in
                let res = try await app.testing().sendRequest(.GET, "/v1/apps/com.example.nope/summary", headers: TestSupport.adminHeaders)
                #expect(res.status == .notFound)
            }
        }

        @Test("크래시 묶음은 아직 501")
        func crashGroupsNotImplemented() async throws {
            try await withServer { app in
                let res = try await app.testing().sendRequest(.GET, "/v1/apps/com.sonbumsu.padmac/crash-groups", headers: TestSupport.adminHeaders)
                #expect(res.status == .notImplemented)
                #expect(res.errorCode == "not_implemented")
            }
        }
    }
}
