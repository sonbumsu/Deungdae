import Fluent
import Foundation

/// CI가 등록한 릴리스 (`POST /v1/apps/{bundleID}/releases`).
final class Release: Model, @unchecked Sendable {
    static let schema = "releases"

    @ID(key: .id) var id: UUID?
    @Parent(key: "app_id") var app: RegisteredApp
    @Field(key: "version") var version: String
    @Field(key: "build") var build: String
    @Field(key: "published_at") var publishedAt: Date
    @Field(key: "minimum_os_version") var minimumOSVersion: String
    @Field(key: "architectures") var architectures: [String]
    @Field(key: "download_url") var downloadURL: String
    @Field(key: "sha256") var sha256: String
    @OptionalField(key: "notes") var notes: String?
    @Timestamp(key: "created_at", on: .create) var createdAt: Date?

    init() {}

    init(appID: UUID, info: Components.Schemas.ReleaseInfo) {
        self.$app.id = appID
        self.version = info.version
        self.build = info.build
        self.publishedAt = info.publishedAt
        self.minimumOSVersion = info.minimumOSVersion
        self.architectures = info.architectures.map(\.rawValue)
        self.downloadURL = info.downloadURL
        self.sha256 = info.sha256
        self.notes = info.notes
    }

    var info: Components.Schemas.ReleaseInfo {
        .init(
            version: version,
            build: build,
            publishedAt: publishedAt,
            minimumOSVersion: minimumOSVersion,
            architectures: architectures.compactMap(Components.Schemas.Architecture.init(rawValue:)),
            downloadURL: downloadURL,
            sha256: sha256,
            notes: notes
        )
    }
}
