import Charts
import DashboardCore
import SwiftUI

struct AppDetailView: View {
    let app: AppOverview
    @State private var model: AppDetailModel

    init(app: AppOverview, service: any DashboardService, cache: ResponseCache?) {
        self.app = app
        _model = State(initialValue: AppDetailModel(bundleID: app.bundleID, service: service, cache: cache))
    }

    var body: some View {
        List {
            if let error = model.summary.error ?? model.crashGroups.error,
               model.summary.isStale || model.crashGroups.isStale {
                Section { StaleBanner(error: error, fetchedAt: model.summary.fetchedAt) }
            }

            Section {
                Picker("기간", selection: $model.days) {
                    ForEach(AppDetailModel.periods, id: \.self) { Text("\($0)일").tag($0) }
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }

            if let summary = model.summary.value {
                SummarySections(summary: summary, crashFreeText: model.crashFreeText)
            } else if let error = model.summary.failedWithoutValue {
                Section("요약") { Text(error.message).foregroundStyle(.secondary) }
            } else {
                Section("요약") { ProgressView() }
            }

            CrashGroupSection(model: model)
        }
        .navigationTitle(app.name)
        .navigationBarTitleDisplayMode(.large)
        .refreshable { await model.refresh() }
        .task { await model.refresh() }
        .onChange(of: model.days) { Task { await model.refreshSummary() } }
        .onChange(of: model.statusFilter) { Task { await model.refreshCrashGroups() } }
    }
}

private struct SummarySections: View {
    let summary: AppSummary
    let crashFreeText: String?

    var body: some View {
        Section {
            HStack {
                Metric(title: "활성 설치", value: summary.activeInstalls.formatted())
                Divider()
                Metric(title: "크래시 없는 설치", value: crashFreeText ?? "–")
            }
            .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
        }

        Section("하루 활성 설치") {
            Chart(summary.dailyActiveInstalls) { day in
                if let date = day.day {
                    AreaMark(x: .value("날짜", date, unit: .day), y: .value("설치", day.count))
                        .foregroundStyle(.tint.opacity(0.2))
                        .interpolationMethod(.monotone)
                    LineMark(x: .value("날짜", date, unit: .day), y: .value("설치", day.count))
                        .interpolationMethod(.monotone)
                }
            }
            .chartYAxis { AxisMarks(format: IntegerFormatStyle<Int>()) }
            .frame(minHeight: 160)
            .accessibilityElement()
            .accessibilityLabel("하루 활성 설치 차트")
            .accessibilityValue(dailyDescription)
        }

        DistributionSection(title: "버전", shares: summary.versions)
        DistributionSection(title: "macOS", shares: summary.osVersions)
        DistributionSection(title: "칩", shares: summary.architectures.map {
            Share(key: $0.key == "arm64" ? "Apple 실리콘" : $0.key == "x86_64" ? "Intel" : $0.key, count: $0.count)
        })
    }

    private var dailyDescription: String {
        let counts = summary.dailyActiveInstalls.map(\.count)
        guard let last = counts.last, let peak = counts.max() else { return "자료 없음" }
        return "최근 \(last), 최고 \(peak)"
    }
}

private struct Metric: View {
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.subheadline).foregroundStyle(.secondary)
            Text(value).font(.title2.weight(.semibold).monospacedDigit())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// 분포: 가로 막대. 항목이 많으면 위 5개 + "기타".
private struct DistributionSection: View {
    let title: String
    let shares: [Share]

    private var rows: [Share] {
        let sorted = shares.sorted { $0.count > $1.count }
        guard sorted.count > 6 else { return sorted }
        let rest = sorted.dropFirst(5).reduce(0) { $0 + $1.count }
        return Array(sorted.prefix(5)) + [Share(key: "기타", count: rest)]
    }

    private var total: Int { max(shares.reduce(0) { $0 + $1.count }, 1) }

    var body: some View {
        if !shares.isEmpty {
            Section(title) {
                Chart(rows) { share in
                    BarMark(x: .value("설치", share.count), y: .value(title, share.key))
                        .annotation(position: .trailing) {
                            Text(Double(share.count) / Double(total), format: .percent.precision(.fractionLength(0)))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                }
                .chartXAxis(.hidden)
                .frame(height: CGFloat(rows.count) * 32 + 8)
                .accessibilityElement()
                .accessibilityLabel("\(title) 분포")
                .accessibilityValue(rows.map { "\($0.key) \($0.count)" }.joined(separator: ", "))
            }
        }
    }
}

private struct CrashGroupSection: View {
    @Bindable var model: AppDetailModel

    var body: some View {
        Section {
            Picker("상태", selection: $model.statusFilter) {
                Text("열림").tag(CrashGroupStatus?.some(.open))
                Text("해결됨").tag(CrashGroupStatus?.some(.resolved))
                Text("전체").tag(CrashGroupStatus?.none)
            }
            .pickerStyle(.segmented)

            if let groups = model.crashGroups.value {
                if groups.isEmpty {
                    Label(model.statusFilter == .open ? "열린 크래시가 없어요" : "크래시가 없어요",
                          systemImage: "checkmark.seal")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(groups) { group in
                        NavigationLink(value: Route.crashGroup(id: group.id, title: group.title)) {
                            CrashGroupRow(group: group)
                        }
                    }
                }
            } else if let error = model.crashGroups.failedWithoutValue {
                Text(error.message).foregroundStyle(.secondary)
            } else {
                ProgressView()
            }
        } header: {
            Text("크래시 묶음")
        }
    }
}

private struct CrashGroupRow: View {
    let group: CrashGroup

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label {
                Text(group.title).font(.body.monospaced()).lineLimit(2)
            } icon: {
                Image(systemName: group.kind.symbol).foregroundStyle(group.kind == .crash ? .red : .orange)
            }
            HStack(spacing: 12) {
                Text("\(group.occurrences)회 · 설치 \(group.affectedInstalls)")
                Text(group.lastSeenAt, format: .relative(presentation: .named))
                if group.status == .resolved { Text("해결됨").foregroundStyle(.green) }
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(group.kind.label), \(group.title)")
        .accessibilityValue("\(group.occurrences)회, 설치 \(group.affectedInstalls)곳, \(group.status.label)")
    }
}
