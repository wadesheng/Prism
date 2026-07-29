import Foundation

extension PreviewData {
    static let completeAnalysisReferenceDate = Date(timeIntervalSince1970: 1_784_088_000)

    static func completeAnalysisSnapshot(
        revision: Int = 100
    ) throws -> LedgerSnapshot {
        let date = completeAnalysisReferenceDate
        let currentEvidenceDate = date.addingTimeInterval(-12 * 60 * 60)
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
                asOf: currentEvidenceDate,
                source: "完整分析测试数据",
                method: .manual
            ),
            Valuation(
                id: id("71000000-0000-0000-0000-000000000042"),
                assetID: fund.id,
                value: money("24000", currency: .usd),
                asOf: currentEvidenceDate,
                source: "完整分析测试数据",
                method: .marketPrice
            ),
            Valuation(
                id: id("71000000-0000-0000-0000-000000000043"),
                assetID: bond.id,
                value: money("206000"),
                asOf: currentEvidenceDate,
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
            asOf: currentEvidenceDate,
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
        let coreSnapshot = try LedgerSnapshot(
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
            revision: revision,
            updatedAt: date
        )
        return try completePlanningSnapshot(
            coreSnapshot,
            referenceDate: date
        )
    }

    private static func completePlanningSnapshot(
        _ core: LedgerSnapshot,
        referenceDate: Date
    ) throws -> LedgerSnapshot {
        let cutoff = try FinancialDate(
            year: 2026,
            month: 6,
            day: 30
        )
        let baselineCreatedAt = Date(
            timeIntervalSince1970: 1_783_036_800
        )
        let baselineRate = try ExchangeRate(
            base: .usd,
            quote: .cny,
            rate: decimal("7.2"),
            asOf: cutoff.utcStartDate,
            source: "完整分析测试数据"
        )
        let baselineValues: [AssetCategory: (Money, Money)] = [
            .cash: (
                try money("115000"),
                try money("115000")
            ),
            .fund: (
                try money("23000", currency: .usd),
                try money("165600")
            ),
            .bond: (
                try money("204000"),
                try money("204000")
            ),
        ]
        let accounts = Dictionary(
            uniqueKeysWithValues:
                core.accounts.map { ($0.id, $0) }
        )
        let institutions = Dictionary(
            uniqueKeysWithValues:
                core.institutions.map { ($0.id, $0) }
        )
        let assetFacts = try core.portfolio.activeAssets.map {
            asset in
            let values = try required(
                baselineValues[asset.category]
            )
            let account = asset.accountID.flatMap {
                accounts[$0]
            }
            let institution = account?.institutionID.flatMap {
                institutions[$0]
            }
            let valuation = try Valuation(
                id: id(
                    "71000000-0000-0000-0000-00000000008\(asset.category == .cash ? 1 : asset.category == .fund ? 2 : 3)"
                ),
                assetID: asset.id,
                value: values.0,
                asOf: cutoff.utcStartDate,
                source: "完整分析月末基线",
                method: asset.category == .cash
                    ? .manual : .marketPrice
            )
            return MonthEndAssetFact(
                asset: asset,
                ownership: MonthEndAccountOwnership(
                    accountID: account?.id,
                    accountName: account?.name,
                    institutionID: institution?.id,
                    institutionName: institution?.name
                ),
                valuation: valuation,
                evidenceDate: cutoff,
                reviewCadence: .monthly,
                status: .reconciled,
                reviewConfirmation: nil,
                convertedValue: values.1
            )
        }.sorted {
            $0.id.uuidString < $1.id.uuidString
        }
        let liability = try required(
            core.portfolio.activeLiabilities.first
        )
        let liabilityObservation = try LiabilityBalanceObservation(
            id: id(
                "71000000-0000-0000-0000-000000000084"
            ),
            liabilityID: liability.id,
            asOf: cutoff,
            balance: money("285000"),
            sourceType: .manualReconciliation,
            sourceLabel: "完整分析月末基线",
            createdAt: baselineCreatedAt
        )
        let liabilityFacts = [
            MonthEndLiabilityFact(
                liability: liability,
                observation: liabilityObservation,
                evidenceDate: cutoff,
                reviewCadence: .monthly,
                status: .reconciled,
                reviewConfirmation: nil,
                convertedValue: try money("285000")
            ),
        ]
        let baseline = try MonthEndFinancialBaseline(
            id: id(
                "71000000-0000-0000-0000-000000000085"
            ),
            cutoff: cutoff,
            reportingCurrency: .cny,
            sourceLedgerRevision: core.revision,
            version: 1,
            createdAt: baselineCreatedAt,
            assets: assetFacts,
            liabilities: liabilityFacts,
            exchangeRates: [baselineRate],
            coverage: MonthEndCoverage(
                objectCount:
                    assetFacts.count + liabilityFacts.count,
                convertedObjectCount:
                    assetFacts.count + liabilityFacts.count,
                convertedAssetValue: money("484600"),
                convertedLiabilityValue: money("285000"),
                unconvertedValues: []
            )
        )

        let dailyAccount = try required(
            core.accounts.first {
                $0.purpose == .emergencyReserve
            }
        )
        let reserveAccount = try required(
            core.accounts.first {
                $0.purpose == .savingsGoal
            }
        )
        let eventCreatedAt =
            referenceDate.addingTimeInterval(-3_600)
        let events = try [
            expectedCashEvent(
                idSuffix: "091",
                eventSuffix: "101",
                name: "工资与奖金",
                direction: .inflow,
                minimum: "38000",
                maximum: "43000",
                occurrenceDate: FinancialDate(
                    year: 2026,
                    month: 8,
                    day: 1
                ),
                recurrence: ExpectedCashRecurrenceRule(
                    frequency: .monthly,
                    endDate: FinancialDate(
                        year: 2026,
                        month: 10,
                        day: 1
                    )
                ),
                accountID: dailyAccount.id,
                createdAt: eventCreatedAt
            ),
            expectedCashEvent(
                idSuffix: "092",
                eventSuffix: "102",
                name: "日常必要支出",
                direction: .outflow,
                minimum: "18000",
                maximum: "22000",
                occurrenceDate: FinancialDate(
                    year: 2026,
                    month: 7,
                    day: 25
                ),
                recurrence: ExpectedCashRecurrenceRule(
                    frequency: .monthly,
                    endDate: FinancialDate(
                        year: 2026,
                        month: 9,
                        day: 25
                    )
                ),
                accountID: dailyAccount.id,
                createdAt:
                    eventCreatedAt.addingTimeInterval(1)
            ),
            expectedCashEvent(
                idSuffix: "093",
                eventSuffix: "103",
                name: "住房改善首付款",
                direction: .outflow,
                minimum: "40000",
                maximum: "45000",
                occurrenceDate: FinancialDate(
                    year: 2026,
                    month: 8,
                    day: 20
                ),
                accountID: reserveAccount.id,
                createdAt:
                    eventCreatedAt.addingTimeInterval(2)
            ),
        ]
        let monthEndHistory = try MonthEndBaselineHistory(
            baselines: [baseline]
        )
        let eventHistory = try ExpectedCashEventHistory(
            versions: events
        )
        let planningSnapshot = try LedgerSnapshot(
            portfolio: core.portfolio,
            exchangeRateBook: core.exchangeRateBook,
            reportingCurrency: core.reportingCurrency,
            analysisInputState: core.analysisInputState,
            monthEndBaselineHistory: monthEndHistory,
            expectedCashEventHistory: eventHistory,
            institutions: core.institutions,
            accounts: core.accounts,
            revision: core.revision,
            updatedAt: core.updatedAt
        )
        let analysisDate = try FinancialDate(
            year: 2026,
            month: 7,
            day: 15
        )
        let forecast = try CashSafetyForecastEngine()
            .forecast(
                ledger: planningSnapshot,
                analysisDate: analysisDate,
                reportingCurrency: .cny,
                createdAt:
                    referenceDate.addingTimeInterval(-120),
                timeZone: .gmt
            )

        let goal = try required(
            core.analysisInputState.goals.first
        )
        let policy = try required(
            core.analysisInputState.allocationPolicy
        )
        let assumptions = try LongTermScenarioAssumptions(
            currentAge: 40,
            retirementDate: FinancialDate(
                year: 2046,
                month: 7,
                day: 1
            ),
            endAge: 70,
            monthlyContribution: money("8000"),
            contributionAnnualGrowthRate: decimal("0.03"),
            retirementMonthlySpending: money("12000"),
            spendingAnnualGrowthRate: decimal("0.025"),
            monthlyPensionIncome: money("8000"),
            pensionAnnualGrowthRate: decimal("0.02"),
            categoryReturns: [
                LongTermCategoryReturn(
                    category: .cash,
                    annualNominalRate: decimal("0.02")
                ),
                LongTermCategoryReturn(
                    category: .fund,
                    annualNominalRate: decimal("0.06")
                ),
                LongTermCategoryReturn(
                    category: .bond,
                    annualNominalRate: decimal("0.03")
                ),
            ],
            annualInflationRate: decimal("0.025"),
            allocationEvolution:
                LongTermAllocationEvolution(
                    kind: .periodicRebalancing,
                    allocationPolicy: policy,
                    rebalanceIntervalYears: 2
                ),
            goals: [
                LongTermGoalAssumption(
                    goal: goal,
                    fundingMode: .lumpSum
                ),
            ]
        )
        let scenario = try LongTermScenarioVersion(
            id: id(
                "71000000-0000-0000-0000-000000000094"
            ),
            familyID: id(
                "71000000-0000-0000-0000-000000000104"
            ),
            name: "基准退休规划",
            kind: .baseline,
            baseline: baseline,
            sourceLedgerRevision: core.revision,
            riskProfileVersionID:
                core.analysisInputState
                    .riskProfileVersion?.id,
            assumptions: assumptions,
            createdAt:
                referenceDate.addingTimeInterval(-90)
        )
        let projection = try LongTermProjectionEngine()
            .project(
                scenario: scenario,
                baseline: baseline,
                sourceLedgerRevision: core.revision,
                generatedAt:
                    referenceDate.addingTimeInterval(-60)
            )
        return try LedgerSnapshot(
            portfolio: core.portfolio,
            exchangeRateBook: core.exchangeRateBook,
            reportingCurrency: core.reportingCurrency,
            analysisInputState: core.analysisInputState,
            monthEndBaselineHistory: monthEndHistory,
            expectedCashEventHistory: eventHistory,
            cashSafetyForecastHistory:
                CashSafetyForecastHistory(
                    forecasts: [forecast]
                ),
            longTermWealthHistory:
                LongTermWealthHistory(
                    scenarios: [scenario],
                    projections: [projection],
                    primaryScenarioVersionID:
                        scenario.id
                ),
            institutions: core.institutions,
            accounts: core.accounts,
            revision: core.revision,
            updatedAt: core.updatedAt
        )
    }

    private static func expectedCashEvent(
        idSuffix: String,
        eventSuffix: String,
        name: String,
        direction: ExpectedCashEventDirection,
        minimum: String,
        maximum: String,
        occurrenceDate: FinancialDate,
        recurrence: ExpectedCashRecurrenceRule? = nil,
        accountID: UUID?,
        createdAt: Date
    ) throws -> ExpectedCashEventVersion {
        try ExpectedCashEventVersion(
            id: id(
                "71000000-0000-0000-0000-000000000\(idSuffix)"
            ),
            eventID: id(
                "71000000-0000-0000-0000-000000000\(eventSuffix)"
            ),
            version: 1,
            name: name,
            direction: direction,
            amount: ExpectedCashAmountRange(
                minimum: money(minimum),
                maximum: money(maximum)
            ),
            occurrenceDate: occurrenceDate,
            necessity: .necessary,
            recurrence: recurrence,
            accountID: accountID,
            createdAt: createdAt
        )
    }

    private static func required<Value>(
        _ value: Value?
    ) throws -> Value {
        guard let value else {
            throw Error.invalidIdentifier
        }
        return value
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
