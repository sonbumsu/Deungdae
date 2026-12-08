import DashboardCore
import SwiftUI
import WidgetKit

@main
struct DashboardApp: App {
    @State private var session = Session()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(session)
        }
    }
}

/// 서버 주소·토큰과 그걸로 만든 서비스. 토큰을 바꾸면 서비스와 캐시를 새로 한다.
@MainActor
@Observable
final class Session {
    private(set) var credentials: Credentials?
    private(set) var service: (any DashboardService)?
    let cache: ResponseCache?
    private let store: any CredentialStore

    init(store: any CredentialStore = KeychainCredentialStore.fromBundle()) {
        self.store = store
        cache = try? ResponseCache.shared()
        var stored = store.load()
        #if DEBUG
        // 시뮬레이터 확인용: SIMCTL_CHILD_LIGHTHOUSE_TOKEN=… xcrun simctl launch … (디버그 빌드에서만)
        if stored == nil, let token = ProcessInfo.processInfo.environment["LIGHTHOUSE_TOKEN"] {
            stored = Credentials(serverURL: Credentials.defaultServerURL, token: token)
            try? store.save(stored!)
        }
        #endif
        apply(stored)
    }

    func save(_ credentials: Credentials) throws {
        try store.save(credentials)
        if credentials != self.credentials { cache?.removeAll() }
        apply(credentials)
        WidgetCenter.shared.reloadAllTimelines()
    }

    func signOut() {
        store.clear()
        cache?.removeAll()
        apply(nil)
        WidgetCenter.shared.reloadAllTimelines()
    }

    private func apply(_ credentials: Credentials?) {
        self.credentials = credentials
        service = credentials.map { LiveDashboardService(serverURL: $0.serverURL, token: $0.token) }
    }
}

struct RootView: View {
    @Environment(Session.self) private var session

    var body: some View {
        if let service = session.service {
            AppListView(service: service, cache: session.cache)
                // 토큰을 바꾸면 목록을 처음부터
                .id(session.credentials?.token)
        } else {
            NavigationStack {
                SettingsView(isFirstRun: true)
            }
        }
    }
}
