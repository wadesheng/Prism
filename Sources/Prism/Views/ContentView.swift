import SwiftUI

struct ContentView: View {
    let store: AppStore
    let marketDataController: MarketDataController?
    let marketDataFailureMessage: String?
    let retryMarketData: (() async -> Void)?
    let intelligenceController: HoldingsIntelligenceController?
    let intelligenceFailureMessage: String?
    let retryIntelligence: (() async -> Void)?
    @State private var selection = AppSection.initial
    @State private var query = ""
    @State private var showAssetEditor = false
    @State private var referenceDate = Date()

    var body: some View {
        NavigationSplitView {
            SidebarView(selection: $selection)
        } detail: {
            detail
        }
        .searchable(text: $query, placement: .toolbar, prompt: "搜索名称或类别")
        .toolbar {
            ToolbarItemGroup {
                Button { refresh() } label: { Label("刷新", systemImage: "arrow.clockwise") }
                    .help("刷新本地账本与已配置行情")
                    .disabled(marketDataController?.isRefreshing == true)
                Button { showAssetEditor = true } label: { Label("添加资产", systemImage: "plus") }
                    .help("添加资产及当前估值")
                Button {} label: { Label("导入", systemImage: "square.and.arrow.down") }
                    .disabled(true).help("批量导入界面将在后续版本开放")
            }
        }
        .focusedSceneValue(
            \.prismActions,
            PrismFocusedActions(
                refresh: refresh,
                addAsset: { showAssetEditor = true },
                importAssets: nil
            )
        )
        .sheet(isPresented: $showAssetEditor) {
            AssetEditor(draft: AssetEditorDraft(), title: "添加资产") { result in
                await store.addAsset(result.asset, initialValuation: result.valuation)
                return store.lastError?.userFacingDescription
            }
        }
        .onAppear {
            referenceDate = Date()
        }
        .onChange(of: store.snapshot?.revision) { _, _ in
            referenceDate = max(Date(), store.snapshot?.updatedAt ?? Date())
        }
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
                    switch selection {
                    case .dashboard: DashboardView(snapshot: snapshot, referenceDate: referenceDate)
                    case .assets: AssetsView(store: store, query: query)
                    case .analysis:
                        AnalysisView(
                            store: store,
                            snapshot: snapshot,
                            referenceDate: referenceDate
                        )
                    case .plans:
                        GoalsView(
                            store: store,
                            snapshot: snapshot,
                            referenceDate: referenceDate
                        )
                    case .intelligence:
                        HoldingsIntelligenceView(
                            controller: intelligenceController,
                            failureMessage: intelligenceFailureMessage,
                            retry: retryIntelligence,
                            marketDataController: marketDataController,
                            query: query
                        )
                    case .dataQuality:
                        DataQualityView(
                            snapshot: snapshot,
                            referenceDate: referenceDate,
                            marketData: marketDataController?.presentation
                        )
                    default: ComingSoonView(section: selection)
                    }
                }
            } else {
                ContentUnavailableView("账本不可用", systemImage: "tray")
            }
        }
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
            message: presentation.summary + " " + historicalMessage,
            systemImage: presentation.overallStatus.systemImage,
            color: presentation.overallStatus.color
        )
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
