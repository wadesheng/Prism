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
    private let formatter = MoneyFormatter()

    private var accounts: [Account] {
        snapshot.accounts.filter { account in
            !account.isArchived && (
                query.isEmpty
                    || account.name.localizedCaseInsensitiveContains(query)
                    || account.type.displayName.localizedCaseInsensitiveContains(query)
                    || institutionName(for: account).localizedCaseInsensitiveContains(query)
            )
        }
    }

    private var unassignedAssets: [Asset] {
        snapshot.portfolio.activeAssets.filter { $0.accountID == nil }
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
                Menu {
                    Button("添加机构…", systemImage: "building.2") {
                        institutionDraft = InstitutionEditorDraft()
                    }
                    if !snapshot.institutions.filter({ !$0.isArchived }).isEmpty {
                        Menu("编辑机构") {
                            ForEach(snapshot.institutions.filter { !$0.isArchived }) { institution in
                                Button(institution.name) {
                                    institutionDraft = InstitutionEditorDraft(
                                        institution: institution
                                    )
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
            if accounts.isEmpty {
                ContentUnavailableView(
                    query.isEmpty ? "还没有账户" : "没有匹配的账户",
                    systemImage: "rectangle.stack",
                    description: Text(
                        query.isEmpty
                            ? "创建银行、证券或现金账户，再把资产归属到对应账户。"
                            : "尝试其他账户名、类型或机构。"
                    )
                )
            } else {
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
                        }
                    }
                    accountInspector
                        .frame(minWidth: 240, idealWidth: 300, maxWidth: 360)
                }
            }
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
        .sheet(item: $institutionDraft) { draft in
            InstitutionEditor(draft: draft) { institution in
                let exists = snapshot.institutions.contains { $0.id == institution.id }
                let saved = exists
                    ? await store.updateInstitution(institution)
                    : await store.addInstitution(institution)
                return saved ? nil : store.lastError?.userFacingDescription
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
                Button("编辑账户") {
                    accountDraft = AccountEditorDraft(account: account)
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
