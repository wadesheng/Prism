import SwiftUI

private enum PendingAssetEditorIntent:
    Hashable
{
    case valuation
    case details
}

private struct PendingAssetEditorRequest:
    Hashable
{
    let assetID: UUID
    let intent: PendingAssetEditorIntent
}

struct AssetsView: View {
    let store: AppStore
    let query: String
    let referenceDate: Date
    let session: WorkspaceSession
    let onImport: () -> Void
    let makeStockPositionCreationController:
        () -> StockPositionCreationController?
    @State private var editorDraft: AssetEditorDraft?
    @State private var liabilityEditorDraft: LiabilityEditorDraft?
    @State private var liabilityReconciliation: Liability?
    @State private var liabilityFinancialReviewRoute:
        FinancialReviewEvidenceRoute?
    @State private var archiveAsset: Asset?
    @State private var archiveLiability: Liability?
    @State private var historyAsset: Asset?
    @State private var showImportHistory = false
    @State private var ledgerTargetOutcome: LedgerTargetOutcome?
    @State private var focusedInstitutionID: UUID?
    @State private var pendingAssetEditorRequest:
        PendingAssetEditorRequest?
    @State private var assetFinancialReviewRoute:
        FinancialReviewEvidenceRoute?
    @State private var editorShowsAdvanced =
        false
    private let formatter = MoneyFormatter()
    private let assetPresenter = AssetWorkspacePresenter()
    private let accountPresenter = AccountWorkspacePresenter()
    private let liabilityPresenter = LiabilityWorkspacePresenter()
    private let navigator = LedgerWorkspaceNavigator()

    private var snapshot: LedgerSnapshot? { store.snapshot }
    private var mode: LedgerWorkspaceMode { session.ledgerMode }
    private var assetPresentation: AssetWorkspacePresentation? {
        snapshot.map {
            assetPresenter.present($0, query: query, referenceDate: referenceDate)
        }
    }
    private var assets: [Asset] {
        assetPresentation?.visibleAssets ?? []
    }
    private var accountPresentation: AccountWorkspacePresentation? {
        snapshot.map {
            accountPresenter.present(
                $0,
                query: query,
                focusedInstitutionID: mode == .accounts ? focusedInstitutionID : nil
            )
        }
    }
    private var liabilityPresentation: LiabilityWorkspacePresentation? {
        snapshot.map { liabilityPresenter.present($0, query: query) }
    }
    private var globalSearchResults: WorkspaceSearch.Results? {
        guard let snapshot, !normalizedLedgerName(query).isEmpty else { return nil }
        return WorkspaceSearch.results(query: query, in: snapshot)
    }
    private var selectedAssetID: UUID? {
        session.selectedLedgerItemID(for: .assets)
    }
    private var assetSelection: Binding<UUID?> {
        Binding(
            get: { session.selectedLedgerItemID(for: .assets) },
            set: { session.selectLedgerItem(id: $0, in: .assets) }
        )
    }
    private var accountSelection: Binding<UUID?> {
        Binding(
            get: { session.selectedLedgerItemID(for: .accounts) },
            set: { session.selectLedgerItem(id: $0, in: .accounts) }
        )
    }
    private var liabilitySelection: Binding<UUID?> {
        Binding(
            get: { session.selectedLedgerItemID(for: .liabilities) },
            set: { session.selectLedgerItem(id: $0, in: .liabilities) }
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            PrismPageHeader(
                "财富",
                subtitle: "账户、资产与负债共享同一组可追溯财务事实。"
            ) {
                Picker(
                    "财富视图",
                    selection: Binding(
                        get: { session.ledgerMode },
                        set: { session.selectLedgerMode($0) }
                    )
                ) {
                    ForEach(LedgerWorkspaceMode.allCases, id: \.self) {
                        Text($0.rawValue).tag($0)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 300)
            }
            .padding(.horizontal, PrismTheme.pagePadding)
            .padding(.top, 22)
            .padding(.bottom, 16)
            Divider()
            if mode != .accounts,
               let globalSearchResults,
               !globalSearchResults.accounts.isEmpty
                    || !globalSearchResults.institutions.isEmpty
                    || !globalSearchResults.reconciliationRecords.isEmpty
                    || !globalSearchResults.reconciliationMappingTemplates.isEmpty {
                containerSearchResults(globalSearchResults)
                Divider()
            }
            ledgerTargetBanner
            if mode == .accounts,
               let snapshot,
               let accountPresentation {
                AccountsWorkspaceView(
                    store: store,
                    snapshot: snapshot,
                    query: query,
                    presentation: accountPresentation,
                    selection: accountSelection,
                    workspaceSession: session
                )
            } else if mode == .assets {
                assetContent
            } else if let liabilityPresentation {
                LiabilityWorkspaceView(
                    presentation: liabilityPresentation,
                    query: query,
                    selection: liabilitySelection,
                    onAdd: { liabilityEditorDraft = LiabilityEditorDraft() },
                    onEdit: edit,
                    onArchive: { archiveLiability = $0 },
                    onReconcile: {
                        liabilityFinancialReviewRoute =
                            nil
                        liabilityReconciliation = $0
                    },
                    onUndoReconciliation: { recordID in
                        Task {
                            _ = await store.undoReconciliation(
                                recordID: recordID
                            )
                        }
                    },
                    onReviewCadenceChange: { liability, cadence in
                        Task {
                            await store.setReviewCadence(
                                cadence,
                                subjectKind: .liability,
                                subjectID: liability.id
                            )
                        }
                    }
                )
            }
        }
        .navigationTitle("财富")
        .toolbar {
            ToolbarItemGroup {
                if mode == .assets {
                    Menu {
                        Button(
                            "导入资产快照…",
                            systemImage: "square.and.arrow.down"
                        ) {
                            onImport()
                        }
                        Button(
                            "导入历史…",
                            systemImage: "clock.arrow.circlepath"
                        ) {
                            showImportHistory = true
                        }
                    } label: {
                        Label("导入", systemImage: "square.and.arrow.down")
                    }
                }
                if mode != .accounts {
                    Button {
                        if mode == .assets {
                            editorDraft = AssetEditorDraft()
                        } else {
                            liabilityEditorDraft = LiabilityEditorDraft()
                        }
                    } label: {
                        Label(
                            mode == .assets ? "添加资产" : "添加负债",
                            systemImage: "plus"
                        )
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        }
        .onAppear { synchronizeLedgerWorkspace() }
        .onChange(of: mode) { _, _ in synchronizeLedgerWorkspace() }
        .onChange(of: query) { _, _ in synchronizeLedgerWorkspace() }
        .onChange(of: visibleLedgerItemIDs) { _, _ in synchronizeLedgerWorkspace() }
        .onChange(of: snapshot?.revision) { _, _ in synchronizeLedgerWorkspace() }
        .onChange(of: session.pendingTarget) { _, target in
            if target != nil { synchronizeLedgerWorkspace() }
        }
        .onChange(of: currentLedgerSelection) { _, _ in
            reconcileTargetOutcome()
        }
        .onChange(of: session.returnContext) { _, context in
            if context == nil { ledgerTargetOutcome = nil }
        }
        .task(id: pendingAssetEditorRequest) {
            guard let request =
                    pendingAssetEditorRequest
            else { return }
            await Task.yield()
            guard self.pendingAssetEditorRequest
                    == request,
                  let asset = snapshot?.portfolio
                    .assets.first(
                        where: {
                            $0.id
                                == request.assetID
                        }
                    )
            else {
                self.pendingAssetEditorRequest =
                    nil
                return
            }
            guard asset.category
                    != .stock else {
                self.pendingAssetEditorRequest =
                    nil
                return
            }
            switch request.intent {
            case .valuation:
                editValuation(asset)
            case .details:
                editDetails(asset)
            }
        }
        .sheet(
            item: $editorDraft,
            onDismiss: finishPendingValuationEditor
        ) { draft in
            AssetEditor(
                draft: draft,
                title: snapshot?.portfolio.assets.contains(where: { $0.id == draft.id }) == true
                    ? "编辑资产" : "添加资产",
                accounts: snapshot?.accounts ?? [],
                showsAdvanced:
                    editorShowsAdvanced,
                financialReviewRoute:
                    assetFinancialReviewRoute,
                stockPositionController:
                    snapshot?.portfolio.assets.contains(
                        where: { $0.id == draft.id }
                    ) == true
                        ? nil
                        : makeStockPositionCreationController()
            ) { result in
                if self.snapshot?.portfolio.assets.contains(where: { $0.id == result.asset.id }) == true {
                    await store.updateAsset(
                        result.asset,
                        valuation:
                            result.valuation,
                        reviewCadence:
                            result.reviewCadence
                    )
                } else {
                    await store.addAsset(
                        result.asset,
                        initialValuation:
                            result.valuation,
                        reviewCadence:
                            result.reviewCadence
                    )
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
        .sheet(
            item: $liabilityReconciliation,
            onDismiss: {
                liabilityFinancialReviewRoute =
                    nil
            }
        ) { liability in
            LiabilityReconciliationView(
                store: store,
                liability: liability,
                financialReviewRoute:
                    liabilityFinancialReviewRoute
            )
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
        .confirmationDialog(
            archiveAsset?.category == .stock
                ? "关闭持仓？"
                : "归档资产？",
            isPresented: Binding(get: { archiveAsset != nil }, set: { if !$0 { archiveAsset = nil } })
        ) {
            Button(
                archiveAsset?.category == .stock
                    ? "关闭持仓"
                    : "归档",
                role: .destructive
            ) {
                guard let id = archiveAsset?.id else { return }
                Task { await store.archiveAsset(id: id); archiveAsset = nil }
            }
            Button("取消", role: .cancel) { archiveAsset = nil }
        } message: {
            Text(
                archiveAsset?.category == .stock
                    ? "关闭后会保留历史估值并归档；再次买入同一股票时会创建新的活跃持仓。"
                    : "归档后不会删除历史估值，但不会再计入总览。"
            )
        }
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
            Table(assets, selection: assetSelection) {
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
                        .disabled(
                            asset.category
                                == .stock
                        )
                    Button("估值历史") { historyAsset = asset }
                        .disabled(valuationCount(for: asset) == 0)
                    Divider()
                    Button(
                        asset.category == .stock
                            ? "关闭持仓"
                            : "归档",
                        role: .destructive
                    ) { archiveAsset = asset }
                }
            }
            assetInspector
                .frame(minWidth: 230, idealWidth: 250, maxWidth: 290)
                .frame(maxHeight: .infinity)
        }
    }

    @ViewBuilder private var ledgerTargetBanner: some View {
        if ledgerTargetOutcome != nil || session.returnContext != nil {
            let presentation = ledgerTargetBannerPresentation
            HStack(spacing: 10) {
                Image(systemName: presentation.systemImage)
                    .foregroundStyle(presentation.tint)
                Text(presentation.message)
                    .font(.callout)
                    .lineLimit(2)
                Spacer(minLength: 8)
                if let context = session.returnContext {
                    Button {
                        _ = session.returnToSource()
                    } label: {
                        Label(
                            "返回\(sourceTitle(for: context))",
                            systemImage: "arrow.uturn.backward"
                        )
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
                || !globalSearchResults.institutions.isEmpty
                || !globalSearchResults.reconciliationRecords.isEmpty
                || !globalSearchResults
                    .securitiesReconciliationRecords.isEmpty
                || !globalSearchResults.reconciliationMappingTemplates.isEmpty {
            return "匹配的账户、机构或对账记录显示在上方；也可尝试更短的名称、类别或清空搜索。"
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
                            openSearchTarget(.account(account.id))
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
                            openSearchTarget(.institution(institution.id))
                        } label: {
                            Label(
                                "机构 · \(institution.name)",
                                systemImage: "building.2"
                            )
                        }
                        .buttonStyle(.bordered)
                    }
                    ForEach(results.reconciliationRecords) { record in
                        Button {
                            openSearchTarget(.account(record.accountID))
                        } label: {
                            Label(
                                "对账 · \(reconciliationDate(record.snapshot.asOf)) · \(formatter.string(from: record.snapshot.balance))",
                                systemImage: "checkmark.seal"
                            )
                        }
                        .buttonStyle(.bordered)
                    }
                    ForEach(
                        results.securitiesReconciliationRecords
                    ) { record in
                        Button {
                            openSearchTarget(
                                .account(record.accountID)
                            )
                        } label: {
                            Label(
                                "证券对账 · \(record.status.rawValue) · \(record.decisions.count) 行",
                                systemImage:
                                    "checkmark.seal.text.page"
                            )
                        }
                        .buttonStyle(.bordered)
                    }
                    ForEach(results.reconciliationMappingTemplates) { template in
                        Label(
                            "对账模板 · \(template.name) · v\(template.version)",
                            systemImage: "tablecells"
                        )
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 7))
                    }
                }
            }
            .scrollIndicators(.hidden)
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
    }

    private func reconciliationDate(_ date: FinancialDate) -> String {
        String(format: "%04d-%02d-%02d", date.year, date.month, date.day)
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
                    let positionAdjustments = snapshot?
                        .positionReconciliationAdjustmentHistory
                        .positionAdjustments.filter {
                            $0.assetID == asset.id
                        } ?? []
                    let costAdjustments = snapshot?
                        .positionReconciliationAdjustmentHistory
                        .costBasisAdjustments.filter {
                            $0.assetID == asset.id
                        } ?? []
                    if !positionAdjustments.isEmpty
                        || !costAdjustments.isEmpty {
                        Section("证券校准历史（只读）") {
                            ForEach(positionAdjustments) {
                                adjustment in
                                LabeledContent(
                                    reconciliationDate(
                                        adjustment.asOf
                                    ),
                                    value:
                                        "\(decimal(adjustment.beforeQuantity ?? .zero)) → \(decimal(adjustment.afterQuantity))"
                                )
                            }
                            ForEach(costAdjustments) {
                                adjustment in
                                LabeledContent(
                                    "\(reconciliationDate(adjustment.asOf)) · \(adjustment.kind == .total ? "总成本" : "单位成本")",
                                    value: formatter.string(
                                        from:
                                            adjustment.afterCostBasis
                                    )
                                )
                            }
                            Text("校准只恢复当前持仓事实；不会补造买卖、转账、费用、税或外部现金流，校准前收益覆盖仍为不足。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    if asset.accountID == nil {
                        Section("复核频率") {
                            Picker(
                                "频率",
                                selection: reviewCadenceBinding(for: asset)
                            ) {
                                ForEach(ReviewCadence.allCases, id: \.self) {
                                    Text($0.displayName).tag($0)
                                }
                            }
                            Text("仅适用于未归属资产，并只派生本地提醒；不会自动同步或更新估值。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .formStyle(.grouped)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                Divider()
                HStack(spacing: 8) {
                    Button("编辑") { edit(asset) }
                        .disabled(
                            asset.category
                                == .stock
                        )
                        .keyboardShortcut(.return, modifiers: [.command])
                    Button("历史（\(valuationCount(for: asset))）") {
                        historyAsset = asset
                    }
                    .disabled(valuationCount(for: asset) == 0)
                    Spacer(minLength: 0)
                    Button(
                        asset.category == .stock
                            ? "关闭持仓"
                            : "归档",
                        role: .destructive
                    ) { archiveAsset = asset }
                }
                .padding(10)
                .controlSize(.small)
            }
        } else {
            ContentUnavailableView("选择一项资产", systemImage: "sidebar.right", description: Text("详情和编辑操作会显示在这里。"))
        }
    }

    private func reviewCadenceBinding(
        for asset: Asset
    ) -> Binding<ReviewCadence> {
        Binding(
            get: { snapshot?.reviewCadence(for: asset) ?? .onDemand },
            set: { cadence in
                Task {
                    await store.setReviewCadence(
                        cadence,
                        subjectKind: .unassignedAsset,
                        subjectID: asset.id
                    )
                }
            }
        )
    }

    private func edit(_ asset: Asset) {
        guard asset.category != .stock else {
            return
        }
        editorShowsAdvanced = false
        var draft = AssetEditorDraft(
            asset: asset,
            valuation: currentValuation(
                for: asset
            )
        )
        if asset.accountID == nil {
            draft.reviewCadence =
                snapshot?.reviewCadence(
                    for: asset
                )
        }
        editorDraft = draft
    }

    private func editValuation(
        _ asset: Asset
    ) {
        guard asset.category != .stock else {
            return
        }
        editorShowsAdvanced = true
        let route = session
            .consumePendingFinancialReviewEvidenceRoute(
                for: .assetValuation(
                    asset.id
                )
            )
        assetFinancialReviewRoute = route
        var draft = AssetEditorDraft(
            asset: asset,
            valuation: currentValuation(
                for: asset
            ),
            appendingValuationAt:
                route?.cutoffDate()
                    ?? referenceDate
        )
        if asset.accountID == nil {
            draft.reviewCadence =
                snapshot?.reviewCadence(
                    for: asset
                )
        }
        editorDraft = draft
    }

    private func editDetails(
        _ asset: Asset
    ) {
        guard asset.category != .stock else {
            return
        }
        editorShowsAdvanced = true
        var draft = AssetEditorDraft(
            asset: asset,
            valuation: currentValuation(
                for: asset
            )
        )
        if asset.accountID == nil {
            draft.reviewCadence =
                snapshot?.reviewCadence(
                    for: asset
                )
        }
        editorDraft = draft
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
        return assetPresenter.latestValuation(
            for: asset.id,
            in: snapshot,
            referenceDate: referenceDate
        )
    }

    private func decimal(_ value: Decimal) -> String {
        NSDecimalNumber(decimal: value).stringValue
    }

    private var visibleLedgerItemIDs: [UUID] {
        switch mode {
        case .accounts:
            accountPresentation?.visibleAccounts.map(\.id) ?? []
        case .assets:
            assets.map(\.id)
        case .liabilities:
            liabilityPresentation?.visibleLiabilities.map(\.id) ?? []
        }
    }

    private var currentLedgerSelection: UUID? {
        session.selectedLedgerItemID(for: mode)
    }

    private func synchronizeLedgerWorkspace() {
        guard let snapshot else {
            session.selectLedgerItem(id: nil, in: mode)
            return
        }
        reconcileFocusedInstitution(in: snapshot)
        if session.section == .assets,
           let target = session.pendingTarget,
           let targetMode = target.ledgerMode {
            let valuationTargetID: UUID? = if case let
                .assetValuation(id) = target {
                id
            } else {
                nil
            }
            let detailsTargetID: UUID? =
                if case let .assetDetails(id)
                    = target {
                    id
                } else {
                    nil
                }
            if valuationTargetID == nil,
               detailsTargetID == nil {
                _ = session.consumePendingTarget(
                    for: .assets
                )
            }
            if targetMode == .accounts {
                focusedInstitutionID = nil
            }
            session.selectLedgerMode(targetMode)
            let resolution = resolve(target, in: snapshot, mode: targetMode)
            session.updateLedgerQuery(resolution.query, for: targetMode)
            ledgerTargetOutcome = resolution.outcome
            session.selectLedgerItem(id: resolution.selectedID, in: targetMode)
            if case let .liability(
                liabilityID
            ) = target,
               resolution.selectedID
                == liabilityID,
               let liability =
                snapshot.portfolio
                    .liabilities.first(
                        where: {
                            $0.id
                                == liabilityID
                                && !$0
                                    .isArchived
                        }
                    ),
               let route = session
                .consumePendingFinancialReviewEvidenceRoute(
                    for: .liability(
                        liabilityID
                    )
                ) {
                liabilityFinancialReviewRoute =
                    route
                liabilityReconciliation =
                    liability
            }
            if let valuationTargetID,
               resolution.selectedID == valuationTargetID {
                pendingAssetEditorRequest =
                    PendingAssetEditorRequest(
                        assetID:
                            valuationTargetID,
                        intent: .valuation
                    )
            } else if let detailsTargetID,
                      resolution.selectedID
                        == detailsTargetID {
                pendingAssetEditorRequest =
                    PendingAssetEditorRequest(
                        assetID:
                            detailsTargetID,
                        intent: .details
                    )
            }
            return
        }

        if session.returnContext == nil {
            ledgerTargetOutcome = nil
        }
        let current = session.selectedLedgerItemID(for: mode)
        let reconciled = reconciledLedgerSelection(current: current)
        ledgerTargetOutcome = navigator.reconciledTargetOutcome(
            ledgerTargetOutcome,
            currentMode: mode,
            selectedID: reconciled,
            entries: ledgerEntries(for: mode, in: snapshot)
        )
        session.selectLedgerItem(id: reconciled, in: mode)
    }

    private func reconciledLedgerSelection(current: UUID?) -> UUID? {
        switch mode {
        case .accounts:
            return accountPresenter.reconciledSelection(
                current: current,
                visibleAccounts: accountPresentation?.visibleAccounts ?? []
            )
        case .assets:
            return assetPresenter.reconciledSelection(
                current: current,
                visibleAssets: assetPresentation?.visibleAssets ?? []
            )
        case .liabilities:
            return liabilityPresenter.reconciledSelection(
                current: current,
                visibleLiabilities: liabilityPresentation?.visibleLiabilities ?? []
            )
        }
    }

    private func resolve(
        _ target: WorkspaceTarget,
        in snapshot: LedgerSnapshot,
        mode: LedgerWorkspaceMode
    ) -> LedgerTargetResolution {
        let targetID: UUID
        switch target {
        case .asset(let id), .assetValuation(let id),
             .assetDetails(let id),
             .account(let id), .liability(let id):
            targetID = id
        default:
            preconditionFailure("Only ledger targets can enter the ledger workspace")
        }
        let currentQuery = session.ledgerQuery(for: mode)
        return navigator.resolveTarget(
            id: targetID,
            mode: mode,
            entries: ledgerEntries(for: mode, in: snapshot),
            visibleIDs: visibleItemIDs(
                for: mode,
                query: currentQuery,
                in: snapshot
            ),
            currentQuery: currentQuery
        )
    }

    private func visibleItemIDs(
        for mode: LedgerWorkspaceMode,
        query: String,
        in snapshot: LedgerSnapshot
    ) -> [UUID] {
        switch mode {
        case .accounts:
            accountPresenter.present(snapshot, query: query).visibleAccounts.map(\.id)
        case .assets:
            assetPresenter.present(
                snapshot,
                query: query,
                referenceDate: referenceDate
            ).visibleAssets.map(\.id)
        case .liabilities:
            liabilityPresenter.present(snapshot, query: query)
                .visibleLiabilities.map(\.id)
        }
    }

    private func ledgerEntries(
        for mode: LedgerWorkspaceMode,
        in snapshot: LedgerSnapshot
    ) -> [LedgerWorkspaceEntry] {
        switch mode {
        case .accounts:
            snapshot.accounts.map {
                LedgerWorkspaceEntry(id: $0.id, name: $0.name, isArchived: $0.isArchived)
            }
        case .assets:
            snapshot.portfolio.assets.map {
                LedgerWorkspaceEntry(id: $0.id, name: $0.name, isArchived: $0.isArchived)
            }
        case .liabilities:
            snapshot.portfolio.liabilities.map {
                LedgerWorkspaceEntry(id: $0.id, name: $0.name, isArchived: $0.isArchived)
            }
        }
    }

    private func reconcileTargetOutcome() {
        guard let snapshot else { return }
        ledgerTargetOutcome = navigator.reconciledTargetOutcome(
            ledgerTargetOutcome,
            currentMode: mode,
            selectedID: currentLedgerSelection,
            entries: ledgerEntries(for: mode, in: snapshot)
        )
    }

    private func finishPendingValuationEditor() {
        let expectedTarget: WorkspaceTarget? =
            if let request =
                pendingAssetEditorRequest {
                switch request.intent {
                case .valuation:
                    .assetValuation(
                        request.assetID
                    )
                case .details:
                    .assetDetails(
                        request.assetID
                    )
                }
            } else {
                nil
            }
        if let expectedTarget,
           session.pendingTarget
            == expectedTarget {
            _ = session.consumePendingTarget(
                for: .assets
            )
        }
        pendingAssetEditorRequest = nil
        assetFinancialReviewRoute = nil
        editorShowsAdvanced = false
    }

    private func openSearchTarget(_ target: AccountSearchTarget) {
        guard let snapshot else { return }
        let targetQuery: String
        switch target {
        case .account:
            focusedInstitutionID = nil
            targetQuery = query
        case .institution(let institutionID):
            guard let institution = snapshot.institutions.first(where: {
                $0.id == institutionID
            }) else { return }
            focusedInstitutionID = institutionID
            targetQuery = institution.name
        }
        session.updateLedgerQuery(targetQuery, for: .accounts)
        session.selectLedgerMode(.accounts)
        let presentation = accountPresenter.present(
            snapshot,
            query: targetQuery,
            focusedInstitutionID: focusedInstitutionID
        )
        session.selectLedgerItem(
            id: accountPresenter.selection(for: target, in: presentation),
            in: .accounts
        )
    }

    private func reconcileFocusedInstitution(in snapshot: LedgerSnapshot) {
        guard mode == .accounts, let focusedInstitutionID else { return }
        guard let institution = snapshot.institutions.first(where: {
            $0.id == focusedInstitutionID
        }),
        normalizedLedgerName(session.ledgerQuery(for: .accounts))
            == normalizedLedgerName(institution.name)
        else {
            self.focusedInstitutionID = nil
            return
        }
    }

    private func sourceTitle(for context: WorkspaceReturnContext) -> String {
        if context.section == .assets, let mode = context.ledgerMode {
            return mode.rawValue
        }
        return context.section.title
    }

    private var ledgerTargetBannerPresentation: LedgerTargetBannerPresentation {
        switch ledgerTargetOutcome {
        case let .selected(mode, _, name):
            return LedgerTargetBannerPresentation(
                message: "已定位到\(mode.rawValue)“\(name)”；搜索已调整为显示这项条目。",
                systemImage: "arrow.triangle.turn.up.right.diamond.fill",
                tint: .accentColor
            )
        case let .unavailable(_, .archived(name)):
            return LedgerTargetBannerPresentation(
                message: "“\(name)”已归档，无法打开；已显示当前可用条目。",
                systemImage: "exclamationmark.triangle.fill",
                tint: .orange
            )
        case let .unavailable(mode, .missing):
            return LedgerTargetBannerPresentation(
                message: "目标\(mode.rawValue)已不存在，无法打开；已显示当前可用条目。",
                systemImage: "exclamationmark.triangle.fill",
                tint: .orange
            )
        case nil:
            return LedgerTargetBannerPresentation(
                message: "已保留来源页的筛选与阅读位置。",
                systemImage: "arrow.triangle.turn.up.right.diamond.fill",
                tint: .accentColor
            )
        }
    }
}

private struct LedgerTargetBannerPresentation {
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
