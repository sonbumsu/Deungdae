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
    ///
    /// 앱 실행 파일 안에 복사된 표준 라이브러리 코드(`specialized Array.remove(at:)`, `fatalError` 등)는
    /// 건너뛴다. 이걸 기준으로 삼으면 서로 다른 곳의 "배열 범위 밖" 크래시가 전부 한 묶음이 된다.
    /// 앱 프레임이 모두 그런 코드면 맨 위를 쓴다.
    static func make(kind: String, frames: [ResolvedFrame]) -> CrashFingerprint {
        let appFrames = frames.filter(\.isAppCode)
        let ownCode = appFrames.first { !StandardLibraryFrame.matches($0.symbol) }
        guard let top = ownCode ?? appFrames.first ?? frames.first else {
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

/// 앱 실행 파일 안에 들어온 표준 라이브러리 코드인지 (함수 이름으로 판단)
enum StandardLibraryFrame {
    /// 제네릭 특수화로 앱 실행 파일에 복사되는 표준 라이브러리 타입·프로토콜
    static let types: Set<String> = [
        "Array", "ArraySlice", "ContiguousArray", "Dictionary", "Set", "String", "Substring",
        "Character", "Optional", "Result", "Range", "ClosedRange", "Slice", "IndexingIterator",
        "Sequence", "Collection", "MutableCollection", "BidirectionalCollection", "RandomAccessCollection",
        "RangeReplaceableCollection", "StringProtocol", "LazySequence", "LazyMapSequence", "LazyFilterSequence",
        "UnsafePointer", "UnsafeMutablePointer", "UnsafeBufferPointer", "UnsafeMutableBufferPointer",
        "UnsafeRawPointer", "UnsafeMutableRawPointer", "UnsafeRawBufferPointer", "UnsafeMutableRawBufferPointer",
        "_ArrayBuffer", "_ContiguousArrayBuffer", "_NativeDictionary", "_NativeSet", "_StringGuts",
        "BinaryInteger", "FixedWidthInteger", "Numeric", "Comparable", "Equatable", "Hashable",
    ]

    /// 앱 실행 파일에 들어와 크래시 지점이 되는 표준 라이브러리 함수
    static let functions: Set<String> = [
        "fatalError", "precondition", "preconditionFailure", "assert", "assertionFailure",
        "_assertionFailure", "_fatalErrorMessage", "_preconditionFailure",
    ]

    static func matches(_ symbol: String?) -> Bool {
        guard var name = symbol else { return false }
        if let range = name.range(of: "generic specialization "), range.lowerBound == name.startIndex,
           let of = name.range(of: " of ") {
            name = String(name[of.upperBound...])
        } else if name.hasPrefix("specialized ") {
            name = String(name.dropFirst("specialized ".count))
        } else {
            return functions.contains(leadingIdentifier(name))
        }
        let head = leadingIdentifier(name)
        return types.contains(head) || functions.contains(head)
    }

    /// "Array.remove(at:)" → "Array", "Array<Int>.append" → "Array", "fatalError(_:file:line:)" → "fatalError"
    private static func leadingIdentifier(_ name: String) -> String {
        String(name.prefix { $0.isLetter || $0.isNumber || $0 == "_" })
    }
}
