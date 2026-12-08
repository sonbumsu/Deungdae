import Foundation
import SQLKit

/// MetricKit 콜스택의 프레임 하나 (심볼 처리 전)
struct DiagnosticFrame: Equatable, Sendable {
    var binaryUUID: UUID?
    var binaryName: String
    var offset: Int
}

/// 심볼 처리한 프레임
struct ResolvedFrame: Equatable, Sendable, Codable {
    var binary: String
    var offset: Int
    var symbol: String?
    /// 앱 자신의 실행 파일 프레임인지 (심볼을 올린 바이너리이거나, 그 실행 파일 이름과 같음)
    var isAppCode: Bool

    var stackFrame: Components.Schemas.StackFrame {
        .init(binary: binary, offset: offset, symbol: symbol)
    }

    var displayName: String {
        symbol ?? "\(binary) + 0x\(String(offset, radix: 16))"
    }
}

enum CallStack {
    /// 프레임을 너무 많이 들고 다니지 않게 (무한 재귀 크래시는 수천 프레임이 된다)
    static let maxFrames = 128

    /// 크래시를 일으킨 스레드(threadAttributed)의 콜스택을 위(크래시 지점)에서부터.
    /// MetricKit은 프레임을 `callStackRootFrames` → `subFrames`로 중첩해서 준다. 첫 갈래를 따라간다.
    static func attributedFrames(diagnosticJSON: Data) -> [DiagnosticFrame] {
        guard let root = try? JSONSerialization.jsonObject(with: diagnosticJSON) as? [String: Any],
              let tree = root["callStackTree"] as? [String: Any],
              let stacks = tree["callStacks"] as? [[String: Any]], !stacks.isEmpty
        else { return [] }

        let stack = stacks.first { ($0["threadAttributed"] as? Bool) == true } ?? stacks[0]
        var frames: [DiagnosticFrame] = []
        var next = (stack["callStackRootFrames"] as? [[String: Any]])?.first
        while let frame = next, frames.count < maxFrames {
            if let offset = (frame["offsetIntoBinaryTextSegment"] as? NSNumber)?.intValue {
                frames.append(DiagnosticFrame(
                    binaryUUID: (frame["binaryUUID"] as? String).flatMap(UUID.init(uuidString:)),
                    binaryName: frame["binaryName"] as? String ?? "?",
                    offset: offset
                ))
            }
            next = (frame["subFrames"] as? [[String: Any]])?.first
        }
        return frames
    }
}

/// 앱이 올린 심볼로 프레임에 함수 이름을 붙인다.
struct Symbolicator {
    let sql: any SQLDatabase
    let appID: UUID

    func resolve(_ frames: [DiagnosticFrame]) async throws -> [ResolvedFrame] {
        let uuids = Array(Set(frames.compactMap(\.binaryUUID)))
        var fileIDs: [UUID: UUID] = [:]
        var appBinaryNames: Set<String> = []
        let rows = try await sql.raw("""
            SELECT id, binary_uuid, binary_name FROM symbol_files
            WHERE app_id = \(bind: appID)
            """).all()
        for row in rows {
            let uuid = try row.decode(column: "binary_uuid", as: UUID.self)
            appBinaryNames.insert(try row.decode(column: "binary_name", as: String.self))
            if uuids.contains(uuid) { fileIDs[uuid] = try row.decode(column: "id", as: UUID.self) }
        }

        var resolved: [ResolvedFrame] = []
        for frame in frames {
            var symbol: String?
            if let uuid = frame.binaryUUID, let fileID = fileIDs[uuid] {
                symbol = try await sql.raw("""
                    SELECT name FROM symbols
                    WHERE symbol_file_id = \(bind: fileID) AND start_offset <= \(bind: Int64(frame.offset))
                    ORDER BY start_offset DESC LIMIT 1
                    """).first()?.decode(column: "name", as: String.self)
            }
            let isApp = frame.binaryUUID.map { fileIDs[$0] != nil } == true || appBinaryNames.contains(frame.binaryName)
            resolved.append(ResolvedFrame(binary: frame.binaryName, offset: frame.offset, symbol: symbol, isAppCode: isApp))
        }
        return resolved
    }
}

/// 같은 크래시끼리 묶는 기준 (docs/ARCHITECTURE.md D11)
struct CrashFingerprint: Equatable, Sendable {
    var fingerprint: String
    var title: String

    /// 1) 앱 코드의 맨 위 프레임에 함수 이름이 있으면 그 이름: 버전이 바뀌어도 같은 묶음
    /// 2) 함수 이름이 없으면 앱 코드의 맨 위 프레임 바이너리+위치 (버전마다 따로 묶인다)
    /// 3) 앱 코드 프레임이 없으면 맨 위 프레임
    static func make(kind: String, frames: [ResolvedFrame]) -> CrashFingerprint {
        guard let top = frames.first(where: \.isAppCode) ?? frames.first else {
            return CrashFingerprint(fingerprint: "\(kind)|unknown", title: "콜스택 없음")
        }
        if let symbol = top.symbol, top.isAppCode {
            return CrashFingerprint(fingerprint: "\(kind)|\(top.binary)|\(symbol)", title: symbol)
        }
        return CrashFingerprint(
            fingerprint: "\(kind)|\(top.binary)|0x\(String(top.offset, radix: 16))",
            title: top.displayName
        )
    }
}
