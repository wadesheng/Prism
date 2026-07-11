import SwiftUI

struct ContentView: View {
    let store: AppStore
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
                    .help("从本地账本重新载入")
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
        .task {
            referenceDate = Date()
            if store.loadState == .idle { await store.load() }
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
                    case .dataQuality: DataQualityView(snapshot: snapshot, referenceDate: referenceDate)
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
        Task { await store.load() }
    }
}

private extension AppStoreError {
    var description: String { userFacingDescription }
}
