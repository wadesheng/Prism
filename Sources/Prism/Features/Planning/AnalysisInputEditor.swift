import SwiftUI

enum AnalysisInputEditorSection:
    String,
    CaseIterable,
    Identifiable,
    Hashable,
    Sendable
{
    case cashFlow
    case goals
    case transactions
    case allocation

    var id: String { rawValue }

    var title: String {
        switch self {
        case .cashFlow: "现金流"
        case .goals: "财务目标"
        case .transactions: "交易记录"
        case .allocation: "配置区间"
        }
    }

    var systemImage: String {
        switch self {
        case .cashFlow: "arrow.left.arrow.right.circle"
        case .goals: "target"
        case .transactions: "list.bullet.rectangle"
        case .allocation: "chart.pie"
        }
    }
}

struct AnalysisInputEditor: View {
    @Environment(\.dismiss) private var dismiss
    let store: AppStore
    let initialAssetID: UUID?
    @State private var selection: AnalysisInputEditorSection

    init(
        store: AppStore,
        initialSection: AnalysisInputEditorSection,
        initialAssetID: UUID? = nil
    ) {
        self.store = store
        self.initialAssetID = initialAssetID
        _selection = State(initialValue: initialSection)
    }

    var body: some View {
        VStack(spacing: 0) {
            NavigationSplitView {
                List(AnalysisInputEditorSection.allCases, selection: $selection) { section in
                    Label(section.title, systemImage: section.systemImage)
                        .tag(section)
                }
                .listStyle(.sidebar)
                .navigationTitle("分析输入")
                .navigationSplitViewColumnWidth(min: 150, ideal: 175, max: 210)
            } detail: {
                detail
            }
            Divider()
            HStack {
                Text("所有输入仅保存在本地加密账本中。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("完成") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(12)
        }
        .frame(minWidth: 860, idealWidth: 940, minHeight: 620, idealHeight: 680)
    }

    @ViewBuilder private var detail: some View {
        switch selection {
        case .cashFlow:
            CashFlowInputForm(
                store: store,
                profile: store.snapshot?.analysisInputState.cashFlowProfile
            )
        case .goals:
            GoalInputManager(store: store, snapshot: store.snapshot)
        case .transactions:
            TransactionInputManager(
                store: store,
                snapshot: store.snapshot,
                initialAssetID: initialAssetID
            )
        case .allocation:
            AllocationInputForm(
                store: store,
                policy: store.snapshot?.analysisInputState.allocationPolicy
            )
        }
    }
}

private struct CashFlowDraft {
    var stableIncome = ""
    var variableIncome = ""
    var necessaryFixed = ""
    var discretionaryFixed = ""
    var necessaryVariable = ""
    var discretionaryVariable = ""
    var debtPayments = ""

    init(profile: CashFlowProfile?) {
        stableIncome = profile?.stableMonthlyIncome.amount.editingText ?? ""
        variableIncome = profile?.variableMonthlyIncome.amount.editingText ?? ""
        necessaryFixed = profile?.necessaryFixedMonthlyExpenses.amount.editingText ?? ""
        discretionaryFixed = profile?.discretionaryFixedMonthlyExpenses.amount.editingText ?? ""
        necessaryVariable = profile?.necessaryVariableMonthlyExpenses.amount.editingText ?? ""
        discretionaryVariable = profile?.discretionaryVariableMonthlyExpenses.amount.editingText ?? ""
        debtPayments = profile?.monthlyDebtPayments.amount.editingText ?? ""
    }

    func build(currency: Currency, asOf: Date) throws -> CashFlowProfile {
        try CashFlowProfile(
            currency: currency,
            stableMonthlyIncome: inputMoney(stableIncome, currency: currency),
            variableMonthlyIncome: inputMoney(variableIncome, currency: currency),
            necessaryFixedMonthlyExpenses: inputMoney(necessaryFixed, currency: currency),
            discretionaryFixedMonthlyExpenses: inputMoney(
                discretionaryFixed,
                currency: currency
            ),
            necessaryVariableMonthlyExpenses: inputMoney(
                necessaryVariable,
                currency: currency
            ),
            discretionaryVariableMonthlyExpenses: inputMoney(
                discretionaryVariable,
                currency: currency
            ),
            monthlyDebtPayments: inputMoney(debtPayments, currency: currency),
            asOf: asOf
        )
    }
}

private struct CashFlowInputForm: View {
    let store: AppStore
    @State private var draft: CashFlowDraft
    @State private var errorText: String?
    @State private var isSaving = false

    init(store: AppStore, profile: CashFlowProfile?) {
        self.store = store
        _draft = State(initialValue: CashFlowDraft(profile: profile))
    }

    var body: some View {
        Form {
            Section("月收入") {
                amountField("稳定收入", text: $draft.stableIncome)
                amountField("可变收入", text: $draft.variableIncome)
            }
            Section("固定支出") {
                amountField("必要固定支出", text: $draft.necessaryFixed)
                amountField("可选固定支出", text: $draft.discretionaryFixed)
            }
            Section("可变支出与偿债") {
                amountField("必要可变支出", text: $draft.necessaryVariable)
                amountField("可选可变支出", text: $draft.discretionaryVariable)
                amountField("月度偿债额", text: $draft.debtPayments)
            }
            if let errorText {
                Text(errorText).foregroundStyle(.red)
            }
            HStack {
                Spacer()
                if isSaving { ProgressView().controlSize(.small) }
                Button("保存现金流") { save() }
                    .buttonStyle(.borderedProminent)
                    .disabled(isSaving || store.snapshot == nil)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("现金流")
    }

    private func amountField(_ title: String, text: Binding<String>) -> some View {
        LabeledContent(title) {
            HStack {
                Text(store.snapshot?.reportingCurrency.isoCode ?? "CNY")
                    .foregroundStyle(.secondary)
                TextField("0", text: text)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 150)
            }
        }
    }

    private func save() {
        guard let snapshot = store.snapshot else { return }
        do {
            let profile = try draft.build(
                currency: snapshot.reportingCurrency,
                asOf: max(Date(), snapshot.updatedAt)
            )
            isSaving = true
            Task {
                let saved = await store.setCashFlowProfile(profile)
                isSaving = false
                errorText = saved ? nil : store.lastError?.userFacingDescription
            }
        } catch {
            errorText = "所有金额必须是非负数字；没有金额时请输入 0。"
        }
    }
}

private struct GoalDraft: Identifiable {
    var id = UUID()
    var name = ""
    var kind: GoalKind = .emergencyFund
    var currency: Currency = .cny
    var targetAmount = ""
    var preparedAmount = "0"
    var targetDate = Calendar.current.date(byAdding: .year, value: 1, to: Date()) ?? Date()
    var priority: GoalPriority = .medium
    var acceptableDelayDays = 30
    var monthlyContribution = ""
    var startsOn = Date()
    var isExisting = false
    var basedOnRiskProfileVersion: RiskProfileVersion?

    init(currency: Currency) { self.currency = currency }

    init(goal: FinancialGoal, plan: GoalFundingPlan?) {
        id = goal.id
        name = goal.name
        kind = goal.kind
        currency = goal.targetAmount.currency
        targetAmount = goal.targetAmount.amount.editingText
        preparedAmount = goal.preparedAmount.amount.editingText
        targetDate = goal.targetDate.localDate ?? Date()
        priority = goal.priority
        acceptableDelayDays = goal.acceptableDelayDays
        monthlyContribution = plan?.monthlyContribution.amount.editingText ?? ""
        startsOn = plan?.startsOn.localDate ?? Date()
        isExisting = true
        basedOnRiskProfileVersion = plan?.basedOnRiskProfileVersion
    }

    func build() throws -> (FinancialGoal, GoalFundingPlan?) {
        let goal = try FinancialGoal(
            id: id,
            name: name,
            kind: kind,
            targetAmount: inputMoney(targetAmount, currency: currency),
            preparedAmount: inputMoney(preparedAmount, currency: currency),
            targetDate: inputFinancialDate(targetDate),
            priority: priority,
            acceptableDelayDays: acceptableDelayDays
        )
        let contributionText = monthlyContribution.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        let plan = try contributionText.isEmpty ? nil : GoalFundingPlan(
            goalID: id,
            monthlyContribution: inputMoney(contributionText, currency: currency),
            startsOn: inputFinancialDate(startsOn),
            basedOnRiskProfileVersion: basedOnRiskProfileVersion
        )
        return (goal, plan)
    }
}

private struct GoalInputManager: View {
    let store: AppStore
    let snapshot: LedgerSnapshot?
    @State private var draft: GoalDraft?
    @State private var errorText: String?
    @State private var isSaving = false
    @State private var showArchiveConfirmation = false
    @State private var pendingArchiveID: UUID?

    private var goals: [FinancialGoal] {
        snapshot?.analysisInputState.goals.filter { !$0.isArchived } ?? []
    }

    var body: some View {
        HSplitView {
            VStack(spacing: 0) {
                HStack {
                    Text("目标").font(.headline)
                    Spacer()
                    Button {
                        draft = GoalDraft(currency: snapshot?.reportingCurrency ?? .cny)
                    } label: {
                        Image(systemName: "plus")
                    }
                    .help("添加财务目标")
                }
                .padding(12)
                Divider()
                if goals.isEmpty {
                    ContentUnavailableView("还没有目标", systemImage: "target")
                } else {
                    List(goals, id: \.id) { goal in
                        Button {
                            let plan = snapshot?.analysisInputState.goalFundingPlans.first {
                                $0.goalID == goal.id
                            }
                            draft = GoalDraft(goal: goal, plan: plan)
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(goal.name)
                                Text(goal.targetDate.displayText)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(minWidth: 220, idealWidth: 250)

            if let draft {
                goalForm(draft)
            } else {
                ContentUnavailableView(
                    "选择或添加目标",
                    systemImage: "sidebar.right",
                    description: Text("设置目标金额、日期和月度投入计划。")
                )
            }
        }
        .navigationTitle("财务目标")
        .confirmationDialog(
            "归档“\(draft?.name ?? "此目标")”？",
            isPresented: $showArchiveConfirmation,
            titleVisibility: .visible
        ) {
            Button("归档目标", role: .destructive) {
                if let pendingArchiveID { archive(pendingArchiveID) }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("归档后将不再出现在活跃目标中，但历史记录会保留在本地账本。")
        }
    }

    private func goalForm(_ value: GoalDraft) -> some View {
        let draft = Binding(
            get: { self.draft ?? value },
            set: { self.draft = $0 }
        )
        return Form {
            TextField("目标名称", text: draft.name)
            Picker("目标类型", selection: draft.kind) {
                ForEach(GoalKind.allCases, id: \.self) {
                    Text($0.displayName).tag($0)
                }
            }
            Picker("币种", selection: draft.currency) {
                ForEach(Currency.allCases, id: \.self) { Text($0.isoCode).tag($0) }
            }
            .disabled(value.isExisting)
            TextField("目标金额", text: draft.targetAmount)
            TextField("已准备金额", text: draft.preparedAmount)
            DatePicker("目标日期", selection: draft.targetDate, displayedComponents: .date)
            Picker("优先级", selection: draft.priority) {
                ForEach(GoalPriority.allCases, id: \.self) {
                    Text($0.displayName).tag($0)
                }
            }
            Stepper(
                "可接受延期：\(draft.wrappedValue.acceptableDelayDays) 天",
                value: draft.acceptableDelayDays,
                in: 0...3_650
            )
            Section("投入计划（可选）") {
                TextField("每月投入", text: draft.monthlyContribution)
                DatePicker("开始日期", selection: draft.startsOn, displayedComponents: .date)
            }
            if let errorText { Text(errorText).foregroundStyle(.red) }
            HStack {
                if value.isExisting {
                    Button("归档目标", role: .destructive) {
                        pendingArchiveID = value.id
                        showArchiveConfirmation = true
                    }
                }
                Spacer()
                if isSaving { ProgressView().controlSize(.small) }
                Button("保存目标") { save(draft.wrappedValue) }
                    .buttonStyle(.borderedProminent)
                    .disabled(isSaving)
            }
        }
        .formStyle(.grouped)
    }

    private func save(_ value: GoalDraft) {
        do {
            let built = try value.build()
            isSaving = true
            Task {
                let planSaved = await store.saveFinancialGoal(
                    built.0,
                    fundingPlan: built.1,
                    mode: value.isExisting ? .update : .add
                )
                isSaving = false
                errorText = planSaved ? nil : store.lastError?.userFacingDescription
                if planSaved { draft = nil }
            }
        } catch {
            errorText = "请检查名称、金额、目标日期、延期天数和投入计划。"
        }
    }

    private func archive(_ id: UUID) {
        isSaving = true
        Task {
            let saved = await store.archiveFinancialGoal(id: id)
            isSaving = false
            errorText = saved ? nil : store.lastError?.userFacingDescription
            if saved { draft = nil }
        }
    }

}

private enum TransactionDraftKind: String, CaseIterable {
    case buy = "买入"
    case sell = "卖出"
    case fee = "费用"
}

private struct TransactionDraft: Identifiable {
    var id = UUID()
    var assetID: UUID?
    var date = Date()
    var sameDayOrder = 0
    var kind: TransactionDraftKind = .buy
    var quantity = ""
    var grossAmount = ""
    var fee = "0"
    var isExisting = false

    init(defaultAssetID: UUID?) { assetID = defaultAssetID }

    init(transaction: PositionTransaction) {
        id = transaction.id
        assetID = transaction.assetID
        date = transaction.tradeDate.localDate ?? Date()
        sameDayOrder = Int(transaction.sameDayOrder)
        isExisting = true
        switch transaction.kind {
        case let .buy(value, amount, transactionFee):
            kind = .buy
            quantity = value.editingText
            grossAmount = amount.amount.editingText
            fee = transactionFee.amount.editingText
        case let .sell(value, amount, transactionFee):
            kind = .sell
            quantity = value.editingText
            grossAmount = amount.amount.editingText
            fee = transactionFee.amount.editingText
        case let .fee(amount):
            kind = .fee
            grossAmount = amount.amount.editingText
        }
    }

    func build(assets: [Asset]) throws -> PositionTransaction {
        guard let assetID, let asset = assets.first(where: { $0.id == assetID }),
              let order = UInt32(exactly: sameDayOrder) else {
            throw InputEditorError.invalidInput
        }
        let transactionKind: PositionTransactionKind
        switch kind {
        case .buy, .sell:
            guard let parsedQuantity = inputDecimal(quantity), parsedQuantity > 0 else {
                throw InputEditorError.invalidInput
            }
            let amount = try inputMoney(grossAmount, currency: asset.currency)
            let transactionFee = try inputMoney(fee, currency: asset.currency)
            transactionKind = kind == .buy
                ? .buy(quantity: parsedQuantity, grossAmount: amount, fee: transactionFee)
                : .sell(quantity: parsedQuantity, grossAmount: amount, fee: transactionFee)
        case .fee:
            transactionKind = .fee(
                amount: try inputMoney(grossAmount, currency: asset.currency)
            )
        }
        return try PositionTransaction(
            id: id,
            assetID: assetID,
            tradeDate: inputFinancialDate(date),
            sameDayOrder: order,
            kind: transactionKind
        )
    }
}

private struct TransactionInputManager: View {
    let store: AppStore
    let snapshot: LedgerSnapshot?
    let initialAssetID: UUID?
    @State private var draft: TransactionDraft?
    @State private var errorText: String?
    @State private var isSaving = false
    @State private var showVoidConfirmation = false
    @State private var pendingVoidID: UUID?
    @State private var pendingVoidSummary = ""

    private let moneyFormatter = MoneyFormatter()

    init(
        store: AppStore,
        snapshot: LedgerSnapshot?,
        initialAssetID: UUID? = nil
    ) {
        self.store = store
        self.snapshot = snapshot
        self.initialAssetID = initialAssetID
    }

    private var assets: [Asset] { snapshot?.portfolio.activeAssets ?? [] }
    private var transactions: [PositionTransaction] {
        snapshot?.analysisInputState.transactions ?? []
    }

    var body: some View {
        HSplitView {
            VStack(spacing: 0) {
                HStack {
                    Text("交易").font(.headline)
                    Spacer()
                    Button {
                        draft = TransactionDraft(defaultAssetID: assets.first?.id)
                    } label: { Image(systemName: "plus") }
                    .disabled(assets.isEmpty)
                }
                .padding(12)
                Divider()
                List(transactions, id: \.id) { transaction in
                    Button {
                        draft = TransactionDraft(transaction: transaction)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(assetName(transaction.assetID))
                                if snapshot?.analysisInputState.voidedTransactionIDs
                                    .contains(transaction.id) == true {
                                    Text("已作废")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(.red)
                                }
                            }
                            Text(transactionSummary(transaction))
                                .font(.caption)
                            Text(
                                "\(transaction.tradeDate.displayText) · 同日顺序 #\(transaction.sameDayOrder)"
                            )
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(minWidth: 220, idealWidth: 250)

            if let draft {
                transactionForm(draft)
            } else {
                ContentUnavailableView(
                    assets.isEmpty ? "请先添加资产" : "选择或添加交易",
                    systemImage: "list.bullet.rectangle"
                )
            }
        }
        .navigationTitle("交易记录")
        .onAppear {
            guard draft == nil,
                  let initialAssetID,
                  assets.contains(where: {
                      $0.id == initialAssetID
                  }) else {
                return
            }
            draft = TransactionDraft(
                defaultAssetID: initialAssetID
            )
        }
        .confirmationDialog(
            "作废“\(pendingVoidSummary)”？",
            isPresented: $showVoidConfirmation,
            titleVisibility: .visible
        ) {
            Button("作废记录", role: .destructive) {
                if let pendingVoidID { void(pendingVoidID) }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("记录会保留用于审计，但不再参与持仓和盈亏计算。")
        }
    }

    private func transactionForm(_ value: TransactionDraft) -> some View {
        let draft = Binding(
            get: { self.draft ?? value },
            set: { self.draft = $0 }
        )
        let isVoided = snapshot?.analysisInputState.voidedTransactionIDs
            .contains(value.id) == true
        return Form {
            if isVoided {
                Label("此记录已作废，仅供审计查看。", systemImage: "nosign")
                    .foregroundStyle(.red)
            }
            Picker("资产", selection: draft.assetID) {
                ForEach(assets, id: \.id) { asset in
                    Text(asset.name).tag(Optional(asset.id))
                }
            }
            .disabled(value.isExisting)
            Picker("类型", selection: draft.kind) {
                ForEach(TransactionDraftKind.allCases, id: \.self) {
                    Text($0.rawValue).tag($0)
                }
            }
            DatePicker("交易日期", selection: draft.date, displayedComponents: .date)
            Stepper(
                "同日顺序：\(draft.wrappedValue.sameDayOrder)",
                value: draft.sameDayOrder,
                in: 0...10_000
            )
            if draft.wrappedValue.kind != .fee {
                TextField("数量", text: draft.quantity)
                TextField("成交总额", text: draft.grossAmount)
                TextField("费用", text: draft.fee)
            } else {
                TextField("费用金额", text: draft.grossAmount)
            }
            Section("盈亏计算前提") {
                if let assetID = draft.wrappedValue.assetID {
                    let isComplete = snapshot?.analysisInputState
                        .completeTransactionHistoryAssetIDs.contains(assetID) == true
                    Label(
                        isComplete ? "已确认交易历史完整" : "交易历史尚未确认完整",
                        systemImage: isComplete
                            ? "checkmark.seal.fill"
                            : "exclamationmark.triangle"
                    )
                    .foregroundStyle(isComplete ? .green : .orange)
                    Text("只有从持有起点开始的买入、卖出和费用都已录入时，才应确认完整。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button(isComplete ? "撤销完整性声明" : "确认历史已完整录入") {
                        setCoverage(assetID: assetID, isComplete: !isComplete)
                    }
                    .disabled(isSaving)
                } else {
                    Text("请先选择资产。")
                        .foregroundStyle(.secondary)
                }
            }
            if let errorText { Text(errorText).foregroundStyle(.red) }
            HStack {
                if value.isExisting,
                   snapshot?.analysisInputState.voidedTransactionIDs.contains(value.id)
                    == false {
                    Button("作废记录", role: .destructive) {
                        pendingVoidID = value.id
                        pendingVoidSummary = draftSummary(value)
                        showVoidConfirmation = true
                    }
                }
                Spacer()
                if isSaving { ProgressView().controlSize(.small) }
                Button("保存交易") { save(draft.wrappedValue) }
                    .buttonStyle(.borderedProminent)
                    .disabled(isSaving || isVoided)
            }
        }
        .formStyle(.grouped)
    }

    private func save(_ value: TransactionDraft) {
        do {
            let transaction = try value.build(assets: assets)
            isSaving = true
            Task {
                let saved = value.isExisting
                    ? await store.updatePositionTransaction(transaction)
                    : await store.addPositionTransaction(transaction)
                isSaving = false
                errorText = saved ? nil : store.lastError?.userFacingDescription
                if saved { draft = nil }
            }
        } catch {
            errorText = "请检查资产、日期、同日顺序、数量和金额。"
        }
    }

    private func void(_ id: UUID) {
        isSaving = true
        Task {
            let saved = await store.voidPositionTransaction(id: id)
            isSaving = false
            errorText = saved ? nil : store.lastError?.userFacingDescription
            if saved { draft = nil }
        }
    }

    private func setCoverage(assetID: UUID, isComplete: Bool) {
        isSaving = true
        Task {
            let saved = await store.setPositionHistoryCoverage(
                isComplete ? .completeFromInception : .incomplete,
                for: assetID
            )
            isSaving = false
            errorText = saved ? nil : store.lastError?.userFacingDescription
        }
    }

    private func assetName(_ id: UUID) -> String {
        assets.first(where: { $0.id == id })?.name ?? "未知资产"
    }

    private func transactionSummary(_ transaction: PositionTransaction) -> String {
        switch transaction.kind {
        case let .buy(quantity, grossAmount, fee):
            "买入 \(quantity.editingText) · \(moneyFormatter.string(from: grossAmount)) · 费用 \(moneyFormatter.string(from: fee))"
        case let .sell(quantity, grossAmount, fee):
            "卖出 \(quantity.editingText) · \(moneyFormatter.string(from: grossAmount)) · 费用 \(moneyFormatter.string(from: fee))"
        case let .fee(amount):
            "费用 · \(moneyFormatter.string(from: amount))"
        }
    }

    private func draftSummary(_ draft: TransactionDraft) -> String {
        let asset = draft.assetID.map(assetName) ?? "未知资产"
        return "\(asset) · \(draft.kind.rawValue) · \(draft.date.formatted(date: .abbreviated, time: .omitted)) · #\(draft.sameDayOrder)"
    }
}

private struct AllocationRangeDraft: Identifiable {
    var id: AssetCategory { category }
    let category: AssetCategory
    var minimum: String
    var target: String
    var maximum: String

    init(category: AssetCategory, range: CategoryAllocationRange?) {
        self.category = category
        minimum = range?.minimumWeight.percentEditingText ?? "0"
        target = range?.targetWeight.percentEditingText ?? "0"
        maximum = range?.maximumWeight.percentEditingText ?? "0"
    }

    func build() throws -> CategoryAllocationRange {
        guard let minimumValue = inputPercent(minimum),
              let targetValue = inputPercent(target),
              let maximumValue = inputPercent(maximum) else {
            throw InputEditorError.invalidInput
        }
        return try CategoryAllocationRange(
            category: category,
            minimumWeight: minimumValue,
            targetWeight: targetValue,
            maximumWeight: maximumValue
        )
    }
}

private struct AllocationInputForm: View {
    let store: AppStore
    private let policyID: UUID
    @State private var ranges: [AllocationRangeDraft]
    @State private var errorText: String?
    @State private var isSaving = false
    @State private var showsRiskAssessment = false

    init(store: AppStore, policy: AllocationPolicy?) {
        self.store = store
        policyID = policy?.id ?? UUID()
        _ranges = State(initialValue: AssetCategory.allCases.map {
            AllocationRangeDraft(category: $0, range: policy?.range(for: $0))
        })
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(
                    alignment: .leading,
                    spacing: 2
                ) {
                    Text("类别配置区间")
                        .font(
                            .headline
                        )
                    Text(
                        "所有数值使用百分比；目标合计必须等于 100%。"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                Spacer()
                if let profile =
                        store.snapshot?
                            .analysisInputState
                            .riskProfileVersion {
                    Text(
                        "风险画像已设置 · \(profile.effectiveAt.formatted(date: .abbreviated, time: .omitted))"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    Button("更新风险画像…") {
                        showsRiskAssessment = true
                    }
                } else {
                    Button("先建立风险画像…") {
                        showsRiskAssessment = true
                    }
                }
                if isSaving { ProgressView().controlSize(.small) }
                Button("保存配置区间") { save() }
                    .buttonStyle(.borderedProminent)
                    .disabled(isSaving)
            }
            .padding()
            if let errorText {
                Text(errorText).foregroundStyle(.red).padding(.horizontal)
            }
            Table($ranges) {
                TableColumn("类别") { row in
                    Text(row.wrappedValue.category.displayName)
                }
                TableColumn("最低 %") { row in
                    TextField("0", text: row.minimum).multilineTextAlignment(.trailing)
                }
                TableColumn("目标 %") { row in
                    TextField("0", text: row.target).multilineTextAlignment(.trailing)
                }
                TableColumn("最高 %") { row in
                    TextField("0", text: row.maximum).multilineTextAlignment(.trailing)
                }
            }
        }
        .navigationTitle("类别配置区间")
        .sheet(
            isPresented: $showsRiskAssessment
        ) {
            RiskProfileAssessmentView {
                profile in
                let saved = await store
                    .setRiskProfileVersion(
                        profile
                    )
                return saved
                    ? nil
                    : store.lastError?
                        .userFacingDescription
            }
        }
    }

    private func save() {
        do {
            let policy = try AllocationPolicy(
                id: policyID,
                effectiveAt: max(Date(), store.snapshot?.updatedAt ?? Date()),
                ranges: try ranges.map { try $0.build() },
                basedOnRiskProfileVersion:
                    store.snapshot?
                        .analysisInputState
                        .riskProfileVersion
            )
            isSaving = true
            Task {
                let saved = await store.setAllocationPolicy(policy)
                isSaving = false
                errorText = saved ? nil : store.lastError?.userFacingDescription
            }
        } catch {
            errorText = "请确保每行满足最低 ≤ 目标 ≤ 最高，且目标合计为 100%。"
        }
    }
}

private enum InputEditorError: Error { case invalidInput }

private func inputDecimal(_ text: String) -> Decimal? {
    let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard value.range(
        of: #"^[+-]?(?:\d+(?:\.\d*)?|\.\d+)$"#,
        options: .regularExpression
    ) != nil else { return nil }
    return Decimal(string: value, locale: Locale(identifier: "en_US_POSIX"))
}

private func inputMoney(_ text: String, currency: Currency) throws -> Money {
    guard let value = inputDecimal(text), value >= .zero else {
        throw InputEditorError.invalidInput
    }
    return try Money(value, currency: currency)
}

private func inputPercent(_ text: String) -> Decimal? {
    guard let value = inputDecimal(text), value >= .zero, value <= 100 else {
        return nil
    }
    var numerator = value
    var denominator = Decimal(100)
    var result = Decimal()
    let error = NSDecimalDivide(&result, &numerator, &denominator, .bankers)
    guard error == .noError || error == .lossOfPrecision, !result.isNaN else {
        return nil
    }
    return result
}

private func inputFinancialDate(_ date: Date) throws -> FinancialDate {
    let components = Calendar.current.dateComponents([.year, .month, .day], from: date)
    guard let year = components.year, let month = components.month, let day = components.day else {
        throw InputEditorError.invalidInput
    }
    return try FinancialDate(year: year, month: month, day: day)
}

private extension Decimal {
    var editingText: String { NSDecimalNumber(decimal: self).stringValue }

    var percentEditingText: String {
        var value = self
        var hundred = Decimal(100)
        var result = Decimal()
        let error = NSDecimalMultiply(&result, &value, &hundred, .bankers)
        guard error == .noError || error == .lossOfPrecision, !result.isNaN else {
            return "0"
        }
        return result.editingText
    }
}

private extension FinancialDate {
    var displayText: String {
        String(format: "%04d-%02d-%02d", year, month, day)
    }

    var localDate: Date? {
        Calendar.current.date(from: DateComponents(year: year, month: month, day: day))
    }
}

private extension GoalPriority {
    var displayName: String {
        switch self {
        case .low: "低"
        case .medium: "中"
        case .high: "高"
        case .critical: "关键"
        }
    }
}
