import DashboardCore
import SwiftUI
import WidgetKit

@main
struct LighthouseWidgets: WidgetBundle {
    var body: some Widget {
        CrashWidget()
    }
}

/// 홈 화면 위젯: 최근 24시간 크래시
struct CrashWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "CrashWidget", provider: CrashProvider()) { entry in
            CrashWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("최근 24시간 크래시")
        .description("모든 앱의 최근 24시간 크래시 수를 보여 줘요.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular])
    }
}

struct CrashEntry: TimelineEntry {
    enum State { case loaded(CrashDigest), signedOut, failed }

    var date: Date
    var state: State
    /// 서버에서 못 받아 캐시를 보여 주는 중이면 그 캐시의 시각
    var staleSince: Date?

    static let placeholder = CrashEntry(date: .now, state: .loaded(CrashDigest(apps: [
        AppOverview(bundleID: "a", name: "패드맥", latestVersion: nil, activeInstalls30d: 0, crashesLast24h: 2, crashesLast7d: 2),
        AppOverview(bundleID: "b", name: "노티펫", latestVersion: nil, activeInstalls30d: 0, crashesLast24h: 1, crashesLast7d: 1),
    ])))
}

struct CrashProvider: TimelineProvider {
    func placeholder(in context: Context) -> CrashEntry { .placeholder }

    func getSnapshot(in context: Context, completion: @escaping @Sendable (CrashEntry) -> Void) {
        if context.isPreview {
            completion(.placeholder)
            return
        }
        Task { completion(await load()) }
    }

    func getTimeline(in context: Context, completion: @escaping @Sendable (Timeline<CrashEntry>) -> Void) {
        Task {
            let entry = await load()
            // 30분마다. 시스템이 횟수를 조절한다.
            completion(Timeline(entries: [entry], policy: .after(.now.addingTimeInterval(30 * 60))))
        }
    }

    /// 서버에서 받고 캐시에 쓴다. 못 받으면 앱이 마지막으로 받은 목록(같은 캐시)을 쓴다.
    private func load() async -> CrashEntry {
        let cache = try? ResponseCache.shared()
        if let credentials = KeychainCredentialStore.fromBundle().load() {
            let service = LiveDashboardService(serverURL: credentials.serverURL, token: credentials.token)
            if let apps = try? await service.apps() {
                cache?.write(apps, key: CacheKey.apps)
                return CrashEntry(date: .now, state: .loaded(CrashDigest(apps: apps)))
            }
        }
        if let cached = cache?.read([AppOverview].self, key: CacheKey.apps) {
            return CrashEntry(date: .now, state: .loaded(CrashDigest(apps: cached.value)), staleSince: cached.fetchedAt)
        }
        let signedIn = KeychainCredentialStore.fromBundle().load() != nil
        return CrashEntry(date: .now, state: signedIn ? .failed : .signedOut)
    }
}

struct CrashWidgetView: View {
    let entry: CrashEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch entry.state {
        case .loaded(let digest):
            switch family {
            case .accessoryCircular: circular(digest)
            case .accessoryRectangular: rectangular(digest)
            case .systemMedium: medium(digest)
            default: small(digest)
            }
        case .signedOut:
            message("앱에서 서버를 연결해 주세요", symbol: "key")
        case .failed:
            message("불러오지 못했어요", symbol: "wifi.slash")
        }
    }

    private func total(_ digest: CrashDigest) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(digest.total, format: .number)
                .font(.system(.largeTitle, design: .rounded).weight(.bold).monospacedDigit())
                .foregroundStyle(digest.total > 0 ? Color.red : Color.primary)
                .contentTransition(.numericText())
            Text("최근 24시간 크래시")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func small(_ digest: CrashDigest) -> some View {
        VStack(alignment: .leading) {
            Label("등대", systemImage: "light.beacon.max").font(.caption.weight(.semibold))
            Spacer()
            total(digest)
            footer(digest)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func medium(_ digest: CrashDigest) -> some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading) {
                Label("등대", systemImage: "light.beacon.max").font(.caption.weight(.semibold))
                Spacer()
                total(digest)
                footer(digest)
            }
            VStack(alignment: .leading, spacing: 6) {
                if digest.apps.isEmpty {
                    Spacer()
                    Label("앱 \(digest.appCount)개 모두 조용해요", systemImage: "checkmark.seal")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Spacer()
                } else {
                    ForEach(digest.apps.prefix(4)) { app in
                        Link(destination: URL(string: "lighthouse://app/\(app.bundleID)")!) {
                            HStack {
                                Text(app.name).lineLimit(1)
                                Spacer()
                                Text(app.crashes, format: .number).monospacedDigit().foregroundStyle(.red)
                            }
                            .font(.subheadline)
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder
    private func footer(_ digest: CrashDigest) -> some View {
        if let staleSince = entry.staleSince {
            Text("\(staleSince, format: .relative(presentation: .named)) 기준")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private func circular(_ digest: CrashDigest) -> some View {
        ZStack {
            AccessoryWidgetBackground()
            VStack(spacing: 0) {
                Image(systemName: "bolt.fill").font(.caption2)
                Text(digest.total, format: .number).font(.title3.weight(.bold).monospacedDigit())
            }
        }
        .accessibilityLabel("최근 24시간 크래시 \(digest.total)건")
    }

    private func rectangular(_ digest: CrashDigest) -> some View {
        VStack(alignment: .leading) {
            Text("크래시 \(digest.total)건").font(.headline)
            Text(digest.apps.first.map { "\($0.name) \($0.crashes)건" } ?? "모두 조용해요")
                .font(.caption)
        }
        .accessibilityElement(children: .combine)
    }

    private func message(_ text: String, symbol: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: symbol).font(.title2)
            Text(text).font(.caption).multilineTextAlignment(.center)
        }
        .foregroundStyle(.secondary)
    }
}

#Preview(as: .systemMedium) {
    CrashWidget()
} timeline: {
    CrashEntry.placeholder
}
