import Fluent
import FluentPostgresDriver
import OpenAPIVapor
import Vapor

func configure(_ app: Application, settings: Settings) async throws {
    let postgres = try SQLPostgresConfiguration(url: settings.databaseURL)
    app.databases.use(.postgres(configuration: postgres), as: .psql)
    app.migrations.add(CreateInitialSchema())
    app.migrations.add(AddCrashGrouping())

    app.asyncCommands.use(RegisterAppCommand(), as: "register-app")

    // 호스팅 서비스는 PORT로 포트를 정해 준다. 컨테이너 밖에서 접속할 수 있게 production에서는 모든 주소에서 받는다.
    if let port = Environment.get("PORT").flatMap(Int.init) {
        app.http.server.configuration.port = port
    }
    if app.environment == .production {
        app.http.server.configuration.hostname = "0.0.0.0"
    }
    if settings.autoMigrate {
        try await app.autoMigrate()
    }

    // 모든 경로는 api/openapi.yaml에서 만든 코드(Generated/Server.swift)가 등록한다.
    let api = LighthouseAPI(db: app.db)
    try api.registerHandlers(
        on: VaporTransport(routesBuilder: app),
        middlewares: [
            ErrorMiddleware(logger: app.logger),
            AuthMiddleware(
                db: app.db,
                adminToken: settings.adminToken,
                limiter: RateLimiter(requestsPerMinute: settings.ingestRequestsPerMinute)
            ),
            BodyLimitMiddleware(
                maxBytes: settings.maxRequestBodyBytes,
                overrides: ["uploadSymbols": settings.maxSymbolBodyBytes]
            ),
        ]
    )
}
