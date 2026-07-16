import SwiftUI

struct AssetsView: View {
    enum LedgerKind: String, CaseIterable {
        case accounts = "账户"
        case assets = "资产"
        case liabilities = "负债"
    }

    let store: AppStore
    let query: String
    let referenceDate: Date
    let session: WorkspaceSession
    let onImport: () -> Void
    @State private var kind: LedgerKind = .assets
    @State private var selectedAssetID: UUID?
    @State private var editorDraft: AssetEditorDraft?
    @State private var liabilityEditorDraft: LiabilityEditorDraft?
    @State private var archiveAsset: Asset?
    @State private var archiveLiability: Liability?
    @State private var historyAsset: Asset?
    @State private var showImportHistory = false
    @State private var assetTargetOutcome: AssetTargetOutcome?
    private let formatter = MoneyFormatter()
    private let presenter = AssetWorkspacePresenter()

    private var snapshot: LedgerSnapshot? { store.snapshot }
    private var assetPresentation: AssetWorkspacePresentation? {
        snapshot.map {
            presenter.present($0, query: query, referenceDate: referenceDate)
        }
    }
    private var assets: [Asset] {
        assetPresentation?.visibleAssets ?? []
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
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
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
        .onAppear { synchronizeAssetWorkspace() }
        .onChange(of: kind) { _, _ in synchronizeAssetWorkspace() }
        .onChange(of: assets.map(\.id)) { _, _ in synchronizeAssetWorkspace() }
        .onChange(of: session.pendingTarget) { _, target in
            if target != nil { synchronizeAssetWorkspace() }
        }
        .onChange(of: selectedAssetID) { _, selectedID in
            guard let snapshot else { return }
            assetTargetOutcome = presenter.reconciledTargetOutcome(
                assetTargetOutcome,
                selectedAssetID: selectedID,
                in: snapshot
            )
        }
        .onChange(of: session.returnContext) { _, context in
            if context == nil { assetTargetOutcome = nil }
        }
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
        VStack(spacing: 0) {
            if let summary = assetPresentation?.summary {
                AssetSummaryStrip(summary: summary, formatter: formatter)
                Divider()
            }
            assetTargetBanner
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
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                assetSplitView
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var assetSplitView: some View {
        HSplitView {
            Table(assets, selection: $selectedAssetID) {
                TableColumn("名称", value: \.name)
                    .width(min: 90, ideal: 130)
                TableColumn("类别") { Text($0.category.displayName) }
                    .width(min: 54, ideal: 70)
                TableColumn("币种") { Text($0.currency.isoCode) }
                    .width(min: 42, ideal: 48)
                TableColumn("所属账户") { asset in
                    Text(accountName(for: asset))
                }
                .width(min: 76, ideal: 94)
                TableColumn("当前价值") { asset in
                    if let value = currentValuation(for: asset)?.value {
                        Text(formatter.string(from: value)).monospacedDigit()
                    } else {
                        Text("不可用").foregroundStyle(.secondary)
                    }
                }
                .width(min: 84, ideal: 100)
                TableColumn("流动性") { Text($0.liquidity.displayName) }
                    .width(min: 50, ideal: 60)
            }
            .frame(minWidth: 370, maxWidth: .infinity, maxHeight: .infinity)
            .contextMenu(forSelectionType: UUID.self) { ids in
                if let id = ids.first, let asset = assets.first(where: { $0.id == id }) {
                    Button("编辑") { edit(asset) }
                    Button("估值历史") { historyAsset = asset }
                        .disabled(valuationCount(for: asset) == 0)
                    Divider()
                    Button("归档", role: .destructive) { archiveAsset = asset }
                }
            }
            assetInspector
                .frame(minWidth: 230, idealWidth: 250, maxWidth: 290)
                .frame(maxHeight: .infinity)
        }
    }

    @ViewBuilder private var assetTargetBanner: some View {
        if assetTargetOutcome != nil || session.returnContext != nil {
            let presentation = assetTargetBannerPresentation
            HStack(spacing: 10) {
                Image(systemName: presentation.systemImage)
                    .foregroundStyle(presentation.tint)
                Text(presentation.message)
                    .font(.callout)
                    .lineLimit(2)
                Spacer(minLength: 8)
                if let source = session.returnContext?.section {
                    Button {
                        _ = session.returnToSource()
                    } label: {
                        Label("返回\(source.title)", systemImage: "arrow.uturn.backward")
                    }
                    .buttonStyle(.bordered)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.bar)
            Divider()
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
            VStack(spacing: 0) {
                Form {
                    Section("资产详情") {
                        AssetInspectorRow(label: "名称", value: asset.name)
                        AssetInspectorRow(label: "类别", value: asset.category.displayName)
                        AssetInspectorRow(label: "市场", value: asset.market.displayName)
                        AssetInspectorRow(label: "币种", value: asset.currency.isoCode)
                        AssetInspectorRow(label: "流动性", value: asset.liquidity.displayName)
                        AssetInspectorRow(label: "所属账户", value: accountName(for: asset))
                    }
                    Section("当前估值") {
                        AssetInspectorRow(
                            label: "价值",
                            value: currentValuation(for: asset).map {
                                formatter.string(from: $0.value)
                            } ?? "不可用"
                        )
                        AssetInspectorRow(
                            label: "估值日期",
                            value: currentValuation(for: asset)?.asOf.formatted(
                                date: .abbreviated,
                                time: .omitted
                            ) ?? "不可用"
                        )
                    }
                }
                .formStyle(.grouped)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                Divider()
                HStack(spacing: 8) {
                    Button("编辑") { edit(asset) }
                        .keyboardShortcut(.return, modifiers: [.command])
                    Button("历史（\(valuationCount(for: asset))）") {
                        historyAsset = asset
                    }
                    .disabled(valuationCount(for: asset) == 0)
                    Spacer(minLength: 0)
                    Button("归档", role: .destructive) { archiveAsset = asset }
                }
                .padding(10)
                .controlSize(.small)
            }
        } else {
            ContentUnavailableView("选择一项资产", systemImage: "sidebar.right", description: Text("详情和编辑操作会显示在这里。"))
        }
    }

    private func edit(_ asset: Asset) {
        editorDraft = AssetEditorDraft(asset: asset, valuation: currentValuation(for: asset))
    }

    private func valuationCount(for asset: Asset) -> Int {
        snapshot?.portfolio.valuations.count { $0.assetID == asset.id } ?? 0
    }

    private func edit(_ liability: Liability) {
        liabilityEditorDraft = LiabilityEditorDraft(liability: liability)
    }

    private func accountName(for asset: Asset) -> String {
        snapshot?.accounts.first(where: { $0.id == asset.accountID })?.name ?? "未归属"
    }

    private func currentValuation(for asset: Asset) -> Valuation? {
        guard let snapshot else { return nil }
        return presenter.latestValuation(
            for: asset.id,
            in: snapshot,
            referenceDate: referenceDate
        )
    }

    private func synchronizeAssetWorkspace() {
        guard let snapshot else {
            selectedAssetID = nil
            return
        }
        if session.section == .assets,
           case let .asset(assetID)? = session.pendingTarget {
            _ = session.consumePendingTarget(for: .assets)
            kind = .assets
            let resolution = presenter.resolveTarget(
                id: assetID,
                in: snapshot,
                currentQuery: query
            )
            if resolution.query != query {
                session.updateQuery(resolution.query, for: .assets)
            }
            assetTargetOutcome = resolution.outcome
            selectedAssetID = resolution.selectedAssetID
            return
        }
        guard kind == .assets else { return }
        if session.returnContext == nil {
            assetTargetOutcome = nil
        }
        let reconciledSelection = presenter.reconciledSelection(
            current: selectedAssetID,
            visibleAssets: assets
        )
        assetTargetOutcome = presenter.reconciledTargetOutcome(
            assetTargetOutcome,
            selectedAssetID: reconciledSelection,
            in: snapshot
        )
        selectedAssetID = reconciledSelection
    }

    private var assetTargetBannerPresentation: AssetTargetBannerPresentation {
        switch assetTargetOutcome {
        case .selected(let id):
            let name = snapshot?.portfolio.assets.first(where: { $0.id == id })?.name
                ?? "目标资产"
            return AssetTargetBannerPresentation(
                message: "已定位到“\(name)”；搜索已调整为显示这项资产。",
                systemImage: "arrow.triangle.turn.up.right.diamond.fill",
                tint: .accentColor
            )
        case .unavailable(.archived(let name)):
            return AssetTargetBannerPresentation(
                message: "“\(name)”已归档，无法打开；已显示当前可用资产。",
                systemImage: "exclamationmark.triangle.fill",
                tint: .orange
            )
        case .unavailable(.missing):
            return AssetTargetBannerPresentation(
                message: "目标资产已不存在，无法打开；已显示当前可用资产。",
                systemImage: "exclamationmark.triangle.fill",
                tint: .orange
            )
        case nil:
            return AssetTargetBannerPresentation(
                message: "已保留来源页的筛选与阅读位置。",
                systemImage: "arrow.triangle.turn.up.right.diamond.fill",
                tint: .accentColor
            )
        }
    }
}

private struct AssetTargetBannerPresentation {
    let message: String
    let systemImage: String
    let tint: Color
}

private struct AssetSummaryStrip: View {
    let summary: AssetWorkspaceSummary
    let formatter: MoneyFormatter

    var body: some View {
        let valuePresentation = valuePresentation
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(valuePresentation.label)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(valuePresentation.value)
                    .font(.title3.weight(.semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 4)
            AssetSummaryMetric(title: "活跃", value: summary.activeAssetCount)
            AssetSummaryMetric(title: "未归属资产", value: summary.unassignedAssetCount)
            AssetSummaryMetric(title: "估值过期", value: summary.staleAssetCount)
            AssetSummaryMetric(
                title: "未计入",
                value: summary.excludedAssetCount,
                highlightsGap: summary.excludedAssetCount > 0
            )
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var valuePresentation: (label: String, value: String) {
        switch summary.valueCoverage {
        case .complete(let value):
            ("资产价值", formatter.string(from: value))
        case .partial(let value):
            ("已覆盖资产价值", formatter.string(from: value))
        case .unavailable:
            ("资产价值", "不可用")
        }
    }
}

private struct AssetSummaryMetric: View {
    let title: String
    let value: Int
    var highlightsGap = false

    var body: some View {
        VStack(alignment: .trailing, spacing: 1) {
            Text(value.formatted())
                .font(.headline)
                .monospacedDigit()
                .foregroundStyle(highlightsGap ? .orange : .primary)
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(minWidth: 48, alignment: .trailing)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title)，\(value) 项")
    }
}

private struct AssetInspectorRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label)
            Spacer(minLength: 0)
            Text(value)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(value)
        }
    }
}
