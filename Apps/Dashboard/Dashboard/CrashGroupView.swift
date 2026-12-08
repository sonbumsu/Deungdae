import DashboardCore
import SwiftUI

struct CrashGroupView: View {
    let title: String
    @State private var model: CrashGroupModel

    init(groupID: String, title: String, service: any DashboardService, cache: ResponseCache?) {
        self.title = title
        _model = State(initialValue: CrashGroupModel(groupID: groupID, service: service, cache: cache))
    }

    var body: some View {
        List {
            if model.detail.isStale, let error = model.detail.error {
                Section { StaleBanner(error: error, fetchedAt: model.detail.fetchedAt) }
            }
            if let detail = model.detail.value {
                header(detail.group)
                frames(detail)
                reports(detail.recentReports)
            }
        }
        .overlay { LoadStateView(loadable: model.detail) { await model.refresh() } }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await model.refresh() }
        .task { await model.refresh() }
    }

    private func header(_ group: CrashGroup) -> some View {
        Section {
            Text(group.title)
                .font(.title3.monospaced().weight(.semibold))
                .textSelection(.enabled)
            LabeledContent("종류") {
                HStack(spacing: 4) {
                    Image(systemName: group.kind.symbol).foregroundStyle(group.kind == .crash ? .red : .orange)
                    Text(group.kind.label)
                }
            }
            LabeledContent("상태", value: group.status.label)
            LabeledContent("횟수", value: "\(group.occurrences)회")
            LabeledContent("영향받은 설치", value: "\(group.affectedInstalls)")
            LabeledContent("버전", value: group.versions.joined(separator: ", "))
            LabeledContent("처음") { Text(group.firstSeenAt, format: .dateTime) }
            LabeledContent("마지막") { Text(group.lastSeenAt, format: .relative(presentation: .named)) }
        }
    }

    private func frames(_ detail: CrashGroupDetail) -> some View {
        Section {
            ForEach(Array(detail.frames.enumerated()), id: \.offset) { index, frame in
                let isApp = detail.isAppFrame(frame)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(index)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.tertiary)
                        .frame(minWidth: 20, alignment: .trailing)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(frame.displayName)
                            .font(.callout.monospaced().weight(isApp ? .semibold : .regular))
                            .foregroundStyle(isApp ? Color.primary : Color.secondary)
                        Text(frame.binary).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .listRowBackground(isApp ? Color.accentColor.opacity(0.12) : nil)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(index)번 \(isApp ? "앱 코드" : "시스템"), \(frame.displayName), \(frame.binary)")
            }
            .textSelection(.enabled)
        } header: {
            Text("호출 스택")
        } footer: {
            Text("강조된 줄은 심볼을 올린 앱 코드예요.")
        }
    }

    private func reports(_ reports: [CrashReportSummary]) -> some View {
        Section("최근 보고") {
            ForEach(reports) { report in
                VStack(alignment: .leading, spacing: 2) {
                    Text(report.occurredAt, format: .dateTime)
                    Text("\(report.version) · macOS \(report.osVersion) · \(report.architecture)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}
