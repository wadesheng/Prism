import SwiftUI

struct LiabilityReconciliationView: View {
    @Environment(\.dismiss) private var dismiss

    let store: AppStore
    let liability: Liability
    let financialReviewRoute:
        FinancialReviewEvidenceRoute?

    @State private var asOf: Date
    @State private var balanceText = ""
    @State private var sourceLabel = ""
    @State private var preview: LiabilityReconciliationPreview?
    @State private var errorMessage: String?
    @State private var isConfirming = false

    private let formatter = MoneyFormatter()

    init(
        store: AppStore,
        liability: Liability,
        financialReviewRoute:
            FinancialReviewEvidenceRoute? = nil
    ) {
        self.store = store
        self.liability = liability
        self.financialReviewRoute =
            financialReviewRoute
        _asOf = State(
            initialValue:
                financialReviewRoute?
                    .cutoffDate()
                    ?? Date()
        )
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("目标") {
                    LabeledContent("负债", value: liability.name)
                    LabeledContent(
                        "当前余额",
                        value: formatter.string(from: liability.balance)
                    )
                    Text("Prism 只向所选既有负债追加余额事实，不创建账户，也不猜测还款、利息或现金流。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Section("余额事实") {
                    if let route =
                        financialReviewRoute {
                        Text(
                            "本次余额事实用于截至 \(route.cutoffLabel) 的财务复核；必须记录该截止日或更早的真实余额。"
                        )
                        .font(.caption)
                        .foregroundStyle(
                            .secondary
                        )
                        DatePicker(
                            "截至 \(route.cutoffLabel) 的对账日",
                            selection: $asOf,
                            in:
                                ...(
                                    route
                                        .cutoffDate()
                                        ?? asOf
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
                            selection: $asOf,
                            in: ...Date(),
                            displayedComponents:
                                .date
                        )
                    }
                    LabeledContent("币种", value: liability.balance.currency.isoCode)
                    TextField("新余额", text: $balanceText)
                    TextField(
                        "非敏感来源标签（可选）",
                        text: $sourceLabel,
                        prompt: Text("例如 月度账单")
                    )
                    Button("生成差异预览") { buildPreview() }
                        .disabled(isConfirming)
                }
                if let preview {
                    Section("差异预览") {
                        LabeledContent(
                            "当前有效余额",
                            value: preview.previousObservation.map {
                                formatter.string(from: $0.balance)
                            } ?? "无"
                        )
                        LabeledContent(
                            "当前证据日",
                            value: preview.previousObservation.map {
                                Self.date($0.asOf)
                            } ?? "无"
                        )
                        LabeledContent(
                            "新余额",
                            value: formatter.string(
                                from: preview.observation.balance
                            )
                        )
                        LabeledContent(
                            "差额",
                            value: formatter.string(
                                from: preview.balanceDifference
                            )
                        )
                        Text("预览不会修改账本；确认只追加余额事实，不生成交易。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                if let errorMessage {
                    Section {
                        Label(
                            errorMessage,
                            systemImage: "exclamationmark.triangle.fill"
                        )
                        .foregroundStyle(.red)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("负债余额对账")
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
        .frame(minWidth: 540, minHeight: 540)
        .interactiveDismissDisabled(isConfirming)
        .onChange(of: asOf) { _, _ in resetPreview() }
        .onChange(of: balanceText) { _, _ in resetPreview() }
        .onChange(of: sourceLabel) { _, _ in resetPreview() }
    }

    private func buildPreview() {
        do {
            let amount = try parseBalance()
            preview = try store.previewLiabilityReconciliation(
                LiabilityReconciliationInput(
                    liabilityID: liability.id,
                    asOf: try Self.financialDate(
                        from: asOf,
                        timeZone:
                            financialReviewRoute?
                                .timeZone
                                ?? .current
                    ),
                    balance: Money(
                        amount,
                        currency: liability.balance.currency
                    ),
                    sourceLabel: sourceLabel
                )
            )
            errorMessage = nil
        } catch LiabilityReconciliationDraftError.invalidBalance {
            preview = nil
            errorMessage = "请输入非负的普通十进制余额。"
        } catch LiabilityReconciliationDraftError.invalidDate {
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

    static func financialDate(
        from instant: Date,
        timeZone: TimeZone
    ) throws -> FinancialDate {
        guard let date =
                FinancialDate.businessDate(
                    from: instant,
                    timeZone: timeZone
                ) else {
            throw LiabilityReconciliationDraftError
                .invalidDate
        }
        return date
    }

    private func confirm() {
        guard let preview else { return }
        isConfirming = true
        errorMessage = nil
        Task {
            if await store.confirmLiabilityReconciliation(preview) {
                dismiss()
            } else {
                errorMessage = store.lastError?.userFacingDescription
                    ?? "对账没有写入，现有账本未改变。"
                self.preview = nil
                isConfirming = false
            }
        }
    }

    private func parseBalance() throws -> Decimal {
        let value = balanceText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.range(
            of: #"^(?:\d+(?:\.\d*)?|\.\d+)$"#,
            options: .regularExpression
        ) != nil,
        let amount = Decimal(
            string: value,
            locale: Locale(identifier: "en_US_POSIX")
        ),
        !amount.isNaN,
        amount >= 0 else {
            throw LiabilityReconciliationDraftError.invalidBalance
        }
        return amount
    }

    private func resetPreview() {
        preview = nil
        errorMessage = nil
    }

    static func date(_ value: FinancialDate) -> String {
        String(
            format: "%04d-%02d-%02d",
            value.year,
            value.month,
            value.day
        )
    }
}

private enum LiabilityReconciliationDraftError: Error {
    case invalidBalance
    case invalidDate
}
