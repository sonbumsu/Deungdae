import Foundation
import os
@testable import LighthouseSDK

/// 보낸 요청을 기록하고, 정해 둔 응답을 차례로 돌려주는 가짜 서버.
final class FakeTransport: HTTPTransport, Sendable {
    enum Reply: Sendable {
        case status(Int, headers: [String: String] = [:], body: Data = Data())
        case networkError
    }

    private let state = OSAllocatedUnfairLock<(replies: [Reply], requests: [URLRequest])>(
        initialState: ([], []))
    /// 응답을 다 쓰면 이 응답을 계속 준다
    let fallback: Reply

    init(_ replies: [Reply] = [], fallback: Reply = .status(202)) {
        state.withLock { $0.replies = replies }
        self.fallback = fallback
    }

    var requests: [URLRequest] { state.withLock { $0.requests } }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let reply = state.withLock { s -> Reply in
            s.requests.append(request)
            return s.replies.isEmpty ? fallback : s.replies.removeFirst()
        }
        switch reply {
        case .networkError:
            throw URLError(.notConnectedToInternet)
        case .status(let code, let headers, let body):
            return (body, HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: headers)!)
        }
    }

    func decodedBodies<T: Decodable>(_ type: T.Type) throws -> [T] {
        try requests.compactMap(\.httpBody).map { try Lighthouse.makeDecoder().decode(T.self, from: $0) }
    }
}

/// 테스트마다 새 임시 폴더
func makeTemporaryStore() -> LocalStore {
    LocalStore(directory: FileManager.default.temporaryDirectory
        .appendingPathComponent("LighthouseTests-\(UUID().uuidString)", isDirectory: true))
}

/// 테스트에서 움직이는 시계
final class TestClock: Sendable {
    private let current = OSAllocatedUnfairLock(initialState: Date(timeIntervalSince1970: 1_800_000_000))
    var now: Date { current.withLock { $0 } }
    func advance(_ seconds: TimeInterval) { current.withLock { $0 += seconds } }
}

extension AppInfo {
    static func fixture(version: String = "0.1.0", osVersion: String = "26.0.0") -> AppInfo {
        AppInfo(bundleID: "com.sonbumsu.padmac", version: version, build: version, platform: .macOS,
                osVersion: osVersion, architecture: .arm64)
    }
}

func makeClient(_ transport: FakeTransport) -> APIClient {
    APIClient(endpoint: URL(string: "https://lighthouse.example.com")!, ingestKey: "lh_test", transport: transport)
}

func makeCollector(
    _ transport: FakeTransport, store: LocalStore, app: AppInfo = .fixture(),
    enabled: Bool = true, clock: TestClock = TestClock()
) -> Collector {
    Collector(client: makeClient(transport), store: store, app: app, isEnabledByApp: enabled,
              schedulesRetries: false, now: { clock.now })
}
