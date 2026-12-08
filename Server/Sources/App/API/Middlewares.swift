import Fluent
import Foundation
import HTTPTypes
import Logging
import OpenAPIRuntime

/// 인증을 통과한 수집 요청의 앱. 핸들러는 `RequestContext.app`으로 읽는다.
struct AuthenticatedApp: Sendable {
    let id: UUID
    let bundleID: String
}

enum RequestContext {
    @TaskLocal static var app: AuthenticatedApp?

    static func requireApp() throws -> AuthenticatedApp {
        guard let app else { throw MissingAuthContext() }
        return app
    }

    struct MissingAuthContext: Error {}
}

extension HTTPField.Name {
    static let lighthouseKey = Self("X-Lighthouse-Key")!
}

/// 명세의 `Error` 형식으로 오류 응답을 만든다.
func errorResponse(
    _ status: HTTPResponse.Status,
    code: String,
    message: String,
    headers: HTTPFields = [:]
) -> (HTTPResponse, HTTPBody?) {
    var fields = headers
    fields[.contentType] = "application/json; charset=utf-8"
    let data = (try? JSONEncoder().encode(Components.Schemas._Error(code: code, message: message))) ?? Data()
    return (HTTPResponse(status: status, headerFields: fields), HTTPBody(data))
}

// MARK: - 인증 · 요청 수 제한

/// 작업(operationID)마다 필요한 인증을 확인한다 (D6).
/// - 수집 API: `X-Lighthouse-Key` → 앱을 찾아 `RequestContext.app`에 넣고, 키별 요청 수를 제한한다.
/// - 관리 API: `Authorization: Bearer <관리자 토큰>`
/// 표에 없는 작업은 막는다. 명세에 작업을 추가하면 `access(for:)`도 고쳐야 한다 (테스트가 확인).
struct AuthMiddleware: ServerMiddleware {
    enum Access: Equatable {
        case open
        case ingest
        case admin
    }

    static func access(for operationID: String) -> Access? {
        switch operationID {
        case "getHealth": .open
        case "postEvents", "postCrash", "getLatestRelease": .ingest
        case "listApps", "getAppSummary", "createRelease", "uploadSymbols", "listCrashGroups", "getCrashGroup": .admin
        default: nil
        }
    }

    let db: any Database
    let adminToken: String
    let limiter: RateLimiter

    func intercept(
        _ request: HTTPRequest,
        body: HTTPBody?,
        metadata: ServerRequestMetadata,
        operationID: String,
        next: @Sendable (HTTPRequest, HTTPBody?, ServerRequestMetadata) async throws -> (HTTPResponse, HTTPBody?)
    ) async throws -> (HTTPResponse, HTTPBody?) {
        switch Self.access(for: operationID) {
        case .open:
            return try await next(request, body, metadata)

        case .admin:
            let header = request.headerFields[.authorization] ?? ""
            guard header.hasPrefix("Bearer "), constantTimeEquals(String(header.dropFirst(7)), adminToken) else {
                return errorResponse(.unauthorized, code: "invalid_token", message: "관리자 토큰이 없거나 틀렸어요.")
            }
            return try await next(request, body, metadata)

        case .ingest:
            guard let key = request.headerFields[.lighthouseKey], !key.isEmpty,
                  let app = try await RegisteredApp.query(on: db).filter(\.$ingestKey == key).first(),
                  let appID = app.id
            else {
                return errorResponse(.unauthorized, code: "invalid_key", message: "수집용 키가 없거나 틀렸어요.")
            }
            if let retryAfter = await limiter.acquire(appID) {
                return errorResponse(
                    .tooManyRequests,
                    code: "rate_limited",
                    message: "요청이 너무 많아요. \(retryAfter)초 뒤에 다시 보내 주세요.",
                    headers: [.retryAfter: String(retryAfter)]
                )
            }
            return try await RequestContext.$app.withValue(AuthenticatedApp(id: appID, bundleID: app.bundleID)) {
                try await next(request, body, metadata)
            }

        case nil:
            return errorResponse(.forbidden, code: "unknown_operation", message: "인증 규칙이 없는 작업이에요: \(operationID)")
        }
    }
}

/// 토큰 비교에 걸리는 시간으로 토큰을 알아내지 못하게, 길이가 같으면 항상 끝까지 비교한다.
func constantTimeEquals(_ a: String, _ b: String) -> Bool {
    let a = Array(a.utf8), b = Array(b.utf8)
    guard a.count == b.count else { return false }
    var diff: UInt8 = 0
    for i in a.indices { diff |= a[i] ^ b[i] }
    return diff == 0
}

// MARK: - 본문 크기 제한

/// OpenAPIVapor는 본문을 스트림으로 넘겨서 Vapor의 본문 크기 제한이 걸리지 않는다. 여기서 막는다.
struct BodyLimitMiddleware: ServerMiddleware {
    let maxBytes: Int
    /// 작업마다 다른 한도 (심볼 목록은 크다)
    var overrides: [String: Int] = [:]

    func intercept(
        _ request: HTTPRequest,
        body: HTTPBody?,
        metadata: ServerRequestMetadata,
        operationID: String,
        next: @Sendable (HTTPRequest, HTTPBody?, ServerRequestMetadata) async throws -> (HTTPResponse, HTTPBody?)
    ) async throws -> (HTTPResponse, HTTPBody?) {
        guard let body else { return try await next(request, nil, metadata) }
        let maxBytes = overrides[operationID] ?? self.maxBytes
        let tooLarge = errorResponse(.contentTooLarge, code: "body_too_large", message: "요청 본문이 \(maxBytes)바이트를 넘어요.")
        if case .known(let length) = body.length, length > maxBytes {
            return tooLarge
        }
        var data = Data()
        for try await chunk in body {
            guard data.count + chunk.count <= maxBytes else { return tooLarge }
            data.append(contentsOf: chunk)
        }
        return try await next(request, HTTPBody(data), metadata)
    }
}

// MARK: - 오류 응답

/// 명세에 없는 상태 코드(예: 501)로 답할 때 핸들러가 던진다.
/// 생성 코드는 `.undocumented` 응답의 본문을 버리므로, 본문이 필요하면 이걸 쓴다.
struct APIError: Error, HTTPResponseConvertible {
    let httpStatus: HTTPResponse.Status
    let code: String
    let message: String

    init(_ status: HTTPResponse.Status, code: String, message: String) {
        self.httpStatus = status
        self.code = code
        self.message = message
    }

    var response: (HTTPResponse, HTTPBody?) { errorResponse(httpStatus, code: code, message: message) }
}

/// 요청 형식 오류(필수 값 없음, JSON 깨짐 등)는 400대 + 명세의 Error 형식으로,
/// 그 밖의 오류는 기록한 뒤 내부 내용을 드러내지 않고 500으로 돌려준다.
struct ErrorMiddleware: ServerMiddleware {
    let logger: Logger

    func intercept(
        _ request: HTTPRequest,
        body: HTTPBody?,
        metadata: ServerRequestMetadata,
        operationID: String,
        next: @Sendable (HTTPRequest, HTTPBody?, ServerRequestMetadata) async throws -> (HTTPResponse, HTTPBody?)
    ) async throws -> (HTTPResponse, HTTPBody?) {
        do {
            return try await next(request, body, metadata)
        } catch let error as ServerError where error.underlyingError is APIError {
            return (error.underlyingError as! APIError).response
        } catch let error as ServerError where error.httpStatus.kind == .clientError {
            let code = switch error.httpStatus {
            case .unsupportedMediaType: "unsupported_media_type"
            case .notAcceptable: "not_acceptable"
            default: "bad_request"
            }
            return errorResponse(error.httpStatus, code: code, message: "\(error.underlyingError)")
        } catch {
            logger.error("\(operationID) 처리 중 오류", metadata: ["error": "\(String(reflecting: error))"])
            return errorResponse(.internalServerError, code: "internal_error", message: "서버 오류가 났어요.")
        }
    }
}
