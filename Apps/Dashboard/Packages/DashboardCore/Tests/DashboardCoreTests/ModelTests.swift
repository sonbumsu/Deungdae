import Foundation
import Testing
@testable import DashboardCore

@Suite("화면 상태와 캐시")
@MainActor
struct ModelTests {
    @Test("캐시가 있으면 먼저 보여 주고, 서버 값으로 바꾼 뒤 캐시에 쓴다")
    func cacheThenNetwork() async throws {
        let cache = try ResponseCache.inMemory()
        cache.write([Sample.app("a", name: "캐시")], key: CacheKey.apps, at: Sample.date)
        let service = FakeService()
        await service.set(apps: .success([Sample.app("a", name: "서버")]))

        let model = AppListModel(service: service, cache: cache)
        await model.refresh()

        #expect(model.apps.value?.first?.name == "서버")
        #expect(model.apps.error == nil)
        #expect(!model.apps.isStale)
        #expect(cache.read([AppOverview].self, key: CacheKey.apps)?.value.first?.name == "서버")
    }

    @Test("오프라인이면 캐시를 그대로 두고 stale 표시")
    func offlineKeepsCache() async throws {
        let cache = try ResponseCache.inMemory()
        cache.write([Sample.app("a", name: "캐시")], key: CacheKey.apps, at: Sample.date)
        let service = FakeService()
        await service.set(apps: .failure(.offline))

        let model = AppListModel(service: service, cache: cache)
        await model.refresh()

        #expect(model.apps.value?.first?.name == "캐시")
        #expect(model.apps.fetchedAt == Sample.date)
        #expect(model.apps.isStale)
        #expect(model.apps.failedWithoutValue == nil)
        #expect(!model.apps.isLoading)
    }

    @Test("캐시도 없고 실패하면 오류만")
    func failureWithoutCache() async throws {
        let service = FakeService()
        await service.set(apps: .failure(.unauthorized))
        let model = AppListModel(service: service, cache: try ResponseCache.inMemory())

        await model.refresh()

        #expect(model.apps.value == nil)
        #expect(model.apps.failedWithoutValue == .unauthorized)
    }

    @Test("앱 목록은 최근 크래시가 많은 순")
    func sorting() async throws {
        let service = FakeService()
        await service.set(apps: .success([
            Sample.app("a", name: "가", last24h: 0, last7d: 5),
            Sample.app("b", name: "나", last24h: 2),
            Sample.app("c", name: "다"),
            Sample.app("d", name: "라", last24h: 2, last7d: 9),
        ]))
        let model = AppListModel(service: service, cache: nil)

        await model.refresh()

        #expect(model.sortedApps.map(\.bundleID) == ["d", "b", "a", "c"])
        #expect(model.totalCrashesLast24h == 4)
    }

    @Test("기간·필터를 바꾸면 그 값으로 다시 묻고, 열쇠별로 캐시한다")
    func detailRefetchesWithFilters() async throws {
        let cache = try ResponseCache.inMemory()
        let service = FakeService()
        await service.set(groups: .success([Sample.group("g1")]))
        let model = AppDetailModel(bundleID: "com.example.app", service: service, cache: cache)

        await model.refresh()
        model.days = 7
        model.statusFilter = nil
        await model.refresh()

        #expect(await service.requestedDays == [30, 7])
        #expect(await service.requestedStatuses == [.open, nil])
        #expect(cache.read(AppSummary.self, key: CacheKey.summary("com.example.app", days: 30)) != nil)
        #expect(cache.read([CrashGroup].self, key: CacheKey.crashGroups("com.example.app", status: nil)) != nil)
        #expect(model.crashFreeText == "99.5%")
    }

    @Test("토큰 오류는 상세 화면에서도 알아챈다")
    func detailUnauthorized() async throws {
        let service = FakeService()
        await service.set(summary: .failure(.unauthorized))
        let model = AppDetailModel(bundleID: "x", service: service, cache: nil)

        await model.refresh()

        #expect(model.isUnauthorized)
    }

    @Test("위젯 요약: 합계와 크래시 있는 앱만 많은 순")
    func digest() {
        let digest = CrashDigest(apps: [
            Sample.app("a", name: "가", last24h: 1),
            Sample.app("b", name: "나"),
            Sample.app("c", name: "다", last24h: 3),
        ])

        #expect(digest.total == 4)
        #expect(digest.appCount == 3)
        #expect(digest.apps.map(\.bundleID) == ["c", "a"])
    }

    @Test("자격 증명: 저장·읽기·지우기")
    func credentials() throws {
        let store = InMemoryCredentialStore()
        #expect(store.load() == nil)
        try store.save(Credentials(serverURL: Credentials.defaultServerURL, token: "t"))
        #expect(store.load()?.token == "t")
        store.clear()
        #expect(store.load() == nil)
    }
}
