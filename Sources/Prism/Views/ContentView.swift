import SwiftUI

struct ContentView: View {
    let store: AppStore
    let marketDataController: MarketDataController?
    let marketDataFailureMessage: String?
    let retryMarketData: (() async -> Void)?
    let makeStockPositionCreationController:
        () -> StockPositionCreationController?
    let intelligenceController: HoldingsIntelligenceController?
    let intelligenceFailureMessage: String?
    let retryIntelligence: (() async -> Void)?
    let localDiagnosticsController: LocalDiagnosticsController?
    let advisorController: AdvisorAnalysisController?
    let advisorFailureMessage: String?
    let isPreparingAdvisor: Bool
    let retryAdvisor: () async -> Void
    let reminderPreferences: ReminderPreferences
    let reminderNotificationController: ReminderNotificationController
    @State private var workspaceSession = WorkspaceSession()
    @State private var analysisSession =
        AnalysisEvidenceSession()
    @State private var showAssetEditor = false
    @State private var showAssetImport = false
    @State private var showCommandPalette = false
    @State private var referenceDate = Date()
    @State private var financialReminders: [FinancialReminder] = []
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        let section = workspaceSession.section
        NavigationSplitView {
            SidebarView(
                selection: Binding(
                    get: {
                        workspaceSession.section.primaryWorkspace
                    },
                    set: { workspace in
                        guard let workspace else {
                            return
                        }
                        workspaceSession.selectSection(
                            workspace.defaultSection
                        )
                    }
                ),
                reminderCount: financialReminders.count,
                onOpenReview: {
                    workspaceSession.selectSection(.reminders)
                }
            )
        } detail: {
            detail
                .modifier(
                    SectionSearchModifier(
                        section: section,
                        ledgerMode: section == .assets ? workspaceSession.ledgerMode : nil,
                        plansMode: section == .plans ? workspaceSession.plansMode : nil,
                        analysisMode: section == .analysis
                            ? workspaceSession.analysisMode
                            : nil,
                        recordsMode:
                            section == .reports
                                || section
                                    == .intelligence
                                ? workspaceSession
                                    .recordsMode
                                : nil,
                        query: queryBinding(for: section)
                    )
                )
        }
        .toolbar {
            ToolbarItemGroup {
                if section.showsGlobalRefresh {
                    Button { refresh() } label: {
                        Label("刷新", systemImage: "arrow.clockwise")
                    }
                    .help("刷新本地账本与已配置行情")
                    .disabled(marketDataController?.isRefreshing == true)
                }
                if section.showsGlobalAddAsset {
                    Button { showAssetEditor = true } label: {
                        Label("添加资产", systemImage: "plus")
                    }
                    .help("添加资产及当前估值")
                }
            }
            ToolbarItem {
                Button {
                    showCommandPalette = true
                } label: {
                    Label("命令面板", systemImage: "command")
                }
                .help("搜索或运行命令")
                .keyboardShortcut("k", modifiers: .command)
            }
        }
        .focusedSceneValue(
            \.prismActions,
            PrismFocusedActions(
                refresh: refresh,
                addAsset: { showAssetEditor = true },
                importAssets: section == .assets ? { showAssetImport = true } : nil,
                selectSection: { workspaceSession.selectSection($0) }
            )
        )
        .sheet(isPresented: $showAssetEditor) {
            AssetEditor(
                draft: AssetEditorDraft(),
                title: "添加资产",
                accounts: store.snapshot?.accounts ?? [],
                stockPositionController:
                    makeStockPositionCreationController()
            ) { result in
                await store.addAsset(
                    result.asset,
                    initialValuation:
                        result.valuation,
                    reviewCadence:
                        result.reviewCadence
                )
                return store.lastError?.userFacingDescription
            }
        }
        .sheet(isPresented: $showAssetImport) {
            AssetImportView(
                store: store,
                diagnostics: localDiagnosticsController
            )
        }
        .sheet(isPresented: $showCommandPalette) {
            CommandPaletteView(
                items: commandPaletteItems,
                onDismiss: {
                    showCommandPalette = false
                }
            )
            .presentationBackground(.clear)
        }
        .onAppear {
            let nextReference = max(Date(), store.snapshot?.updatedAt ?? Date())
            referenceDate = nextReference
            refreshReminders(referenceDate: nextReference)
        }
        .onChange(of: store.snapshot?.revision) { _, _ in
            let nextReference = max(Date(), store.snapshot?.updatedAt ?? Date())
            referenceDate = nextReference
            refreshReminders(referenceDate: nextReference)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                let nextReference = max(Date(), store.snapshot?.updatedAt ?? Date())
                referenceDate = nextReference
                refreshReminders(referenceDate: nextReference)
            }
        }
        .task(id: reminderSynchronizationID) {
            await reminderNotificationController.synchronize(
                reminderCount: financialReminders.count,
                preferences: reminderPreferences,
                now: referenceDate
            )
        }
    }

    private var commandPaletteItems: [PrismCommandPaletteItem] {
        PrismCommandCatalog.items(
            reminderCount: financialReminders.count,
            actions: PrismCommandActions(
                selectWorkspace: { workspace in
                    workspaceSession.selectSection(
                        workspace.defaultSection
                    )
                },
                addAsset: {
                    showAssetEditor = true
                },
                importAssets: {
                    workspaceSession.selectSection(.assets)
                    showAssetImport = true
                },
                reconcileAccount: {
                    workspaceSession.selectLedgerMode(.accounts)
                    workspaceSession.selectSection(.assets)
                },
                generateReport: {
                    workspaceSession.selectRecordsMode(
                        .periodicReports
                    )
                },
                refresh: refresh,
                openReminders: {
                    workspaceSession.selectSection(.reminders)
                }
            )
        )
    }

    @ViewBuilder private var detail: some View {
        switch store.loadState {
        case .idle where store.snapshot == nil,
             .loading where store.snapshot == nil:
            ProgressView("正在载入账本…")
        case .failed(let error) where store.snapshot == nil:
            VStack(spacing: 12) {
                ContentUnavailableView("无法载入账本", systemImage: "exclamationmark.triangle", description: Text(error.description))
                Button("重试") { refresh() }
            }
        default:
            if let snapshot = store.snapshot {
                VStack(spacing: 0) {
                    if case .failed(let error) = store.loadState {
                        Label(error.description, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(.bar)
                    }
                    if let warning = marketReliabilityWarning {
                        Label(warning.message, systemImage: warning.systemImage)
                            .font(.callout)
                            .foregroundStyle(warning.color)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(.bar)
                    }
                    switch workspaceSession.section {
                    case .dashboard:
                        DecisionBriefView(
                            snapshot: snapshot,
                            referenceDate: referenceDate,
                            onOpenAssets: {
                                workspaceSession.selectSection(.assets)
                            },
                            onOpenReports: {
                                workspaceSession
                                    .drillDownToRecordsMode(
                                        .periodicReports
                                    )
                            },
                            onOpenDataQuality: {
                                workspaceSession
                                    .drillDownToDataCompletionCenter()
                            },
                            onOpenCashSafety: {
                                workspaceSession
                                    .drillDownToPlansMode(
                                        .cash
                                    )
                            },
                            onOpenLongTerm: { id in
                                workspaceSession.drillDown(
                                    to:
                                        .longTermScenario(id)
                                )
                            },
                            onOpenReviewTarget: { target in
                                workspaceSession.drillDown(to: target)
                            }
                        )
                    case .assets:
                        AssetsView(
                            store: store,
                            query: workspaceSession.currentQuery,
                            referenceDate: referenceDate,
                            session: workspaceSession,
                            onImport: { showAssetImport = true },
                            makeStockPositionCreationController:
                                makeStockPositionCreationController
                        )
                    case .analysis:
                        AnalysisView(
                            store: store,
                            snapshot: snapshot,
                            referenceDate: referenceDate,
                            diagnostics: localDiagnosticsController,
                            advisorController: advisorController,
                            advisorFailureMessage: advisorFailureMessage,
                            isPreparingAdvisor: isPreparingAdvisor,
                            retryAdvisor: retryAdvisor,
                            analysisSession: analysisSession,
                            session: workspaceSession
                        )
                    case .plans:
                        PlansWorkspaceView(
                            store: store,
                            snapshot: snapshot,
                            referenceDate: referenceDate,
                            diagnostics: localDiagnosticsController,
                            session: workspaceSession
                        )
                    case .reminders:
                        FinancialReminderCenterView(
                            store: store,
                            reminders: financialReminders,
                            dataCompletionItems:
                                DataCompletionPresenter()
                                .items(
                                    for: snapshot,
                                    referenceDate: referenceDate,
                                    analysisEvidence:
                                        analysisSession.evidence
                                ),
                            referenceDate: referenceDate,
                            session: workspaceSession
                        )
                    case .reports, .intelligence:
                        RecordsWorkspaceView(
                            store: store,
                            snapshot: snapshot,
                            referenceDate: referenceDate,
                            diagnostics: localDiagnosticsController,
                            advisorController: advisorController,
                            intelligenceController: intelligenceController,
                            intelligenceFailureMessage:
                                intelligenceFailureMessage,
                            retryIntelligence: retryIntelligence,
                            marketDataController: marketDataController,
                            session: workspaceSession
                        )
                    default: ComingSoonView(section: workspaceSession.section)
                    }
                }
            } else {
                ContentUnavailableView("账本不可用", systemImage: "tray")
            }
        }
    }

    private func refreshReminders(referenceDate: Date) {
        guard let snapshot = store.snapshot else {
            financialReminders = []
            return
        }
        financialReminders = FinancialReminderEngine().evaluate(
            ledger: snapshot,
            referenceDate: referenceDate,
            timeZone: .current
        )
    }

    private func queryBinding(for section: AppSection) -> Binding<String> {
        let ledgerMode = section == .assets ? workspaceSession.ledgerMode : nil
        let plansMode = section == .plans ? workspaceSession.plansMode : nil
        let analysisMode =
            section == .analysis
                ? workspaceSession.analysisMode : nil
        return Binding(
            get: {
                if let ledgerMode {
                    return workspaceSession.ledgerQuery(for: ledgerMode)
                }
                if let plansMode {
                    return workspaceSession.plansQuery(for: plansMode)
                }
                if let analysisMode {
                    return workspaceSession.analysisQuery(
                        for: analysisMode
                    )
                }
                return workspaceSession.query(for: section)
            },
            set: { query in
                if let ledgerMode {
                    workspaceSession.updateLedgerQuery(query, for: ledgerMode)
                } else if let plansMode {
                    workspaceSession.updatePlansQuery(query, for: plansMode)
                } else if let analysisMode {
                    workspaceSession.updateAnalysisQuery(
                        query,
                        for: analysisMode
                    )
                } else {
                    workspaceSession.updateQuery(query, for: section)
                }
            }
        )
    }

    private var reminderSynchronizationID: String {
        let revision = store.snapshot?.revision ?? -1
        let day = Calendar.current.ordinality(of: .day, in: .era, for: referenceDate) ?? 0
        return "\(revision):\(day):\(reminderPreferences.systemNotificationsEnabled):\(reminderPreferences.deliveryHour):\(financialReminders.count)"
    }

    private func refresh() {
        referenceDate = Date()
        Task {
            if let marketDataController {
                await marketDataController.reloadLedgerAndRefresh()
            } else {
                await store.load()
            }
            await intelligenceController?.refresh()
        }
    }

    private var marketReliabilityWarning: MarketReliabilityWarning? {
        let historicalMessage = "估值、盈亏、压力测试与计划结果沿用本地账本的历史记录，不代表当前可交易价格。"
        if let marketDataFailureMessage {
            return MarketReliabilityWarning(
                message: marketDataFailureMessage + " " + historicalMessage,
                systemImage: "exclamationmark.triangle",
                color: .red
            )
        }
        if marketDataController == nil {
            return MarketReliabilityWarning(
                message: "行情服务尚未就绪。 " + historicalMessage,
                systemImage: "clock.badge.exclamationmark",
                color: .orange
            )
        }
        guard let presentation = marketDataController?.presentation,
              presentation.overallStatus != .available else { return nil }
        return MarketReliabilityWarning(
            message: "实时行情状态：" + presentation.summary + " " + historicalMessage,
            systemImage: presentation.overallStatus.systemImage,
            color: presentation.overallStatus.color
        )
    }
}

private struct SectionSearchModifier: ViewModifier {
    let section: AppSection
    let ledgerMode: LedgerWorkspaceMode?
    let plansMode: PlansWorkspaceMode?
    let analysisMode: AnalysisWorkspaceMode?
    let recordsMode: RecordsWorkspaceMode?
    @Binding var query: String

    @ViewBuilder
    func body(content: Content) -> some View {
        if let prompt = searchPrompt {
            content.searchable(
                text: $query,
                placement: .toolbar,
                prompt: prompt
            )
        } else {
            content
        }
    }

    private var searchPrompt: String? {
        if section == .plans, let plansMode {
            switch plansMode {
            case .cash:
                return nil
            case .goals:
                return "搜索目标、优先级或风险"
            case .actions:
                return "搜索行动计划或类别"
            case .wealth:
                return "搜索长期情景、版本或状态"
            }
        }
        if section == .analysis,
           analysisMode == .localMetrics {
            return nil
        }
        if section == .reports,
           let recordsMode {
            switch recordsMode {
            case .advisorReports:
                return "搜索顾问报告正文"
            case .periodicReports:
                return "搜索周期报告类型、期间或状态"
            case .intelligenceEvidence:
                return nil
            }
        }
        guard section == .assets, let ledgerMode else {
            return section.searchPrompt
        }
        switch ledgerMode {
        case .accounts:
            return "搜索账户或机构"
        case .assets:
            return "搜索资产、账户或机构"
        case .liabilities:
            return "搜索负债名称或类型"
        }
    }
}

private struct MarketReliabilityWarning {
    let message: String
    let systemImage: String
    let color: Color
}

private extension AppStoreError {
    var description: String { userFacingDescription }
}
