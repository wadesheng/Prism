import SwiftUI

struct AdvisorReportHistoryView: View {
    let controller: AdvisorAnalysisController
    let searchText: String
    let openDeterministicProposal: (ActionPlanProposal) -> Void
    @State private var isExpanded = false
    @State private var originFilter = AdvisorHistoryOriginFilter.all
    @State private var newsParticipation = AdvisorReportNewsParticipation.any
    @State private var includesStartDate = false
    @State private var includesEndDate = false
    @State private var startDate = Date()
    @State private var endDate = Date()
    @State private var selectedIDs: Set<String> = []
    @State private var pendingDeletionIDs: Set<String> = []
    @State private var filterError: String?

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            filters
                .padding(.top, 8)
            AdvisorReportExportControls(
                controller: controller,
                selectedRecord: controller.selectedHistoryRecord
            )
            if let filterError {
                Label(filterError, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            if controller.historyPage.reports.isEmpty {
                Text(controller.historyQuery.isUnfiltered
                    ? "尚无已保存的分析报告。"
                    : "没有匹配当前条件的报告。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.top, 8)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(controller.historyPage.reports) { summary in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Toggle(
                                "选择报告",
                                isOn: selectionBinding(summary.id)
                            )
                            .labelsHidden()
                            Button {
                                Task { await controller.selectHistoryRecord(id: summary.id) }
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(Self.dateFormatter.string(from: summary.generatedAt))
                                        .font(.callout.weight(.medium))
                                    Text(summaryMetadata(summary))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(controller.isDeletingHistory)
                            Button(role: .destructive) {
                                pendingDeletionIDs = [summary.id]
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                            .help("永久删除这份报告")
                            .disabled(isDeletionUnavailable)
                        }
                        if summary.id != controller.historyPage.reports.last?.id { Divider() }
                    }
                    if !selectedIDs.isEmpty {
                        HStack {
                            Text("已选择 \(selectedIDs.count) 份")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("取消选择") { selectedIDs.removeAll() }
                            Button("永久删除所选", role: .destructive) {
                                pendingDeletionIDs = selectedIDs
                            }
                            .disabled(isDeletionUnavailable)
                        }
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
                        Text(reportIdentityMetadata(selected.summary))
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
        .task(id: queryTaskID) { await applyQuery() }
        .onChange(of: searchText) { _, value in
            if !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                isExpanded = true
            }
        }
        .onChange(of: controller.historyPage.reports.map(\.id)) { _, visibleIDs in
            selectedIDs.formIntersection(visibleIDs)
        }
        .confirmationDialog(
            "永久删除顾问报告？",
            isPresented: deletionConfirmation,
            titleVisibility: .visible
        ) {
            Button(
                "永久删除 \(pendingDeletionIDs.count) 份报告",
                role: .destructive
            ) {
                let ids = pendingDeletionIDs.sorted()
                pendingDeletionIDs.removeAll()
                selectedIDs.subtract(ids)
                Task { await controller.deleteHistory(ids: ids) }
            }
            .disabled(isDeletionUnavailable)
            Button("取消", role: .cancel) { pendingDeletionIDs.removeAll() }
        } message: {
            Text("报告内容、引用和审计信息将被永久移除。此操作不影响账本、资讯缓存、其他报告或每日自动执行状态。")
        }
    }

    private var filters: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Picker("来源", selection: $originFilter) {
                    ForEach(AdvisorHistoryOriginFilter.allCases) { value in
                        Text(value.title).tag(value)
                    }
                }
                .frame(maxWidth: 180)
                Picker("资讯", selection: $newsParticipation) {
                    Text("全部报告").tag(AdvisorReportNewsParticipation.any)
                    Text("包含资讯").tag(AdvisorReportNewsParticipation.withNews)
                    Text("纯财务").tag(AdvisorReportNewsParticipation.financeOnly)
                }
                .frame(maxWidth: 180)
                Spacer()
            }
            HStack(spacing: 10) {
                Toggle("起始日期", isOn: $includesStartDate)
                if includesStartDate {
                    DatePicker("", selection: $startDate, displayedComponents: .date)
                        .labelsHidden()
                }
                Toggle("结束日期", isOn: $includesEndDate)
                if includesEndDate {
                    DatePicker("", selection: $endDate, displayedComponents: .date)
                        .labelsHidden()
                }
                Spacer()
            }
            .font(.caption)
        }
    }

    private var queryTaskID: AdvisorHistoryQueryTaskID {
        AdvisorHistoryQueryTaskID(
            searchText: searchText,
            origin: originFilter,
            news: newsParticipation,
            includesStartDate: includesStartDate,
            startDate: startDate,
            includesEndDate: includesEndDate,
            endDate: endDate
        )
    }

    @MainActor private func applyQuery() async {
        do {
            if !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                isExpanded = true
            }
            let query = try AdvisorReportHistoryQuery(
                generatedFrom: includesStartDate
                    ? try AdvisorReportHistoryDateFilter.startOfBeijingDay(
                        for: startDate,
                        displayedIn: .current
                    ) : nil,
                generatedBefore: includesEndDate
                    ? try AdvisorReportHistoryDateFilter.dayAfterBeijingDay(
                        for: endDate,
                        displayedIn: .current
                    ) : nil,
                origin: originFilter.origin,
                newsParticipation: newsParticipation,
                text: searchText
            )
            filterError = nil
            await controller.applyHistoryQuery(query)
        } catch {
            filterError = "日期范围无效，或搜索文字超过 512 字节。"
        }
    }

    private func selectionBinding(_ id: String) -> Binding<Bool> {
        Binding(
            get: { selectedIDs.contains(id) },
            set: { selected in
                if selected { selectedIDs.insert(id) }
                else { selectedIDs.remove(id) }
            }
        )
    }

    private var deletionConfirmation: Binding<Bool> {
        Binding(
            get: { !pendingDeletionIDs.isEmpty },
            set: { if !$0 { pendingDeletionIDs.removeAll() } }
        )
    }

    private var isDeletionUnavailable: Bool {
        controller.isDeletingHistory || controller.generationStatus == .generating
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter
    }()

    private func summaryMetadata(_ summary: AdvisorReportHistorySummary) -> String {
        "\(originText(summary.origin)) · "
            + reportIdentityMetadata(summary)
            + " · "
            + "资讯 \(summary.newsItemCount) 条"
    }

    private func reportIdentityMetadata(_ summary: AdvisorReportHistorySummary) -> String {
        "账本修订 \(summary.sourceLedgerRevision) · "
            + "\(providerText(summary.providerID)) · "
            + summary.modelID
    }

    private func originText(_ origin: AdvisorReportOrigin) -> String {
        switch origin {
        case .manual: "手动生成"
        case .automatic: "每日自动"
        }
    }

    private func providerText(_ providerID: String) -> String {
        CloudAdvisorProviderID(rawValue: providerID)?.shortName ?? providerID
    }
}

private enum AdvisorHistoryOriginFilter: String, CaseIterable, Hashable, Identifiable {
    case all, manual, automatic
    var id: String { rawValue }
    var origin: AdvisorReportOrigin? {
        switch self {
        case .all: nil
        case .manual: .manual
        case .automatic: .automatic
        }
    }
    var title: String {
        switch self {
        case .all: "全部来源"
        case .manual: "手动生成"
        case .automatic: "每日自动"
        }
    }
}

private struct AdvisorHistoryQueryTaskID: Hashable {
    let searchText: String
    let origin: AdvisorHistoryOriginFilter
    let news: AdvisorReportNewsParticipation
    let includesStartDate: Bool
    let startDate: Date
    let includesEndDate: Bool
    let endDate: Date
}
