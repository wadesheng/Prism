import Foundation

extension PreviewData {
    static let completeAnalysisReferenceDate = Date(timeIntervalSince1970: 1_784_088_000)

    static func completeAnalysisSnapshot() throws -> LedgerSnapshot {
        let date = completeAnalysisReferenceDate
        let cashID = try id("71000000-0000-0000-0000-000000000001")
        let fundID = try id("71000000-0000-0000-0000-000000000002")
        let bondID = try id("71000000-0000-0000-0000-000000000003")
        let bankID = try id("71000000-0000-0000-0000-000000000011")
        let brokerID = try id("71000000-0000-0000-0000-000000000012")
        let dailyAccountID = try id("71000000-0000-0000-0000-000000000021")
        let investmentAccountID = try id("71000000-0000-0000-0000-000000000022")
        let reserveAccountID = try id("71000000-0000-0000-0000-000000000023")
        let goalID = try id("71000000-0000-0000-0000-000000000031")

        let bank = try Institution(id: bankID, name: "示例银行")
        let broker = try Institution(id: brokerID, name: "示例券商")
        let dailyAccount = try Account(
            id: dailyAccountID,
            name: "日常与应急账户",
            institutionID: bank.id,
            type: .bank,
            baseCurrency: .cny,
            purpose: .emergencyReserve,
            accessibility: .immediatelyAvailable,
            targetCashCeiling: money("150000")
        )
        let investmentAccount = try Account(
            id: investmentAccountID,
            name: "长期投资账户",
            institutionID: broker.id,
            type: .securities,
            baseCurrency: .cny,
            purpose: .investment,
            accessibility: .conditional,
            targetCashCeiling: money("30000")
        )
        let reserveAccount = try Account(
            id: reserveAccountID,
            name: "稳健储备账户",
            institutionID: bank.id,
            type: .bank,
            baseCurrency: .cny,
            purpose: .savingsGoal,
            accessibility: .conditional,
            targetCashCeiling: money("20000")
        )

        let cash = try Asset(
            id: cashID,
            name: "应急现金",
            category: .cash,
            market: .notApplicable,
            currency: .cny,
            liquidity: .high,
            quantity: 1,
            costBasis: money("120000"),
            accountID: dailyAccount.id
        )
        let fund = try Asset(
            id: fundID,
            name: "全球指数基金",
            category: .fund,
            market: .unitedStates,
            currency: .usd,
            liquidity: .medium,
            quantity: 120,
            costBasis: money("14424", currency: .usd),
            accountID: investmentAccount.id
        )
        let bond = try Asset(
            id: bondID,
            name: "中期债券组合",
            category: .bond,
            market: .mainlandChina,
            currency: .cny,
            liquidity: .medium,
            quantity: 2_000,
            costBasis: money("200000"),
            accountID: reserveAccount.id
        )

        let valuations = try [
            Valuation(
                id: id("71000000-0000-0000-0000-000000000041"),
                assetID: cash.id,
                value: money("120000"),
                asOf: date,
                source: "完整分析测试数据",
                method: .manual
            ),
            Valuation(
                id: id("71000000-0000-0000-0000-000000000042"),
                assetID: fund.id,
                value: money("24000", currency: .usd),
                asOf: date,
                source: "完整分析测试数据",
                method: .marketPrice
            ),
            Valuation(
                id: id("71000000-0000-0000-0000-000000000043"),
                assetID: bond.id,
                value: money("206000"),
                asOf: date,
                source: "完整分析测试数据",
                method: .marketPrice
            ),
        ]
        let mortgage = try Liability(
            id: id("71000000-0000-0000-0000-000000000051"),
            name: "住房贷款",
            kind: .mortgage,
            balance: money("280000"),
            annualInterestRate: decimal("0.032"),
            monthlyPayment: money("6000"),
            dueDate: Date(timeIntervalSince1970: 1_941_854_400)
        )
        let rate = try ExchangeRate(
            base: .usd,
            quote: .cny,
            rate: decimal("7.2"),
            asOf: date,
            source: "完整分析测试数据"
        )

        let tradeDate = try FinancialDate(year: 2026, month: 1, day: 15)
        let sellDate = try FinancialDate(year: 2026, month: 5, day: 15)
        let transactions = try [
            PositionTransaction(
                id: id("71000000-0000-0000-0000-000000000061"),
                assetID: cash.id,
                tradeDate: tradeDate,
                sameDayOrder: 0,
                kind: .buy(
                    quantity: 1,
                    grossAmount: money("120000"),
                    fee: Money.zero(currency: .cny)
                )
            ),
            PositionTransaction(
                id: id("71000000-0000-0000-0000-000000000062"),
                assetID: fund.id,
                tradeDate: tradeDate,
                sameDayOrder: 0,
                kind: .buy(
                    quantity: 150,
                    grossAmount: money("18000", currency: .usd),
                    fee: money("30", currency: .usd)
                )
            ),
            PositionTransaction(
                id: id("71000000-0000-0000-0000-000000000063"),
                assetID: fund.id,
                tradeDate: sellDate,
                sameDayOrder: 0,
                kind: .sell(
                    quantity: 30,
                    grossAmount: money("4500", currency: .usd),
                    fee: money("15", currency: .usd)
                )
            ),
            PositionTransaction(
                id: id("71000000-0000-0000-0000-000000000064"),
                assetID: bond.id,
                tradeDate: tradeDate,
                sameDayOrder: 0,
                kind: .buy(
                    quantity: 2_000,
                    grossAmount: money("200000"),
                    fee: Money.zero(currency: .cny)
                )
            ),
        ]
        let cashFlow = try CashFlowProfile(
            currency: .cny,
            stableMonthlyIncome: money("38000"),
            variableMonthlyIncome: money("5000"),
            necessaryFixedMonthlyExpenses: money("12000"),
            discretionaryFixedMonthlyExpenses: money("3500"),
            necessaryVariableMonthlyExpenses: money("6500"),
            discretionaryVariableMonthlyExpenses: money("3000"),
            monthlyDebtPayments: money("6000"),
            asOf: date
        )
        let goal = try FinancialGoal(
            id: goalID,
            name: "住房改善储备",
            kind: .housing,
            targetAmount: money("250000"),
            preparedAmount: money("80000"),
            targetDate: FinancialDate(year: 2028, month: 7, day: 15),
            priority: .high,
            acceptableDelayDays: 90
        )
        let plan = try GoalFundingPlan(
            goalID: goal.id,
            monthlyContribution: money("5000"),
            startsOn: FinancialDate(year: 2026, month: 8, day: 1)
        )
        let policy = try AllocationPolicy(
            id: id("71000000-0000-0000-0000-000000000071"),
            effectiveAt: date,
            ranges: [
                CategoryAllocationRange(
                    category: .cash,
                    minimumWeight: decimal("0.12"),
                    targetWeight: decimal("0.20"),
                    maximumWeight: decimal("0.28")
                ),
                CategoryAllocationRange(
                    category: .fund,
                    minimumWeight: decimal("0.30"),
                    targetWeight: decimal("0.45"),
                    maximumWeight: decimal("0.60")
                ),
                CategoryAllocationRange(
                    category: .bond,
                    minimumWeight: decimal("0.20"),
                    targetWeight: decimal("0.35"),
                    maximumWeight: decimal("0.50")
                ),
            ]
        )
        let analysis = try AnalysisInputState(
            transactions: transactions,
            completeTransactionHistoryAssetIDs: [cash.id, fund.id, bond.id],
            cashFlowProfile: cashFlow,
            goals: [goal],
            allocationPolicy: policy,
            goalFundingPlans: [plan]
        )
        return try LedgerSnapshot(
            portfolio: Portfolio(
                assets: [cash, fund, bond],
                liabilities: [mortgage],
                valuations: valuations
            ),
            exchangeRateBook: ExchangeRateBook(rates: [rate], snapshotDate: date),
            reportingCurrency: .cny,
            analysisInputState: analysis,
            institutions: [bank, broker],
            accounts: [dailyAccount, investmentAccount, reserveAccount],
            revision: 100,
            updatedAt: date
        )
    }

    static func completeAnalysisEvidence(
        snapshot: LedgerSnapshot,
        referenceDate: Date
    ) throws -> AnalysisEvidenceInput {
        let fund = try requiredAsset(category: .fund, in: snapshot)
        let bond = try requiredAsset(category: .bond, in: snapshot)
        let dates = (0...6).map {
            referenceDate.addingTimeInterval(TimeInterval($0 - 6) * 30 * 86_400)
        }
        let portfolioReturns = try [
            periodReturn(dates[0], dates[1], "0.018"),
            periodReturn(dates[1], dates[2], "-0.008"),
            periodReturn(dates[2], dates[3], "0.026"),
            periodReturn(dates[3], dates[4], "0.007"),
            periodReturn(dates[4], dates[5], "-0.011"),
            periodReturn(dates[5], dates[6], "0.025"),
        ]
        let fundReturns = try [
            periodReturn(dates[0], dates[1], "0.030"),
            periodReturn(dates[1], dates[2], "-0.020"),
            periodReturn(dates[2], dates[3], "0.040"),
            periodReturn(dates[3], dates[4], "0.010"),
            periodReturn(dates[4], dates[5], "-0.030"),
            periodReturn(dates[5], dates[6], "0.050"),
        ]
        let bondReturns = try [
            periodReturn(dates[0], dates[1], "0.008"),
            periodReturn(dates[1], dates[2], "0.006"),
            periodReturn(dates[2], dates[3], "0.009"),
            periodReturn(dates[3], dates[4], "0.005"),
            periodReturn(dates[4], dates[5], "0.007"),
            periodReturn(dates[5], dates[6], "0.006"),
        ]
        let values = [
            "460000", "468280", "464534", "476612", "479948", "474669", "486536",
        ]
        let periods = try (0..<6).map { index in
            try ReturnSubperiod(
                start: dates[index],
                end: dates[index + 1],
                openingValue: money(values[index]),
                closingValue: money(values[index + 1]),
                netExternalCashFlow: Money.zero(currency: .cny)
            )
        }
        let riskContribution = try RiskContributionInput(
            series: [
                RiskAssetReturnSeries(
                    assetID: fund.id,
                    basis: .marketPrice,
                    observations: fundReturns
                ),
                RiskAssetReturnSeries(
                    assetID: bond.id,
                    basis: .marketPrice,
                    observations: bondReturns
                ),
            ],
            weights: [
                RiskAssetWeight(assetID: fund.id, weight: decimal("0.456")),
                RiskAssetWeight(assetID: bond.id, weight: decimal("0.544")),
            ],
            frequency: .monthly,
            scope: .marketPricedAssets,
            asOf: referenceDate
        )
        let stress = try StressInputFactory().make(
            snapshot: snapshot,
            referenceDate: referenceDate,
            durationMonths: 12,
            marketDeclineRate: decimal("0.25"),
            incomeReductionRate: decimal("0.20"),
            expenseIncreaseRate: decimal("0.15"),
            foreignCurrencyChangeRate: decimal("-0.08"),
            realEstateDeclineRate: decimal("0.15"),
            interestRateBasisPoints: nil,
            immediateExpenseText: "20000"
        )
        return try AnalysisEvidenceInput(
            timeWeightedPeriods: periods,
            moneyWeightedCashFlows: [
                DatedCashFlow(date: dates[0], amount: money("-460000")),
                DatedCashFlow(date: dates[2], amount: money("-20000")),
                DatedCashFlow(date: dates[6], amount: money("530000")),
            ],
            volatility: VolatilityEvidenceInput(
                observations: portfolioReturns,
                frequency: .monthly,
                scope: .wholePortfolioSynchronizedValuations
            ),
            drawdown: DrawdownEvidenceInput(
                observations: try zip(
                    dates,
                    ["100", "101.8", "100.99", "103.6", "104.3", "103.1", "105.7"]
                ).map { date, value in
                    try PortfolioNetValueObservation(date: date, netValue: decimal(value))
                },
                scope: .wholePortfolioSynchronizedValuations
            ),
            riskContribution: riskContribution,
            stressTest: stress
        )
    }

    private static func requiredAsset(
        category: AssetCategory,
        in snapshot: LedgerSnapshot
    ) throws -> Asset {
        guard let asset = snapshot.portfolio.activeAssets.first(where: {
            $0.category == category
        }) else { throw Error.invalidIdentifier }
        return asset
    }

    private static func periodReturn(
        _ start: Date,
        _ end: Date,
        _ rate: String
    ) throws -> PeriodReturnObservation {
        try PeriodReturnObservation(start: start, end: end, returnRate: decimal(rate))
    }

    private static func money(
        _ value: String,
        currency: Currency = .cny
    ) throws -> Money {
        try Money(decimal(value), currency: currency)
    }

    private static func decimal(_ value: String) -> Decimal {
        Decimal(string: value, locale: Locale(identifier: "en_US_POSIX")) ?? .zero
    }

    private static func id(_ value: String) throws -> UUID {
        guard let value = UUID(uuidString: value) else { throw Error.invalidIdentifier }
        return value
    }
}
