@testable import App
import Fluent
import SQLKit
import Testing
import VaporTesting

extension ServerTests {
    @Suite("수집 API · 인증")
    struct Ingest {
        @Test("상태 확인은 인증 없이 ok")
        func health() async throws {
            try await withServer { app in
                let res = try await app.testing().sendRequest(.GET, "/health")
                #expect(res.status == .ok)
                #expect(res.body.string == "ok")
            }
        }

        @Test("명세의 모든 작업에 인증 규칙이 있다")
        func everyOperationHasAccessRule() throws {
            let spec = try String(contentsOf: TestSupport.repoRoot.appendingPathComponent("api/openapi.yaml"), encoding: .utf8)
            let ids = spec.split(separator: "\n").compactMap { line -> String? in
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                guard trimmed.hasPrefix("operationId:") else { return nil }
                return trimmed.dropFirst("operationId:".count).trimmingCharacters(in: .whitespaces)
            }
            #expect(ids.count >= 9)
            for id in ids {
                #expect(AuthMiddleware.access(for: id) != nil, "인증 규칙이 없는 작업: \(id)")
            }
        }

        @Test("실행 기록 예시를 받고, 같은 묶음을 다시 보내도 한 번만 센다")
        func eventsAreIdempotent() async throws {
            try await withServer { app in
                for _ in 0..<2 {
                    let res = try await app.testing().sendRequest(
                        .POST, "/v1/events", headers: TestSupport.ingestHeaders(), body: try TestSupport.example("event-batch"))
                    #expect(res.status == .accepted)
                }
                let row = try await (app.db as! any SQLDatabase).raw("SELECT count(*) AS n FROM events").first()
                #expect(try row?.decode(column: "n", as: Int.self) == 2)
            }
        }

        @Test("수집용 키가 없거나 틀리면 401")
        func missingOrWrongKey() async throws {
            try await withServer { app in
                let body = try TestSupport.example("event-batch")
                let noKey = try await app.testing().sendRequest(
                    .POST, "/v1/events", headers: ["Content-Type": "application/json"], body: body)
                #expect(noKey.status == .unauthorized)
                #expect(noKey.errorCode == "invalid_key")

                let wrongKey = try await app.testing().sendRequest(
                    .POST, "/v1/events", headers: TestSupport.ingestHeaders("lh_nope"), body: body)
                #expect(wrongKey.status == .unauthorized)
            }
        }

        @Test("다른 앱의 키로 보내면 400")
        func bundleMismatch() async throws {
            try await withServer { app in
                let res = try await app.testing().sendRequest(
                    .POST, "/v1/events", headers: TestSupport.ingestHeaders(TestSupport.otherKey),
                    body: try TestSupport.example("event-batch"))
                #expect(res.status == .badRequest)
                #expect(res.errorCode == "bundle_id_mismatch")
            }
        }

        @Test("형식이 틀린 요청은 400과 Error 형식", arguments: [
            #"{"installID": "6F1C2B7E-3A4D-4E5F-8A9B-0C1D2E3F4A5B"}"#, // 필수 값 없음
            #"{"installID": "#,                                          // JSON 깨짐
        ])
        func malformedBody(json: String) async throws {
            try await withServer { app in
                let res = try await app.testing().sendRequest(
                    .POST, "/v1/events", headers: TestSupport.ingestHeaders(), body: ByteBuffer(string: json))
                #expect(res.status == .badRequest)
                #expect(res.errorCode == "bad_request")
            }
        }

        @Test("events가 100개를 넘으면 400")
        func tooManyEvents() async throws {
            try await withServer { app in
                let batch = Components.Schemas.EventBatch(
                    installID: UUID().uuidString, app: .padmac(),
                    events: (0..<101).map { _ in .init(id: UUID().uuidString, _type: .launch, occurredAt: Date()) })
                let res = try await app.testing().sendRequest(
                    .POST, "/v1/events", headers: TestSupport.ingestHeaders(), body: try TestSupport.json(batch))
                #expect(res.status == .badRequest)
                #expect(res.errorCode == "invalid_batch")
            }
        }

        @Test("크래시 예시를 받아 진단 원본을 JSONB로 저장한다")
        func crashIsStored() async throws {
            try await withServer { app in
                for _ in 0..<2 {
                    let res = try await app.testing().sendRequest(
                        .POST, "/v1/crashes", headers: TestSupport.ingestHeaders(), body: try TestSupport.example("crash-report"))
                    #expect(res.status == .accepted)
                }
                let row = try await (app.db as! any SQLDatabase).raw("""
                    SELECT count(*) AS n,
                           max(diagnostic -> 'callStackTree' ->> 'callStackPerThread') AS per_thread,
                           max(signal) AS signal
                    FROM crash_reports
                    """).first()
                #expect(try row?.decode(column: "n", as: Int.self) == 1)
                #expect(try row?.decode(column: "per_thread", as: String.self) == "true")
                #expect(try row?.decode(column: "signal", as: Int.self) == 11)
            }
        }

        @Test("본문이 최대 크기를 넘으면 413")
        func bodyTooLarge() async throws {
            try await withServer(TestSupport.settings(maxRequestBodyBytes: 256)) { app in
                let res = try await app.testing().sendRequest(
                    .POST, "/v1/crashes", headers: TestSupport.ingestHeaders(), body: try TestSupport.example("crash-report"))
                #expect(res.status == .payloadTooLarge)
                #expect(res.errorCode == "body_too_large")
            }
        }

        @Test("키별 요청 수를 넘으면 429와 Retry-After, 다른 키는 영향 없음")
        func rateLimit() async throws {
            try await withServer(TestSupport.settings(ingestRequestsPerMinute: 2)) { app in
                let body = try TestSupport.example("event-batch")
                for _ in 0..<2 {
                    let ok = try await app.testing().sendRequest(.POST, "/v1/events", headers: TestSupport.ingestHeaders(), body: body)
                    #expect(ok.status == .accepted)
                }
                let limited = try await app.testing().sendRequest(.POST, "/v1/events", headers: TestSupport.ingestHeaders(), body: body)
                #expect(limited.status == .tooManyRequests)
                #expect(limited.errorCode == "rate_limited")
                #expect(Int(limited.headers.first(name: "Retry-After") ?? "") == 30)

                let other = try await app.testing().sendRequest(
                    .GET, "/v1/apps/com.sonbumsu.veil/releases/latest?platform=macOS&architecture=arm64&currentVersion=1.0",
                    headers: TestSupport.ingestHeaders(TestSupport.otherKey))
                #expect(other.status == .noContent)
            }
        }
    }
}

@Suite("토큰 버킷")
struct RateLimiterTests {
    @Test("다 쓰면 막고, 시간이 지나면 다시 채운다")
    func refill() async {
        let limiter = RateLimiter(requestsPerMinute: 60) // 1초에 1개
        let key = UUID()
        let start = ContinuousClock.now
        for _ in 0..<60 { #expect(await limiter.acquire(key, now: start) == nil) }
        #expect(await limiter.acquire(key, now: start) == 1)
        #expect(await limiter.acquire(key, now: start + .seconds(1)) == nil)
        #expect(await limiter.acquire(key, now: start + .seconds(1)) != nil)
    }
}
