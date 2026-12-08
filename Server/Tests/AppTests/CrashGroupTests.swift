@testable import App
import Foundation
import SQLKit
import Testing
import VaporTesting

extension ServerTests {
    @Suite("심볼 · 크래시 묶음")
    struct CrashGroups {
        /// 패드맥 0.1.0과 0.2.0의 arm64 실행 파일 (빌드마다 UUID와 함수 위치가 다르다)
        static let v1 = UUID(uuidString: "11111111-1111-4111-8111-111111111111")!
        static let v2 = UUID(uuidString: "22222222-2222-4222-8222-222222222222")!
        static let systemUUID = "33333333-3333-4333-8333-333333333333"

        static func symbolFile(_ uuid: UUID, version: String, _ symbols: [(Int, String)]) -> Components.Schemas.SymbolFile {
            .init(binaryUUID: uuid.uuidString, binaryName: "PadMac", architecture: .arm64, version: version, build: version,
                  symbols: symbols.map { .init(offset: $0.0, name: $0.1) })
        }

        static func upload(_ app: Application, _ file: Components.Schemas.SymbolFile,
                           bundleID: String = "com.sonbumsu.padmac") async throws -> TestingHTTPResponse {
            try await app.testing().sendRequest(
                .POST, "/v1/apps/\(bundleID)/symbols", headers: TestSupport.adminHeaders, body: try TestSupport.json(file))
        }

        static func uploadBothVersions(_ app: Application) async throws {
            #expect(try await upload(app, symbolFile(v1, version: "0.1.0", [(0x1000, "PadEngine.start()"), (0x2000, "PadEngine.apply(_:)")])).status == .noContent)
            #expect(try await upload(app, symbolFile(v2, version: "0.2.0", [(0x1500, "PadEngine.start()"), (0x2800, "PadEngine.apply(_:)")])).status == .noContent)
        }

        /// MetricKit 모양의 진단: 맨 위가 시스템 라이브러리, 그 아래가 앱 프레임
        static func diagnostic(app uuid: UUID?, offset: Int, attributedOnSecondThread: Bool = false) throws -> Components.Schemas.CrashReport.DiagnosticPayload {
            let appFrame: [String: Any] = [
                "binaryUUID": uuid?.uuidString as Any, "binaryName": "PadMac",
                "offsetIntoBinaryTextSegment": offset, "address": 4_295_000_000 + offset, "sampleCount": 1,
                "subFrames": [["binaryUUID": systemUUID, "binaryName": "dyld", "offsetIntoBinaryTextSegment": 77, "address": 1]],
            ]
            let top: [String: Any] = [
                "binaryUUID": systemUUID, "binaryName": "libsystem_kernel.dylib",
                "offsetIntoBinaryTextSegment": 4096, "address": 2, "subFrames": [appFrame],
            ]
            let other: [String: Any] = ["threadAttributed": false, "callStackRootFrames": [[
                "binaryName": "libdispatch.dylib", "offsetIntoBinaryTextSegment": 9, "address": 3]]]
            let attributed: [String: Any] = ["threadAttributed": true, "callStackRootFrames": [top]]
            let tree: [String: Any] = ["callStackPerThread": true,
                                       "callStacks": attributedOnSecondThread ? [other, attributed] : [attributed, other]]
            let data = try JSONSerialization.data(withJSONObject: ["callStackTree": tree])
            return try JSONDecoder().decode(Components.Schemas.CrashReport.DiagnosticPayload.self, from: data)
        }

        @discardableResult
        static func crash(_ app: Application, version: String, uuid: UUID?, offset: Int, id: String = UUID().uuidString,
                          install: String = UUID().uuidString, kind: Components.Schemas.CrashKind = .crash) async throws -> TestingHTTPResponse {
            let report = Components.Schemas.CrashReport(
                id: id, installID: install, app: .padmac(version: version), occurredAt: Date(), kind: kind,
                signal: 11, diagnostic: try diagnostic(app: uuid, offset: offset))
            let res = try await app.testing().sendRequest(.POST, "/v1/crashes", headers: TestSupport.ingestHeaders(), body: try TestSupport.json(report))
            #expect(res.status == .accepted)
            return res
        }

        static func groups(_ app: Application, query: String = "") async throws -> [Components.Schemas.CrashGroup] {
            let res = try await app.testing().sendRequest(
                .GET, "/v1/apps/com.sonbumsu.padmac/crash-groups\(query)", headers: TestSupport.adminHeaders)
            #expect(res.status == .ok)
            return try res.content.decode([Components.Schemas.CrashGroup].self, using: TestSupport.decoder)
        }

        // MARK: 심볼 올리기

        @Test("심볼을 올리고, 같은 바이너리를 다시 올리면 바꿔 쓴다")
        func uploadReplaces() async throws {
            try await withServer { app in
                let first = try await Self.upload(app, Self.symbolFile(Self.v1, version: "0.1.0", [(0x10, "a"), (0x20, "b"), (0x20, "별칭")]))
                #expect(first.status == .noContent)
                let second = try await Self.upload(app, Self.symbolFile(Self.v1, version: "0.1.0", [(0x10, "a")]))
                #expect(second.status == .noContent)
                let sql = app.db as! any SQLDatabase
                let files = try await sql.raw("SELECT count(*) AS n FROM symbol_files").first()?.decode(column: "n", as: Int.self)
                let symbols = try await sql.raw("SELECT count(*) AS n FROM symbols").first()?.decode(column: "n", as: Int.self)
                #expect(files == 1)
                #expect(symbols == 1)
            }
        }

        @Test("심볼 올리기 오류: 토큰 없음 401, 없는 앱 404, UUID 아님 400, 다른 앱의 바이너리 400")
        func uploadErrors() async throws {
            try await withServer { app in
                let file = Self.symbolFile(Self.v1, version: "0.1.0", [(0x10, "a")])
                let noToken = try await app.testing().sendRequest(
                    .POST, "/v1/apps/com.sonbumsu.padmac/symbols", headers: ["Content-Type": "application/json"], body: try TestSupport.json(file))
                #expect(noToken.status == .unauthorized)
                #expect(try await Self.upload(app, file, bundleID: "com.example.none").status == .notFound)

                var bad = file
                bad.binaryUUID = "uuid-아님"
                #expect(try await Self.upload(app, bad).errorCode == "invalid_binary_uuid")

                #expect(try await Self.upload(app, file).status == .noContent)
                let taken = try await Self.upload(app, file, bundleID: "com.sonbumsu.veil")
                #expect(taken.status == .badRequest)
                #expect(taken.errorCode == "binary_uuid_taken")
            }
        }

        // MARK: 묶기

        @Test("앱 코드의 맨 위 함수로 묶는다: 버전이 달라도 같은 함수면 한 묶음")
        func groupsBySymbolAcrossVersions() async throws {
            try await withServer { app in
                try await Self.uploadBothVersions(app)
                let install = UUID().uuidString
                try await Self.crash(app, version: "0.1.0", uuid: Self.v1, offset: 0x2010, install: install) // apply
                try await Self.crash(app, version: "0.2.0", uuid: Self.v2, offset: 0x2900, install: install) // apply
                try await Self.crash(app, version: "0.2.0", uuid: Self.v2, offset: 0x2810)                   // apply
                try await Self.crash(app, version: "0.1.0", uuid: Self.v1, offset: 0x1004)                   // start

                let groups = try await Self.groups(app)
                #expect(groups.map(\.title) == ["PadEngine.apply(_:)", "PadEngine.start()"])
                #expect(groups.map(\.occurrences) == [3, 1])
                #expect(groups[0].affectedInstalls == 2)
                #expect(groups[0].versions == ["0.2.0", "0.1.0"])
                #expect(groups.allSatisfy { $0.status == .open && $0.kind == .crash && $0.bundleID == "com.sonbumsu.padmac" })
            }
        }

        @Test("상세: 심볼 처리한 콜스택과 최근 보고")
        func detail() async throws {
            try await withServer { app in
                try await Self.uploadBothVersions(app)
                try await Self.crash(app, version: "0.2.0", uuid: Self.v2, offset: 0x2900)
                try await Self.crash(app, version: "0.2.0", uuid: Self.v2, offset: 0x2900)
                let id = try #require(try await Self.groups(app).first?.id)

                let res = try await app.testing().sendRequest(.GET, "/v1/crash-groups/\(id)", headers: TestSupport.adminHeaders)
                #expect(res.status == .ok)
                let detail = try res.content.decode(Components.Schemas.CrashGroupDetail.self, using: TestSupport.decoder)
                #expect(detail.value1.title == "PadEngine.apply(_:)")
                #expect(detail.value2.frames.map(\.binary) == ["libsystem_kernel.dylib", "PadMac", "dyld"])
                #expect(detail.value2.frames.map(\.symbol) == [nil, "PadEngine.apply(_:)", nil])
                #expect(detail.value2.frames[1].offset == 0x2900)
                #expect(detail.value2.recentReports.count == 2)
                #expect(detail.value2.recentReports.allSatisfy { $0.app.version == "0.2.0" })
            }
        }

        @Test("없는 묶음은 404", arguments: ["00000000-0000-4000-8000-000000000000", "uuid-아님"])
        func detailNotFound(_ id: String) async throws {
            try await withServer { app in
                let res = try await app.testing().sendRequest(.GET, "/v1/crash-groups/\(id)", headers: TestSupport.adminHeaders)
                #expect(res.status == .notFound)
                #expect(res.errorCode == "crash_group_not_found")
            }
        }

        @Test("심볼이 없으면 맨 위 프레임의 바이너리+위치로 묶는다")
        func groupsWithoutSymbols() async throws {
            try await withServer { app in
                try await Self.crash(app, version: "0.1.0", uuid: nil, offset: 0x10)
                try await Self.crash(app, version: "0.1.0", uuid: nil, offset: 0x10)
                let groups = try await Self.groups(app)
                #expect(groups.count == 1)
                #expect(groups[0].title == "libsystem_kernel.dylib + 0x1000")
                #expect(groups[0].occurrences == 2)
            }
        }

        @Test("심볼은 없어도 앱 실행 파일 이름을 알면 앱 프레임 기준으로 묶는다")
        func groupsByAppBinaryName() async throws {
            try await withServer { app in
                try await Self.uploadBothVersions(app) // 실행 파일 이름 "PadMac"을 알게 된다
                try await Self.crash(app, version: "0.0.9", uuid: nil, offset: 0x42) // 심볼을 올리지 않은 개발 빌드
                #expect(try await Self.groups(app).map(\.title) == ["PadMac + 0x42"])
            }
        }

        @Test("같은 보고를 다시 보내면 한 번만 센다")
        func duplicateReport() async throws {
            try await withServer { app in
                try await Self.uploadBothVersions(app)
                let id = UUID().uuidString
                try await Self.crash(app, version: "0.2.0", uuid: Self.v2, offset: 0x2900, id: id)
                try await Self.crash(app, version: "0.2.0", uuid: Self.v2, offset: 0x2900, id: id)
                #expect(try await Self.groups(app).map(\.occurrences) == [1])
            }
        }

        @Test("크래시와 멈춤은 따로 묶고, 해결됨 묶음에 새 보고가 오면 다시 연다")
        func kindsAndReopen() async throws {
            try await withServer { app in
                try await Self.uploadBothVersions(app)
                try await Self.crash(app, version: "0.2.0", uuid: Self.v2, offset: 0x2900)
                try await Self.crash(app, version: "0.2.0", uuid: Self.v2, offset: 0x2900, kind: .hang)
                #expect(Set(try await Self.groups(app).map(\.kind)) == [.crash, .hang])

                try await (app.db as! any SQLDatabase).raw("UPDATE crash_groups SET status = 'resolved' WHERE kind = 'crash'").run()
                #expect(try await Self.groups(app, query: "?status=resolved").map(\.kind) == [.crash])
                #expect(try await Self.groups(app, query: "?status=open").map(\.kind) == [.hang])

                try await Self.crash(app, version: "0.2.0", uuid: Self.v2, offset: 0x2900)
                #expect(try await Self.groups(app, query: "?status=resolved").isEmpty)
            }
        }
    }

    @Suite("콜스택 읽기 · 지문")
    struct CallStackParsing {
        @Test("크래시 난 스레드를 골라 위에서부터 따라간다")
        func attributedThread() throws {
            let payload = try CrashGroups.diagnostic(app: CrashGroups.v1, offset: 0x2010, attributedOnSecondThread: true)
            let frames = CallStack.attributedFrames(diagnosticJSON: try JSONEncoder().encode(payload))
            #expect(frames.map(\.binaryName) == ["libsystem_kernel.dylib", "PadMac", "dyld"])
            #expect(frames[1] == DiagnosticFrame(binaryUUID: CrashGroups.v1, binaryName: "PadMac", offset: 0x2010))
        }

        @Test("앱 실행 파일에 복사된 표준 라이브러리 코드는 건너뛰고 내 코드를 기준으로 묶는다")
        func skipsSpecializedStandardLibrary() {
            func frame(_ symbol: String?, app: Bool = true) -> ResolvedFrame {
                ResolvedFrame(binary: app ? "PadMac" : "libswiftCore.dylib", offset: 0x10, symbol: symbol, isAppCode: app)
            }
            let range = CrashFingerprint.make(kind: "crash", frames: [
                frame("specialized Array.remove(at:)"), frame("CartViewModel.removeItem(at:)"), frame("main"),
            ])
            #expect(range.title == "CartViewModel.removeItem(at:)")
            #expect(range.fingerprint == "crash|PadMac|CartViewModel.removeItem(at:)")

            let fatal = CrashFingerprint.make(kind: "crash", frames: [
                frame("_assertionFailure(_:_:file:line:flags:)", app: false),
                frame("generic specialization <Swift.Int> of Dictionary.subscript.getter"),
                frame("fatalError(_:file:line:)"),
                frame("SettingsLoader.loadTheme()"),
            ])
            #expect(fatal.title == "SettingsLoader.loadTheme()")

            // 내 제네릭 타입의 특수화는 내 코드
            #expect(CrashFingerprint.make(kind: "crash", frames: [frame("specialized LRUCache.insert(_:)")]).title
                    == "specialized LRUCache.insert(_:)")
            // 앱 프레임이 전부 표준 라이브러리면 맨 위
            #expect(CrashFingerprint.make(kind: "crash", frames: [frame("specialized Array.subscript.getter")]).title
                    == "specialized Array.subscript.getter")
        }

        @Test("표준 라이브러리 프레임 판별", arguments: [
            ("specialized Array.remove(at:)", true), ("specialized Array<Int>.append(_:)", true),
            ("specialized Collection.first.getter", true), ("fatalError(_:file:line:)", true),
            ("generic specialization <Swift.String> of Dictionary.subscript.getter", true),
            ("specialized ArrayBuilder.build()", false), ("CartViewModel.removeItem(at:)", false),
            ("partial apply for closure #1 in AppDelegate.applicationDidFinishLaunching(_:)", false),
        ])
        func standardLibraryFrame(_ symbol: String, _ expected: Bool) {
            #expect(StandardLibraryFrame.matches(symbol) == expected)
        }

        @Test("콜스택이 없거나 깨졌으면 빈 목록, 지문은 unknown")
        func emptyStack() {
            #expect(CallStack.attributedFrames(diagnosticJSON: Data("{}".utf8)).isEmpty)
            #expect(CallStack.attributedFrames(diagnosticJSON: Data("깨짐".utf8)).isEmpty)
            #expect(CrashFingerprint.make(kind: "crash", frames: []).fingerprint == "crash|unknown")
        }
    }
}
