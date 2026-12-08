import Foundation
import HTTPTypes
import OpenAPIRuntime
@testable import DashboardCore

enum Sample {
    static let date = Date(timeIntervalSince1970: 1_796_000_000)

    static func app(_ bundleID: String, name: String, last24h: Int = 0, last7d: Int = 0) -> AppOverview {
        AppOverview(bundleID: bundleID, name: name, latestVersion: "0.2.0", activeInstalls30d: 3,
                    crashesLast24h: last24h, crashesLast7d: last7d)
    }

    static func group(_ id: String, status: CrashGroupStatus = .open) -> CrashGroup {
        CrashGroup(id: id, bundleID: "com.example.app", title: "AppModel.load()", kind: .crash, status: status,
                   firstSeenAt: date, lastSeenAt: date, occurrences: 2, affectedInstalls: 1, versions: ["0.2.0"])
    }

    static let summary = AppSummary(
        bundleID: "com.example.app", days: 30,
        dailyActiveInstalls: [DailyCount(date: "2026-12-07", count: 2)],
        versions: [Share(key: "0.2.0", count: 2)], osVersions: [Share(key: "26.1", count: 2)],
        architectures: [Share(key: "arm64", count: 2)], crashFreeInstallRate: 0.995
    )
}

/// 응답을 정해 둘 수 있는 가짜 서비스
actor FakeService: DashboardService {
    var appsResult: Result<[AppOverview], DashboardError> = .success([])
    var summaryResult: Result<AppSummary, DashboardError> = .success(Sample.summary)
    var groupsResult: Result<[CrashGroup], DashboardError> = .success([])
    private(set) var requestedDays: [Int] = []
    private(set) var requestedStatuses: [CrashGroupStatus?] = []

    func set(apps: Result<[AppOverview], DashboardError>) { appsResult = apps }
    func set(groups: Result<[CrashGroup], DashboardError>) { groupsResult = groups }
    func set(summary: Result<AppSummary, DashboardError>) { summaryResult = summary }

    func apps() async throws(DashboardError) -> [AppOverview] { try appsResult.get() }

    func summary(bundleID: String, days: Int) async throws(DashboardError) -> AppSummary {
        requestedDays.append(days)
        return try summaryResult.get()
    }

    func crashGroups(bundleID: String, status: CrashGroupStatus?) async throws(DashboardError) -> [CrashGroup] {
        requestedStatuses.append(status)
        return try groupsResult.get()
    }

    func crashGroup(id: String) async throws(DashboardError) -> CrashGroupDetail {
        CrashGroupDetail(group: Sample.group(id), frames: [], recentReports: [])
    }
}

/// 생성 클라이언트 아래에 끼우는 가짜 HTTP. 받은 요청을 기록하고 정해 둔 응답을 돌려준다.
final class StubTransport: ClientTransport, @unchecked Sendable {
    enum Reply {
        case response(status: Int, json: String)
        case failure(any Error)
    }

    private let lock = NSLock()
    private var reply: Reply
    private(set) var requests: [HTTPRequest] = []

    init(_ reply: Reply) { self.reply = reply }

    var lastRequest: HTTPRequest? { lock.withLock { requests.last } }

    func send(_ request: HTTPRequest, body: HTTPBody?, baseURL: URL, operationID: String) async throws
        -> (HTTPResponse, HTTPBody?) {
        let reply = lock.withLock {
            requests.append(request)
            return self.reply
        }
        switch reply {
        case .failure(let error):
            throw error
        case .response(let status, let json):
            var response = HTTPResponse(status: .init(code: status))
            response.headerFields[.contentType] = "application/json"
            return (response, HTTPBody(json))
        }
    }
}
