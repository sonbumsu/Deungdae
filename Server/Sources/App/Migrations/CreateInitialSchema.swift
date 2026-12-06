import Fluent
import SQLKit

/// 앱 · 릴리스 · 실행 기록 · 크래시 보고 테이블.
/// 실행 기록과 크래시 보고의 id는 SDK가 만든 값이라, 같은 보고를 다시 보내도 한 번만 저장된다.
struct CreateInitialSchema: AsyncMigration {
    func prepare(on database: any Database) async throws {
        try await database.schema("apps")
            .id()
            .field("bundle_id", .string, .required)
            .field("name", .string, .required)
            .field("ingest_key", .string, .required)
            .field("created_at", .datetime)
            .unique(on: "bundle_id")
            .unique(on: "ingest_key")
            .create()

        try await database.schema("releases")
            .id()
            .field("app_id", .uuid, .required, .references("apps", "id", onDelete: .cascade))
            .field("version", .string, .required)
            .field("build", .string, .required)
            .field("published_at", .datetime, .required)
            .field("minimum_os_version", .string, .required)
            .field("architectures", .array(of: .string), .required)
            .field("download_url", .string, .required)
            .field("sha256", .string, .required)
            .field("notes", .string)
            .field("created_at", .datetime)
            .unique(on: "app_id", "version")
            .create()

        try await database.schema("events")
            .id()
            .field("app_id", .uuid, .required, .references("apps", "id", onDelete: .cascade))
            .field("install_id", .uuid, .required)
            .field("type", .string, .required)
            .field("occurred_at", .datetime, .required)
            .appInfoFields()
            .field("received_at", .datetime, .required)
            .create()

        try await database.schema("crash_reports")
            .id()
            .field("app_id", .uuid, .required, .references("apps", "id", onDelete: .cascade))
            .field("install_id", .uuid, .required)
            .field("occurred_at", .datetime, .required)
            .field("kind", .string, .required)
            .field("exception_type", .int64)
            .field("exception_code", .int64)
            .field("signal", .int64)
            .field("termination_reason", .string)
            .field("diagnostic", .dictionary, .required) // PostgreSQL에서 JSONB
            .appInfoFields()
            .field("received_at", .datetime, .required)
            .create()

        // 요약·목록은 항상 "이 앱의 최근 N일"로 읽는다.
        let sql = database as! any SQLDatabase
        try await sql.raw("CREATE INDEX events_app_occurred ON events (app_id, occurred_at)").run()
        try await sql.raw("CREATE INDEX crash_reports_app_occurred ON crash_reports (app_id, occurred_at)").run()
    }

    func revert(on database: any Database) async throws {
        for table in ["crash_reports", "events", "releases", "apps"] {
            try await database.schema(table).delete()
        }
    }
}

private extension SchemaBuilder {
    /// 보고를 보낸 앱·기기 환경 (명세의 AppInfo)
    func appInfoFields() -> Self {
        self.field("version", .string, .required)
            .field("build", .string, .required)
            .field("platform", .string, .required)
            .field("os_version", .string, .required)
            .field("architecture", .string, .required)
    }
}
