import SwiftUI

struct AdvisorReportHistoryView: View {
    let controller: AdvisorAnalysisController
    let openDeterministicProposal: (ActionPlanProposal) -> Void

    var body: some View {
        DisclosureGroup {
            if controller.historyPage.reports.isEmpty {
                Text("尚无已保存的分析报告。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.top, 8)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(controller.historyPage.reports) { summary in
                        Button {
                            Task { await controller.selectHistoryRecord(id: summary.id) }
                        } label: {
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(Self.dateFormatter.string(from: summary.generatedAt))
                                        .font(.callout.weight(.medium))
                                    Text("\(originText(summary.origin)) · 账本修订 \(summary.sourceLedgerRevision) · \(summary.modelID) · 资讯 \(summary.newsItemCount) 条")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption)
                                    .foregroundStyle(.tertiary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        if summary.id != controller.historyPage.reports.last?.id { Divider() }
                    }
                    if controller.historyPage.nextOffset != nil {
                        Button("加载更多") {
                            Task { await controller.loadMoreHistory() }
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .padding(.top, 8)
            }

            if let selected = controller.selectedHistoryRecord {
                Divider().padding(.vertical, 8)
                if let presentation = selected.presentation {
                    AdvisorReportView(
                        report: presentation,
                        openDeterministicProposal: openDeterministicProposal
                    )
                } else {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("迁移的历史报告")
                            .font(.headline)
                        Text("生成于 \(Self.dateFormatter.string(from: selected.summary.generatedAt))")
                        Text("账本修订 \(selected.summary.sourceLedgerRevision) · \(selected.summary.modelID)")
                        Text("旧版报告内容已完整保存在加密历史中；此版本不重新执行或改写旧报告。")
                    }
                    .font(.callout)
                    .foregroundStyle(.secondary)
                }
            }
        } label: {
            Label(
                "报告历史（\(controller.historyPage.totalCount)）",
                systemImage: "clock.arrow.circlepath"
            )
            .font(.headline)
        }
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter
    }()

    private func originText(_ origin: AdvisorReportOrigin) -> String {
        switch origin {
        case .manual: "手动生成"
        case .automatic: "每日自动"
        }
    }
}
