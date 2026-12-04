import Foundation
import Testing
@testable import LighthouseSDK

/// api/examples 의 예시(명세가 참조하는 것과 같은 파일)를 SDK 모델로 읽고 다시 써서,
/// SDK와 API 명세가 어긋나지 않았는지 확인한다.
@Suite("API 명세와 SDK 모델이 맞는지")
struct ContractTests {
    /// 등대/api/examples (이 파일 위치에서 다섯 단계 위가 저장소 루트)
    static let examplesDirectory: URL = {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { url.deleteLastPathComponent() }
        return url.appendingPathComponent("api/examples", isDirectory: true)
    }()

    /// 예시 파일의 `value` 부분 (OpenAPI Example Object)
    static func exampleValue(_ name: String) throws -> Data {
        let data = try Data(contentsOf: examplesDirectory.appendingPathComponent("\(name).json"))
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let value = try #require(object["value"])
        return try JSONSerialization.data(withJSONObject: value)
    }

    /// 모델로 읽고 다시 쓴 결과가 원본 JSON과 같은지 (키 하나라도 빠지거나 이름이 다르면 실패)
    static func roundTrip<T: Codable & Equatable>(_ type: T.Type, example name: String) throws -> T {
        let original = try exampleValue(name)
        let model = try Lighthouse.makeDecoder().decode(T.self, from: original)
        let reencoded = try Lighthouse.makeEncoder().encode(model)
        let a = try JSONSerialization.jsonObject(with: original) as? NSDictionary
        let b = try JSONSerialization.jsonObject(with: reencoded) as? NSDictionary
        #expect(a == b, "다시 쓴 JSON이 명세 예시와 달라요\n원본: \(a.map(String.init(describing:)) ?? "-")\n결과: \(b.map(String.init(describing:)) ?? "-")")
        return model
    }

    @Test("실행 기록 묶음 (POST /v1/events)")
    func eventBatch() throws {
        let batch = try Self.roundTrip(EventBatch.self, example: "event-batch")
        #expect(batch.events.count == 2)
        #expect(batch.events.allSatisfy { $0.type == .launch })
        #expect(batch.app.platform == .macOS)
        #expect(batch.events.count <= EventBatch.maxEvents)
    }

    @Test("크래시 보고 (POST /v1/crashes)")
    func crashReport() throws {
        let report = try Self.roundTrip(CrashReport.self, example: "crash-report")
        #expect(report.kind == .crash)
        #expect(report.signal == 11)
        // 콜스택 주소처럼 큰 정수가 실수로 바뀌지 않고 그대로 남는다.
        let frame = report.diagnostic["callStackTree"]?["callStacks"]
        guard case .array(let stacks)? = frame,
              case .array(let roots)? = stacks.first?["callStackRootFrames"] else {
            Issue.record("콜스택을 찾지 못했어요"); return
        }
        #expect(roots.first?["address"] == .int(4_295_000_000))
    }

    @Test("새 버전 정보 (GET /v1/apps/{bundleID}/releases/latest)")
    func releaseInfo() throws {
        let release = try Self.roundTrip(ReleaseInfo.self, example: "release-info")
        #expect(release.architectures == [.arm64, .x86_64])
        #expect(release.sha256.count == 64)
        #expect(release.downloadURL.scheme == "https")
    }

    @Test("api/examples 의 모든 예시를 이 테스트가 다룬다")
    func everyExampleIsCovered() throws {
        let files = try FileManager.default.contentsOfDirectory(atPath: Self.examplesDirectory.path)
            .filter { $0.hasSuffix(".json") }.sorted()
        #expect(files == ["crash-report.json", "event-batch.json", "release-info.json"],
                "새 예시를 추가했다면 ContractTests에도 테스트를 추가해 주세요")
    }
}
