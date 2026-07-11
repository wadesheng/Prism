import SwiftUI

struct StressScenarioEditor: View {
    @Environment(\.dismiss) private var dismiss

    let snapshot: LedgerSnapshot
    let referenceDate: Date
    let onRun: (StressTestInput) -> Void

    @State private var durationMonths = 12
    @State private var marketDecline = 20.0
    @State private var incomeReduction = 15.0
    @State private var expenseIncrease = 10.0
    @State private var foreignCurrencyChange = 0.0
    @State private var realEstateDecline = 15.0
    @State private var applyInterestRateShock = false
    @State private var interestRateBasisPoints = 100
    @State private var immediateExpense = "0"
    @State private var errorText: String?
    @State private var isRunning = false
    @State private var buildTask: Task<Void, Never>?

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    Stepper(
                        "持续时间：\(durationMonths) 个月",
                        value: $durationMonths,
                        in: 1...120
                    )
                } header: {
                    Text("情景期限")
                } footer: {
                    Text("压力测试不会修改账本，也不会生成交易指令。")
                }

                Section("市场与现金流冲击") {
                    percentageSlider(
                        "市场类资产下跌",
                        value: $marketDecline,
                        range: 0...80
                    )
                    percentageSlider(
                        "月收入减少",
                        value: $incomeReduction,
                        range: 0...100
                    )
                    percentageSlider(
                        "必要支出增加",
                        value: $expenseIncrease,
                        range: 0...100
                    )
                    LabeledContent("一次性额外支出") {
                        HStack(spacing: 8) {
                            Text(snapshot.reportingCurrency.isoCode)
                                .foregroundStyle(.secondary)
                            TextField("0", text: $immediateExpense)
                                .multilineTextAlignment(.trailing)
                                .frame(width: 140)
                        }
                    }
                }

                Section("外汇、房产与利率") {
                    percentageSlider(
                        "外币相对报告币种变化",
                        value: $foreignCurrencyChange,
                        range: -50...50
                    )
                    percentageSlider(
                        "房产价值下跌",
                        value: $realEstateDecline,
                        range: 0...80
                    )
                    Toggle("模拟浮动利率债务", isOn: $applyInterestRateShock)
                    if applyInterestRateShock {
                        Stepper(
                            "年利率变化：\(interestRateBasisPoints) 个基点",
                            value: $interestRateBasisPoints,
                            in: -5_000...5_000,
                            step: 25
                        )
                        Text("仅对已录入月供和到期日的债务建模；缺少条款会显式标记数据缺口。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Section("覆盖范围") {
                    LabeledContent("资产", value: "\(snapshot.portfolio.activeAssets.count) 项")
                    LabeledContent(
                        "负债",
                        value: "\(snapshot.portfolio.activeLiabilities.count) 项"
                    )
                    LabeledContent(
                        "财务目标",
                        value: "\(snapshot.analysisInputState.goals.filter { !$0.isArchived }.count) 项"
                    )
                }

                if let errorText {
                    Label(errorText, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                }
            }
            .formStyle(.grouped)

            Divider()
            HStack {
                Text("计算在本地确定性引擎中完成。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                if isRunning { ProgressView().controlSize(.small) }
                Button("取消") { dismiss() }
                Button("运行压力测试") { run() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(isRunning)
            }
            .padding(14)
        }
        .frame(width: 600, height: 610)
        .onDisappear { buildTask?.cancel() }
    }

    private func percentageSlider(
        _ title: String,
        value: Binding<Double>,
        range: ClosedRange<Double>
    ) -> some View {
        LabeledContent(title) {
            HStack(spacing: 12) {
                Slider(value: value, in: range, step: 1)
                    .frame(width: 230)
                Text(value.wrappedValue, format: .number.precision(.fractionLength(0)))
                    .monospacedDigit()
                    .frame(width: 32, alignment: .trailing)
                Text("%")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func run() {
        isRunning = true
        errorText = nil
        let ledger = snapshot
        let date = referenceDate
        let duration = durationMonths
        let marketRate = Decimal(marketDecline / 100)
        let incomeRate = Decimal(incomeReduction / 100)
        let expenseRate = Decimal(expenseIncrease / 100)
        let fxRate = Decimal(foreignCurrencyChange / 100)
        let propertyRate = Decimal(realEstateDecline / 100)
        let rateBasisPoints = applyInterestRateShock ? interestRateBasisPoints : nil
        let expenseText = immediateExpense
        buildTask = Task { @MainActor in
            let result = await Task.detached(priority: .userInitiated) {
                do {
                    return StressInputBuildResult.success(
                        try StressInputFactory().make(
                            snapshot: ledger,
                            referenceDate: date,
                            durationMonths: duration,
                            marketDeclineRate: marketRate,
                            incomeReductionRate: incomeRate,
                            expenseIncreaseRate: expenseRate,
                            foreignCurrencyChangeRate: fxRate,
                            realEstateDeclineRate: propertyRate,
                            interestRateBasisPoints: rateBasisPoints,
                            immediateExpenseText: expenseText
                        )
                    )
                } catch {
                    return StressInputBuildResult.failure
                }
            }.value
            guard !Task.isCancelled else { return }
            isRunning = false
            switch result {
            case let .success(input): onRun(input)
            case .failure:
                errorText = "无法构建情景。请检查金额，并补齐外币汇率或当前估值。"
            }
        }
    }
}

struct StressInputFactory {
    func make(
        snapshot: LedgerSnapshot,
        referenceDate: Date,
        durationMonths: Int,
        marketDeclineRate: Decimal,
        incomeReductionRate: Decimal,
        expenseIncreaseRate: Decimal,
        foreignCurrencyChangeRate: Decimal,
        realEstateDeclineRate: Decimal,
        interestRateBasisPoints: Int?,
        immediateExpenseText: String
    ) throws -> StressTestInput {
        let latestValuations = snapshot.portfolio.valuations.reduce(
            into: [UUID: Valuation]()
        ) { latest, valuation in
            guard valuation.asOf <= referenceDate else { return }
            if let existing = latest[valuation.assetID], existing.asOf >= valuation.asOf {
                return
            }
            latest[valuation.assetID] = valuation
        }
        let assets = try snapshot.portfolio.activeAssets.map { asset in
            let valuation = latestValuations[asset.id]
            return try StressAssetExposure(
                assetID: asset.id,
                category: asset.category,
                market: asset.market,
                currency: asset.currency,
                liquidity: asset.liquidity,
                currentValue: valuation?.value,
                valuationAsOf: valuation?.asOf
            )
        }
        let liabilities = try snapshot.portfolio.activeLiabilities.map { liability in
            try StressLiabilityExposure(
                liabilityID: liability.id,
                kind: liability.kind,
                balance: liability.balance,
                currentAnnualInterestRate: liability.annualInterestRate,
                contractualMonthlyPayment: liability.monthlyPayment,
                rateBehavior: try rateBehavior(
                    liability: liability,
                    referenceDate: referenceDate,
                    appliesShock: interestRateBasisPoints != nil
                )
            )
        }
        let goals = snapshot.analysisInputState.goals
            .filter { !$0.isArchived }
            .map { goal in
                StressGoalInput(
                    goal: goal,
                    plan: snapshot.analysisInputState.goalFundingPlans.first {
                        $0.goalID == goal.id
                    }
                )
            }
        let scenario = try StressScenario(
            durationMonths: durationMonths,
            marketShock: try MarketShock(
                declineRate: marketDeclineRate,
                scope: MarketShockScope(
                    categories: [.stock, .fund, .wealthManagement, .bond],
                    markets: nil,
                    industries: nil
                )
            ),
            fxShocks: try foreignCurrencies(snapshot: snapshot, goals: goals).map {
                try FXShock(
                    currency: $0,
                    reportingValueChangeRate: foreignCurrencyChangeRate
                )
            },
            incomeShock: try IncomeShock(
                stableIncomeReductionRate: incomeReductionRate,
                variableIncomeReductionRate: incomeReductionRate
            ),
            expenseShock: try ExpenseShock(
                necessaryFixedIncreaseRate: expenseIncreaseRate,
                discretionaryFixedIncreaseRate: .zero,
                necessaryVariableIncreaseRate: expenseIncreaseRate,
                discretionaryVariableIncreaseRate: .zero
            ),
            interestRateShock: try interestRateBasisPoints.map {
                try InterestRateShock(annualRateDeltaBasisPoints: $0)
            },
            realEstateShock: try RealEstateShock(declineRate: realEstateDeclineRate),
            immediateExpenses: try immediateExpenses(
                text: immediateExpenseText,
                currency: snapshot.reportingCurrency
            )
        )
        return try StressTestInput(
            reportingCurrency: snapshot.reportingCurrency,
            referenceDate: referenceDate,
            assets: assets,
            liabilities: liabilities,
            cashFlow: snapshot.analysisInputState.cashFlowProfile,
            goals: goals,
            fxRates: try fxEvidence(snapshot: snapshot, goals: goals),
            scenario: scenario
        )
    }

    private func immediateExpenses(text: String, currency: Currency) throws -> [Money] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.range(
            of: #"^(?:\d+(?:\.\d*)?|\.\d+)$"#,
            options: .regularExpression
        ) != nil else {
            throw StressInputFactoryError.invalidAmount
        }
        guard let amount = Decimal(
            string: trimmed,
            locale: Locale(identifier: "en_US_POSIX")
        ), amount >= .zero else {
            throw StressInputFactoryError.invalidAmount
        }
        return amount == .zero ? [] : [try Money(amount, currency: currency)]
    }

    private func fxEvidence(
        snapshot: LedgerSnapshot,
        goals: [StressGoalInput]
    ) throws -> [StressFXRateEvidence] {
        return try foreignCurrencies(snapshot: snapshot, goals: goals).map { currency in
            switch try snapshot.exchangeRateBook.rateSelection(
                from: currency,
                to: snapshot.reportingCurrency
            ) {
            case .identity:
                throw StressInputFactoryError.invalidRate
            case let .direct(rate):
                return try StressFXRateEvidence(
                    sourceCurrency: currency,
                    reportingCurrency: snapshot.reportingCurrency,
                    reportingCurrencyPerSourceUnit: rate.rate,
                    asOf: rate.asOf,
                    source: rate.source
                )
            case let .inverse(rate):
                return try StressFXRateEvidence(
                    sourceCurrency: currency,
                    reportingCurrency: snapshot.reportingCurrency,
                    reportingCurrencyPerSourceUnit: try reciprocal(rate.rate),
                    asOf: rate.asOf,
                    source: rate.source
                )
            }
        }
    }

    private func foreignCurrencies(
        snapshot: LedgerSnapshot,
        goals: [StressGoalInput]
    ) -> [Currency] {
        var currencies = Set(snapshot.portfolio.activeAssets.map(\.currency))
        currencies.formUnion(snapshot.portfolio.activeLiabilities.map(\.balance.currency))
        currencies.formUnion(goals.map(\.goal.targetAmount.currency))
        currencies.remove(snapshot.reportingCurrency)
        return currencies.sorted { $0.rawValue < $1.rawValue }
    }

    private func rateBehavior(
        liability: Liability,
        referenceDate: Date,
        appliesShock: Bool
    ) throws -> StressDebtRateBehavior? {
        guard appliesShock else { return .fixed }
        guard liability.monthlyPayment != nil, let dueDate = liability.dueDate else {
            return nil
        }
        let calendar = BusinessDateValidator.utcGregorianCalendar()
        guard let reference = BusinessDateValidator.supportedComponents(
            for: referenceDate,
            calendar: calendar
        ),
        let maturity = BusinessDateValidator.supportedComponents(
            for: dueDate,
            calendar: calendar
        ) else { return nil }
        let wholeMonthDelta = (maturity.year - reference.year) * 12
            + maturity.month - reference.month
        let remainingPayments = wholeMonthDelta
            + (maturity.day > reference.day ? 1 : 0)
        guard (1...1_200).contains(remainingPayments) else { return nil }
        return .floatingFullyAmortizing(remainingPayments: remainingPayments)
    }

    private func reciprocal(_ value: Decimal) throws -> Decimal {
        var one = Decimal(1)
        var value = value
        var result = Decimal()
        let error = NSDecimalDivide(&result, &one, &value, .bankers)
        guard (error == .noError || error == .lossOfPrecision), !result.isNaN,
              result > .zero else {
            throw StressInputFactoryError.invalidRate
        }
        return result
    }
}

private enum StressInputFactoryError: Error {
    case invalidAmount
    case invalidRate
}

private enum StressInputBuildResult: Sendable {
    case success(StressTestInput)
    case failure
}
