import Fluent
import Foundation
import OpenAPIRuntime
import SQLKit

/// api/openapi.yaml의 작업들을 구현한다. 인증은 AuthMiddleware가 먼저 처리한다.
struct LighthouseAPI: APIProtocol {
    let db: any Database

    var sql: any SQLDatabase { db as! any SQLDatabase }

    func getHealth(_ input: Operations.GetHealth.Input) async throws -> Operations.GetHealth.Output {
        .ok(.init(body: .plainText("ok")))
    }
}

extension Components.Schemas._Error {
    init(_ code: String, _ message: String) {
        self.init(code: code, message: message)
    }
}

extension Components.Responses.BadRequest {
    init(_ code: String, _ message: String) {
        self.init(body: .json(.init(code, message)))
    }
}

extension Components.Responses.NotFound {
    static func app(_ bundleID: String) -> Self {
        .init(body: .json(.init("app_not_found", "등록되지 않은 앱이에요: \(bundleID)")))
    }
}
