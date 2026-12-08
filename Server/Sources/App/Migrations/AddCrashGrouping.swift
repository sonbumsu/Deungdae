import Fluent
import SQLKit

/// 심볼 · 크래시 묶음 (4단계, docs/ARCHITECTURE.md D4·D11).
/// - symbol_files: 실행 파일 하나(아키텍처 하나)마다 한 줄. MetricKit 콜스택의 binaryUUID로 찾는다.
/// - symbols: 함수 시작 위치(__TEXT 기준)와 이름. "이 위치 이하에서 가장 가까운 함수"로 찾는다.
/// - crash_groups: 앱 코드의 맨 위 함수(없으면 바이너리+위치)로 정한 지문(fingerprint)마다 한 줄.
struct AddCrashGrouping: AsyncMigration {
    func prepare(on database: any Database) async throws {
        try await database.schema("symbol_files")
            .id()
            .field("app_id", .uuid, .required, .references("apps", "id", onDelete: .cascade))
            .field("binary_uuid", .uuid, .required)
            .field("binary_name", .string, .required)
            .field("architecture", .string, .required)
            .field("version", .string, .required)
            .field("build", .string, .required)
            .field("created_at", .datetime)
            .unique(on: "binary_uuid")
            .create()

        let sql = database as! any SQLDatabase
        try await sql.raw("""
            CREATE TABLE symbols (
                symbol_file_id uuid NOT NULL REFERENCES symbol_files(id) ON DELETE CASCADE,
                start_offset bigint NOT NULL,
                name text NOT NULL,
                PRIMARY KEY (symbol_file_id, start_offset)
            )
            """).run()

        try await database.schema("crash_groups")
            .id()
            .field("app_id", .uuid, .required, .references("apps", "id", onDelete: .cascade))
            .field("fingerprint", .string, .required)
            .field("title", .string, .required)
            .field("kind", .string, .required)
            .field("status", .string, .required)
            .field("first_seen_at", .datetime, .required)
            .field("last_seen_at", .datetime, .required)
            .field("frames", .dictionary, .required) // JSONB: 대표 보고의 콜스택 (StackFrame 배열)
            .unique(on: "app_id", "fingerprint")
            .create()

        try await sql.raw("ALTER TABLE crash_reports ADD COLUMN group_id uuid REFERENCES crash_groups(id) ON DELETE SET NULL").run()
        try await sql.raw("CREATE INDEX crash_reports_group_occurred ON crash_reports (group_id, occurred_at)").run()
    }

    func revert(on database: any Database) async throws {
        let sql = database as! any SQLDatabase
        try await sql.raw("ALTER TABLE crash_reports DROP COLUMN IF EXISTS group_id").run()
        try await database.schema("crash_groups").delete()
        try await sql.raw("DROP TABLE IF EXISTS symbols").run()
        try await database.schema("symbol_files").delete()
    }
}
