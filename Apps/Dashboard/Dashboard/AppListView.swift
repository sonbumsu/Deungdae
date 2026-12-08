import DashboardCore
import SwiftUI

enum Route: Hashable {
    case app(AppOverview)
    case crashGroup(id: String, title: String)
}

struct AppListView: View {
    @State private var model: AppListModel
    @State private var path: [Route] = []
    @State private var showsSettings = false
    private let service: any DashboardService
    private let cache: ResponseCache?

    init(service: any DashboardService, cache: ResponseCache?) {
        self.service = service
        self.cache = cache
        _model = State(initialValue: AppListModel(service: service, cache: cache))
    }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if model.apps.isStale, let error = model.apps.error {
                    Section { StaleBanner(error: error, fetchedAt: model.apps.fetchedAt) }
                }
                if model.apps.value != nil {
                    Section {
                        ForEach(model.sortedApps) { app in
                            NavigationLink(value: Route.app(app)) { AppRow(app: app) }
                        }
                    } header: {
                        Text("최근 24시간 크래시 \(model.totalCrashesLast24h)건")
                    }
                }
            }
            .overlay { LoadStateView(loadable: model.apps) { await model.refresh() } }
            .overlay {
                if model.apps.value?.isEmpty == true {
                    ContentUnavailableView("등록된 앱이 없어요", systemImage: "app.dashed",
                                           description: Text("서버에 앱을 등록하면 여기에 나와요."))
                }
            }
            .navigationTitle("등대")
            .refreshable { await model.refresh() }
            .task {
                await model.refresh()
                #if DEBUG
                // 시뮬레이터 확인용 (디버그 빌드에서만):
                //   SIMCTL_CHILD_LIGHTHOUSE_OPEN_APP=<bundleID>  [SIMCTL_CHILD_LIGHTHOUSE_OPEN_GROUP=<묶음 id>|<제목>]
                let environment = ProcessInfo.processInfo.environment
                if let bundleID = environment["LIGHTHOUSE_OPEN_APP"],
                   let app = model.apps.value?.first(where: { $0.bundleID == bundleID }) {
                    path = [.app(app)]
                    if let group = environment["LIGHTHOUSE_OPEN_GROUP"]?.split(separator: "|", maxSplits: 1),
                       group.count == 2 {
                        path.append(.crashGroup(id: String(group[0]), title: String(group[1])))
                    }
                }
                #endif
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("설정", systemImage: "gearshape") { showsSettings = true }
                }
            }
            .sheet(isPresented: $showsSettings) {
                NavigationStack { SettingsView(isFirstRun: false) }
            }
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .app(let app):
                    AppDetailView(app: app, service: service, cache: cache)
                case .crashGroup(let id, let title):
                    CrashGroupView(groupID: id, title: title, service: service, cache: cache)
                }
            }
            .onOpenURL { url in
                // lighthouse://app/<bundleID> (위젯에서)
                guard url.host() == "app", let bundleID = url.pathComponents.dropFirst().first,
                      let app = model.apps.value?.first(where: { $0.bundleID == bundleID }) else { return }
                path = [.app(app)]
            }
            .onChange(of: model.apps.error) { _, error in
                if error == .unauthorized { showsSettings = true }
            }
        }
    }
}

private struct AppRow: View {
    let app: AppOverview

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 4) {
                Text(app.name).font(.headline)
                HStack(spacing: 12) {
                    if let version = app.latestVersion {
                        Label(version, systemImage: "tag")
                    }
                    Label("\(app.activeInstalls30d)", systemImage: "person.2")
                        .accessibilityLabel("30일 활성 설치 \(app.activeInstalls30d)")
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .labelStyle(.titleAndIcon)
            }
            Spacer()
            CrashBadge(count: app.crashesLast24h)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        .accessibilityHint("7일 크래시 \(app.crashesLast7d)건")
    }
}
