import SwiftUI

enum TransferEditorDraftError: Error, Equatable {
    case missingSourceAccount
    case missingDestinationAccount
    case invalidDate
    case invalidSentAmount
    case invalidReceivedAmount
}

struct TransferEditorDraft: Identifiable {
    let id = UUID()
    var date = Date()
    var sourceAccountID: UUID?
    var destinationAccountID: UUID?
    var sentAmount = ""
    var receivedAmount = ""
    var sentCurrency: Currency
    var receivedCurrency: Currency

    init(accounts: [Account]) {
        sourceAccountID = accounts.first?.id
        destinationAccountID = accounts.dropFirst().first?.id
        sentCurrency = accounts.first?.baseCurrency ?? .cny
        receivedCurrency = accounts.dropFirst().first?.baseCurrency ?? .cny
    }

    func build(accounts: [Account]) throws -> Transfer {
        guard let source = accounts.first(where: { $0.id == sourceAccountID }) else {
            throw TransferEditorDraftError.missingSourceAccount
        }
        guard let destination = accounts.first(where: {
            $0.id == destinationAccountID
        }) else {
            throw TransferEditorDraftError.missingDestinationAccount
        }
        guard let financialDate = transferFinancialDate(from: date) else {
            throw TransferEditorDraftError.invalidDate
        }
        guard let sent = transferDecimal(sentAmount) else {
            throw TransferEditorDraftError.invalidSentAmount
        }
        guard let received = transferDecimal(receivedAmount) else {
            throw TransferEditorDraftError.invalidReceivedAmount
        }
        return try Transfer(
            date: financialDate,
            sourceAccountID: source.id,
            destinationAccountID: destination.id,
            sentAmount: Money(sent, currency: sentCurrency),
            receivedAmount: Money(received, currency: receivedCurrency)
        )
    }
}

struct TransferEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @State var draft: TransferEditorDraft
    let accounts: [Account]
    let onSave: (Transfer) async -> String?
    @State private var errorText: String?
    @State private var isSaving = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("记录现金转账").font(.title2.weight(.semibold))
                Spacer()
                Button("取消") { dismiss() }
                Button("保存") { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(isSaving)
            }
            .padding(20)
            Divider()
            Form {
                DatePicker(
                    "发生日期",
                    selection: $draft.date,
                    in: ...Date(),
                    displayedComponents: .date
                )
                .environment(\.timeZone, transferBeijingTimeZone)
                Picker("来源账户", selection: $draft.sourceAccountID) {
                    ForEach(accounts) { account in
                        Text("\(account.name) · \(account.baseCurrency.isoCode)")
                            .tag(Optional(account.id))
                    }
                }
                TextField("转出金额", text: $draft.sentAmount)
                Picker("转出币种", selection: $draft.sentCurrency) {
                    ForEach(Currency.allCases, id: \.self) { currency in
                        Text(currency.isoCode).tag(currency)
                    }
                }
                Picker("目标账户", selection: $draft.destinationAccountID) {
                    ForEach(accounts) { account in
                        Text("\(account.name) · \(account.baseCurrency.isoCode)")
                            .tag(Optional(account.id))
                    }
                }
                TextField("转入金额", text: $draft.receivedAmount)
                Picker("转入币种", selection: $draft.receivedCurrency) {
                    ForEach(Currency.allCases, id: \.self) { currency in
                        Text(currency.isoCode).tag(currency)
                    }
                }
                Text("跨币种时分别填写实际转出与转入金额；Prism 不使用参考汇率推算。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("保存只记录账户间资金流向，不修改资产估值，也不计作收入、支出或收益。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let errorText {
                    Label(errorText, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                }
            }
            .formStyle(.grouped)
        }
        .frame(width: 520, height: 530)
    }

    private func save() {
        errorText = nil
        let transfer: Transfer
        do {
            transfer = try draft.build(accounts: accounts)
        } catch {
            errorText = transferEditorMessage(error)
            return
        }
        isSaving = true
        Task {
            if let message = await onSave(transfer) {
                errorText = message
                isSaving = false
            } else {
                dismiss()
            }
        }
    }
}

struct TransferHistoryView: View {
    let store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var sourceAccountID: UUID?
    @State private var destinationAccountID: UUID?
    @State private var filtersByDate = false
    @State private var selectedDate = Date()
    @State private var selectedTransferID: UUID?
    @State private var transferToVoid: Transfer?
    @State private var errorText: String?
    private let formatter = MoneyFormatter()

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("转账历史").font(.title2.weight(.semibold))
                    Text("已保存记录不可编辑或删除；更正时作废原记录并新建正确记录。")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("完成") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(20)
            Divider()
            if let snapshot = store.snapshot {
                filterBar(snapshot)
                Divider()
                Table(rows(snapshot), selection: $selectedTransferID) {
                    TableColumn("日期") { Text(transferDateText($0.date)) }
                    TableColumn("来源") { Text(accountName($0.sourceAccountID, in: snapshot)) }
                    TableColumn("转出") { Text(formatter.string(from: $0.sentAmount)) }
                    TableColumn("目标") { Text(accountName($0.destinationAccountID, in: snapshot)) }
                    TableColumn("转入") { Text(formatter.string(from: $0.receivedAmount)) }
                    TableColumn("状态") { transfer in
                        Text(transfer.isVoided ? "已作废" : "有效")
                            .foregroundStyle(transfer.isVoided ? .secondary : .primary)
                    }
                }
                HStack {
                    Text("有效转账只用于账户间流向，不参与外部现金流或收益归因。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("作废所选…", role: .destructive) {
                        transferToVoid = selectedTransfer(in: snapshot)
                    }
                    .disabled(selectedTransfer(in: snapshot)?.isVoided != false)
                }
                .padding(16)
                if let errorText {
                    Label(errorText, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 12)
                }
            } else {
                ContentUnavailableView("账本不可用", systemImage: "arrow.left.arrow.right")
            }
        }
        .frame(minWidth: 900, idealWidth: 980, minHeight: 560, idealHeight: 640)
        .confirmationDialog(
            "作废这条转账？",
            isPresented: Binding(
                get: { transferToVoid != nil },
                set: { if !$0 { transferToVoid = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("作废转账", role: .destructive) { voidSelectedTransfer() }
            Button("取消", role: .cancel) { transferToVoid = nil }
        } message: {
            Text("原记录会保留在历史中且不再参与账户间流向。此操作不能撤销。")
        }
    }

    private func filterBar(_ snapshot: LedgerSnapshot) -> some View {
        HStack(spacing: 12) {
            Picker("来源", selection: $sourceAccountID) {
                Text("全部来源").tag(UUID?.none)
                ForEach(snapshot.accounts) { account in
                    Text(account.name).tag(Optional(account.id))
                }
            }
            Picker("目标", selection: $destinationAccountID) {
                Text("全部目标").tag(UUID?.none)
                ForEach(snapshot.accounts) { account in
                    Text(account.name).tag(Optional(account.id))
                }
            }
            Toggle("按日期", isOn: $filtersByDate)
                .toggleStyle(.checkbox)
            DatePicker("", selection: $selectedDate, displayedComponents: .date)
                .labelsHidden()
                .disabled(!filtersByDate)
                .environment(\.timeZone, transferBeijingTimeZone)
            Spacer()
            Button("清除筛选") {
                sourceAccountID = nil
                destinationAccountID = nil
                filtersByDate = false
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func rows(_ snapshot: LedgerSnapshot) -> [Transfer] {
        snapshot.transferHistory(matching: TransferHistoryFilter(
            date: filtersByDate ? transferFinancialDate(from: selectedDate) : nil,
            sourceAccountID: sourceAccountID,
            destinationAccountID: destinationAccountID
        ))
    }

    private func selectedTransfer(in snapshot: LedgerSnapshot) -> Transfer? {
        guard let selectedTransferID else { return nil }
        return snapshot.transfers.first { $0.id == selectedTransferID }
    }

    private func voidSelectedTransfer() {
        guard let id = transferToVoid?.id else { return }
        transferToVoid = nil
        errorText = nil
        Task {
            if !(await store.voidTransfer(id: id)) {
                errorText = store.lastError?.userFacingDescription
                    ?? "作废未完成，现有记录没有变化。"
            }
        }
    }

    private func accountName(_ id: UUID, in snapshot: LedgerSnapshot) -> String {
        snapshot.accounts.first { $0.id == id }?.name ?? "账户不可用"
    }
}

private func transferDecimal(_ text: String) -> Decimal? {
    let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard text.range(
        of: #"^(?:\d+(?:\.\d*)?|\.\d+)$"#,
        options: .regularExpression
    ) != nil else { return nil }
    return Decimal(string: text, locale: Locale(identifier: "en_US_POSIX"))
}

private func transferFinancialDate(from date: Date) -> FinancialDate? {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = transferBeijingTimeZone
    guard let components = BusinessDateValidator.supportedComponents(
        for: date,
        calendar: calendar
    ) else { return nil }
    return try? FinancialDate(
        year: components.year,
        month: components.month,
        day: components.day
    )
}

private var transferBeijingTimeZone: TimeZone {
    TimeZone(identifier: "Asia/Shanghai")
        ?? TimeZone(secondsFromGMT: 8 * 60 * 60)
        ?? .gmt
}

private func transferDateText(_ date: FinancialDate) -> String {
    String(format: "%04d-%02d-%02d", date.year, date.month, date.day)
}

private func transferEditorMessage(_ error: Error) -> String {
    switch error {
    case TransferEditorDraftError.missingSourceAccount:
        "请选择来源账户。"
    case TransferEditorDraftError.missingDestinationAccount:
        "请选择目标账户。"
    case TransferEditorDraftError.invalidDate:
        "请选择有效的发生日期。"
    case TransferEditorDraftError.invalidSentAmount:
        "请输入大于零的实际转出金额。"
    case TransferEditorDraftError.invalidReceivedAmount:
        "请输入大于零的实际转入金额。"
    case TransferError.sameAccount:
        "来源账户与目标账户必须不同。"
    case TransferError.nonPositiveSentAmount:
        "实际转出金额必须大于零。"
    case TransferError.nonPositiveReceivedAmount:
        "实际转入金额必须大于零。"
    case TransferError.sameCurrencyAmountsDiffer:
        "同币种转账的转出与转入金额必须相等。"
    default:
        "转账信息无法安全保存，请检查输入。"
    }
}
