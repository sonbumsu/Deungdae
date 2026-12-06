import Logging
import Vapor

@main
enum Entrypoint {
    static func main() async throws {
        var env = try Environment.detect()
        try LoggingSystem.bootstrap(from: &env)

        // Application.make가 .env 파일을 읽으므로, 설정은 그 뒤에 읽는다.
        let app = try await Application.make(env)
        do {
            try await configure(app, settings: Settings.fromEnvironment())
            try await app.execute()
        } catch {
            app.logger.report(error: error)
            try? await app.asyncShutdown()
            throw error
        }
        try await app.asyncShutdown()
    }
}
