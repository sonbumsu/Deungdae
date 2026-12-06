import Fluent
import Foundation
import OpenAPIRuntime
import SQLKit

/// 수집 API: 앱(SDK)이 부른다. 인증된 앱은 `RequestContext.app`.
extension LighthouseAPI {
    func postEvents(_ input: Operations.PostEvents.Input) async throws -> Operations.PostEvents.Output {
        let app = try RequestContext.requireApp()
        let batch = switch input.body { case .json(let batch): batch }

        guard (1...100).contains(batch.events.count) else {
            return .badRequest(.init("invalid_batch", "events는 1~100개여야 해요."))
        }
        guard batch.app.bundleID == app.bundleID else {
            return .badRequest(.init("bundle_id_mismatch", "수집용 키의 앱(\(app.bundleID))과 보낸 앱이 달라요."))
        }
        guard let installID = UUID(uuidString: batch.installID) else {
            return .badRequest(.init("invalid_install_id", "installID가 UUID가 아니에요."))
        }
        var rows: [[any Encodable & Sendable]] = []
        let receivedAt = Date()
        for event in batch.events {
            guard let id = UUID(uuidString: event.id) else {
                return .badRequest(.init("invalid_event_id", "이벤트 id가 UUID가 아니에요: \(event.id)"))
            }
            rows.append([
                id, app.id, installID, event._type.rawValue, event.occurredAt,
                batch.app.version, batch.app.build, batch.app.platform.rawValue,
                batch.app.osVersion, batch.app.architecture.rawValue, receivedAt,
            ])
        }

        // SDK는 실패하면 같은 이벤트를 다시 보낸다. 이미 받은 id는 건너뛴다.
        let insert = sql.insert(into: "events").columns(
            "id", "app_id", "install_id", "type", "occurred_at",
            "version", "build", "platform", "os_version", "architecture", "received_at"
        )
        for row in rows { insert.values(row) }
        try await insert.ignoringConflicts(with: ["id"]).run()
        return .accepted(.init())
    }

    func postCrash(_ input: Operations.PostCrash.Input) async throws -> Operations.PostCrash.Output {
        let app = try RequestContext.requireApp()
        let report = switch input.body { case .json(let report): report }

        guard report.app.bundleID == app.bundleID else {
            return .badRequest(.init("bundle_id_mismatch", "수집용 키의 앱(\(app.bundleID))과 보낸 앱이 달라요."))
        }
        guard let id = UUID(uuidString: report.id) else {
            return .badRequest(.init("invalid_report_id", "id가 UUID가 아니에요."))
        }
        guard let installID = UUID(uuidString: report.installID) else {
            return .badRequest(.init("invalid_install_id", "installID가 UUID가 아니에요."))
        }
        let diagnostic = String(decoding: try JSONEncoder().encode(report.diagnostic), as: UTF8.self)

        // 심볼 처리와 크래시 묶기는 4단계에서 한다 (D4). 지금은 원본을 그대로 저장한다.
        try await sql.raw("""
            INSERT INTO crash_reports (
                id, app_id, install_id, occurred_at, kind,
                exception_type, exception_code, signal, termination_reason, diagnostic,
                version, build, platform, os_version, architecture, received_at
            ) VALUES (
                \(bind: id), \(bind: app.id), \(bind: installID), \(bind: report.occurredAt), \(bind: report.kind.rawValue),
                \(bind: report.exceptionType), \(bind: report.exceptionCode), \(bind: report.signal),
                \(bind: report.terminationReason), \(bind: diagnostic)::jsonb,
                \(bind: report.app.version), \(bind: report.app.build), \(bind: report.app.platform.rawValue),
                \(bind: report.app.osVersion), \(bind: report.app.architecture.rawValue), \(bind: Date())
            )
            ON CONFLICT (id) DO NOTHING
            """).run()
        return .accepted(.init())
    }

    func getLatestRelease(_ input: Operations.GetLatestRelease.Input) async throws -> Operations.GetLatestRelease.Output {
        let app = try RequestContext.requireApp()
        // 다른 앱의 키로는 이 앱이 있는지조차 알 수 없게 한다.
        guard input.path.bundleID == app.bundleID else {
            return .notFound(.app(input.path.bundleID))
        }
        // iOS 앱은 App Store가 업데이트를 알려 준다.
        guard input.query.platform == .macOS else {
            return .noContent(.init())
        }

        let architecture = input.query.architecture.rawValue
        let current = AppVersion(input.query.currentVersion) ?? .zero
        let releases = try await Release.query(on: db).filter(\.$app.$id == app.id).all()
        let newest = releases
            .filter { $0.architectures.contains(architecture) }
            .compactMap { release in AppVersion(release.version).map { (version: $0, release: release) } }
            .max { $0.version < $1.version }

        guard let newest, newest.version > current else {
            return .noContent(.init())
        }
        return .ok(.init(body: .json(newest.release.info)))
    }
}
