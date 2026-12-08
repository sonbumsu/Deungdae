import Vapor

/// 서버 설정. 비밀값은 환경 변수로만 받는다 (docs/ARCHITECTURE.md D6).
struct Settings: Sendable {
    /// 예: postgres://user:pass@host:5432/lighthouse (TLS가 필요하면 ?sslmode=require)
    var databaseURL: String
    /// 대시보드·CI가 쓰는 관리자 토큰
    var adminToken: String
    /// 수집용 키 하나가 1분에 보낼 수 있는 요청 수
    var ingestRequestsPerMinute: Int
    /// 요청 본문 최대 크기. MetricKit 진단 원본이 수백 KB까지 나올 수 있다.
    var maxRequestBodyBytes: Int = 1 << 20
    /// 심볼 올리기 본문 최대 크기 (함수 수천 개 × 이름)
    var maxSymbolBodyBytes: Int = 16 << 20
    /// 켜질 때 마이그레이션을 실행할지 (배포용. 로컬에서는 `App migrate`)
    var autoMigrate: Bool = false

    static func fromEnvironment() throws(SettingsError) -> Settings {
        guard let databaseURL = Environment.get("DATABASE_URL"), !databaseURL.isEmpty else {
            throw .missing("DATABASE_URL")
        }
        guard let adminToken = Environment.get("ADMIN_TOKEN"), adminToken.count >= 32 else {
            throw .missing("ADMIN_TOKEN (32자 이상. 예: openssl rand -hex 32)")
        }
        let perMinute = Environment.get("INGEST_REQUESTS_PER_MINUTE").flatMap(Int.init) ?? 120
        return Settings(
            databaseURL: databaseURL,
            adminToken: adminToken,
            ingestRequestsPerMinute: perMinute,
            autoMigrate: Environment.get("AUTO_MIGRATE") == "true"
        )
    }
}

enum SettingsError: Error, CustomStringConvertible {
    case missing(String)

    var description: String {
        switch self {
        case .missing(let name): "환경 변수가 없어요: \(name). Server/.env.example 을 참고하세요."
        }
    }
}
