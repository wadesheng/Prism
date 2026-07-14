import Foundation
import SwiftUI

public enum AccountEditorDraftError: Error, Equatable, Sendable {
    case invalidName
    case invalidTargetCashCeiling
}

enum AccountWorkspacePresentation {
    static func unassignedAssetSummary(count: Int) -> String {
        "未归属资产 \(count) 项"
    }

    static func partialTotalSummary(_ total: AccountTotal) -> String {
        "部分结果：缺估值 \(total.missingValuationAssetIDs.count) 项，缺汇率 \(total.missingExchangeRateAssetIDs.count) 项。"
    }

    static func activeAssetArchiveBlockReason(count: Int) -> String {
        "该账户仍有 \(count) 项活跃资产，请先将这些资产移出或归档。"
    }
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
    @State private var selectedAccountID: UUID?
    @State private var accountDraft: AccountEditorDraft?
    @State private var institutionDraft: InstitutionEditorDraft?
    @State private var lifecycleConfirmation: AccountLifecycleConfirmation?
    @State private var lifecycleError: String?
    @State private var isPerformingLifecycleAction = false
    @State private var showsArchivedHistory = false
    @State private var showsAccountInsights = false
    @State private var transferDraft: TransferEditorDraft?
    @State private var showsTransferHistory = false
    private let formatter = MoneyFormatter()

    private var accounts: [Account] {
        snapshot.accounts.filter { account in
            WorkspaceSearch.matches(query: query, account: account, in: snapshot)
        }
    }

    private var matchingInstitutions: [Institution] {
        guard !normalizedLedgerName(query).isEmpty else { return [] }
        return snapshot.institutions.filter {
            WorkspaceSearch.matches(query: query, institution: $0)
        }
    }

    private var unassignedAssets: [Asset] {
        snapshot.portfolio.activeAssets.filter { $0.accountID == nil }
    }

    private var archivedAccounts: [Account] {
        snapshot.accounts.filter(\.isArchived)
    }

    private var archivedInstitutions: [Institution] {
        snapshot.institutions.filter(\.isArchived)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("账户容器").font(.headline)
                    Text("余额由下属资产估值汇总，不单独手工录入。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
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
                } label: {
                    Label("转账", systemImage: "arrow.left.arrow.right")
                }
                Menu {
                    Button("添加机构…", systemImage: "building.2") {
                        institutionDraft = InstitutionEditorDraft()
                    }
                    if !snapshot.institutions.filter({ !$0.isArchived }).isEmpty {
                        Menu("管理机构") {
                            ForEach(snapshot.institutions.filter { !$0.isArchived }) { institution in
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
                } label: {
                    Label("机构", systemImage: "building.2")
                }
                Button {
                    accountDraft = AccountEditorDraft()
                } label: {
                    Label("添加账户", systemImage: "plus")
                }
            }
            .padding()
            Divider()
            if accounts.isEmpty && matchingInstitutions.isEmpty {
                ContentUnavailableView(
                    query.isEmpty ? "还没有账户" : "没有匹配的账户",
                    systemImage: "rectangle.stack",
                    description: Text(
                        query.isEmpty
                            ? "创建银行、证券或现金账户，再把资产归属到对应账户。"
                            : "尝试其他账户名、类型、用途或机构。"
                    )
                )
            } else if !accounts.isEmpty {
                HSplitView {
                    Table(accounts, selection: $selectedAccountID) {
                        TableColumn("账户", value: \.name)
                        TableColumn("机构") { Text(institutionName(for: $0)) }
                        TableColumn("类型") { Text($0.type.displayName) }
                        TableColumn("基准币种") { Text($0.baseCurrency.isoCode) }
                        TableColumn("账户总额") { account in
                            accountTotalLabel(account)
                        }
                    }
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
                        .frame(minWidth: 240, idealWidth: 300, maxWidth: 360)
                }
            }
            institutionSearchResults
            archivedHistory
            if !unassignedAssets.isEmpty {
                Divider()
                Label(
                    AccountWorkspacePresentation.unassignedAssetSummary(
                        count: unassignedAssets.count
                    ),
                    systemImage: "tray"
                )
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.horizontal)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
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
    }

    @ViewBuilder private var accountInspector: some View {
        if let selectedAccountID,
           let account = accounts.first(where: { $0.id == selectedAccountID }) {
            Form {
                LabeledContent("账户", value: account.name)
                LabeledContent("机构", value: institutionName(for: account))
                LabeledContent("类型", value: account.type.displayName)
                LabeledContent("用途", value: account.purpose.displayName)
                LabeledContent("可用性", value: account.accessibility.displayName)
                LabeledContent("基准币种", value: account.baseCurrency.isoCode)
                if let ceiling = account.targetCashCeiling {
                    LabeledContent("目标现金上限", value: formatter.string(from: ceiling))
                }
                if let total = try? snapshot.accountTotal(for: account.id) {
                    LabeledContent("账户总额", value: formatter.string(from: total.value))
                    if !total.isComplete {
                        Text(AccountWorkspacePresentation.partialTotalSummary(total))
                        .font(.caption)
                        .foregroundStyle(.orange)
                    }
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
                Section("账户管理") {
                    Button("编辑账户") {
                        accountDraft = AccountEditorDraft(account: account)
                    }
                    let activeAssetCount = activeAssetCount(for: account.id)
                    if activeAssetCount > 0 {
                        Label(
                            AccountWorkspacePresentation.activeAssetArchiveBlockReason(
                                count: activeAssetCount
                            ),
                            systemImage: "exclamationmark.triangle.fill"
                        )
                        .font(.caption)
                        .foregroundStyle(.orange)
                        Button("归档账户…", role: .destructive) {}
                            .disabled(true)
                    } else {
                        accountLifecycleButton(account)
                    }
                }
            }
            .formStyle(.grouped)
        } else {
            ContentUnavailableView(
                "选择一个账户",
                systemImage: "sidebar.right",
                description: Text("账户属性、总额和下属资产会显示在这里。")
            )
        }
    }

    @ViewBuilder private var archivedHistory: some View {
        if !archivedAccounts.isEmpty || !archivedInstitutions.isEmpty {
            Divider()
            DisclosureGroup(isExpanded: $showsArchivedHistory) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(archivedAccounts) { account in
                            Label {
                                Text("\(account.name) · \(institutionName(for: account))")
                            } icon: {
                                Image(systemName: "archivebox")
                            }
                        }
                        ForEach(archivedInstitutions) { institution in
                            Label(institution.name, systemImage: "building.2.crop.circle")
                        }
                    }
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 8)
                }
                .frame(maxHeight: 120)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("已归档历史（账户 \(archivedAccounts.count) · 机构 \(archivedInstitutions.count)）")
                    Text("只读保留，继续用于既有历史引用。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
        }
    }

    @ViewBuilder private var institutionSearchResults: some View {
        if !matchingInstitutions.isEmpty {
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                Text("匹配机构")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                ForEach(matchingInstitutions) { institution in
                    Label {
                        HStack {
                            Text(institution.name)
                            Spacer()
                            Text("\(activeAccountCount(for: institution.id)) 个活跃账户")
                                .foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "building.2")
                    }
                }
            }
            .font(.callout)
            .padding(.horizontal)
            .padding(.vertical, 8)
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
                    if selectedAccountID == account.id { selectedAccountID = nil }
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

    @ViewBuilder private func accountTotalLabel(_ account: Account) -> some View {
        if let total = try? snapshot.accountTotal(for: account.id) {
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
                Picker("基准币种", selection: $draft.baseCurrency) {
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
