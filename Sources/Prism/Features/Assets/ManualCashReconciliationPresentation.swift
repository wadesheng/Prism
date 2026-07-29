import Foundation
import SwiftUI

public enum ManualCashReconciliationDraftError: Error, Equatable, Sendable {
    case invalidBalance
    case invalidDate
}

struct ManualCashReconciliationView: View {
    @Environment(\.dismiss) private var dismiss

    let store: AppStore
    let snapshot: LedgerSnapshot
    let account: Account
    let financialReviewRoute:
        FinancialReviewEvidenceRoute?

    @State private var draft: ManualCashReconciliationDraft
    @State private var preview: ManualCashReconciliationPreview?
    @State private var errorMessage: String?
    @State private var isConfirming = false
    private let formatter = MoneyFormatter()

    init(
        store: AppStore,
        snapshot: LedgerSnapshot,
        account: Account,
        financialReviewRoute:
            FinancialReviewEvidenceRoute? = nil
    ) {
        self.store = store
        self.snapshot = snapshot
        self.account = account
        self.financialReviewRoute =
            financialReviewRoute
        _draft = State(initialValue: ManualCashReconciliationDraft(
            asOf:
                financialReviewRoute?
                    .cutoffDate()
                    ?? Date(),
            currency: account.baseCurrency
        ))
    }

    private var matchingCashAsset: Asset? {
        let matches = snapshot.portfolio.activeAssets.filter {
            $0.accountID == account.id
                && $0.category == .cash
                && $0.currency == draft.currency
        }
        return matches.count == 1 ? matches[0] : nil
    }

    private var requiresNewCashAsset: Bool {
        !snapshot.portfolio.activeAssets.contains {
            $0.accountID == account.id
                && $0.category == .cash
                && $0.currency == draft.currency
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("目标") {
                    LabeledContent("账户", value: account.name)
                    LabeledContent("账户总额", value: "由下属 Asset 最新 Valuation 派生")
                }
                Section("对账快照") {
                    if let route =
                        financialReviewRoute {
                        Text(
                            "本次对账用于截至 \(route.cutoffLabel) 的财务复核；保存的快照日期不得晚于该截止日。"
                        )
                        .font(.caption)
                        .foregroundStyle(
                            .secondary
                        )
                        DatePicker(
                            "截至 \(route.cutoffLabel) 的对账日",
                            selection:
                                $draft.asOf,
                            in:
                                ...(
                                    route
                                        .cutoffDate()
                                        ?? draft.asOf
                                ),
                            displayedComponents:
                                .date
                        )
                        .environment(
                            \.timeZone,
                            route.timeZone
                        )
                    } else {
                        DatePicker(
                            "对账日",
                            selection:
                                $draft.asOf,
                            in: ...Date(),
                            displayedComponents:
                                .date
                        )
                    }
                    Picker("币种", selection: $draft.currency) {
                        ForEach(Currency.allCases, id: \.self) {
                            Text($0.isoCode).tag($0)
                        }
                    }
                    TextField("现金余额", text: $draft.balanceText)
                    if requiresNewCashAsset {
                        TextField("新增现金 Asset 名称", text: $draft.newCashAssetName)
                        Text("当前账户没有该币种的现金 Asset；只有确认后才会创建候选 Asset。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else if let matchingCashAsset {
                        LabeledContent("匹配 Asset", value: matchingCashAsset.name)
                    }
                    Button("生成差异预览") {
                        buildPreview()
                    }
                    .disabled(isConfirming)
                }
                if let preview {
                    Section("差异预览") {
                        LabeledContent(
                            "原余额",
                            value: preview.change.previousBalance.map(formatter.string)
                                ?? "尚无余额事实"
                        )
                        LabeledContent(
                            "快照余额",
                            value: formatter.string(from: preview.snapshot.balance)
                        )
                        LabeledContent(
                            "差额",
                            value: formatter.string(from: preview.change.balanceDifference)
                        )
                        LabeledContent(
                            "旧证据日期",
                            value: preview.change.previousEvidenceDate.map {
                                $0.formatted(date: .numeric, time: .omitted)
                            } ?? "无"
                        )
                        LabeledContent(
                            "新对账日",
                            value: String(
                                format: "%04d-%02d-%02d",
                                preview.snapshot.asOf.year,
                                preview.snapshot.asOf.month,
                                preview.snapshot.asOf.day
                            )
                        )
                        Text("预览不会修改账本、账户总额、分析或报告。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                if let errorMessage {
                    Section {
                        Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("手工现金对账")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .disabled(isConfirming)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isConfirming ? "保存中…" : "确认并写入") {
                        confirm()
                    }
                    .disabled(preview == nil || isConfirming)
                }
            }
        }
        .frame(minWidth: 520, minHeight: 560)
        .interactiveDismissDisabled(isConfirming)
        .onChange(of: draft) { _, _ in
            preview = nil
            errorMessage = nil
        }
    }

    private func buildPreview() {
        do {
            preview = try store.previewManualCashReconciliation(
                draft.build(
                    accountID: account.id,
                    timeZone:
                        financialReviewRoute?
                            .timeZone
                            ?? .current
                )
            )
            errorMessage = nil
        } catch ManualCashReconciliationDraftError.invalidBalance {
            preview = nil
            errorMessage = "请输入非负的普通十进制现金余额。"
        } catch ManualCashReconciliationDraftError.invalidDate {
            preview = nil
            errorMessage = "对账日超出 Prism 支持的日期范围。"
        } catch let error as AppStoreError {
            preview = nil
            errorMessage = error.userFacingDescription
        } catch {
            preview = nil
            errorMessage = "无法安全生成差异预览，请检查输入。"
        }
    }

    private func confirm() {
        guard let preview else { return }
        isConfirming = true
        errorMessage = nil
        Task {
            if await store.confirmManualCashReconciliation(preview) {
                dismiss()
            } else {
                errorMessage = store.lastError?.userFacingDescription
                    ?? "对账没有写入，现有账本未改变。"
                self.preview = nil
                isConfirming = false
            }
        }
    }
}

public struct ManualCashReconciliationDraft: Equatable, Sendable {
    public var asOf: Date
    public var currency: Currency
    public var balanceText: String
    public var newCashAssetName: String

    public init(
        asOf: Date,
        currency: Currency,
        balanceText: String = "",
        newCashAssetName: String = ""
    ) {
        self.asOf = asOf
        self.currency = currency
        self.balanceText = balanceText
        self.newCashAssetName = newCashAssetName
    }

    public func build(
        accountID: UUID,
        timeZone: TimeZone = .current
    ) throws -> ManualCashReconciliationInput {
        let text = balanceText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.range(
            of: #"^(?:\d+(?:\.\d*)?|\.\d+)$"#,
            options: .regularExpression
        ) != nil,
        let amount = Decimal(
            string: text,
            locale: Locale(identifier: "en_US_POSIX")
        ),
        !amount.isNaN,
        amount >= 0 else {
            throw ManualCashReconciliationDraftError.invalidBalance
        }
        guard let date =
                FinancialDate.businessDate(
                    from: asOf,
                    timeZone: timeZone
                ) else {
            throw ManualCashReconciliationDraftError.invalidDate
        }
        let name = normalizedLedgerName(newCashAssetName)
        return try ManualCashReconciliationInput(
            accountID: accountID,
            asOf: date,
            balance: Money(amount, currency: currency),
            newCashAssetName: name.isEmpty ? nil : name
        )
    }
}
