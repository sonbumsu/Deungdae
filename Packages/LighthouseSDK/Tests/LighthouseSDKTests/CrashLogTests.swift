#if os(macOS)
import Foundation
import Testing
@testable import LighthouseSDK

/// 실제 .ips(macOS 26)의 구조를 줄인 것. 기기 식별 키·경로 같은 값은 뺐다.
enum SampleIPS {
    static let incident = "3F2A9C1E-5B7D-4E8F-9A10-2B3C4D5E6F70"
    static let appUUID = "a56535f5-428b-3fb4-aad3-8331992f297e"

    static func text(bundleID: String = "com.sonbumsu.padmac", bugType: String = "309") -> String {
        let header: [String: Any] = [
            "app_name": "PadMac", "timestamp": "2027-01-15 17:00:00.00 +0900", "app_version": "0.1.0",
            "build_version": "3", "bundleID": bundleID, "bug_type": bugType,
            "os_version": "macOS 26.6.2 (25G72)", "incident_id": incident, "name": "PadMac",
        ]
        let body: [String: Any] = [
            "cpuType": "ARM-64",
            "exception": ["codes": "0x0000000000000001, 0x00000001001b79ac", "rawCodes": [1, 4_296_767_916],
                          "type": "EXC_BREAKPOINT", "signal": "SIGTRAP"],
            "termination": ["indicator": "Trace/BPT trap: 5", "namespace": "SIGNAL", "code": 5],
            "faultingThread": 0,
            "threads": [
                ["triggered": true, "frames": [
                    ["imageOffset": 13_196, "imageIndex": 0, "symbol": "CartViewModel.removeItem(at:)"],
                    ["imageOffset": 12_000, "imageIndex": 0],
                    ["imageOffset": 9_001, "imageIndex": 1, "symbol": "_dispatch_client_callout"],
                ]],
                ["frames": [["imageOffset": 1, "imageIndex": 1]]],
            ],
            "usedImages": [
                ["uuid": appUUID, "name": "PadMac", "arch": "arm64", "base": 4_294_967_296],
                ["uuid": "0b0a7f4e-1111-3222-8333-444455556666", "name": "libdispatch.dylib", "arch": "arm64e"],
            ],
        ]
        let encode = { (object: [String: Any]) in
            String(decoding: try! JSONSerialization.data(withJSONObject: object), as: UTF8.self)
        }
        return encode(header) + "\n" + encode(body)
    }
}

@Suite("macOS 크래시 리포트(.ips) → MetricKit 모양")
struct CrashLogParseTests {
    @Test("크래시 난 스레드를 위에서부터 subFrames로 중첩하고, 메타데이터를 MetricKit 이름으로 옮긴다")
    func parses() throws {
        let entry = try #require(CrashLogSource.parse(ips: SampleIPS.text(), bundleID: "com.sonbumsu.padmac"))
        #expect(entry.id == UUID(uuidString: SampleIPS.incident))

        let root = try #require(try JSONSerialization.jsonObject(with: entry.json) as? [String: Any])
        let stacks = try #require((root["callStackTree"] as? [String: Any])?["callStacks"] as? [[String: Any]])
        #expect(stacks.count == 1)
        #expect(stacks[0]["threadAttributed"] as? Bool == true)

        // 서버(CallStack.attributedFrames)와 같은 방식으로 첫 갈래를 따라간다
        var frames: [(String, Int, String?)] = []
        var next = (stacks[0]["callStackRootFrames"] as? [[String: Any]])?.first
        while let frame = next {
            frames.append((frame["binaryName"] as! String, frame["offsetIntoBinaryTextSegment"] as! Int,
                           frame["binaryUUID"] as? String))
            next = (frame["subFrames"] as? [[String: Any]])?.first
        }
        #expect(frames.map(\.0) == ["PadMac", "PadMac", "libdispatch.dylib"])
        #expect(frames.map(\.1) == [13_196, 12_000, 9_001])
        #expect(frames[0].2 == SampleIPS.appUUID.uppercased())

        let meta = try #require(root["diagnosticMetaData"] as? [String: Any])
        #expect(meta["exceptionType"] as? Int == 6)
        #expect(meta["exceptionCode"] as? Int == 1)
        #expect(meta["signal"] as? Int == 5)
        #expect(meta["platformArchitecture"] as? String == "arm64")
        #expect(meta["appVersion"] as? String == "0.1.0")
        #expect(meta["terminationReason"] as? String == "Trace/BPT trap: 5")
    }

    @Test("다른 앱의 리포트, 크래시가 아닌 리포트는 읽지 않는다")
    func ignoresOthers() {
        #expect(CrashLogSource.parse(ips: SampleIPS.text(bundleID: "com.other"), bundleID: "com.sonbumsu.padmac") == nil)
        #expect(CrashLogSource.parse(ips: SampleIPS.text(bugType: "288"), bundleID: "com.sonbumsu.padmac") == nil)
        #expect(CrashLogSource.parse(ips: "깨진 파일", bundleID: "com.sonbumsu.padmac") == nil)
    }

    @Test("기존 변환(fromDiagnostic)이 버전·OS·칩·시그널을 그대로 읽는다")
    func feedsExistingConversion() throws {
        let entry = try #require(CrashLogSource.parse(ips: SampleIPS.text(), bundleID: "com.sonbumsu.padmac"))
        let report = try CrashReport.fromDiagnostic(entry.json, kind: .crash, occurredAt: entry.occurredAt,
                                                    installID: UUID(), currentApp: .fixture(version: "0.2.0"))
        #expect(report.app.version == "0.1.0")
        #expect(report.app.build == "3")
        #expect(report.app.osVersion == "26.6.2")
        #expect(report.signal == 5)
        #expect(report.exceptionType == 6)
        #expect(report.occurredAt == Date(timeIntervalSince1970: 1_800_000_000)) // 17:00 +0900 = 08:00 UTC
    }
}

@Suite("크래시 리포트 폴더 훑기")
struct CrashLogScanTests {
    let clock = TestClock()

    func makeFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ips-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func write(_ text: String, _ name: String, in folder: URL, modified: Date) throws {
        let url = folder.appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: url.path)
    }

    @Test("이 앱의 새 리포트만, cursor 뒤로. 처음에는 최근 7일까지만")
    func scan() throws {
        let folder = try makeFolder()
        let now = clock.now
        try write(SampleIPS.text(), "PadMac-old.ips", in: folder, modified: now.addingTimeInterval(-8 * 86_400))
        try write(SampleIPS.text(), "PadMac-new.ips", in: folder, modified: now.addingTimeInterval(-60))
        try write(SampleIPS.text(), "NotiPet-new.ips", in: folder, modified: now.addingTimeInterval(-30))
        try write(SampleIPS.text(bundleID: "com.other"), "PadMac-other.ips", in: folder, modified: now.addingTimeInterval(-10))
        let source = CrashLogSource(directory: folder, executableName: "PadMac", bundleID: "com.sonbumsu.padmac")

        let first = source.scan(after: nil, now: now)
        #expect(first.entries.count == 1)
        #expect(first.entries.first?.modifiedAt == now.addingTimeInterval(-60))
        // 읽지 못한 파일(다른 번들)까지 넘겨서 다음에 다시 보지 않는다
        #expect(first.newestModifiedAt == now.addingTimeInterval(-10))

        let second = source.scan(after: first.newestModifiedAt, now: now)
        #expect(second.entries.isEmpty)
        #expect(second.newestModifiedAt == nil)
    }

    @Test("Collector: 대기열에 넣고 보내며, 같은 리포트를 두 번 넣지 않는다")
    func collectorEnqueuesOnce() async throws {
        let folder = try makeFolder()
        try write(SampleIPS.text(), "PadMac-1.ips", in: folder, modified: clock.now.addingTimeInterval(-5))
        let source = CrashLogSource(directory: folder, executableName: "PadMac", bundleID: "com.sonbumsu.padmac")
        let store = makeTemporaryStore()
        let transport = FakeTransport()
        let collector = makeCollector(transport, store: store, clock: clock)

        await collector.collectCrashLogs(from: source)
        await collector.collectCrashLogs(from: source)
        #expect(store.loadCrashes().map(\.id) == [UUID(uuidString: SampleIPS.incident)!])

        #expect(await collector.flush() == .done)
        let sent = try transport.decodedBodies(CrashReport.self)
        #expect(sent.map(\.id) == [UUID(uuidString: SampleIPS.incident)!])
        #expect(sent.first?.app.version == "0.1.0")
    }

    @Test("수집이 꺼져 있으면 넣지 않고 cursor만 넘긴다 (켠 뒤에 예전 크래시를 보내지 않게)")
    func disabledAdvancesCursor() async throws {
        let folder = try makeFolder()
        try write(SampleIPS.text(), "PadMac-1.ips", in: folder, modified: clock.now.addingTimeInterval(-5))
        let source = CrashLogSource(directory: folder, executableName: "PadMac", bundleID: "com.sonbumsu.padmac")
        let store = makeTemporaryStore()

        await makeCollector(FakeTransport(), store: store, enabled: false, clock: clock).collectCrashLogs(from: source)
        #expect(store.loadCrashes().isEmpty)

        await makeCollector(FakeTransport(), store: store, clock: clock).collectCrashLogs(from: source)
        #expect(store.loadCrashes().isEmpty)
    }
}
#endif
