import Fluent
import Vapor

/// 앱을 등록하고 수집용 키를 만든다.
///   swift run App register-app com.sonbumsu.padmac 패드맥
struct RegisterAppCommand: AsyncCommand {
    struct Signature: CommandSignature {
        @Argument(name: "bundle-id", help: "앱의 번들 ID (예: com.sonbumsu.padmac)")
        var bundleID: String

        @Argument(name: "name", help: "대시보드에 보일 이름 (예: 패드맥)")
        var name: String
    }

    var help: String { "앱을 등록하고 수집용 키(X-Lighthouse-Key)를 만든다" }

    func run(using context: CommandContext, signature: Signature) async throws {
        let db = context.application.db
        if try await RegisteredApp.query(on: db).filter(\.$bundleID == signature.bundleID).first() != nil {
            context.console.error("이미 등록된 앱이에요: \(signature.bundleID)")
            return
        }
        let key = Self.makeIngestKey()
        try await RegisteredApp(bundleID: signature.bundleID, name: signature.name, ingestKey: key).create(on: db)
        context.console.success("등록했어요: \(signature.name) (\(signature.bundleID))")
        context.console.print("수집용 키: \(key)")
    }

    /// 앱 안에 들어가는 값이라 비밀은 아니지만, 다른 앱의 키를 짐작할 수 없게 무작위로 만든다.
    static func makeIngestKey() -> String {
        "lh_" + [UInt8].random(count: 24).map { String(format: "%02x", $0) }.joined()
    }
}
