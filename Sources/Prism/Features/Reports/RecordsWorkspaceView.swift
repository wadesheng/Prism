import SwiftUI

enum RecordsWorkspaceMode: String, CaseIterable, Identifiable {
    case advisorReports = "顾问报告"
    case periodicReports = "周期报告"
    case intelligenceEvidence = "资讯证据"

    var id: String { rawValue }
}

struct RecordsWorkspaceView: View {
    let store: AppStore
    let snapshot: LedgerSnapshot
    let referenceDate: Date
    let diagnostics: LocalDiagnosticsController?
    let advisorController: AdvisorAnalysisController?
    let intelligenceController: HoldingsIntelligenceController?
    let intelligenceFailureMessage: String?
    let retryIntelligence: (() async -> Void)?
    let marketDataController: MarketDataController?
    let session: WorkspaceSession
    let onOpenAnalysis: () -> Void

    @State private var mode: RecordsWorkspaceMode = .periodicReports

    var body: some View {
        VStack(spacing: 0) {
            PrismPageHeader(
                "记录",
                subtitle: "报告与资讯证据保留生成时的口径、来源和限制。"
            ) {
                Picker("记录类型", selection: modeBinding) {
                    ForEach(RecordsWorkspaceMode.allCases) {
                        Text($0.rawValue).tag($0)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 360)
            }
            .padding(.horizontal, PrismTheme.pagePadding)
            .padding(.top, 22)
            .padding(.bottom, 16)
            Divider()

            switch mode {
            case .advisorReports:
                AdvisorReportRecordsView(
                    controller: advisorController,
                    searchText: session.query(for: .reports),
                    onOpenAnalysis: onOpenAnalysis
                )
            case .periodicReports:
                PeriodicReportsView(
                    store: store,
                    snapshot: snapshot,
                    referenceDate: referenceDate,
                    diagnostics: diagnostics,
                    query: session.query(for: .reports)
                )
            case .intelligenceEvidence:
                HoldingsIntelligenceView(
                    controller: intelligenceController,
                    failureMessage: intelligenceFailureMessage,
                    retry: retryIntelligence,
                    marketDataController: marketDataController,
                    query: session.query(for: .intelligence),
                    session: session
                )
            }
        }
        .navigationTitle("记录")
        .onAppear { synchronizeMode() }
        .onChange(of: session.section) { _, _ in
            synchronizeMode()
        }
    }

    private var modeBinding: Binding<RecordsWorkspaceMode> {
        Binding(
            get: { mode },
            set: { selected in
                mode = selected
                switch selected {
                case .advisorReports, .periodicReports:
                    session.selectSection(.reports)
                case .intelligenceEvidence:
                    session.selectSection(.intelligence)
                }
            }
        )
    }

    private func synchronizeMode() {
        switch session.section {
        case .intelligence:
            mode = .intelligenceEvidence
        case .reports where mode != .advisorReports:
            mode = .periodicReports
        default:
            break
        }
    }
}

private struct AdvisorReportRecordsView: View {
    let controller: AdvisorAnalysisController?
    let searchText: String
    let onOpenAnalysis: () -> Void

    var body: some View {
        if let controller {
            HSplitView {
                reportList(controller)
                    .frame(
                        minWidth: 280,
                        idealWidth: 320,
                        maxWidth: 380
                    )
                reportDetail(controller)
                    .frame(minWidth: 560)
            }
        } else {
            ContentUnavailableView(
                "顾问报告不可用",
                systemImage: "sparkles",
                description: Text("在设置中选择并配置云端顾问 Provider 后，可生成并保存报告。")
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func reportList(
        _ controller: AdvisorAnalysisController
    ) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text("顾问报告")
                    .font(.headline)
                Spacer()
                Text("\(controller.historyPage.totalCount)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(14)
            Divider()

            if controller.historyPage.reports.isEmpty {
                ContentUnavailableView(
                    "尚无顾问报告",
                    systemImage: "doc.text.magnifyingglass",
                    description: Text("顾问报告只有通过本地结构校验后才会进入历史。")
                )
            } else {
                List {
                    ForEach(controller.historyPage.reports) { report in
                        Button {
                            Task {
                                await controller.selectHistoryRecord(
                                    id: report.id
                                )
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                HStack {
                                    Text(
                                        report.generatedAt.formatted(
                                            date: .abbreviated,
                                            time: .shortened
                                        )
                                    )
                                    .font(.headline)
                                    Spacer()
                                    PrismStatusDot(color: .green)
                                }
                                Text(
                                    "\(originTitle(report.origin)) · "
                                        + "\(providerTitle(report.providerID)) · "
                                        + report.modelID
                                )
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                Text(
                                    "账本修订 \(report.sourceLedgerRevision) · "
                                        + "资讯 \(report.newsItemCount) 条"
                                )
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                            }
                            .padding(.vertical, 4)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .listStyle(.sidebar)
            }
        }
        .task(id: searchText) {
            let query = (try? AdvisorReportHistoryQuery(text: searchText))
                ?? .all
            await controller.applyHistoryQuery(query)
        }
    }

    @ViewBuilder
    private func reportDetail(
        _ controller: AdvisorAnalysisController
    ) -> some View {
        if let selected = controller.selectedHistoryRecord {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if let presentation = selected.presentation {
                        AdvisorReportView(
                            report: presentation,
                            openDeterministicProposal: { _ in
                                onOpenAnalysis()
                            }
                        )
                    } else {
                        ContentUnavailableView(
                            "迁移的历史报告",
                            systemImage: "archivebox",
                            description: Text(
                                "旧版内容仍完整保存在加密历史中，但不会被重新解释或改写。"
                            )
                        )
                    }
                }
                .padding(PrismTheme.pagePadding)
                .frame(maxWidth: 820, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .top)
            }
        } else {
            ContentUnavailableView(
                "选择一份顾问报告",
                systemImage: "doc.text",
                description: Text("报告正文、证据和生成元数据会显示在这里。")
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func originTitle(
        _ origin: AdvisorReportOrigin
    ) -> String {
        switch origin {
        case .manual: "手动"
        case .automatic: "自动"
        }
    }

    private func providerTitle(_ providerID: String) -> String {
        CloudAdvisorProviderID(rawValue: providerID)?.shortName
            ?? providerID
    }
}
