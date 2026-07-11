import Foundation
import Testing
@testable import Prism

private let portfolioAnalysisAsOf = Date(timeIntervalSince1970: 1_782_864_000)
private let portfolioAnalysisValuationDate = Date(timeIntervalSince1970: 1_782_777_600)
private let portfolioAnalysisOlderRateDate = Date(timeIntervalSince1970: 1_782_604_800)

private let portfolioAnalysisCashID = UUID(
    uuidString: "40000000-0000-0000-0000-000000000001"
)!
private let portfolioAnalysisStockID = UUID(
    uuidString: "40000000-0000-0000-0000-000000000002"
)!
private let portfolioAnalysisArchivedID = UUID(
    uuidString: "40000000-0000-0000-0000-000000000003"
)!
private let portfolioAnalysisFundedGoalID = UUID(
    uuidString: "40000000-0000-0000-0000-000000000101"
)!
private let portfolioAnalysisUnplannedGoalID = UUID(
    uuidString: "40000000-0000-0000-0000-000000000102"
)!

private enum PortfolioAnalysisTestFailure: Error {
    case expectedAvailableSection
    case expectedAvailableRebalancing
}

private func portfolioAnalysisDecimal(_ value: String) throws -> Decimal {
    try #require(Decimal(string: value, locale: Locale(identifier: "en_US_POSIX")))
}

private func portfolioAnalysisMoney(
    _ value: String,
    currency: Currency = .cny
) throws -> Money {
    try Money(portfolioAnalysisDecimal(value), currency: currency)
}

private func requireAvailableSection<Value: Codable & Equatable & Sendable>(
    _ section: PortfolioAnalysisSection<Value>
) throws -> Value {
    guard case let .available(value) = section else {
        Issue.record("Expected an available portfolio-analysis section")
        throw PortfolioAnalysisTestFailure.expectedAvailableSection
    }
    return value
}

private func requireAvailableRebalancing(
    _ result: RebalancingResult
) throws -> RebalancingMetrics {
    guard case let .available(metrics) = result.outcome else {
        Issue.record("Expected available rebalancing metrics")
        throw PortfolioAnalysisTestFailure.expectedAvailableRebalancing
    }
    return metrics
}

private struct PortfolioAnalysisFixture {
    let cash: Asset
    let stock: Asset
    let archivedAsset: Asset
    let activeLiability: Liability
    let archivedLiability: Liability
    let cashValuation: Valuation
    let stockValuation: Valuation
    let archivedValuation: Valuation
    let cashTransaction: PositionTransaction
    let stockTransaction: PositionTransaction
    let archivedTransaction: PositionTransaction
    let cashFlow: CashFlowProfile
    let policy: AllocationPolicy
    let fundedGoal: FinancialGoal
    let unplannedGoal: FinancialGoal
    let fundingPlan: GoalFundingPlan
    let olderRate: ExchangeRate
    let latestRate: ExchangeRate

    init() throws {
        cash = try Asset(
            id: portfolioAnalysisCashID,
            name: "活期现金",
            category: .cash,
            market: .mainlandChina,
            currency: .cny,
            liquidity: .high,
            quantity: 1,
            costBasis: portfolioAnalysisMoney("600")
        )
        stock = try Asset(
            id: portfolioAnalysisStockID,
            name: "指数持仓",
            category: .stock,
            market: .mainlandChina,
            currency: .cny,
            liquidity: .medium,
            quantity: 1,
            costBasis: portfolioAnalysisMoney("300")
        )
        archivedAsset = try Asset(
            id: portfolioAnalysisArchivedID,
            name: "已归档持仓",
            category: .other,
            market: .mainlandChina,
            currency: .cny,
            liquidity: .high,
            quantity: 1,
            costBasis: portfolioAnalysisMoney("100"),
            isArchived: true
        )
        activeLiability = try Liability(
            id: UUID(uuidString: "40000000-0000-0000-0000-000000000011")!,
            name: "当前负债",
            kind: .consumerLoan,
            balance: portfolioAnalysisMoney("100"),
            annualInterestRate: portfolioAnalysisDecimal("0.03")
        )
        archivedLiability = try Liability(
            id: UUID(uuidString: "40000000-0000-0000-0000-000000000012")!,
            name: "已结清负债",
            kind: .other,
            balance: portfolioAnalysisMoney("900"),
            annualInterestRate: .zero,
            isArchived: true
        )
        cashValuation = try Self.valuation(
            id: UUID(uuidString: "40000000-0000-0000-0000-000000000021")!,
            assetID: cash.id,
            amount: "600"
        )
        stockValuation = try Self.valuation(
            id: UUID(uuidString: "40000000-0000-0000-0000-000000000022")!,
            assetID: stock.id,
            amount: "400"
        )
        archivedValuation = try Self.valuation(
            id: UUID(uuidString: "40000000-0000-0000-0000-000000000023")!,
            assetID: archivedAsset.id,
            amount: "150"
        )

        let tradeDate = try FinancialDate(year: 2026, month: 1, day: 1)
        cashTransaction = try Self.buy(
            id: UUID(uuidString: "40000000-0000-0000-0000-000000000031")!,
            assetID: cash.id,
            grossAmount: "600",
            tradeDate: tradeDate
        )
        stockTransaction = try Self.buy(
            id: UUID(uuidString: "40000000-0000-0000-0000-000000000032")!,
            assetID: stock.id,
            grossAmount: "300",
            tradeDate: tradeDate
        )
        archivedTransaction = try Self.buy(
            id: UUID(uuidString: "40000000-0000-0000-0000-000000000033")!,
            assetID: archivedAsset.id,
            grossAmount: "100",
            tradeDate: tradeDate
        )

        cashFlow = try CashFlowProfile(
            currency: .cny,
            stableMonthlyIncome: portfolioAnalysisMoney("10000"),
            variableMonthlyIncome: portfolioAnalysisMoney("0"),
            necessaryFixedMonthlyExpenses: portfolioAnalysisMoney("3000"),
            discretionaryFixedMonthlyExpenses: portfolioAnalysisMoney("1000"),
            necessaryVariableMonthlyExpenses: portfolioAnalysisMoney("1000"),
            discretionaryVariableMonthlyExpenses: portfolioAnalysisMoney("0"),
            monthlyDebtPayments: portfolioAnalysisMoney("100"),
            asOf: portfolioAnalysisValuationDate
        )
        policy = try AllocationPolicy(
            id: UUID(uuidString: "40000000-0000-0000-0000-000000000041")!,
            effectiveAt: portfolioAnalysisValuationDate,
            ranges: [
                CategoryAllocationRange(
                    category: .cash,
                    minimumWeight: portfolioAnalysisDecimal("0.4"),
                    targetWeight: portfolioAnalysisDecimal("0.6"),
                    maximumWeight: portfolioAnalysisDecimal("0.8")
                ),
                CategoryAllocationRange(
                    category: .stock,
                    minimumWeight: portfolioAnalysisDecimal("0.2"),
                    targetWeight: portfolioAnalysisDecimal("0.4"),
                    maximumWeight: portfolioAnalysisDecimal("0.6")
                )
            ]
        )

        fundedGoal = try Self.goal(
            id: portfolioAnalysisFundedGoalID,
            name: "购房首付",
            target: "10000"
        )
        unplannedGoal = try Self.goal(
            id: portfolioAnalysisUnplannedGoalID,
            name: "学习基金",
            target: "5000"
        )
        fundingPlan = try GoalFundingPlan(
            goalID: fundedGoal.id,
            monthlyContribution: portfolioAnalysisMoney("1000"),
            startsOn: FinancialDate(year: 2026, month: 7, day: 1)
        )
        olderRate = try ExchangeRate(
            base: .usd,
            quote: .cny,
            rate: portfolioAnalysisDecimal("6.9"),
            asOf: portfolioAnalysisOlderRateDate,
            source: "older"
        )
        latestRate = try ExchangeRate(
            base: .usd,
            quote: .cny,
            rate: portfolioAnalysisDecimal("7"),
            asOf: portfolioAnalysisValuationDate,
            source: "latest"
        )
    }

    var assets: [Asset] {
        [cash, stock, archivedAsset]
    }

    var valuations: [Valuation] {
        [cashValuation, stockValuation, archivedValuation]
    }

    var transactions: [PositionTransaction] {
        [cashTransaction, stockTransaction, archivedTransaction]
    }

    func input(
        includesCashFlow: Bool = true,
        includesPolicy: Bool = true,
        completeHistoryAssetIDs: [UUID]? = nil,
        reversed: Bool = false
    ) throws -> PortfolioAnalysisInput {
        let orderedAssets = reversed ? Array(assets.reversed()) : assets
        let liabilities = [activeLiability, archivedLiability]
        let orderedLiabilities = reversed ? Array(liabilities.reversed()) : liabilities
        let orderedValuations = reversed ? Array(valuations.reversed()) : valuations
        let orderedTransactions = reversed ? Array(transactions.reversed()) : transactions
        let goals = [fundedGoal, unplannedGoal]
        let orderedGoals = reversed ? Array(goals.reversed()) : goals
        let rates = [olderRate, latestRate]
        let orderedRates = reversed ? Array(rates.reversed()) : rates

        return try PortfolioAnalysisInput(
            portfolio: Portfolio(
                assets: orderedAssets,
                liabilities: orderedLiabilities,
                valuations: orderedValuations
            ),
            analysisInputState: AnalysisInputState(
                transactions: orderedTransactions,
                completeTransactionHistoryAssetIDs: completeHistoryAssetIDs
                    ?? assets.map(\.id),
                cashFlowProfile: includesCashFlow ? cashFlow : nil,
                goals: orderedGoals,
                allocationPolicy: includesPolicy ? policy : nil,
                goalFundingPlans: [fundingPlan]
            ),
            reportingCurrency: .cny,
            exchangeRateBook: ExchangeRateBook(
                rates: orderedRates,
                snapshotDate: portfolioAnalysisValuationDate
            ),
            asOf: portfolioAnalysisAsOf
        )
    }

    private static func valuation(
        id: UUID,
        assetID: UUID,
        amount: String
    ) throws -> Valuation {
        try Valuation(
            id: id,
            assetID: assetID,
            value: portfolioAnalysisMoney(amount),
            asOf: portfolioAnalysisValuationDate,
            source: "manual-test",
            method: .manual
        )
    }

    private static func buy(
        id: UUID,
        assetID: UUID,
        grossAmount: String,
        tradeDate: FinancialDate
    ) throws -> PositionTransaction {
        try PositionTransaction(
            id: id,
            assetID: assetID,
            tradeDate: tradeDate,
            sameDayOrder: 0,
            kind: .buy(
                quantity: 1,
                grossAmount: portfolioAnalysisMoney(grossAmount),
                fee: Money.zero(currency: .cny)
            )
        )
    }

    private static func goal(
        id: UUID,
        name: String,
        target: String
    ) throws -> FinancialGoal {
        try FinancialGoal(
            id: id,
            name: name,
            kind: .custom,
            targetAmount: portfolioAnalysisMoney(target),
            preparedAmount: portfolioAnalysisMoney("1000"),
            targetDate: FinancialDate(year: 2027, month: 7, day: 1),
            priority: .high,
            acceptableDelayDays: 30
        )
    }
}

@Suite("Portfolio analysis orchestration")
struct PortfolioAnalysisEngineTests {
    @Test("The portfolio engine delegates every supported calculation to its domain engine")
    func delegatesToExistingEngines() throws {
        let fixture = try PortfolioAnalysisFixture()
        let input = try fixture.input()
        let result = PortfolioAnalysisEngine().analyze(input)

        let expectedHealth = try FinancialHealthEngine().analyze(
            FinancialHealthInput(
                cashFlow: fixture.cashFlow,
                liquidAssets: portfolioAnalysisMoney("600"),
                totalAssets: portfolioAnalysisMoney("1000"),
                totalLiabilities: portfolioAnalysisMoney("100"),
                referenceDate: portfolioAnalysisAsOf
            )
        )
        let orderedAssets = input.portfolio.assets.sorted {
            $0.id.uuidString < $1.id.uuidString
        }
        let expectedProfitLoss: [ProfitLossResult] = orderedAssets.map { asset in
            ProfitLossEngine().analyze(
                asset: asset,
                historyCoverage: input.analysisInputState.historyCoverage(for: asset.id),
                transactions: input.analysisInputState.activeTransactions.filter {
                    $0.assetID == asset.id
                },
                currentValuation: input.portfolio.valuations
                    .filter { $0.assetID == asset.id && $0.asOf <= input.asOf }
                    .max { $0.asOf < $1.asOf }
            )
        }
        let expectedConcentration = RiskEngine().concentration(for: [
            try ConcentrationExposure(id: fixture.cash.id, value: portfolioAnalysisMoney("600")),
            try ConcentrationExposure(id: fixture.stock.id, value: portfolioAnalysisMoney("400"))
        ])
        let referenceDate = try FinancialDate(year: 2026, month: 7, day: 1)
        let expectedGoals = input.analysisInputState.goals.map { goal in
            GoalProjectionEngine().analyze(
                GoalProjectionInput(
                    goal: goal,
                    fundingPlan: input.analysisInputState.goalFundingPlans.first {
                        $0.goalID == goal.id
                    },
                    referenceDate: referenceDate
                )
            )
        }
        let expectedPolicy = try #require(input.analysisInputState.allocationPolicy)
        let expectedRebalancing = RebalancingEngine().analyze(
            try RebalancingInput(
                portfolio: input.portfolio,
                policy: expectedPolicy,
                reportingCurrency: input.reportingCurrency,
                exchangeRateBook: input.exchangeRateBook,
                asOf: input.asOf
            )
        )

        #expect(result.input == input)
        #expect(result.formulaVersion == "portfolio-analysis-orchestration-v1")
        #expect(result.financialHealth == .available(expectedHealth))
        #expect(result.profitLoss == .available(expectedProfitLoss))
        #expect(result.concentration == .available(expectedConcentration))
        #expect(result.goals == .available(expectedGoals))
        #expect(result.rebalancing == .available(expectedRebalancing))
    }

    @Test("P&L keeps archived audit history while health concentration and drift use active holdings")
    func archivedAssetBoundary() throws {
        let fixture = try PortfolioAnalysisFixture()
        let result = PortfolioAnalysisEngine().analyze(try fixture.input())

        let profitLoss = try requireAvailableSection(result.profitLoss)
        #expect(profitLoss.map(\.assetID) == [
            fixture.cash.id,
            fixture.stock.id,
            fixture.archivedAsset.id
        ])

        let health = try requireAvailableSection(result.financialHealth)
        let emergencyFund = try #require(
            health.metrics.first { $0.id == .emergencyFundMonths }
        )
        let debtRatio = try #require(health.metrics.first { $0.id == .debtRatio })
        #expect(emergencyFund.numerator == .available(try portfolioAnalysisMoney("600")))
        #expect(debtRatio.numerator == .available(try portfolioAnalysisMoney("100")))
        #expect(debtRatio.denominator == .available(try portfolioAnalysisMoney("1000")))

        let concentration = try requireAvailableSection(result.concentration)
        #expect(concentration.orderedExposures.map(\.id) == [fixture.cash.id, fixture.stock.id])

        let rebalancing = try requireAvailableSection(result.rebalancing)
        let metrics = try requireAvailableRebalancing(rebalancing)
        #expect(metrics.selectedValuations.map(\.assetID) == [fixture.cash.id, fixture.stock.id])
    }

    @Test("A missing cash-flow profile only makes the health section unavailable")
    func missingCashFlowIsIsolated() throws {
        let fixture = try PortfolioAnalysisFixture()
        let result = PortfolioAnalysisEngine().analyze(
            try fixture.input(includesCashFlow: false)
        )

        #expect(result.financialHealth == .unavailable(reason: .missingCashFlowProfile))
        _ = try requireAvailableSection(result.profitLoss)
        _ = try requireAvailableSection(result.concentration)
        _ = try requireAvailableSection(result.goals)
        _ = try requireAvailableSection(result.rebalancing)
    }

    @Test("A missing allocation policy only makes the rebalancing section unavailable")
    func missingPolicyIsIsolated() throws {
        let fixture = try PortfolioAnalysisFixture()
        let result = PortfolioAnalysisEngine().analyze(
            try fixture.input(includesPolicy: false)
        )

        #expect(result.rebalancing == .unavailable(reason: .missingAllocationPolicy))
        _ = try requireAvailableSection(result.financialHealth)
        _ = try requireAvailableSection(result.profitLoss)
        _ = try requireAvailableSection(result.concentration)
        _ = try requireAvailableSection(result.goals)
    }

    @Test("A goal without a funding plan stays visible beside planned goals")
    func missingGoalPlanIsExplicit() throws {
        let fixture = try PortfolioAnalysisFixture()
        let goals = try requireAvailableSection(
            PortfolioAnalysisEngine().analyze(try fixture.input()).goals
        )
        let unplanned = try #require(
            goals.first { $0.input.goal.id == fixture.unplannedGoal.id }
        )
        let funded = try #require(
            goals.first { $0.input.goal.id == fixture.fundedGoal.id }
        )

        #expect(unplanned.input.fundingPlan == nil)
        guard case let .available(unplannedMetrics) = unplanned.outcome else {
            throw PortfolioAnalysisTestFailure.expectedAvailableSection
        }
        #expect(unplannedMetrics.currentPlan == .unavailable(reason: .missingFundingPlan))

        #expect(funded.input.fundingPlan?.goalID == fixture.fundedGoal.id)
        guard case let .available(fundedMetrics) = funded.outcome,
              case .available = fundedMetrics.currentPlan else {
            throw PortfolioAnalysisTestFailure.expectedAvailableSection
        }
    }

    @Test("One asset's incomplete P&L history does not erase other assets or sections")
    func profitLossGapIsIsolated() throws {
        let fixture = try PortfolioAnalysisFixture()
        let result = PortfolioAnalysisEngine().analyze(
            try fixture.input(
                completeHistoryAssetIDs: [fixture.cash.id, fixture.archivedAsset.id]
            )
        )
        let profitLoss = try requireAvailableSection(result.profitLoss)
        let cash = try #require(profitLoss.first { $0.assetID == fixture.cash.id })
        let stock = try #require(profitLoss.first { $0.assetID == fixture.stock.id })

        #expect(cash.totalProfitLoss == .available(Money.zero(currency: .cny)))
        #expect(
            stock.totalProfitLoss
                == .unavailable(reason: .incompleteTransactionHistory)
        )
        _ = try requireAvailableSection(result.financialHealth)
        _ = try requireAvailableSection(result.concentration)
        _ = try requireAvailableSection(result.goals)
        _ = try requireAvailableSection(result.rebalancing)
    }

    @Test("Transactions after analysis as-of make historical profit and loss explicit")
    func futureTransactionsAreUnavailable() throws {
        let fixture = try PortfolioAnalysisFixture()
        let base = try fixture.input()
        let futureTransaction = try PositionTransaction(
            id: UUID(uuidString: "40000000-0000-0000-0000-000000000099")!,
            assetID: fixture.cash.id,
            tradeDate: FinancialDate(year: 2026, month: 7, day: 2),
            sameDayOrder: 0,
            kind: .buy(
                quantity: 1,
                grossAmount: portfolioAnalysisMoney("50"),
                fee: Money.zero(currency: .cny)
            )
        )
        let state = try AnalysisInputState(
            transactions: base.analysisInputState.transactions + [futureTransaction],
            voidedTransactionIDs: base.analysisInputState.voidedTransactionIDs,
            completeTransactionHistoryAssetIDs: base.analysisInputState
                .completeTransactionHistoryAssetIDs,
            cashFlowProfile: base.analysisInputState.cashFlowProfile,
            goals: base.analysisInputState.goals,
            allocationPolicy: base.analysisInputState.allocationPolicy,
            goalFundingPlans: base.analysisInputState.goalFundingPlans,
            riskProfileVersion: base.analysisInputState.riskProfileVersion
        )
        let input = try PortfolioAnalysisInput(
            portfolio: base.portfolio,
            analysisInputState: state,
            reportingCurrency: base.reportingCurrency,
            exchangeRateBook: base.exchangeRateBook,
            asOf: base.asOf
        )
        let analysisDate = try FinancialDate(year: 2026, month: 7, day: 1)
        #expect(
            PortfolioAnalysisEngine().analyze(input).profitLoss
                == .unavailable(
                    reason: .futureTransaction(
                        transactionID: futureTransaction.id,
                        tradeDate: futureTransaction.tradeDate,
                        analysisDate: analysisDate
                    )
                )
        )
    }

    @Test("A missing liability rate does not erase asset concentration")
    func liabilityRateGapIsIsolatedFromConcentration() throws {
        let fixture = try PortfolioAnalysisFixture()
        let base = try fixture.input()
        let foreignLiability = try Liability(
            id: UUID(uuidString: "40000000-0000-0000-0000-000000000098")!,
            name: "港币负债",
            kind: .other,
            balance: portfolioAnalysisMoney("100", currency: .hkd),
            annualInterestRate: .zero
        )
        let input = try PortfolioAnalysisInput(
            portfolio: Portfolio(
                assets: base.portfolio.assets,
                liabilities: [foreignLiability],
                valuations: base.portfolio.valuations
            ),
            analysisInputState: base.analysisInputState,
            reportingCurrency: base.reportingCurrency,
            exchangeRateBook: base.exchangeRateBook,
            asOf: base.asOf
        )
        let result = PortfolioAnalysisEngine().analyze(input)

        #expect(
            result.financialHealth
                == .unavailable(reason: .missingExchangeRate(base: .hkd, quote: .cny))
        )
        let concentration = try requireAvailableSection(result.concentration)
        #expect(
            concentration.orderedExposures.map(\.id)
                == [fixture.cash.id, fixture.stock.id]
        )
    }

    @Test("Portfolio state and rate order cannot change the analysis result")
    func deterministicInputOrder() throws {
        let fixture = try PortfolioAnalysisFixture()
        let forward = try fixture.input()
        let reversed = try fixture.input(reversed: true)

        #expect(forward == reversed)
        #expect(
            PortfolioAnalysisEngine().analyze(forward)
                == PortfolioAnalysisEngine().analyze(reversed)
        )
    }

    @Test("Result decoding re-runs orchestration and rejects tampering")
    func codableRecalculation() throws {
        let fixture = try PortfolioAnalysisFixture()
        let result = PortfolioAnalysisEngine().analyze(try fixture.input())
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        let encoded = try encoder.encode(result)

        #expect(try decoder.decode(PortfolioAnalysisResult.self, from: encoded) == result)

        var object = try #require(
            JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        )
        object["formulaVersion"] = "tampered-portfolio-analysis"
        #expect(throws: DecodingError.self) {
            try decoder.decode(
                PortfolioAnalysisResult.self,
                from: JSONSerialization.data(withJSONObject: object)
            )
        }

        object = try #require(
            JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        )
        var profitLoss = try #require(
            object["profitLoss"] as? [String: Any]
        )
        var profitLossValues = try #require(profitLoss["value"] as? [Any])
        profitLossValues.append(try #require(profitLossValues.first))
        profitLoss["value"] = profitLossValues
        object["profitLoss"] = profitLoss
        #expect(throws: DecodingError.self) {
            try decoder.decode(
                PortfolioAnalysisResult.self,
                from: JSONSerialization.data(withJSONObject: object)
            )
        }

        var inputObject = try #require(
            JSONSerialization.jsonObject(
                with: encoder.encode(result.input)
            ) as? [String: Any]
        )
        var portfolio = try #require(
            inputObject["portfolio"] as? [String: Any]
        )
        portfolio["assets"] = Array(
            repeating: NSNull(),
            count: PortfolioAnalysisInput.maximumAssetCount + 1
        )
        inputObject["portfolio"] = portfolio
        #expect(throws: DecodingError.self) {
            try decoder.decode(
                PortfolioAnalysisInput.self,
                from: JSONSerialization.data(withJSONObject: inputObject)
            )
        }
    }
}
