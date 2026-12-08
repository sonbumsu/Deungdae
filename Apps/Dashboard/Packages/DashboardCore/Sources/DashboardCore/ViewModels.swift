import Foundation
import Observation

/// 첫 화면: 앱 목록
@MainActor
@Observable
public final class AppListModel {
    public let apps: Loadable<[AppOverview]>
    @ObservationIgnored private let service: any DashboardService

    public init(service: any DashboardService, cache: ResponseCache?) {
        self.service = service
        apps = Loadable(cache: cache)
    }

    public func refresh() async {
        let service = service
        await apps.load(key: CacheKey.apps) { () throws(DashboardError) in try await service.apps() }
    }

    /// 크래시가 많은 앱이 위로, 같으면 이름순
    public var sortedApps: [AppOverview] {
        (apps.value ?? []).sorted {
            ($0.crashesLast24h, $0.crashesLast7d, $1.name) > ($1.crashesLast24h, $1.crashesLast7d, $0.name)
        }
    }

    public var totalCrashesLast24h: Int { (apps.value ?? []).reduce(0) { $0 + $1.crashesLast24h } }
}

/// 앱 상세: 요약(차트) + 크래시 묶음
@MainActor
@Observable
public final class AppDetailModel {
    public static let periods = [7, 30, 90]

    public let bundleID: String
    public var days = 30
    public var statusFilter: CrashGroupStatus? = .open
    public let summary: Loadable<AppSummary>
    public let crashGroups: Loadable<[CrashGroup]>
    @ObservationIgnored private let service: any DashboardService

    public init(bundleID: String, service: any DashboardService, cache: ResponseCache?) {
        self.bundleID = bundleID
        self.service = service
        summary = Loadable(cache: cache)
        crashGroups = Loadable(cache: cache)
    }

    public func refresh() async {
        async let summary: Void = refreshSummary()
        async let groups: Void = refreshCrashGroups()
        _ = await (summary, groups)
    }

    public func refreshSummary() async {
        let (service, bundleID, days) = (service, bundleID, days)
        await summary.load(key: CacheKey.summary(bundleID, days: days)) { () throws(DashboardError) in
            try await service.summary(bundleID: bundleID, days: days)
        }
    }

    public func refreshCrashGroups() async {
        let (service, bundleID, status) = (service, bundleID, statusFilter)
        await crashGroups.load(key: CacheKey.crashGroups(bundleID, status: status)) { () throws(DashboardError) in
            try await service.crashGroups(bundleID: bundleID, status: status)
        }
    }

    /// 둘 중 하나라도 토큰 오류면 설정으로 보내야 한다
    public var isUnauthorized: Bool {
        summary.error == .unauthorized || crashGroups.error == .unauthorized
    }

    /// 크래시 없는 설치 비율 "99.2%"
    public var crashFreeText: String? {
        guard let rate = summary.value?.crashFreeInstallRate else { return nil }
        return rate.formatted(.percent.precision(.fractionLength(0...1)))
    }
}

/// 크래시 묶음 상세
@MainActor
@Observable
public final class CrashGroupModel {
    public let groupID: String
    public let detail: Loadable<CrashGroupDetail>
    @ObservationIgnored private let service: any DashboardService

    public init(groupID: String, service: any DashboardService, cache: ResponseCache?) {
        self.groupID = groupID
        self.service = service
        detail = Loadable(cache: cache)
    }

    public func refresh() async {
        let (service, id) = (service, groupID)
        await detail.load(key: CacheKey.crashGroup(id)) { () throws(DashboardError) in
            try await service.crashGroup(id: id)
        }
    }
}

/// 위젯: 최근 24시간 크래시
public struct CrashDigest: Codable, Hashable, Sendable {
    public struct Entry: Codable, Hashable, Sendable, Identifiable {
        public var bundleID: String
        public var name: String
        public var crashes: Int
        public var id: String { bundleID }
    }

    public var total: Int
    /// 크래시가 있는 앱만, 많은 순
    public var apps: [Entry]
    public var appCount: Int

    public init(apps: [AppOverview]) {
        total = apps.reduce(0) { $0 + $1.crashesLast24h }
        appCount = apps.count
        self.apps = apps
            .filter { $0.crashesLast24h > 0 }
            .sorted { ($0.crashesLast24h, $1.name) > ($1.crashesLast24h, $0.name) }
            .map { Entry(bundleID: $0.bundleID, name: $0.name, crashes: $0.crashesLast24h) }
    }
}
