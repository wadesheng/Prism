import Foundation
import SwiftUI

public enum AccountEditorDraftError: Error, Equatable, Sendable {
    case invalidName
    case invalidTargetCashCeiling
}

private enum AccountLifecycleConfirmation: Identifiable {
    case archiveAccount(Account)
    case deleteAccount(Account)
    case archiveInstitution(Institution)
    case deleteInstitution(Institution)

    var id: String {
        switch self {
        case .archiveAccount(let account): "archive-account-\(account.id)"
        case .deleteAccount(let account): "delete-account-\(account.id)"
        case .archiveInstitution(let institution): "archive-institution-\(institution.id)"
        case .deleteInstitution(let institution): "delete-institution-\(institution.id)"
        }
    }

    var title: String {
        switch self {
        case .archiveAccount(let account): "归档“\(account.name)”？"
        case .deleteAccount(let account): "永久删除“\(account.name)”？"
        case .archiveInstitution(let institution): "归档“\(institution.name)”？"
        case .deleteInstitution(let institution): "永久删除“\(institution.name)”？"
        }
    }

    var actionTitle: String {
        switch self {
        case .archiveAccount: "归档账户"
        case .deleteAccount: "永久删除账户"
        case .archiveInstitution: "归档机构"
        case .deleteInstitution: "永久删除机构"
        }
    }

    var message: String {
        switch self {
        case .archiveAccount:
            "归档会保留账户身份、既有资产与转账历史，但账户不能再承接新资产或新转账。"
        case .deleteAccount:
            "此账户从未被资产引用。永久删除后无法恢复。"
        case .archiveInstitution:
            "归档会保留机构身份及既有账户引用，但机构不能再用于新账户。"
        case .deleteInstitution:
            "此机构从未被账户引用。永久删除后无法恢复。"
        }
    }
}

public struct AccountEditorDraft: Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var institutionID: UUID?
    public var type: AccountType
    public var baseCurrency: Currency
    public var purpose: AccountPurpose
    public var accessibility: AccountAccessibility
    public var targetCashCeiling: String
    private let isArchived: Bool

    public init() {
        id = UUID()
        name = ""
        institutionID = nil
        type = .bank
        baseCurrency = .cny
        purpose = .dailySpending
        accessibility = .immediatelyAvailable
        targetCashCeiling = ""
        isArchived = false
    }

    public init(account: Account) {
        id = account.id
        name = account.name
        institutionID = account.institutionID
        type = account.type
        baseCurrency = account.baseCurrency
        purpose = account.purpose
        accessibility = account.accessibility
        targetCashCeiling = account.targetCashCeiling.map {
            NSDecimalNumber(decimal: $0.amount).stringValue
        } ?? ""
        isArchived = account.isArchived
    }

    public func build() throws -> Account {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw AccountEditorDraftError.invalidName
        }
        let ceiling: Money?
        let text = targetCashCeiling.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty {
            ceiling = nil
        } else {
            guard text.range(
                of: #"^(?:\d+(?:\.\d*)?|\.\d+)$"#,
                options: .regularExpression
            ) != nil,
            let amount = Decimal(string: text, locale: Locale(identifier: "en_US_POSIX"))
            else {
                throw AccountEditorDraftError.invalidTargetCashCeiling
            }
            ceiling = try Money(amount, currency: baseCurrency)
        }
        return try Account(
            id: id,
            name: name,
            institutionID: institutionID,
            type: type,
            baseCurrency: baseCurrency,
            purpose: purpose,
            accessibility: accessibility,
            targetCashCeiling: ceiling,
            isArchived: isArchived
        )
    }
}

struct InstitutionEditorDraft: Identifiable {
    var id = UUID()
    var name = ""
    var isArchived = false

    init() {}

    init(institution: Institution) {
        id = institution.id
        name = institution.name
        isArchived = institution.isArchived
    }

    func build() throws -> Institution {
        try Institution(id: id, name: name, isArchived: isArchived)
    }
}

struct AccountsWorkspaceView: View {
    let store: AppStore
    let snapshot: LedgerSnapshot
    let query: String
    let presentation: AccountWorkspacePresentation
    @Binding var selection: UUID?
    let workspaceSession: WorkspaceSession
    @State private var accountDraft: AccountEditorDraft?
    @State private var institutionDraft: InstitutionEditorDraft?
    @State private var lifecycleConfirmation: AccountLifecycleConfirmation?
    @State private var lifecycleError: String?
    @State private var isPerformingLifecycleAction = false
    @State private var showsArchivedHistory = false
    @State private var showsAccountInsights = false
    @State private var transferDraft: TransferEditorDraft?
    @State private var reconciliationAccount: Account?
    @State private var csvReconciliationAccount: Account?
    @State private var securitiesReconciliationAccount: Account?
    @State private var financialReviewEvidenceRoute:
        FinancialReviewEvidenceRoute?
    @State private var showsTransferHistory = false
    private let formatter = MoneyFormatter()

    private var accounts: [Account] {
        presentation.visibleAccounts
    }

    private var matchingInstitutions: [Institution] {
        presentation.matchingInstitutions
    }

    private var archivedAccounts: [Account] {
        snapshot.accounts.filter(\.isArchived)
    }

    private var archivedInstitutions: [Institution] {
        snapshot.institutions.filter(\.isArchived)
    }

    var body: some View {
        VStack(spacing: 0) {
            AccountSummaryStrip(
                summary: presentation.summary,
                formatter: formatter
            )
            Divider()
            financialReviewPanel
            Divider()
            accountActionBar
            if !matchingInstitutions.isEmpty && !accounts.isEmpty {
                Divider()
                institutionSearchContext
            }
            Divider()
            accountWorkspaceContent
            if let lifecycleError {
                Divider()
                Label(lifecycleError, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.red)
                    .padding(.horizontal)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .sheet(item: $accountDraft) { draft in
            AccountEditor(
                draft: draft,
                institutions: snapshot.institutions.filter { !$0.isArchived }
            ) { account in
                let exists = snapshot.accounts.contains { $0.id == account.id }
                let saved = exists
                    ? await store.updateAccount(account)
                    : await store.addAccount(account)
                return saved ? nil : store.lastError?.userFacingDescription
            }
        }
        .sheet(isPresented: $showsAccountInsights) {
            AccountInsightsView(snapshot: snapshot)
        }
        .sheet(item: $transferDraft) { draft in
            TransferEditorView(draft: draft, accounts: activeAccounts) { transfer in
                await store.addTransfer(transfer)
                    ? nil
                    : store.lastError?.userFacingDescription
            }
        }
        .sheet(isPresented: $showsTransferHistory) {
            TransferHistoryView(store: store)
        }
        .sheet(
            item: $reconciliationAccount,
            onDismiss: {
                financialReviewEvidenceRoute = nil
            }
        ) { account in
            ManualCashReconciliationView(
                store: store,
                snapshot: snapshot,
                account: account,
                financialReviewRoute:
                    financialReviewEvidenceRoute
            )
        }
        .sheet(item: $csvReconciliationAccount) { account in
            CashReconciliationCSVView(
                store: store,
                account: account
            )
        }
        .sheet(
            item:
                $securitiesReconciliationAccount,
            onDismiss: {
                financialReviewEvidenceRoute = nil
            }
        ) { account in
            SecuritiesReconciliationCSVView(
                store: store,
                account: account,
                financialReviewRoute:
                    financialReviewEvidenceRoute
            )
        }
        .sheet(isPresented: $showsArchivedHistory) {
            AccountArchivedHistoryView(
                accounts: archivedAccounts,
                institutions: archivedInstitutions,
                allInstitutions: snapshot.institutions
            )
        }
        .sheet(item: $institutionDraft) { draft in
            InstitutionEditor(draft: draft) { institution in
                let exists = snapshot.institutions.contains { $0.id == institution.id }
                let saved = exists
                    ? await store.updateInstitution(institution)
                    : await store.addInstitution(institution)
                return saved ? nil : store.lastError?.userFacingDescription
            }
        }
        .confirmationDialog(
            lifecycleConfirmation?.title ?? "确认账户操作？",
            isPresented: Binding(
                get: { lifecycleConfirmation != nil },
                set: { if !$0 { lifecycleConfirmation = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let lifecycleConfirmation {
                Button(lifecycleConfirmation.actionTitle, role: .destructive) {
                    perform(lifecycleConfirmation)
                }
                .disabled(isPerformingLifecycleAction)
            }
            Button("取消", role: .cancel) { lifecycleConfirmation = nil }
        } message: {
            if let lifecycleConfirmation {
                Text(lifecycleConfirmation.message)
            }
        }
        .onAppear {
            openPendingFinancialReviewEvidence()
        }
        .onChange(
            of: workspaceSession
                .pendingFinancialReviewEvidenceRoute
        ) { _, _ in
            openPendingFinancialReviewEvidence()
        }
    }

    private func openPendingFinancialReviewEvidence() {
        guard let pending = workspaceSession
                .pendingFinancialReviewEvidenceRoute,
              pending.subject.kind == .account,
              let account = snapshot.accounts.first(
                  where: {
                      $0.id == pending.subject.id
                          && !$0.isArchived
                  }
              ) else {
            return
        }
        if account.type == .securities {
            guard let route = workspaceSession
                .consumePendingFinancialReviewEvidenceRoute(
                    for: pending.subject
                ) else {
                return
            }
            financialReviewEvidenceRoute = route
            securitiesReconciliationAccount =
                account
        } else if account.type
            .supportsManualCashReconciliation {
            guard let route = workspaceSession
                .consumePendingFinancialReviewEvidenceRoute(
                    for: pending.subject
                ) else {
                return
            }
            financialReviewEvidenceRoute = route
            reconciliationAccount = account
        }
    }

    @ViewBuilder
    private var financialReviewPanel:
        some View {
        HStack(spacing: 10) {
            VStack(
                alignment: .leading,
                spacing: 2
            ) {
                Text("财务复核")
                    .font(
                        .subheadline
                            .weight(.semibold)
                    )
                Text(
                    "复核范围、进度、暂停和事实确认统一在“需要处理”中管理；账户页仅负责对账和账户事实。"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
            Button("前往需要处理") {
                workspaceSession
                    .selectSection(.reminders)
            }
            .controlSize(.small)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private var accountActionBar: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text("账户工作区")
                    .font(.subheadline.weight(.semibold))
                Text("金额由下属资产的最新估值派生，不保存独立余额。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Button {
                showsAccountInsights = true
            } label: {
                Label("账户洞察", systemImage: "chart.pie")
            }
            Menu {
                Button("记录现金转账…", systemImage: "arrow.left.arrow.right") {
                    transferDraft = TransferEditorDraft(accounts: activeAccounts)
                }
                .disabled(activeAccounts.count < 2)
                Button("转账历史…", systemImage: "clock.arrow.circlepath") {
                    showsTransferHistory = true
                }
                Divider()
                Button("添加机构…", systemImage: "building.2") {
                    institutionDraft = InstitutionEditorDraft()
                }
                if !activeInstitutions.isEmpty {
                    Menu("管理机构") {
                        ForEach(activeInstitutions) { institution in
                            Menu(institution.name) {
                                Button("编辑") {
                                    institutionDraft = InstitutionEditorDraft(
                                        institution: institution
                                    )
                                }
                                Divider()
                                institutionLifecycleButton(institution)
                            }
                        }
                    }
                }
                if !archivedAccounts.isEmpty || !archivedInstitutions.isEmpty {
                    Divider()
                    Button("查看归档历史…", systemImage: "archivebox") {
                        showsArchivedHistory = true
                    }
                }
            } label: {
                Label("更多", systemImage: "ellipsis.circle")
            }
            Button {
                accountDraft = AccountEditorDraft()
            } label: {
                Label("添加账户", systemImage: "plus")
            }
            .buttonStyle(.borderedProminent)
        }
        .controlSize(.small)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    @ViewBuilder private var accountWorkspaceContent: some View {
        if accounts.isEmpty {
            VStack(spacing: 12) {
                if !matchingInstitutions.isEmpty {
                    ContentUnavailableView(
                        "找到机构，但没有关联账户",
                        systemImage: "building.2",
                        description: Text(
                            "“\(matchingInstitutions.map(\.name).joined(separator: "、"))”没有可显示的活跃账户。"
                        )
                    )
                    HStack {
                        Button("添加账户") { accountDraft = AccountEditorDraft() }
                            .buttonStyle(.borderedProminent)
                        if let institution = matchingInstitutions.first {
                            Button("管理机构") {
                                institutionDraft = InstitutionEditorDraft(
                                    institution: institution
                                )
                            }
                        }
                    }
                } else {
                    ContentUnavailableView(
                        query.isEmpty ? "还没有账户" : "没有匹配的账户或机构",
                        systemImage: "rectangle.stack",
                        description: Text(
                            query.isEmpty
                                ? "创建银行、证券或现金账户，再把资产归属到对应账户。"
                                : "尝试其他账户名、类型、用途或机构名称。"
                        )
                    )
                    HStack {
                        Button("添加账户") { accountDraft = AccountEditorDraft() }
                            .buttonStyle(.borderedProminent)
                        Button("添加机构") { institutionDraft = InstitutionEditorDraft() }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            HSplitView {
                Table(accounts, selection: $selection) {
                    TableColumn("账户", value: \.name)
                        .width(min: 92, ideal: 132)
                    TableColumn("机构") { Text(institutionName(for: $0)) }
                        .width(min: 76, ideal: 108)
                    TableColumn("类型") { Text($0.type.displayName) }
                        .width(min: 54, ideal: 70)
                    TableColumn("账户主币种") { Text($0.baseCurrency.isoCode) }
                        .width(min: 44, ideal: 50)
                    TableColumn("账户总额") { account in
                        accountTotalLabel(account)
                    }
                    .width(min: 94, ideal: 118)
                }
                .frame(minWidth: 380, maxWidth: .infinity, maxHeight: .infinity)
                .contextMenu(forSelectionType: UUID.self) { ids in
                    if let id = ids.first,
                       let account = accounts.first(where: { $0.id == id }) {
                        Button("编辑") {
                            accountDraft = AccountEditorDraft(account: account)
                        }
                        Divider()
                        accountLifecycleButton(account)
                    }
                }
                accountInspector
                    .frame(minWidth: 230, idealWidth: 260, maxWidth: 300)
                    .frame(maxHeight: .infinity)
            }
        }
    }

    private var institutionSearchContext: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 12) {
                Text("匹配机构")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                ForEach(matchingInstitutions) { institution in
                    Label(
                        "\(institution.name) · \(activeAccountCount(for: institution.id)) 个账户",
                        systemImage: "building.2"
                    )
                }
            }
            .font(.callout)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
        }
        .scrollIndicators(.hidden)
    }

    @ViewBuilder private var accountInspector: some View {
        if let selection,
           let account = accounts.first(where: { $0.id == selection }) {
            VStack(spacing: 0) {
                Form {
                    Section("账户详情") {
                        LabeledContent("账户", value: account.name)
                        LabeledContent("机构", value: institutionName(for: account))
                        LabeledContent("类型", value: account.type.displayName)
                        LabeledContent("用途", value: account.purpose.displayName)
                        LabeledContent("可用性", value: account.accessibility.displayName)
                        LabeledContent("账户主币种", value: account.baseCurrency.isoCode)
                    }
                    Section("复核频率") {
                        Picker(
                            "频率",
                            selection: reviewCadenceBinding(for: account)
                        ) {
                            ForEach(ReviewCadence.allCases, id: \.self) {
                                Text($0.displayName).tag($0)
                            }
                        }
                        Text("只决定本地到期提醒；不会补造历史复核，也不会自动同步或写入服务商。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Section("派生价值") {
                        if let total = presentation.totalsByAccountID[account.id] {
                            LabeledContent(
                                total.isComplete ? "账户总额" : "已覆盖账户总额",
                                value: formatter.string(from: total.value)
                            )
                            if !total.isComplete {
                                Label(
                                    AccountWorkspacePresentation.partialTotalSummary(total),
                                    systemImage: "exclamationmark.triangle.fill"
                                )
                                .font(.caption)
                                .foregroundStyle(.orange)
                            }
                        } else {
                            LabeledContent("账户总额", value: "不可用")
                        }
                        cashTargetFacts(for: account)
                    }
                    Section("下属资产") {
                        let children = snapshot.portfolio.activeAssets.filter {
                            $0.accountID == account.id
                        }
                        if children.isEmpty {
                            Text("暂无资产").foregroundStyle(.secondary)
                        } else {
                            ForEach(children) { asset in
                                LabeledContent(
                                    asset.name,
                                    value: snapshot.portfolio.latestValuation(for: asset.id).map {
                                        formatter.string(from: $0.value)
                                    } ?? "缺少估值"
                                )
                            }
                        }
                    }
                    Section("转账") {
                        let transferCount = snapshot.transfers.count {
                            $0.sourceAccountID == account.id
                                || $0.destinationAccountID == account.id
                        }
                        LabeledContent("历史记录", value: "\(transferCount) 条")
                        Button("查看转账历史…") { showsTransferHistory = true }
                    }
                    Section("对账") {
                        if account.type == .securities {
                            Button("导入证券持仓快照 CSV…") {
                                securitiesReconciliationAccount = account
                            }
                        }
                        if account.type.supportsManualCashReconciliation {
                            if account.type != .securities {
                                Button("手工现金对账…") {
                                    reconciliationAccount = account
                                }
                                Button("导入现金快照 CSV…") {
                                    csvReconciliationAccount = account
                                }
                            }
                        } else {
                            Text("该账户类型不使用手工现金对账")
                                .foregroundStyle(.secondary)
                        }
                        let records = presentation.reconciliationRecordsByAccountID[
                            account.id,
                            default: []
                        ]
                        if records.isEmpty {
                            Text("尚无已确认对账记录")
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(records) { record in
                                let status = snapshot
                                    .reconciliationWorkflowHistory
                                    .status(for: record.id)
                                    ?? record.status
                                VStack(alignment: .leading, spacing: 3) {
                                    LabeledContent(
                                        reconciliationDate(record.snapshot.asOf),
                                        value: formatter.string(
                                            from: record.snapshot.balance
                                        )
                                    )
                                    Text(
                                        "\(status.displayName) · 来源账本版本 \(record.sourceLedgerRevision) → 结果账本版本 \(record.resultLedgerRevision)"
                                    )
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    if status == .partial
                                        || status == .reconciled {
                                        Button("安全撤销此对账") {
                                            Task {
                                                _ = await store
                                                    .undoReconciliation(
                                                        recordID:
                                                            record.id
                                                    )
                                            }
                                        }
                                        .buttonStyle(.link)
                                    }
                                }
                            }
                        }
                        let securitiesRecords = presentation
                            .securitiesReconciliationRecordsByAccountID[
                                account.id,
                                default: []
                            ]
                        ForEach(securitiesRecords) { record in
                            let status = snapshot
                                .reconciliationWorkflowHistory
                                .status(for: record.id)
                                ?? record.status
                            VStack(alignment: .leading, spacing: 3) {
                                LabeledContent(
                                    "证券持仓 · \(status.displayName)",
                                    value:
                                        "\(record.decisions.count) 行"
                                )
                                Text(
                                    "未解决 \(record.unresolvedRowCount) · "
                                        + "错误 \(record.invalidRowCount) · "
                                        + "账本版本 \(record.sourceLedgerRevision) → \(record.resultLedgerRevision)"
                                )
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                if status == .partial {
                                    Text("仍有未解决项目；完成处理后创建更正对账。")
                                        .font(.caption)
                                        .foregroundStyle(.orange)
                                }
                                if status == .partial
                                    || status == .reconciled {
                                    Button("安全撤销此对账") {
                                        Task {
                                            _ = await store
                                                .undoReconciliation(
                                                    recordID:
                                                        record.id
                                                )
                                        }
                                    }
                                    .buttonStyle(.link)
                                }
                            }
                        }
                    }
                }
                .formStyle(.grouped)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                Divider()
                HStack(spacing: 8) {
                    Button("编辑") {
                        accountDraft = AccountEditorDraft(account: account)
                    }
                    .keyboardShortcut(.return, modifiers: [.command])
                    Spacer(minLength: 0)
                    let assetCount = activeAssetCount(for: account.id)
                    if assetCount > 0 {
                        Button("归档", role: .destructive) {}
                            .disabled(true)
                            .help(
                                AccountWorkspacePresentation.activeAssetArchiveBlockReason(
                                    count: assetCount
                                )
                            )
                    } else {
                        accountLifecycleButton(account)
                    }
                }
                .padding(10)
                .controlSize(.small)
            }
        } else {
            ContentUnavailableView(
                "选择一个账户",
                systemImage: "sidebar.right",
                description: Text("账户属性、派生价值和管理操作会显示在这里。")
            )
        }
    }

    private func reviewCadenceBinding(
        for account: Account
    ) -> Binding<ReviewCadence> {
        Binding(
            get: { snapshot.reviewCadence(for: account) },
            set: { cadence in
                Task {
                    await store.setReviewCadence(
                        cadence,
                        subjectKind: .account,
                        subjectID: account.id
                    )
                }
            }
        )
    }

    @ViewBuilder private func cashTargetFacts(for account: Account) -> some View {
        if let position = presentation.cashPositionsByAccountID[account.id] {
            switch position.assessment {
            case .notConfigured:
                EmptyView()
            case .insufficientData:
                Label("现金目标资料不足，不作判断", systemImage: "questionmark.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            case .withinTarget:
                Label("现金未超过用户目标", systemImage: "checkmark.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            case .aboveTarget(let amount):
                LabeledContent(
                    "超出用户目标的现金",
                    value: formatter.string(from: amount)
                )
            }
        }
    }

    @ViewBuilder private func accountLifecycleButton(_ account: Account) -> some View {
        if !snapshot.referencedAccountIDs.contains(account.id) {
            Button("永久删除账户…", role: .destructive) {
                lifecycleConfirmation = .deleteAccount(account)
            }
            .disabled(isPerformingLifecycleAction)
        } else {
            Button("归档账户…", role: .destructive) {
                lifecycleConfirmation = .archiveAccount(account)
            }
            .disabled(
                isPerformingLifecycleAction || activeAssetCount(for: account.id) > 0
            )
        }
    }

    @ViewBuilder private func institutionLifecycleButton(
        _ institution: Institution
    ) -> some View {
        if !snapshot.referencedInstitutionIDs.contains(institution.id) {
            Button("永久删除…", role: .destructive) {
                lifecycleConfirmation = .deleteInstitution(institution)
            }
            .disabled(isPerformingLifecycleAction)
        } else {
            Button("归档…", role: .destructive) {
                lifecycleConfirmation = .archiveInstitution(institution)
            }
            .disabled(isPerformingLifecycleAction)
        }
    }

    private func activeAssetCount(for accountID: UUID) -> Int {
        snapshot.portfolio.activeAssets.count { $0.accountID == accountID }
    }

    private var activeAccounts: [Account] {
        snapshot.accounts.filter { !$0.isArchived }
    }

    private var activeInstitutions: [Institution] {
        snapshot.institutions.filter { !$0.isArchived }
    }

    private func activeAccountCount(for institutionID: UUID) -> Int {
        snapshot.accounts.count {
            !$0.isArchived && $0.institutionID == institutionID
        }
    }

    private func perform(_ confirmation: AccountLifecycleConfirmation) {
        lifecycleConfirmation = nil
        lifecycleError = nil
        isPerformingLifecycleAction = true
        Task {
            let saved: Bool
            switch confirmation {
            case .archiveAccount(let account):
                saved = await store.archiveAccount(id: account.id)
            case .deleteAccount(let account):
                saved = await store.deleteAccount(id: account.id)
            case .archiveInstitution(let institution):
                saved = await store.archiveInstitution(id: institution.id)
            case .deleteInstitution(let institution):
                saved = await store.deleteInstitution(id: institution.id)
            }
            if saved {
                switch confirmation {
                case .archiveAccount(let account), .deleteAccount(let account):
                    if selection == account.id { selection = nil }
                case .archiveInstitution, .deleteInstitution:
                    break
                }
            } else {
                lifecycleError = store.lastError?.userFacingDescription
                    ?? "操作未完成，现有账本没有变化。"
            }
            isPerformingLifecycleAction = false
        }
    }

    private func institutionName(for account: Account) -> String {
        guard let institutionID = account.institutionID else { return "未关联机构" }
        return snapshot.institutions.first { $0.id == institutionID }?.name ?? "未知机构"
    }

    private func reconciliationDate(_ date: FinancialDate) -> String {
        String(format: "%04d-%02d-%02d", date.year, date.month, date.day)
    }

    @ViewBuilder private func accountTotalLabel(_ account: Account) -> some View {
        if let total = presentation.totalsByAccountID[account.id] {
            HStack(spacing: 5) {
                Text(formatter.string(from: total.value)).monospacedDigit()
                if !total.isComplete {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .help("总额为部分结果，存在缺失估值或汇率。")
                }
            }
        } else {
            Text("不可用").foregroundStyle(.secondary)
        }
    }
}

private struct AccountSummaryStrip: View {
    let summary: AccountWorkspaceSummary
    let formatter: MoneyFormatter

    var body: some View {
        HStack(spacing: 18) {
            VStack(alignment: .leading, spacing: 3) {
                Text(valueTitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(valueLabel)
                    .font(.title3.weight(.semibold))
                    .monospacedDigit()
                if let coverage = summary.coverage, !coverage.isComplete {
                    Text(
                        "缺估值 \(coverage.missingValuationAssetIDs.count) · 缺汇率 \(coverage.missingExchangeRateAssetIDs.count)"
                    )
                    .font(.caption2)
                    .foregroundStyle(.orange)
                } else {
                    Text("按报告币种汇总活跃资产")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(minWidth: 178, alignment: .leading)

            Divider().frame(height: 38)

            AccountSummaryMetric(
                title: "活跃账户",
                value: summary.activeAccountCount,
                systemImage: "rectangle.stack"
            )
            AccountSummaryMetric(
                title: "活跃机构",
                value: summary.activeInstitutionCount,
                systemImage: "building.2"
            )
            AccountSummaryMetric(
                title: "空账户",
                value: summary.emptyAccountCount,
                systemImage: "rectangle.dashed",
                highlights: summary.emptyAccountCount > 0
            )
            AccountSummaryMetric(
                title: "未归属资产",
                value: summary.unassignedAssetCount,
                systemImage: "tray",
                highlights: summary.unassignedAssetCount > 0
            )
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.quaternary.opacity(0.18))
    }

    private var valueTitle: String {
        guard let coverage = summary.coverage else { return "资产价值" }
        return coverage.isComplete ? "资产价值" : "已覆盖资产价值"
    }

    private var valueLabel: String {
        summary.coverage.map { formatter.string(from: $0.coveredValue) } ?? "不可用"
    }
}

private struct AccountSummaryMetric: View {
    let title: String
    let value: Int
    let systemImage: String
    var highlights = false

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: systemImage)
                .foregroundStyle(highlights ? Color.orange : Color.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text("\(value)")
                    .font(.headline)
                    .monospacedDigit()
                Text(title)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(minWidth: 78, alignment: .leading)
    }
}

private struct AccountArchivedHistoryView: View {
    @Environment(\.dismiss) private var dismiss
    let accounts: [Account]
    let institutions: [Institution]
    let allInstitutions: [Institution]

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("账户归档历史")
                        .font(.title3.weight(.semibold))
                    Text("只读保留，继续用于既有资产与转账历史引用。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("完成") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding()
            Divider()
            List {
                if !accounts.isEmpty {
                    Section("账户 · \(accounts.count)") {
                        ForEach(accounts) { account in
                            Label {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(account.name)
                                    Text(institutionName(for: account))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            } icon: {
                                Image(systemName: "archivebox")
                            }
                        }
                    }
                }
                if !institutions.isEmpty {
                    Section("机构 · \(institutions.count)") {
                        ForEach(institutions) { institution in
                            Label(
                                institution.name,
                                systemImage: "building.2.crop.circle"
                            )
                        }
                    }
                }
            }
        }
        .frame(width: 540, height: 420)
    }

    private func institutionName(for account: Account) -> String {
        guard let id = account.institutionID else { return "未关联机构" }
        return allInstitutions.first { $0.id == id }?.name ?? "未知机构"
    }
}

private struct AccountEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var draft: AccountEditorDraft
    let institutions: [Institution]
    let onSave: (Account) async -> String?
    @State private var errorText: String?
    @State private var isSaving = false

    var body: some View {
        VStack(spacing: 0) {
            Form {
                TextField("账户名称", text: $draft.name)
                Picker("机构", selection: $draft.institutionID) {
                    Text("未关联机构").tag(Optional<UUID>.none)
                    ForEach(institutions) { institution in
                        Text(institution.name).tag(Optional(institution.id))
                    }
                }
                Picker("账户类型", selection: $draft.type) {
                    ForEach(AccountType.allCases, id: \.self) {
                        Text($0.displayName).tag($0)
                    }
                }
                Picker("账户主币种", selection: $draft.baseCurrency) {
                    ForEach(Currency.allCases, id: \.self) { Text($0.isoCode).tag($0) }
                }
                Picker("用途", selection: $draft.purpose) {
                    ForEach(AccountPurpose.allCases, id: \.self) {
                        Text($0.displayName).tag($0)
                    }
                }
                Picker("可用性", selection: $draft.accessibility) {
                    ForEach(AccountAccessibility.allCases, id: \.self) {
                        Text($0.displayName).tag($0)
                    }
                }
                TextField("目标现金上限（可选）", text: $draft.targetCashCeiling)
                Text("账户不保存独立余额；总额始终来自下属资产的最新估值。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let errorText { Text(errorText).foregroundStyle(.red) }
            }
            .formStyle(.grouped)
            Divider()
            HStack {
                Spacer()
                if isSaving { ProgressView().controlSize(.small) }
                Button("取消", role: .cancel) { dismiss() }.disabled(isSaving)
                Button("保存") { save() }.keyboardShortcut(.defaultAction).disabled(isSaving)
            }
            .padding()
        }
        .frame(width: 520, height: 560)
        .interactiveDismissDisabled(isSaving)
    }

    private func save() {
        do {
            let account = try draft.build()
            isSaving = true
            Task {
                let error = await onSave(account)
                isSaving = false
                if let error { errorText = error } else { dismiss() }
            }
        } catch AccountEditorDraftError.invalidName {
            errorText = "请输入账户名称。"
        } catch AccountEditorDraftError.invalidTargetCashCeiling {
            errorText = "目标现金上限必须是非负数字。"
        } catch {
            errorText = "账户信息无效，请检查名称、币种和目标现金上限。"
        }
    }
}

private struct InstitutionEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var draft: InstitutionEditorDraft
    let onSave: (Institution) async -> String?
    @State private var errorText: String?
    @State private var isSaving = false

    var body: some View {
        VStack(spacing: 0) {
            Form {
                TextField("机构名称", text: $draft.name)
                Text("仅记录机构名称，不记录账户号码，也不会连接金融机构。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let errorText { Text(errorText).foregroundStyle(.red) }
            }
            .formStyle(.grouped)
            Divider()
            HStack {
                Spacer()
                Button("取消", role: .cancel) { dismiss() }.disabled(isSaving)
                Button("保存") {
                    do {
                        let institution = try draft.build()
                        isSaving = true
                        Task {
                            let error = await onSave(institution)
                            isSaving = false
                            if let error { errorText = error } else { dismiss() }
                        }
                    } catch {
                        errorText = "请输入机构名称。"
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(isSaving)
            }
            .padding()
        }
        .frame(width: 440, height: 260)
        .interactiveDismissDisabled(isSaving)
    }
}
