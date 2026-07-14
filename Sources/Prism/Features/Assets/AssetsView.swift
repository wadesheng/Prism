import SwiftUI

struct AssetsView: View {
    enum LedgerKind: String, CaseIterable {
        case accounts = "账户"
        case assets = "资产"
        case liabilities = "负债"
    }

    let store: AppStore
    let query: String
    let onImport: () -> Void
    @State private var kind: LedgerKind = .assets
    @State private var selectedAssetID: UUID?
    @State private var editorDraft: AssetEditorDraft?
    @State private var liabilityEditorDraft: LiabilityEditorDraft?
    @State private var archiveAsset: Asset?
    @State private var archiveLiability: Liability?
    @State private var historyAsset: Asset?
    @State private var showImportHistory = false
    private let formatter = MoneyFormatter()

    private var snapshot: LedgerSnapshot? { store.snapshot }
    private var assets: [Asset] {
        guard let snapshot else { return [] }
        return snapshot.portfolio.activeAssets.filter {
            WorkspaceSearch.matches(query: query, asset: $0, in: snapshot)
        }
    }
    private var liabilities: [Liability] {
        snapshot?.portfolio.activeLiabilities.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) || $0.kind.displayName.localizedCaseInsensitiveContains(query) } ?? []
    }
    private var globalSearchResults: WorkspaceSearch.Results? {
        guard let snapshot, !normalizedLedgerName(query).isEmpty else { return nil }
        return WorkspaceSearch.results(query: query, in: snapshot)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("账本类型", selection: $kind) {
                    ForEach(LedgerKind.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 280)
                Spacer()
                if kind == .assets {
                    Menu {
                        Button("导入资产快照…", systemImage: "square.and.arrow.down") {
                            onImport()
                        }
                        Button("导入历史…", systemImage: "clock.arrow.circlepath") {
                            showImportHistory = true
                        }
                    } label: {
                        Label("导入", systemImage: "square.and.arrow.down")
                    }
                    .menuStyle(.borderlessButton)
                }
                if kind != .accounts {
                    Button {
                        if kind == .assets {
                            editorDraft = AssetEditorDraft()
                        } else {
                            liabilityEditorDraft = LiabilityEditorDraft()
                        }
                    } label: {
                        Label(
                            kind == .assets ? "添加资产" : "添加负债",
                            systemImage: "plus"
                        )
                    }
                }
            }
            .padding()
            Divider()
            if kind != .accounts,
               let globalSearchResults,
               !globalSearchResults.accounts.isEmpty
                    || !globalSearchResults.institutions.isEmpty {
                containerSearchResults(globalSearchResults)
                Divider()
            }
            if kind == .accounts, let snapshot {
                AccountsWorkspaceView(store: store, snapshot: snapshot, query: query)
            } else if kind == .assets {
                assetContent
            } else {
                LiabilityWorkspaceView(
                    liabilities: liabilities,
                    query: query,
                    onEdit: edit,
                    onArchive: { archiveLiability = $0 }
                )
            }
        }
        .navigationTitle("资产与负债")
        .sheet(item: $editorDraft) { draft in
            AssetEditor(
                draft: draft,
                title: snapshot?.portfolio.assets.contains(where: { $0.id == draft.id }) == true
                    ? "编辑资产" : "添加资产",
                accounts: snapshot?.accounts ?? []
            ) { result in
                if self.snapshot?.portfolio.assets.contains(where: { $0.id == result.asset.id }) == true {
                    await store.updateAsset(result.asset, valuation: result.valuation)
                } else {
                    await store.addAsset(result.asset, initialValuation: result.valuation)
                }
                return store.lastError?.userFacingDescription
            }
        }
        .sheet(item: $liabilityEditorDraft) { draft in
            LiabilityEditor(
                draft: draft,
                title: snapshot?.portfolio.liabilities.contains(where: { $0.id == draft.id }) == true
                    ? "编辑负债" : "添加负债"
            ) { liability in
                if self.snapshot?.portfolio.liabilities.contains(where: { $0.id == liability.id }) == true {
                    await store.updateLiability(liability)
                } else {
                    await store.addLiability(liability)
                }
                return store.lastError?.userFacingDescription
            }
        }
        .sheet(item: $historyAsset) { asset in
            AssetValuationHistoryView(
                asset: asset,
                valuations: snapshot?.portfolio.valuations ?? []
            )
        }
        .sheet(isPresented: $showImportHistory) {
            ImportHistoryView(store: store)
        }
        .confirmationDialog("归档资产？", isPresented: Binding(get: { archiveAsset != nil }, set: { if !$0 { archiveAsset = nil } })) {
            Button("归档", role: .destructive) {
                guard let id = archiveAsset?.id else { return }
                Task { await store.archiveAsset(id: id); archiveAsset = nil }
            }
            Button("取消", role: .cancel) { archiveAsset = nil }
        } message: { Text("归档后不会删除历史估值，但不会再计入总览。") }
        .confirmationDialog(
            "归档负债？",
            isPresented: Binding(
                get: { archiveLiability != nil },
                set: { if !$0 { archiveLiability = nil } }
            )
        ) {
            Button("归档", role: .destructive) {
                guard let id = archiveLiability?.id else { return }
                Task {
                    await store.archiveLiability(id: id)
                    archiveLiability = nil
                }
            }
            Button("取消", role: .cancel) { archiveLiability = nil }
        } message: {
            Text("归档后会保留历史记录，但不会再计入净资产。")
        }
    }

    private var assetContent: some View {
        Group {
            if assets.isEmpty {
                VStack(spacing: 12) {
                    ContentUnavailableView(
                        query.isEmpty ? "还没有资产" : "没有匹配的资产",
                        systemImage: "building.columns",
                        description: Text(assetEmptyDescription)
                    )
                    HStack {
                        Button("添加资产") { editorDraft = AssetEditorDraft() }
                        Button("导入 CSV…") { onImport() }
                    }
                    .help("手动添加一项资产，或从 CSV 导入资产快照。")
                }
            } else {
                HSplitView {
                    Table(assets, selection: $selectedAssetID) {
                        TableColumn("名称", value: \.name)
                        TableColumn("类别") { Text($0.category.displayName) }
                        TableColumn("币种") { Text($0.currency.isoCode) }
                        TableColumn("所属账户") { asset in
                            Text(
                                snapshot?.accounts.first(where: {
                                    $0.id == asset.accountID
                                })?.name ?? "未归属"
                            )
                        }
                        TableColumn("当前价值") { asset in
                            if let value = snapshot?.portfolio.latestValuation(for: asset.id)?.value { Text(formatter.string(from: value)).monospacedDigit() }
                            else { Text("不可用").foregroundStyle(.secondary) }
                        }
                        TableColumn("流动性") { Text($0.liquidity.displayName) }
                    }
                    .contextMenu(forSelectionType: UUID.self) { ids in
                        if let id = ids.first, let asset = assets.first(where: { $0.id == id }) {
                            Button("编辑") { edit(asset) }
                            Button("归档", role: .destructive) { archiveAsset = asset }
                        }
                    }
                    assetInspector.frame(minWidth: 220, idealWidth: 260, maxWidth: 320)
                }
            }
        }
    }

    private var assetEmptyDescription: String {
        if query.isEmpty {
            return "添加第一项资产及估值，开始建立净资产视图。"
        }
        if let globalSearchResults,
           !globalSearchResults.accounts.isEmpty
                || !globalSearchResults.institutions.isEmpty {
            return "匹配的账户或机构显示在上方；也可尝试更短的名称、类别或清空搜索。"
        }
        return "尝试更短的名称、类别、账户、机构或清空搜索。"
    }

    private func containerSearchResults(_ results: WorkspaceSearch.Results) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("全局匹配")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(results.accounts) { account in
                        Button {
                            kind = .accounts
                        } label: {
                            Label(
                                "账户 · \(account.name)",
                                systemImage: "rectangle.stack"
                            )
                        }
                        .buttonStyle(.bordered)
                    }
                    ForEach(results.institutions) { institution in
                        Button {
                            kind = .accounts
                        } label: {
                            Label(
                                "机构 · \(institution.name)",
                                systemImage: "building.2"
                            )
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
            .scrollIndicators(.hidden)
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
    }

    @ViewBuilder private var assetInspector: some View {
        if let id = selectedAssetID, let asset = assets.first(where: { $0.id == id }) {
            Form {
                LabeledContent("名称", value: asset.name)
                LabeledContent("类别", value: asset.category.displayName)
                LabeledContent("市场", value: asset.market.displayName)
                LabeledContent("流动性", value: asset.liquidity.displayName)
                LabeledContent(
                    "所属账户",
                    value: snapshot?.accounts.first(where: { $0.id == asset.accountID })?.name
                        ?? "未归属"
                )
                if let valuation = snapshot?.portfolio.latestValuation(for: id) {
                    LabeledContent("估值", value: formatter.string(from: valuation.value))
                    LabeledContent("估值日期", value: valuation.asOf.formatted(date: .abbreviated, time: .omitted))
                }
                let historyCount = valuationCount(for: asset)
                Button {
                    historyAsset = asset
                } label: {
                    Label(
                        "查看估值历史（\(historyCount)）",
                        systemImage: "clock.arrow.circlepath"
                    )
                }
                .disabled(historyCount == 0)
                HStack {
                    Button("编辑") { edit(asset) }.keyboardShortcut(.return, modifiers: [.command])
                    Button("归档", role: .destructive) { archiveAsset = asset }
                }
            }
            .formStyle(.grouped)
        } else {
            ContentUnavailableView("选择一项资产", systemImage: "sidebar.right", description: Text("详情和编辑操作会显示在这里。"))
        }
    }

    private func edit(_ asset: Asset) {
        editorDraft = AssetEditorDraft(asset: asset, valuation: snapshot?.portfolio.latestValuation(for: asset.id))
    }

    private func valuationCount(for asset: Asset) -> Int {
        snapshot?.portfolio.valuations.count { $0.assetID == asset.id } ?? 0
    }

    private func edit(_ liability: Liability) {
        liabilityEditorDraft = LiabilityEditorDraft(liability: liability)
    }
}
