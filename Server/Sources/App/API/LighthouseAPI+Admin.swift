import Fluent
import Foundation
import OpenAPIRuntime
import SQLKit

/// 관리 API: 대시보드·CI가 관리자 토큰으로 부른다.
extension LighthouseAPI {
    func listApps(_ input: Operations.ListApps.Input) async throws -> Operations.ListApps.Output {
        let now = Date()
        let rows = try await sql.raw("""
            SELECT a.id, a.bundle_id, a.name,
                (SELECT count(DISTINCT e.install_id) FROM events e
                  WHERE e.app_id = a.id AND e.occurred_at >= \(bind: now.addingTimeInterval(-30 * 86_400))) AS active_installs,
                (SELECT count(*) FROM crash_reports c
                  WHERE c.app_id = a.id AND c.occurred_at >= \(bind: now.addingTimeInterval(-7 * 86_400))) AS crashes
            FROM apps a
            ORDER BY a.name
            """).all()

        let releases = try await Release.query(on: db).all()
        let latestByApp = Dictionary(grouping: releases, by: { $0.$app.id }).compactMapValues { releases in
            releases.map(\.version).compactMap { s in AppVersion(s).map { (version: $0, string: s) } }
                .max { $0.version < $1.version }?.string
        }

        let apps = try rows.map { row in
            let id = try row.decode(column: "id", as: UUID.self)
            return Components.Schemas.AppOverview(
                bundleID: try row.decode(column: "bundle_id", as: String.self),
                name: try row.decode(column: "name", as: String.self),
                latestVersion: latestByApp[id],
                activeInstalls30d: try row.decode(column: "active_installs", as: Int.self),
                crashesLast7d: try row.decode(column: "crashes", as: Int.self)
            )
        }
        return .ok(.init(body: .json(apps)))
    }

    func getAppSummary(_ input: Operations.GetAppSummary.Input) async throws -> Operations.GetAppSummary.Output {
        guard let app = try await RegisteredApp.query(on: db).filter(\.$bundleID == input.path.bundleID).first(),
              let appID = app.id
        else {
            return .notFound(.app(input.path.bundleID))
        }
        let days = min(max(input.query.days ?? 30, 1), 90)

        // 오늘(UTC)을 포함해 정확히 days일
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let today = calendar.startOfDay(for: Date())
        let since = calendar.date(byAdding: .day, value: -(days - 1), to: today)!

        // 1) 날마다 앱을 켠 설치 수
        let dailyRows = try await sql.raw("""
            SELECT to_char(occurred_at AT TIME ZONE 'UTC', 'YYYY-MM-DD') AS day, count(DISTINCT install_id) AS n
            FROM events
            WHERE app_id = \(bind: appID) AND occurred_at >= \(bind: since)
            GROUP BY day
            """).all()
        var countByDay: [String: Int] = [:]
        for row in dailyRows {
            countByDay[try row.decode(column: "day", as: String.self)] = try row.decode(column: "n", as: Int.self)
        }
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        let daily = (0..<days).map { offset in
            let day = formatter.string(from: calendar.date(byAdding: .day, value: offset, to: since)!)
            return Components.Schemas.DailyCount(date: day, count: countByDay[day] ?? 0)
        }

        // 2) 분포: 설치마다 기간 중 가장 최근 실행 기록의 버전·OS·칩으로 센다 (업데이트한 설치를 두 번 세지 않게).
        let shareRows = try await sql.raw("""
            WITH latest AS (
                SELECT DISTINCT ON (install_id) install_id, version, os_version, architecture
                FROM events
                WHERE app_id = \(bind: appID) AND occurred_at >= \(bind: since)
                ORDER BY install_id, occurred_at DESC
            )
            SELECT 'version' AS dimension, version AS key, count(*) AS n FROM latest GROUP BY version
            UNION ALL
            SELECT 'os', os_version, count(*) FROM latest GROUP BY os_version
            UNION ALL
            SELECT 'architecture', architecture, count(*) FROM latest GROUP BY architecture
            """).all()
        var shares: [String: [Components.Schemas.Share]] = [:]
        for row in shareRows {
            let share = Components.Schemas.Share(
                key: try row.decode(column: "key", as: String.self),
                count: try row.decode(column: "n", as: Int.self)
            )
            shares[try row.decode(column: "dimension", as: String.self), default: []].append(share)
        }
        func sorted(_ dimension: String) -> [Components.Schemas.Share] {
            (shares[dimension] ?? []).sorted { ($0.count, $1.key) > ($1.count, $0.key) }
        }

        // 3) 크래시 없는 설치 비율: 기간 중 앱을 켠 설치 가운데 크래시(멈춤 제외)가 한 번도 없었던 비율
        let rateRow = try await sql.raw("""
            SELECT count(DISTINCT e.install_id) AS active,
                   count(DISTINCT e.install_id) FILTER (WHERE EXISTS (
                       SELECT 1 FROM crash_reports c
                       WHERE c.app_id = e.app_id AND c.install_id = e.install_id
                         AND c.kind = 'crash' AND c.occurred_at >= \(bind: since)
                   )) AS crashed
            FROM events e
            WHERE e.app_id = \(bind: appID) AND e.occurred_at >= \(bind: since)
            """).first()
        let active = try rateRow?.decode(column: "active", as: Int.self) ?? 0
        let crashed = try rateRow?.decode(column: "crashed", as: Int.self) ?? 0
        let crashFreeRate = active == 0 ? 1 : Double(active - crashed) / Double(active)

        return .ok(.init(body: .json(.init(
            bundleID: app.bundleID,
            days: days,
            dailyActiveInstalls: daily,
            versions: sorted("version"),
            osVersions: sorted("os"),
            architectures: sorted("architecture"),
            crashFreeInstallRate: crashFreeRate
        ))))
    }

    func createRelease(_ input: Operations.CreateRelease.Input) async throws -> Operations.CreateRelease.Output {
        let info = switch input.body { case .json(let info): info }
        guard let app = try await RegisteredApp.query(on: db).filter(\.$bundleID == input.path.bundleID).first(),
              let appID = app.id
        else {
            return .notFound(.app(input.path.bundleID))
        }

        // 생성 코드는 형식(pattern·minItems)을 검사하지 않으므로 여기서 확인한다.
        guard AppVersion(info.version) != nil else {
            return .badRequest(.init("invalid_version", "version은 숫자와 점으로만 써 주세요 (예: 1.2.0)."))
        }
        guard info.sha256.count == 64, info.sha256.allSatisfy({ $0.isHexDigit && !$0.isUppercase }) else {
            return .badRequest(.init("invalid_sha256", "sha256은 소문자 16진수 64자여야 해요."))
        }
        guard !info.architectures.isEmpty else {
            return .badRequest(.init("invalid_architectures", "architectures가 비어 있어요."))
        }
        guard let url = URL(string: info.downloadURL), url.scheme == "https", url.host != nil else {
            return .badRequest(.init("invalid_download_url", "downloadURL은 https 주소여야 해요."))
        }

        let exists = try await Release.query(on: db)
            .filter(\.$app.$id == appID).filter(\.$version == info.version).count() > 0
        if exists {
            return .conflict(.init(body: .json(.init("release_exists", "\(info.version) 버전이 이미 있어요."))))
        }
        let release = Release(appID: appID, info: info)
        do {
            try await release.create(on: db)
        } catch let error as any DatabaseError where error.isConstraintFailure {
            // 같은 버전을 동시에 등록한 경우
            return .conflict(.init(body: .json(.init("release_exists", "\(info.version) 버전이 이미 있어요."))))
        }
        return .created(.init(body: .json(release.info)))
    }

    // 크래시 묶기는 심볼 처리 뒤에 한다 (D4, 4단계). 그 전까지는 501.
    func listCrashGroups(_ input: Operations.ListCrashGroups.Input) async throws -> Operations.ListCrashGroups.Output {
        throw APIError.crashGroupsNotImplemented
    }

    func getCrashGroup(_ input: Operations.GetCrashGroup.Input) async throws -> Operations.GetCrashGroup.Output {
        throw APIError.crashGroupsNotImplemented
    }
}

private extension APIError {
    static let crashGroupsNotImplemented = APIError(
        .notImplemented, code: "not_implemented", message: "크래시 묶기는 아직 만들지 않았어요 (docs/ROADMAP.md 4단계)."
    )
}
