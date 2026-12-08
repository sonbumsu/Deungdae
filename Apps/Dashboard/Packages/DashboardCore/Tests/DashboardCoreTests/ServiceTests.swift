import Foundation
import Testing
@testable import DashboardCore

@Suite("서버 통신")
struct ServiceTests {
    let url = URL(string: "https://example.com")!

    @Test("관리자 토큰을 Bearer로 붙이고 앱 목록을 읽는다")
    func appsWithBearer() async throws {
        let transport = StubTransport(.response(status: 200, json: """
        [{"bundleID":"com.example.app","name":"예제","latestVersion":"0.2.0",
          "activeInstalls30d":4,"crashesLast24h":1,"crashesLast7d":3}]
        """))
        let service = LiveDashboardService(serverURL: url, token: "secret", transport: transport)

        let apps = try await service.apps()

        #expect(apps == [AppOverview(bundleID: "com.example.app", name: "예제", latestVersion: "0.2.0",
                                     activeInstalls30d: 4, crashesLast24h: 1, crashesLast7d: 3)])
        #expect(transport.lastRequest?.headerFields[.authorization] == "Bearer secret")
        #expect(transport.lastRequest?.path == "/v1/apps")
    }

    @Test("401은 unauthorized, 404는 notFound")
    func statusMapping() async {
        let error = #"{"code":"x","message":"y"}"#
        let unauthorized = LiveDashboardService(serverURL: url, token: "t",
                                                transport: StubTransport(.response(status: 401, json: error)))
        await #expect(throws: DashboardError.unauthorized) { try await unauthorized.apps() }

        let missing = LiveDashboardService(serverURL: url, token: "t",
                                           transport: StubTransport(.response(status: 404, json: error)))
        await #expect(throws: DashboardError.notFound) { try await missing.crashGroup(id: "nope") }
    }

    @Test("연결 실패는 offline")
    func offline() async {
        let service = LiveDashboardService(serverURL: url, token: "t",
                                           transport: StubTransport(.failure(URLError(.notConnectedToInternet))))
        await #expect(throws: DashboardError.offline) { try await service.apps() }
    }

    @Test("크래시 묶음: 상태 필터를 쿼리로 보내고 날짜를 읽는다 (소수점 있어도 없어도)")
    func crashGroups() async throws {
        let transport = StubTransport(.response(status: 200, json: """
        [{"id":"g1","bundleID":"com.example.app","title":"AppModel.load()","kind":"crash","status":"open",
          "firstSeenAt":"2026-12-01T10:00:00Z","lastSeenAt":"2026-12-08T10:00:00.250Z",
          "occurrences":5,"affectedInstalls":2,"versions":["0.1.0","0.2.0"]}]
        """))
        let service = LiveDashboardService(serverURL: url, token: "t", transport: transport)

        let groups = try await service.crashGroups(bundleID: "com.example.app", status: .open)

        #expect(groups.count == 1)
        #expect(groups.first?.occurrences == 5)
        #expect(groups.first?.firstSeenAt == ISO8601DateFormatter().date(from: "2026-12-01T10:00:00Z"))
        #expect(transport.lastRequest?.path == "/v1/apps/com.example.app/crash-groups?status=open")
    }

    @Test("크래시 상세: 묶음과 프레임, 최근 보고를 합친다")
    func crashGroupDetail() async throws {
        let transport = StubTransport(.response(status: 200, json: """
        {"id":"g1","bundleID":"com.example.app","title":"AppModel.load()","kind":"hang","status":"resolved",
         "firstSeenAt":"2026-12-01T10:00:00Z","lastSeenAt":"2026-12-08T10:00:00Z",
         "occurrences":1,"affectedInstalls":1,"versions":["0.2.0"],
         "frames":[{"binary":"Example","offset":4096,"symbol":"AppModel.load()"},{"binary":"libsystem","offset":16}],
         "recentReports":[{"id":"r1","occurredAt":"2026-12-08T10:00:00Z",
           "app":{"bundleID":"com.example.app","version":"0.2.0","build":"2","platform":"macOS",
                  "osVersion":"26.1","architecture":"arm64"}}]}
        """))
        let service = LiveDashboardService(serverURL: url, token: "t", transport: transport)

        let detail = try await service.crashGroup(id: "g1")

        #expect(detail.group.kind == .hang)
        #expect(detail.group.status == .resolved)
        #expect(detail.frames.map(\.displayName) == ["AppModel.load()", "libsystem + 0x10"])
        #expect(detail.isAppFrame(detail.frames[0]))
        #expect(!detail.isAppFrame(detail.frames[1]))
        #expect(detail.recentReports.first?.osVersion == "26.1")
    }
}
