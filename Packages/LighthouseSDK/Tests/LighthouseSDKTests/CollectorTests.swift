import Foundation
import Testing
@testable import LighthouseSDK

@Suite("디스크 대기열")
struct LocalStoreTests {
    @Test("설치 ID는 한 번 만들면 그대로")
    func installIDPersists() throws {
        let store = makeTemporaryStore()
        let first = try store.installID()
        #expect(try LocalStore(directory: store.directory).installID() == first)
    }

    @Test("실행 기록은 최대 개수를 넘으면 오래된 것부터 버린다")
    func eventCap() throws {
        let store = makeTemporaryStore()
        for i in 0..<(LocalStore.maxQueuedEvents + 5) {
            try store.appendEvent(QueuedEvent(app: .fixture(),
                                              event: Event(type: .launch, occurredAt: Date(timeIntervalSince1970: Double(i)))))
        }
        let events = store.loadEvents()
        #expect(events.count == LocalStore.maxQueuedEvents)
        #expect(events.first?.event.occurredAt == Date(timeIntervalSince1970: 5))
    }

    @Test("깨진 대기열 파일은 빈 대기열로 본다")
    func corruptedQueue() throws {
        let store = makeTemporaryStore()
        try FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: true)
        try Data("{망가짐".utf8).write(to: store.directory.appendingPathComponent("events.json"))
        #expect(store.loadEvents().isEmpty)
        try store.appendEvent(QueuedEvent(app: .fixture(), event: Event(type: .launch)))
        #expect(store.loadEvents().count == 1)
    }

    @Test("수집을 끄면 기록과 설치 ID를 지우고, 다시 켜면 새 설치 ID")
    func optOutErasesData() throws {
        let store = makeTemporaryStore()
        let oldID = try store.installID()
        try store.appendEvent(QueuedEvent(app: .fixture(), event: Event(type: .launch)))
        try store.saveCrash(sampleCrash(installID: oldID))

        try store.setCollectionDisabledByUser(true)
        #expect(store.isCollectionDisabledByUser)
        #expect(store.loadEvents().isEmpty)
        #expect(store.loadCrashes().isEmpty)

        try store.setCollectionDisabledByUser(false)
        #expect(!store.isCollectionDisabledByUser)
        #expect(try store.installID() != oldID)
    }
}

@Suite("수집기: 쌓고 보내기")
struct CollectorTests {
    @Test("실행 기록을 보내고, 받으면 대기열을 비운다")
    func sendsLaunch() async throws {
        let store = makeTemporaryStore()
        let transport = FakeTransport()
        let collector = makeCollector(transport, store: store)

        await collector.recordLaunch()
        #expect(store.loadEvents().count == 1)
        #expect(await collector.flush() == .done)
        #expect(store.loadEvents().isEmpty)

        let request = try #require(transport.requests.first)
        #expect(request.url?.absoluteString == "https://lighthouse.example.com/v1/events")
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "X-Lighthouse-Key") == "lh_test")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        let batch = try #require(try transport.decodedBodies(EventBatch.self).first)
        #expect(batch.installID == (try store.installID()))
        #expect(batch.app == .fixture())
        #expect(batch.events.map(\.type) == [.launch])
    }

    @Test("보낼 것이 없으면 요청하지 않는다")
    func nothingToSend() async {
        let transport = FakeTransport()
        #expect(await makeCollector(transport, store: makeTemporaryStore()).flush() == .done)
        #expect(transport.requests.isEmpty)
    }

    @Test("앱 버전별로 묶고, 100개씩 나눠 보낸다")
    func groupsAndChunks() async throws {
        let store = makeTemporaryStore()
        for _ in 0..<150 { try store.appendEvent(QueuedEvent(app: .fixture(version: "0.1.0"), event: Event(type: .launch))) }
        try store.appendEvent(QueuedEvent(app: .fixture(version: "0.2.0"), event: Event(type: .launch)))
        let transport = FakeTransport()

        #expect(await makeCollector(transport, store: store).flush() == .done)
        let batches = try transport.decodedBodies(EventBatch.self)
        #expect(batches.map(\.events.count) == [100, 50, 1])
        #expect(batches.map(\.app.version) == ["0.1.0", "0.1.0", "0.2.0"])
        #expect(store.loadEvents().isEmpty)
    }

    @Test("네트워크 오류면 남겨 두고, 기다린 뒤 다시 보낸다 (30초부터 두 배씩)")
    func retriesWithBackoff() async throws {
        let store = makeTemporaryStore()
        let clock = TestClock()
        let transport = FakeTransport([.networkError, .status(503)])
        let collector = makeCollector(transport, store: store, clock: clock)
        await collector.recordLaunch()

        #expect(await collector.flush() == .willRetry)
        #expect(store.loadEvents().count == 1)
        #expect(await collector.nextAttemptAt == clock.now.addingTimeInterval(30))

        // 기다릴 시간이 지나기 전에는 보내지 않는다
        #expect(await collector.flush() == .skipped)
        #expect(transport.requests.count == 1)

        clock.advance(30)
        #expect(await collector.flush() == .willRetry) // 503
        #expect(await collector.nextAttemptAt == clock.now.addingTimeInterval(60))

        clock.advance(60)
        #expect(await collector.flush() == .done)
        #expect(store.loadEvents().isEmpty)
        #expect(await collector.nextAttemptAt == nil)
    }

    @Test("429면 서버가 준 Retry-After 초만큼 기다린다")
    func respectsRetryAfter() async {
        let store = makeTemporaryStore()
        let clock = TestClock()
        let collector = makeCollector(FakeTransport([.status(429, headers: ["Retry-After": "7"])]),
                                      store: store, clock: clock)
        await collector.recordLaunch()
        #expect(await collector.flush() == .willRetry)
        #expect(await collector.nextAttemptAt == clock.now.addingTimeInterval(7))
    }

    @Test("400이면 다시 보내도 소용없으니 버린다")
    func dropsRejected() async {
        let store = makeTemporaryStore()
        let collector = makeCollector(FakeTransport([.status(400)]), store: store)
        await collector.recordLaunch()
        #expect(await collector.flush() == .done)
        #expect(store.loadEvents().isEmpty)
    }

    @Test("401이면 남겨 두고 이번 실행에서는 더 보내지 않는다")
    func stopsOnUnauthorized() async {
        let store = makeTemporaryStore()
        let transport = FakeTransport([.status(401)])
        let collector = makeCollector(transport, store: store)
        await collector.recordLaunch()
        #expect(await collector.flush() == .stopped)
        #expect(await collector.flush() == .skipped)
        #expect(transport.requests.count == 1)
        #expect(store.loadEvents().count == 1)
    }

    @Test("크래시 보고를 하나씩 보내고 지운다")
    func sendsCrashes() async throws {
        let store = makeTemporaryStore()
        let transport = FakeTransport()
        let collector = makeCollector(transport, store: store)
        await collector.enqueue { installID in [sampleCrash(installID: installID), sampleCrash(installID: installID)] }
        #expect(store.loadCrashes().count == 2)

        #expect(await collector.flush() == .done)
        #expect(transport.requests.map { $0.url?.path } == ["/v1/crashes", "/v1/crashes"])
        let reports = try transport.decodedBodies(CrashReport.self)
        #expect(reports.allSatisfy { $0.installID == (try? store.installID()) })
        #expect(store.loadCrashes().isEmpty)
    }

    @Test("크래시를 보내다 실패하면 보낸 것만 지운다")
    func partialCrashFailure() async {
        let store = makeTemporaryStore()
        let collector = makeCollector(FakeTransport([.status(202), .networkError]), store: store)
        await collector.enqueue { id in
            [sampleCrash(installID: id, at: Date(timeIntervalSince1970: 1)),
             sampleCrash(installID: id, at: Date(timeIntervalSince1970: 2))]
        }
        #expect(await collector.flush() == .willRetry)
        #expect(store.loadCrashes().map(\.occurredAt) == [Date(timeIntervalSince1970: 2)])
    }

    @Test("앱이 수집을 끄면 기록도 전송도 하지 않는다")
    func disabledByApp() async {
        let store = makeTemporaryStore()
        let transport = FakeTransport()
        let collector = makeCollector(transport, store: store, enabled: false)
        await collector.recordLaunch()
        await collector.enqueue { [sampleCrash(installID: $0)] }
        #expect(await collector.flush() == .skipped)
        #expect(store.loadEvents().isEmpty)
        #expect(store.loadCrashes().isEmpty)
        #expect(transport.requests.isEmpty)
    }

    @Test("사용자가 수집을 끄면 쌓인 것도 보내지 않는다")
    func disabledByUser() async throws {
        let store = makeTemporaryStore()
        let transport = FakeTransport()
        let collector = makeCollector(transport, store: store)
        await collector.recordLaunch()
        try store.setCollectionDisabledByUser(true)
        await collector.recordLaunch()
        #expect(await collector.flush() == .skipped)
        #expect(transport.requests.isEmpty)
    }
}

func sampleCrash(installID: UUID, at date: Date = Date(timeIntervalSince1970: 1_800_000_000)) -> CrashReport {
    CrashReport(installID: installID, app: .fixture(), occurredAt: date, kind: .crash, signal: 11,
                diagnostic: .object(["callStackTree": .object([:])]))
}
