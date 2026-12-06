import Fluent
import Foundation

/// 등대에 등록된 앱. 수집용 키는 앱 안에 들어가므로 비밀이 아니다 (D6).
/// 등록은 `register-app` 명령으로 한다.
final class RegisteredApp: Model, @unchecked Sendable {
    static let schema = "apps"

    @ID(key: .id) var id: UUID?
    @Field(key: "bundle_id") var bundleID: String
    @Field(key: "name") var name: String
    @Field(key: "ingest_key") var ingestKey: String
    @Timestamp(key: "created_at", on: .create) var createdAt: Date?

    init() {}

    init(bundleID: String, name: String, ingestKey: String) {
        self.bundleID = bundleID
        self.name = name
        self.ingestKey = ingestKey
    }
}
