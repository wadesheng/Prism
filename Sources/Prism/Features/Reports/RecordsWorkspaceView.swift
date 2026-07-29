import SwiftUI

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
    @State private var pendingProposal:
        ActionPlanProposal?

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
            if let context = session.returnContext {
                HStack(spacing: 10) {
                    Label(
                        returnBannerTitle,
                        systemImage: "scope"
                    )
                    .font(.callout)
                    Spacer()
                    Button {
                        _ = session.returnToSource()
                    } label: {
                        Label(
                            "返回\(context.section.title)",
                            systemImage:
                                "arrow.uturn.backward"
                        )
                    }
                    .buttonStyle(.bordered)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 9)
                .background(.bar)
            }
            Divider()

            switch session.recordsMode {
            case .advisorReports:
                if let advisorController {
                    ScrollView {
                        AdvisorReportHistoryView(
                            controller:
                                advisorController,
                            searchText:
                                session.query(
                                    for: .reports
                                ),
                            openDeterministicProposal: {
                                pendingProposal = $0
                            }
                        )
                        .padding(
                            PrismTheme.pagePadding
                        )
                        .frame(
                            maxWidth: 900,
                            alignment: .leading
                        )
                        .frame(
                            maxWidth: .infinity,
                            alignment: .top
                        )
                    }
                } else {
                    ContentUnavailableView(
                        "顾问报告不可用",
                        systemImage: "sparkles",
                        description: Text(
                            "在设置中选择并配置云端服务后，可生成并保存报告。"
                        )
                    )
                }
            case .periodicReports:
                PeriodicReportsView(
                    store: store,
                    snapshot: snapshot,
                    referenceDate: referenceDate,
                    diagnostics: diagnostics,
                    query: session.query(for: .reports),
                    session: session,
                    onOpenFinancialReview: {
                        period in
                        session
                            .drillDownToFinancialReview(
                                period: period
                            )
                    }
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
        .onAppear {
            applyPendingTarget()
        }
        .onChange(
            of: session.pendingTarget
        ) { _, _ in
            applyPendingTarget()
        }
        .navigationTitle("记录")
        .sheet(
            isPresented: Binding(
                get: {
                    pendingProposal != nil
                },
                set: {
                    if !$0 {
                        pendingProposal = nil
                    }
                }
            )
        ) {
            if let pendingProposal {
                ActionPlanConfirmationView(
                    store: store,
                    proposal: pendingProposal,
                    referenceDate:
                        pendingProposal.generatedAt,
                    diagnostics: diagnostics
                )
            }
        }
    }

    private var returnBannerTitle:
        String
    {
        switch session.recordsMode {
        case .advisorReports:
            "已打开记录中的完整顾问报告"
        case .periodicReports:
            "已打开指定周期报告"
        case .intelligenceEvidence:
            "已打开指定资讯事件"
        }
    }

    private func applyPendingTarget() {
        guard let target =
                session.pendingTarget else {
            return
        }
        switch target {
        case let .periodicReport(id)
            where session.recordsMode
                == .periodicReports:
            session.selectPeriodicReport(
                id: id
            )
            _ = session
                .consumePendingTarget(
                    for: .reports
                )
        case let .newsEvent(id)
            where session.recordsMode
                == .intelligenceEvidence:
            session.selectIntelligenceItem(
                .event(id)
            )
            _ = session
                .consumePendingTarget(
                    for: .intelligence
                )
        default:
            break
        }
    }

    private var modeBinding: Binding<RecordsWorkspaceMode> {
        Binding(
            get: { session.recordsMode },
            set: { selected in
                session.selectRecordsMode(selected)
            }
        )
    }
}
