import Foundation
import SwiftData

/// 서버 응답 하나를 JSON 그대로 담아 둔다. 오프라인일 때 마지막으로 받은 화면을 보여 주는 용도라
/// 응답을 표로 쪼개지 않는다 (D12).
@Model
public final class CachedResponse {
    @Attribute(.unique) public var key: String
    public var data: Data
    public var fetchedAt: Date

    public init(key: String, data: Data, fetchedAt: Date) {
        self.key = key
        self.data = data
        self.fetchedAt = fetchedAt
    }
}

/// 앱과 위젯이 같이 쓰는 캐시. 앱 그룹 폴더에 저장해서 위젯도 읽는다.
/// ModelContext는 스레드를 넘나들 수 없으므로 부를 때마다 새로 만든다.
public final class ResponseCache: Sendable {
    public static let appGroup = "group.com.sonbumsu.lighthouse"

    private let container: ModelContainer

    public init(container: ModelContainer) {
        self.container = container
    }

    /// 앱 그룹 폴더에 저장. 앱 그룹 권한이 없으면(서명 없이 돌린 경우) 앱 자신의 폴더에 저장한다.
    public static func shared() throws -> ResponseCache {
        let schema = Schema([CachedResponse.self])
        let configuration = if FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup) != nil {
            ModelConfiguration("Lighthouse", schema: schema, groupContainer: .identifier(appGroup))
        } else {
            ModelConfiguration("Lighthouse", schema: schema, groupContainer: .none)
        }
        return ResponseCache(container: try ModelContainer(for: schema, configurations: configuration))
    }

    /// 시험·미리보기용
    public static func inMemory() throws -> ResponseCache {
        let configuration = ModelConfiguration(isStoredInMemoryOnly: true)
        return ResponseCache(container: try ModelContainer(for: CachedResponse.self, configurations: configuration))
    }

    public func read<Value: Decodable>(_ type: Value.Type, key: String) -> Cached<Value>? {
        let context = ModelContext(container)
        var descriptor = FetchDescriptor<CachedResponse>(predicate: #Predicate { $0.key == key })
        descriptor.fetchLimit = 1
        guard let entry = try? context.fetch(descriptor).first,
              let value = try? Self.decoder.decode(Value.self, from: entry.data) else { return nil }
        return Cached(value: value, fetchedAt: entry.fetchedAt)
    }

    public func write<Value: Encodable>(_ value: Value, key: String, at date: Date = .now) {
        guard let data = try? Self.encoder.encode(value) else { return }
        let context = ModelContext(container)
        var descriptor = FetchDescriptor<CachedResponse>(predicate: #Predicate { $0.key == key })
        descriptor.fetchLimit = 1
        if let entry = try? context.fetch(descriptor).first {
            entry.data = data
            entry.fetchedAt = date
        } else {
            context.insert(CachedResponse(key: key, data: data, fetchedAt: date))
        }
        try? context.save()
    }

    /// 토큰을 바꾸거나 지울 때
    public func removeAll() {
        let context = ModelContext(container)
        try? context.delete(model: CachedResponse.self)
        try? context.save()
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}

public struct Cached<Value> {
    public var value: Value
    public var fetchedAt: Date
}

extension Cached: Sendable where Value: Sendable {}

/// 캐시 열쇠. 같은 요청이면 같은 열쇠.
public enum CacheKey {
    public static let apps = "apps"
    public static func summary(_ bundleID: String, days: Int) -> String { "summary/\(bundleID)/\(days)" }
    public static func crashGroups(_ bundleID: String, status: CrashGroupStatus?) -> String {
        "crash-groups/\(bundleID)/\(status?.rawValue ?? "all")"
    }
    public static func crashGroup(_ id: String) -> String { "crash-group/\(id)" }
}
