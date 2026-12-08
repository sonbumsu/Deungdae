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
                  WHERE c.app_id = a.id AND c.occurred_at >= \(bind: now.addingTimeInterval(-86_400))) AS crashes_24h,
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
                crashesLast24h: try row.decode(column: "crashes_24h", as: Int.self),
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

    // MARK: - 심볼

    func uploadSymbols(_ input: Operations.UploadSymbols.Input) async throws -> Operations.UploadSymbols.Output {
        let file = switch input.body { case .json(let file): file }
        guard let app = try await RegisteredApp.query(on: db).filter(\.$bundleID == input.path.bundleID).first(),
              let appID = app.id
        else {
            return .notFound(.app(input.path.bundleID))
        }
        guard let binaryUUID = UUID(uuidString: file.binaryUUID) else {
            return .badRequest(.init("invalid_binary_uuid", "binaryUUID가 UUID가 아니에요."))
        }
        guard file.symbols.count <= 200_000 else {
            return .badRequest(.init("too_many_symbols", "심볼은 200,000개까지 받아요."))
        }
        guard file.symbols.allSatisfy({ $0.offset >= 0 }) else {
            return .badRequest(.init("invalid_offset", "offset은 0 이상이어야 해요."))
        }

        // 같은 위치에 이름이 여럿이면(별칭) 처음 것만. 너무 긴 이름은 자른다.
        var seen = Set<Int>()
        let symbols = file.symbols
            .filter { !$0.name.isEmpty && seen.insert($0.offset).inserted }
            .map { (offset: Int64($0.offset), name: String($0.name.prefix(1000))) }

        return try await db.transaction { db in
            let sql = db as! any SQLDatabase
            if let owner = try await sql.raw("SELECT app_id FROM symbol_files WHERE binary_uuid = \(bind: binaryUUID)")
                .first()?.decode(column: "app_id", as: UUID.self), owner != appID {
                return .badRequest(.init("binary_uuid_taken", "이 binaryUUID는 다른 앱의 심볼로 이미 올라와 있어요."))
            }
            // 같은 바이너리를 다시 올리면 바꿔 쓴다 (symbols는 ON DELETE CASCADE)
            try await sql.raw("DELETE FROM symbol_files WHERE binary_uuid = \(bind: binaryUUID)").run()
            let fileID = UUID()
            try await sql.raw("""
                INSERT INTO symbol_files (id, app_id, binary_uuid, binary_name, architecture, version, build, created_at)
                VALUES (\(bind: fileID), \(bind: appID), \(bind: binaryUUID), \(bind: file.binaryName),
                        \(bind: file.architecture.rawValue), \(bind: file.version), \(bind: file.build), \(bind: Date()))
                """).run()
            for start in stride(from: 0, to: symbols.count, by: 1000) {
                let insert = sql.insert(into: "symbols").columns("symbol_file_id", "start_offset", "name")
                for symbol in symbols[start..<min(start + 1000, symbols.count)] {
                    insert.values(SQLBind(fileID), SQLBind(symbol.offset), SQLBind(symbol.name))
                }
                try await insert.run()
            }
            return .noContent(.init())
        }
    }

    // MARK: - 크래시 묶음 (D11)

    func listCrashGroups(_ input: Operations.ListCrashGroups.Input) async throws -> Operations.ListCrashGroups.Output {
        guard let app = try await RegisteredApp.query(on: db).filter(\.$bundleID == input.path.bundleID).first(),
              let appID = app.id
        else {
            return .notFound(.app(input.path.bundleID))
        }
        let status = input.query.status?.rawValue
        let rows = try await sql.raw("""
            \(unsafeRaw: Self.crashGroupSelect)
            WHERE g.app_id = \(bind: appID) AND (\(bind: status)::text IS NULL OR g.status = \(bind: status))
            GROUP BY g.id
            ORDER BY occurrences DESC, g.last_seen_at DESC
            LIMIT 200
            """).all()
        let groups = try rows.map { try Self.crashGroup(from: $0, bundleID: app.bundleID) }
        return .ok(.init(body: .json(groups)))
    }

    func getCrashGroup(_ input: Operations.GetCrashGroup.Input) async throws -> Operations.GetCrashGroup.Output {
        let notFound = Operations.GetCrashGroup.Output.notFound(
            .init(body: .json(.init("crash_group_not_found", "없는 크래시 묶음이에요: \(input.path.groupID)"))))
        guard let groupID = UUID(uuidString: input.path.groupID),
              let row = try await sql.raw("""
                  \(unsafeRaw: Self.crashGroupSelect)
                  WHERE g.id = \(bind: groupID)
                  GROUP BY g.id
                  """).first(),
              let meta = try await sql.raw("""
                  SELECT a.bundle_id, g.frames::text AS frames_json
                  FROM crash_groups g JOIN apps a ON a.id = g.app_id
                  WHERE g.id = \(bind: groupID)
                  """).first()
        else { return notFound }

        let bundleID = try meta.decode(column: "bundle_id", as: String.self)
        let group = try Self.crashGroup(from: row, bundleID: bundleID)
        let frames = try JSONDecoder().decode(
            [Components.Schemas.StackFrame].self,
            from: Data(try meta.decode(column: "frames_json", as: String.self).utf8))

        let reportRows = try await sql.raw("""
            SELECT id, occurred_at, version, build, platform, os_version, architecture
            FROM crash_reports
            WHERE group_id = \(bind: groupID)
            ORDER BY occurred_at DESC
            LIMIT 20
            """).all()
        let reports = try reportRows.map { row in
            Components.Schemas.CrashReportSummary(
                id: try row.decode(column: "id", as: UUID.self).uuidString,
                occurredAt: try row.decode(column: "occurred_at", as: Date.self),
                app: .init(
                    bundleID: bundleID,
                    version: try row.decode(column: "version", as: String.self),
                    build: try row.decode(column: "build", as: String.self),
                    platform: Components.Schemas.Platform(rawValue: try row.decode(column: "platform", as: String.self)) ?? .macOS,
                    osVersion: try row.decode(column: "os_version", as: String.self),
                    architecture: Components.Schemas.Architecture(
                        rawValue: try row.decode(column: "architecture", as: String.self)) ?? .arm64
                )
            )
        }
        return .ok(.init(body: .json(.init(
            value1: group,
            value2: .init(frames: frames, recentReports: reports)
        ))))
    }

    /// 묶음 + 보고에서 센 값. `FROM`·`WHERE`는 부르는 쪽이 붙인다.
    static let crashGroupSelect = """
        SELECT g.id, g.title, g.kind, g.status, g.first_seen_at, g.last_seen_at,
               count(r.id) AS occurrences, count(DISTINCT r.install_id) AS affected_installs,
               array_remove(array_agg(DISTINCT r.version), NULL) AS versions
        FROM crash_groups g JOIN crash_reports r ON r.group_id = g.id
        """

    static func crashGroup(from row: any SQLRow, bundleID: String) throws -> Components.Schemas.CrashGroup {
        let versions = try row.decode(column: "versions", as: [String].self)
            .sorted { (AppVersion($0) ?? .zero) > (AppVersion($1) ?? .zero) }
        return Components.Schemas.CrashGroup(
            id: try row.decode(column: "id", as: UUID.self).uuidString,
            bundleID: bundleID,
            title: try row.decode(column: "title", as: String.self),
            kind: Components.Schemas.CrashKind(rawValue: try row.decode(column: "kind", as: String.self)) ?? .crash,
            status: Components.Schemas.CrashGroupStatus(rawValue: try row.decode(column: "status", as: String.self)) ?? .open,
            firstSeenAt: try row.decode(column: "first_seen_at", as: Date.self),
            lastSeenAt: try row.decode(column: "last_seen_at", as: Date.self),
            occurrences: try row.decode(column: "occurrences", as: Int.self),
            affectedInstalls: try row.decode(column: "affected_installs", as: Int.self),
            versions: versions
        )
    }
}
