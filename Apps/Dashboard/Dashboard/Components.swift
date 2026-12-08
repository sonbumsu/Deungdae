import DashboardCore
import SwiftUI

/// 서버에 닿지 못해 캐시를 보여 줄 때 화면 위에 띄우는 띠
struct StaleBanner: View {
    let error: DashboardError
    let fetchedAt: Date?

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(error == .offline ? "오프라인" : "새로 받지 못했어요")
                    .font(.subheadline.weight(.semibold))
                if let fetchedAt {
                    Text("마지막으로 받은 때: \(fetchedAt, format: .relative(presentation: .named))")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        } icon: {
            Image(systemName: error == .offline ? "wifi.slash" : "exclamationmark.triangle")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

/// 처음 불러오는 중이거나, 캐시도 없이 실패했을 때
struct LoadStateView<Value: Codable & Sendable>: View {
    let loadable: Loadable<Value>
    let retry: () async -> Void

    var body: some View {
        if let error = loadable.failedWithoutValue {
            ContentUnavailableView {
                Label("불러오지 못했어요", systemImage: "exclamationmark.icloud")
            } description: {
                Text(error.message)
            } actions: {
                Button("다시 시도") { Task { await retry() } }
                    .buttonStyle(.borderedProminent)
            }
        } else if loadable.value == nil {
            ProgressView("불러오는 중")
        }
    }
}

/// 크래시 수 배지. 0이면 회색, 있으면 빨강.
struct CrashBadge: View {
    let count: Int

    var body: some View {
        Text(count, format: .number)
            .font(.subheadline.weight(.semibold).monospacedDigit())
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .foregroundStyle(count > 0 ? Color.white : Color.secondary)
            .background(count > 0 ? Color.red : Color(.tertiarySystemFill), in: .capsule)
            .accessibilityLabel("최근 24시간 크래시 \(count)건")
    }
}

extension CrashKind {
    var label: String { self == .crash ? "크래시" : "멈춤" }
    var symbol: String { self == .crash ? "bolt.trianglebadge.exclamationmark" : "hourglass" }
}

extension CrashGroupStatus {
    var label: String { self == .open ? "열림" : "해결됨" }
}
