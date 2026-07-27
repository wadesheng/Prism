import Foundation
import SwiftUI

enum LiabilityEditorDraftError: Error, Equatable, Sendable {
    case invalidName
    case invalidBalance
    case invalidAnnualInterestRate
    case invalidMonthlyPayment
}

struct LiabilityEditorDraft: Identifiable, Sendable {
    var id = UUID()
    var name = ""
    var kind: LiabilityKind = .creditCard
    var currency: Currency = .cny
    var balance = ""
    var annualInterestRatePercent = ""
    var monthlyPayment = ""
    var hasDueDate = false
    var dueDate = Date()
    var isArchived = false
    let isExisting: Bool

    init() {
        isExisting = false
    }

    init(liability: Liability) {
        id = liability.id
        name = liability.name
        kind = liability.kind
        currency = liability.balance.currency
        balance = Self.string(liability.balance.amount)
        annualInterestRatePercent = Self.string(liability.annualInterestRate * 100)
        monthlyPayment = liability.monthlyPayment.map { Self.string($0.amount) } ?? ""
        hasDueDate = liability.dueDate != nil
        dueDate = liability.dueDate ?? Date()
        isArchived = liability.isArchived
        isExisting = true
    }

    func build() throws -> Liability {
        let normalizedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedName.isEmpty else {
            throw LiabilityEditorDraftError.invalidName
        }
        guard let balanceAmount = decimal(balance), balanceAmount >= 0 else {
            throw LiabilityEditorDraftError.invalidBalance
        }
        guard let ratePercent = decimal(annualInterestRatePercent),
              ratePercent >= 0,
              ratePercent <= 100 else {
            throw LiabilityEditorDraftError.invalidAnnualInterestRate
        }

        let normalizedPayment = monthlyPayment.trimmingCharacters(in: .whitespacesAndNewlines)
        let payment: Money?
        if normalizedPayment.isEmpty {
            payment = nil
        } else {
            guard let amount = decimal(normalizedPayment), amount >= 0 else {
                throw LiabilityEditorDraftError.invalidMonthlyPayment
            }
            payment = try Money(amount, currency: currency)
        }

        return try Liability(
            id: id,
            name: normalizedName,
            kind: kind,
            balance: Money(balanceAmount, currency: currency),
            annualInterestRate: ratePercent / 100,
            monthlyPayment: payment,
            dueDate: hasDueDate ? dueDate : nil,
            isArchived: isArchived
        )
    }

    private func decimal(_ text: String) -> Decimal? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.range(
            of: #"^[+]?(?:\d+(?:\.\d*)?|\.\d+)$"#,
            options: .regularExpression
        ) != nil else { return nil }
        return Decimal(string: value, locale: Locale(identifier: "en_US_POSIX"))
    }

    private static func string(_ value: Decimal) -> String {
        NSDecimalNumber(decimal: value).stringValue
    }
}

struct LiabilityEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var draft: LiabilityEditorDraft
    let title: String
    let onSave: (Liability) async -> String?
    @State private var errorText: String?
    @State private var isSaving = false

    var body: some View {
        VStack(spacing: 0) {
            Form {
                TextField("名称", text: $draft.name)
                Picker("类型", selection: $draft.kind) {
                    ForEach(LiabilityKind.allCases, id: \.self) {
                        Text($0.displayName).tag($0)
                    }
                }
                Picker("币种", selection: $draft.currency) {
                    ForEach(Currency.allCases, id: \.self) {
                        Text($0.isoCode).tag($0)
                    }
                }
                .disabled(draft.isExisting)
                TextField("当前余额", text: $draft.balance)
                    .accessibilityLabel("当前负债余额")
                if draft.isExisting {
                    Text("修改余额会按今天追加一条不可变余额记录；如需指定日期和来源，请使用“手工余额对账”。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                TextField("年利率（%）", text: $draft.annualInterestRatePercent)
                    .accessibilityLabel("年利率百分比")
                TextField("每月还款（可选）", text: $draft.monthlyPayment)
                Toggle("设置到期日", isOn: $draft.hasDueDate)
                if draft.hasDueDate {
                    DatePicker("到期日", selection: $draft.dueDate, displayedComponents: .date)
                }
                if let errorText {
                    Label(errorText, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                }
            }
            .formStyle(.grouped)

            Divider()
            HStack {
                Spacer()
                if isSaving {
                    ProgressView().controlSize(.small).accessibilityLabel("正在保存")
                }
                Button("取消", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(isSaving)
                Button("保存") { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(isSaving)
            }
            .padding()
        }
        .frame(width: 520, height: 500)
        .navigationTitle(title)
        .interactiveDismissDisabled(isSaving)
    }

    private func save() {
        do {
            let liability = try draft.build()
            errorText = nil
            isSaving = true
            Task { @MainActor in
                let saveError = await onSave(liability)
                isSaving = false
                if let saveError {
                    errorText = saveError
                } else {
                    dismiss()
                }
            }
        } catch let error as LiabilityEditorDraftError {
            errorText = switch error {
            case .invalidName: "请输入负债名称。"
            case .invalidBalance: "当前余额必须是非负数字。"
            case .invalidAnnualInterestRate: "年利率必须是 0 到 100 之间的数字。"
            case .invalidMonthlyPayment: "每月还款必须是非负数字，或留空。"
            }
        } catch {
            errorText = "输入无法创建有效负债。"
        }
    }
}
