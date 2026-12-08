import Foundation
import Observation

/// "캐시 먼저, 그다음 서버" 를 한 곳에서. 화면마다 이걸 하나씩 들고 있다.
///
/// - 캐시가 있으면 바로 보여 준다 (`value`, `fetchedAt`).
/// - 서버에서 받으면 바꾸고 캐시에 쓴다.
/// - 실패하면 `error`를 남기고 이전 값은 그대로 둔다 → 화면은 "오프라인 · n분 전" 띠를 띄운다.
@MainActor
@Observable
public final class Loadable<Value: Codable & Sendable> {
    public private(set) var value: Value?
    public private(set) var fetchedAt: Date?
    public private(set) var isLoading = false
    public private(set) var error: DashboardError?

    @ObservationIgnored private let cache: ResponseCache?
    @ObservationIgnored private var generation = 0

    public init(cache: ResponseCache?) {
        self.cache = cache
    }

    /// 보여 줄 값은 있는데 최신이 아님 (서버 실패)
    public var isStale: Bool { value != nil && error != nil }

    /// 처음 열었는데 아무것도 못 받음
    public var failedWithoutValue: DashboardError? { value == nil ? error : nil }

    public func load(key: String, fetch: @Sendable () async throws(DashboardError) -> Value) async {
        generation += 1
        let current = generation
        // 열쇠가 바뀌면(기간·필터 변경) 그 열쇠의 캐시로 갈아 끼운다
        if let cached = cache?.read(Value.self, key: key) {
            value = cached.value
            fetchedAt = cached.fetchedAt
        } else {
            value = nil
            fetchedAt = nil
        }
        isLoading = true
        do {
            let fresh = try await fetch()
            guard current == generation else { return }
            let now = Date.now
            value = fresh
            fetchedAt = now
            error = nil
            cache?.write(fresh, key: key, at: now)
        } catch {
            guard current == generation else { return }
            self.error = error
        }
        isLoading = false
    }

    /// 낙관적 갱신 등 화면에서 값을 바로 바꿀 때
    public func replace(_ newValue: Value) {
        value = newValue
    }
}
