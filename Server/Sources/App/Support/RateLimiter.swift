import Foundation

/// 수집용 키별 요청 수 제한 (토큰 버킷).
/// 1분에 `requestsPerMinute`개까지 몰아서 보낼 수 있고, 그 뒤로는 같은 속도로 다시 채워진다.
/// 서버 한 대 기준이라 메모리에 둔다. 서버를 여러 대로 늘리면 PostgreSQL이나 Redis로 옮겨야 한다.
actor RateLimiter {
    private struct Bucket {
        var tokens: Double
        var updatedAt: ContinuousClock.Instant
    }

    private let capacity: Double
    private let refillPerSecond: Double
    private var buckets: [UUID: Bucket] = [:]

    init(requestsPerMinute: Int) {
        let perMinute = Double(max(1, requestsPerMinute))
        self.capacity = perMinute
        self.refillPerSecond = perMinute / 60
    }

    /// 요청을 허용하면 nil, 막으면 몇 초 뒤에 다시 시도하면 되는지 돌려준다.
    func acquire(_ key: UUID, now: ContinuousClock.Instant = .now) -> Int? {
        var bucket = buckets[key] ?? Bucket(tokens: capacity, updatedAt: now)
        let elapsed = bucket.updatedAt.duration(to: now)
        let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
        bucket.tokens = min(capacity, bucket.tokens + max(0, seconds) * refillPerSecond)
        bucket.updatedAt = now
        defer { buckets[key] = bucket }

        if bucket.tokens >= 1 {
            bucket.tokens -= 1
            return nil
        }
        return max(1, Int(((1 - bucket.tokens) / refillPerSecond).rounded(.up)))
    }
}
