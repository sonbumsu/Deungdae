import Foundation
import HTTPTypes
import LighthouseAPI
import OpenAPIRuntime
import OpenAPIURLSession

/// 대시보드가 서버에 묻는 네 가지. 화면 상태는 이 프로토콜만 알고, 시험에서는 가짜로 바꾼다.
public protocol DashboardService: Sendable {
    func apps() async throws(DashboardError) -> [AppOverview]
    func summary(bundleID: String, days: Int) async throws(DashboardError) -> AppSummary
    func crashGroups(bundleID: String, status: CrashGroupStatus?) async throws(DashboardError) -> [CrashGroup]
    func crashGroup(id: String) async throws(DashboardError) -> CrashGroupDetail
}

public enum DashboardError: Error, Equatable, Sendable {
    /// 토큰이 틀림 (401) → 설정 화면으로
    case unauthorized
    /// 앱이나 묶음이 없음 (404)
    case notFound
    /// 서버에 닿지 못함 → 캐시를 보여 주고 "오프라인" 표시
    case offline
    /// 그 밖의 서버 응답·해석 실패
    case server(String)

    public var message: String {
        switch self {
        case .unauthorized: "관리자 토큰이 맞지 않아요. 설정에서 다시 넣어 주세요."
        case .notFound: "서버에서 찾을 수 없어요."
        case .offline: "서버에 연결할 수 없어요. 마지막으로 받은 내용을 보여 줘요."
        case .server(let detail): "서버 오류: \(detail)"
        }
    }
}

/// 생성된 클라이언트(LighthouseAPI)로 실제 서버와 이야기한다.
public struct LiveDashboardService: DashboardService {
    private let client: Client

    public init(serverURL: URL, token: String, transport: any ClientTransport = URLSessionTransport()) {
        client = Client(
            serverURL: serverURL,
            configuration: .init(dateTranscoder: LenientISO8601()),
            transport: transport,
            middlewares: [BearerAuthMiddleware(token: token)]
        )
    }

    public func apps() async throws(DashboardError) -> [AppOverview] {
        try await call {
            switch try await client.listApps() {
            case .ok(let ok): return try ok.body.json.map(AppOverview.init)
            case .unauthorized: throw DashboardError.unauthorized
            case .undocumented(let code, _): throw DashboardError.server("HTTP \(code)")
            }
        }
    }

    public func summary(bundleID: String, days: Int) async throws(DashboardError) -> AppSummary {
        try await call {
            switch try await client.getAppSummary(path: .init(bundleID: bundleID), query: .init(days: days)) {
            case .ok(let ok): return try AppSummary(ok.body.json)
            case .unauthorized: throw DashboardError.unauthorized
            case .notFound: throw DashboardError.notFound
            case .undocumented(let code, _): throw DashboardError.server("HTTP \(code)")
            }
        }
    }

    public func crashGroups(bundleID: String, status: CrashGroupStatus?) async throws(DashboardError) -> [CrashGroup] {
        try await call {
            let query = Operations.ListCrashGroups.Input.Query(status: status.flatMap { .init(rawValue: $0.rawValue) })
            switch try await client.listCrashGroups(path: .init(bundleID: bundleID), query: query) {
            case .ok(let ok): return try ok.body.json.map(CrashGroup.init)
            case .unauthorized: throw DashboardError.unauthorized
            case .notFound: throw DashboardError.notFound
            case .undocumented(let code, _): throw DashboardError.server("HTTP \(code)")
            }
        }
    }

    public func crashGroup(id: String) async throws(DashboardError) -> CrashGroupDetail {
        try await call {
            switch try await client.getCrashGroup(path: .init(groupID: id)) {
            case .ok(let ok): return try CrashGroupDetail(ok.body.json)
            case .unauthorized: throw DashboardError.unauthorized
            case .notFound: throw DashboardError.notFound
            case .undocumented(let code, _): throw DashboardError.server("HTTP \(code)")
            }
        }
    }

    /// 생성 코드가 던지는 오류(ClientError로 감싼 URLError 등)를 DashboardError로 바꾼다.
    private func call<T>(_ body: () async throws -> T) async throws(DashboardError) -> T {
        do {
            return try await body()
        } catch let error as DashboardError {
            throw error
        } catch {
            throw DashboardError(wrapping: error)
        }
    }
}

extension DashboardError {
    init(wrapping error: any Error) {
        let underlying = (error as? ClientError)?.underlyingError ?? error
        if let urlError = underlying as? URLError {
            switch urlError.code {
            case .notConnectedToInternet, .networkConnectionLost, .cannotConnectToHost, .cannotFindHost,
                 .timedOut, .dnsLookupFailed, .dataNotAllowed, .internationalRoamingOff:
                self = .offline
                return
            default:
                break
            }
        }
        self = .server(String(describing: underlying))
    }
}

/// 모든 요청에 `Authorization: Bearer <관리자 토큰>`을 붙인다.
struct BearerAuthMiddleware: ClientMiddleware {
    let token: String

    func intercept(
        _ request: HTTPRequest, body: HTTPBody?, baseURL: URL, operationID: String,
        next: @Sendable (HTTPRequest, HTTPBody?, URL) async throws -> (HTTPResponse, HTTPBody?)
    ) async throws -> (HTTPResponse, HTTPBody?) {
        var request = request
        request.headerFields[.authorization] = "Bearer \(token)"
        return try await next(request, body, baseURL)
    }
}

// MARK: - 생성 타입 → 화면 모델

extension AppOverview {
    init(_ api: Components.Schemas.AppOverview) {
        self.init(bundleID: api.bundleID, name: api.name, latestVersion: api.latestVersion,
                  activeInstalls30d: api.activeInstalls30d, crashesLast24h: api.crashesLast24h,
                  crashesLast7d: api.crashesLast7d)
    }
}

extension AppSummary {
    init(_ api: Components.Schemas.AppSummary) {
        self.init(
            bundleID: api.bundleID, days: api.days,
            dailyActiveInstalls: api.dailyActiveInstalls.map { DailyCount(date: $0.date, count: $0.count) },
            versions: api.versions.map(Share.init), osVersions: api.osVersions.map(Share.init),
            architectures: api.architectures.map(Share.init), crashFreeInstallRate: api.crashFreeInstallRate
        )
    }
}

extension Share {
    init(_ api: Components.Schemas.Share) { self.init(key: api.key, count: api.count) }
}

extension CrashGroup {
    init(_ api: Components.Schemas.CrashGroup) {
        self.init(id: api.id, bundleID: api.bundleID, title: api.title,
                  kind: CrashKind(rawValue: api.kind.rawValue) ?? .crash,
                  status: CrashGroupStatus(rawValue: api.status.rawValue) ?? .open,
                  firstSeenAt: api.firstSeenAt, lastSeenAt: api.lastSeenAt, occurrences: api.occurrences,
                  affectedInstalls: api.affectedInstalls, versions: api.versions)
    }
}

extension CrashGroupDetail {
    init(_ api: Components.Schemas.CrashGroupDetail) {
        self.init(
            group: CrashGroup(api.value1),
            frames: api.value2.frames.map { StackFrame(binary: $0.binary, offset: $0.offset, symbol: $0.symbol) },
            recentReports: api.value2.recentReports.map {
                CrashReportSummary(id: $0.id, occurredAt: $0.occurredAt, version: $0.app.version,
                                   osVersion: $0.app.osVersion, architecture: $0.app.architecture.rawValue)
            }
        )
    }
}

/// 서버는 소수점 없는 ISO 8601을 쓰지만, 소수점이 붙어 와도 읽는다.
struct LenientISO8601: DateTranscoder {
    func encode(_ date: Date) throws -> String {
        date.formatted(.iso8601)
    }

    func decode(_ string: String) throws -> Date {
        if let date = try? Date(string, strategy: .iso8601) { return date }
        if let date = try? Date(string, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)) { return date }
        throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "날짜 형식이 아님: \(string)"))
    }
}
