import Foundation
import Testing
@testable import Prism

private let advisorReferenceDate = Date(timeIntervalSince1970: 1_783_036_800)
private let advisorWindowStart = Date(timeIntervalSince1970: 1_777_766_400)
private let advisorWindowMiddle = Date(timeIntervalSince1970: 1_780_358_400)

private enum AdvisorFixtureSecrets {
    static let cashName = "SECRET-ASSET-CASH-ALPHA"
    static let stockName = "SECRET-ASSET-STOCK-BETA"
    static let liabilityName = "SECRET-LIABILITY-GAMMA"
    static let goalName = "SECRET-GOAL-DELTA"
    static let symbol = "ZXQ987"
    static let valuationSource = "SECRET-VALUATION-SOURCE-EPSILON"
    static let valuationNote = "SECRET-VALUATION-NOTE-ZETA"
    static let rateSource = "SECRET-RATE-SOURCE-ETA"
    static let assetUUID = "71000000-0000-0000-0000-000000000002"
    static let liabilityUUID = "71000000-0000-0000-0000-000000000003"
    static let goalUUID = "71000000-0000-0000-0000-000000000004"
    static let transactionUUID = "71000000-0000-0000-0000-000000000009"
    static let transactionAmount = "4321.1234"
    static let normalizedTransactionMoneyAmount = "4321.12"
    static let cashAssetUUID = "71000000-0000-0000-0000-000000000001"
    static let cashValuationUUID = "71000000-0000-0000-0000-000000000005"
    static let stockValuationUUID = "71000000-0000-0000-0000-000000000006"
    static let allocationPolicyUUID = "71000000-0000-0000-0000-000000000007"
    static let cashTransactionUUID = "71000000-0000-0000-0000-000000000008"

    static let all = [
        cashName, stockName, liabilityName, goalName, symbol, valuationSource,
        valuationNote, rateSource, assetUUID.lowercased(), liabilityUUID.lowercased(),
        goalUUID.lowercased(), transactionUUID.lowercased(), transactionAmount,
        normalizedTransactionMoneyAmount,
        cashAssetUUID.lowercased(), cashValuationUUID.lowercased(),
        stockValuationUUID.lowercased(), allocationPolicyUUID.lowercased(),
        cashTransactionUUID.lowercased()
    ]
}

private func advisorDecimal(_ value: String) throws -> Decimal {
    try #require(Decimal(string: value, locale: Locale(identifier: "en_US_POSIX")))
}

private func advisorMoney(_ value: String, currency: Currency = .cny) throws -> Money {
    try Money(advisorDecimal(value), currency: currency)
}

private struct AdvisorBuilderFixture {
    let ledger: LedgerSnapshot
    let evidence: AnalysisEvidenceInput

    init(
        reverseSourceOrder: Bool = false,
        missingStockValuation: Bool = false,
        staleValuation: Bool = false,
        missingExchangeRate: Bool = false,
        adverse: Bool = false,
        omitGoalPlan: Bool = false,
        allocationWithinRange: Bool = false
    ) throws {
        let cashID = UUID(uuidString: "71000000-0000-0000-0000-000000000001")!
        let stockID = UUID(uuidString: AdvisorFixtureSecrets.assetUUID)!
        let liabilityID = UUID(uuidString: AdvisorFixtureSecrets.liabilityUUID)!
        let goalID = UUID(uuidString: AdvisorFixtureSecrets.goalUUID)!
        let valuationDate = staleValuation
            ? advisorReferenceDate.addingTimeInterval(-31 * 86_400)
            : advisorReferenceDate

        let cash = try Asset(
            id: cashID,
            name: AdvisorFixtureSecrets.cashName,
            category: .cash,
            market: .notApplicable,
            currency: .cny,
            liquidity: .high,
            quantity: 1,
            costBasis: advisorMoney("500")
        )
        let stock = try Asset(
            id: stockID,
            name: AdvisorFixtureSecrets.stockName,
            category: .stock,
            market: .unitedStates,
            currency: .usd,
            liquidity: .medium,
            instrumentIdentifier: InstrumentIdentifier(
                venue: .nasdaq,
                symbol: AdvisorFixtureSecrets.symbol
            ),
            quantity: 1,
            costBasis: advisorMoney(AdvisorFixtureSecrets.transactionAmount, currency: .usd)
        )
        let liability = try Liability(
            id: liabilityID,
            name: AdvisorFixtureSecrets.liabilityName,
            kind: .consumerLoan,
            balance: advisorMoney(adverse ? "1000" : "120"),
            annualInterestRate: advisorDecimal("0.08"),
            monthlyPayment: advisorMoney(adverse ? "1000" : "120")
        )
        let cashValuation = try Valuation(
            id: UUID(uuidString: "71000000-0000-0000-0000-000000000005")!,
            assetID: cashID,
            value: advisorMoney("500"),
            asOf: valuationDate,
            source: AdvisorFixtureSecrets.valuationSource,
            method: .manual,
            note: AdvisorFixtureSecrets.valuationNote
        )
        let stockValuation = try Valuation(
            id: UUID(uuidString: "71000000-0000-0000-0000-000000000006")!,
            assetID: stockID,
            value: advisorMoney("60", currency: .usd),
            asOf: valuationDate,
            source: AdvisorFixtureSecrets.valuationSource,
            method: .marketPrice,
            note: AdvisorFixtureSecrets.valuationNote
        )
        let rate = try ExchangeRate(
            base: .usd,
            quote: .cny,
            rate: advisorDecimal("7"),
            asOf: valuationDate,
            source: AdvisorFixtureSecrets.rateSource
        )
        let cashTransaction = try PositionTransaction(
            id: UUID(uuidString: "71000000-0000-0000-0000-000000000008")!,
            assetID: cashID,
            tradeDate: FinancialDate(year: 2026, month: 1, day: 1),
            sameDayOrder: 0,
            kind: .buy(
                quantity: 1,
                grossAmount: advisorMoney("500"),
                fee: .zero(currency: .cny)
            )
        )
        let transaction = try PositionTransaction(
            id: UUID(uuidString: AdvisorFixtureSecrets.transactionUUID)!,
            assetID: stockID,
            tradeDate: FinancialDate(year: 2026, month: 1, day: 1),
            sameDayOrder: 0,
            kind: .buy(
                quantity: 1,
                grossAmount: advisorMoney(
                    AdvisorFixtureSecrets.transactionAmount,
                    currency: .usd
                ),
                fee: .zero(currency: .usd)
            )
        )
        let cashFlow = try CashFlowProfile(
            currency: .cny,
            stableMonthlyIncome: advisorMoney(adverse ? "100" : "10000"),
            variableMonthlyIncome: advisorMoney(adverse ? "0" : "1000"),
            necessaryFixedMonthlyExpenses: advisorMoney("3000"),
            discretionaryFixedMonthlyExpenses: advisorMoney("1000"),
            necessaryVariableMonthlyExpenses: advisorMoney("1000"),
            discretionaryVariableMonthlyExpenses: advisorMoney("500"),
            monthlyDebtPayments: advisorMoney(adverse ? "1000" : "120"),
            asOf: advisorReferenceDate
        )
        let goal = try FinancialGoal(
            id: goalID,
            name: AdvisorFixtureSecrets.goalName,
            kind: .emergencyFund,
            targetAmount: advisorMoney("12000"),
            preparedAmount: advisorMoney("6000"),
            targetDate: FinancialDate(year: 2027, month: 7, day: 1),
            priority: .high,
            acceptableDelayDays: 30
        )
        let goalPlan = try GoalFundingPlan(
            goalID: goalID,
            monthlyContribution: advisorMoney(adverse ? "0" : "500"),
            startsOn: FinancialDate(year: 2026, month: 8, day: 1)
        )
        let allocationPolicy = try AllocationPolicy(
            id: UUID(uuidString: "71000000-0000-0000-0000-000000000007")!,
            effectiveAt: advisorReferenceDate,
            ranges: [
                CategoryAllocationRange(
                    category: .cash,
                    minimumWeight: advisorDecimal(allocationWithinRange ? "0.5" : adverse ? "0.6" : "0.1"),
                    targetWeight: advisorDecimal(allocationWithinRange ? "0.55" : adverse ? "0.7" : "0.2"),
                    maximumWeight: advisorDecimal(allocationWithinRange ? "0.6" : adverse ? "0.8" : "0.3")
                ),
                CategoryAllocationRange(
                    category: .stock,
                    minimumWeight: advisorDecimal(allocationWithinRange ? "0.4" : adverse ? "0.1" : "0.7"),
                    targetWeight: advisorDecimal(allocationWithinRange ? "0.45" : adverse ? "0.3" : "0.8"),
                    maximumWeight: advisorDecimal(allocationWithinRange ? "0.5" : adverse ? "0.4" : "0.9")
                )
            ]
        )

        var assets = [cash, stock]
        var valuations = missingStockValuation
            ? [cashValuation]
            : [cashValuation, stockValuation]
        var transactions = [cashTransaction, transaction]
        if reverseSourceOrder {
            assets.reverse()
            valuations.reverse()
            transactions.reverse()
        }
        ledger = try LedgerSnapshot(
            portfolio: Portfolio(
                assets: assets,
                liabilities: [liability],
                valuations: valuations
            ),
            exchangeRateBook: ExchangeRateBook(
                rates: missingExchangeRate ? [] : [rate],
                snapshotDate: advisorReferenceDate
            ),
            reportingCurrency: .cny,
            analysisInputState: AnalysisInputState(
                transactions: transactions,
                completeTransactionHistoryAssetIDs: [cashID, stockID],
                cashFlowProfile: cashFlow,
                goals: [goal],
                allocationPolicy: allocationPolicy,
                goalFundingPlans: omitGoalPlan ? [] : [goalPlan]
            ),
            revision: 11,
            updatedAt: advisorReferenceDate
        )

        var returns = try [
            PeriodReturnObservation(
                start: advisorWindowStart,
                end: advisorWindowMiddle,
                returnRate: advisorDecimal("0.10")
            ),
            PeriodReturnObservation(
                start: advisorWindowMiddle,
                end: advisorReferenceDate,
                returnRate: advisorDecimal("-0.05")
            )
        ]
        var netValues = try [
            PortfolioNetValueObservation(date: advisorWindowStart, netValue: 100),
            PortfolioNetValueObservation(date: advisorWindowMiddle, netValue: 80),
            PortfolioNetValueObservation(date: advisorReferenceDate, netValue: 90)
        ]
        if reverseSourceOrder {
            returns.reverse()
            netValues.reverse()
        }
        let twr = try [
            ReturnSubperiod(
                start: advisorWindowStart,
                end: advisorWindowMiddle,
                openingValue: advisorMoney("100"),
                closingValue: advisorMoney("110"),
                netExternalCashFlow: .zero(currency: .cny)
            ),
            ReturnSubperiod(
                start: advisorWindowMiddle,
                end: advisorReferenceDate,
                openingValue: advisorMoney("110"),
                closingValue: advisorMoney("104.5"),
                netExternalCashFlow: .zero(currency: .cny)
            )
        ]
        let riskContribution = try RiskContributionInput(
            series: [
                RiskAssetReturnSeries(
                    assetID: stockID,
                    basis: .marketPrice,
                    observations: returns
                )
            ],
            weights: [RiskAssetWeight(assetID: stockID, weight: 1)],
            frequency: .monthly,
            scope: .marketPricedAssets,
            asOf: advisorReferenceDate
        )
        let scenario = try StressScenario(
            durationMonths: 6,
            marketShock: MarketShock(
                declineRate: advisorDecimal("0.2"),
                scope: MarketShockScope(categories: [.stock], markets: nil, industries: nil)
            ),
            fxShocks: [],
            incomeShock: nil,
            expenseShock: nil,
            interestRateShock: nil,
            realEstateShock: nil,
            immediateExpenses: []
        )
        evidence = try AnalysisEvidenceInput(
            timeWeightedPeriods: twr,
            moneyWeightedCashFlows: [
                DatedCashFlow(date: advisorWindowStart, amount: advisorMoney("-100")),
                DatedCashFlow(date: advisorReferenceDate, amount: advisorMoney("105"))
            ],
            volatility: VolatilityEvidenceInput(
                observations: returns,
                frequency: .monthly,
                scope: .marketPricedAssets
            ),
            drawdown: DrawdownEvidenceInput(
                observations: netValues,
                scope: .wholePortfolioSynchronizedValuations
            ),
            riskContribution: riskContribution,
            stressTest: try StressTestInput(
                reportingCurrency: .cny,
                referenceDate: advisorReferenceDate,
                assets: [
                    StressAssetExposure(
                        assetID: cashID,
                        category: .cash,
                        market: .notApplicable,
                        currency: .cny,
                        liquidity: .high,
                        currentValue: cashValuation.value,
                        valuationAsOf: cashValuation.asOf
                    ),
                    StressAssetExposure(
                        assetID: stockID,
                        category: .stock,
                        market: .unitedStates,
                        currency: .usd,
                        liquidity: .medium,
                        currentValue: stockValuation.value,
                        valuationAsOf: stockValuation.asOf
                    )
                ],
                liabilities: [
                    StressLiabilityExposure(
                        liabilityID: liabilityID,
                        kind: liability.kind,
                        balance: liability.balance,
                        currentAnnualInterestRate: liability.annualInterestRate,
                        contractualMonthlyPayment: liability.monthlyPayment,
                        rateBehavior: .fixed
                    )
                ],
                cashFlow: cashFlow,
                goals: [StressGoalInput(goal: goal, plan: omitGoalPlan ? nil : goalPlan)],
                fxRates: [
                    StressFXRateEvidence(
                        sourceCurrency: .usd,
                        reportingCurrency: .cny,
                        reportingCurrencyPerSourceUnit: 7,
                        asOf: valuationDate,
                        source: AdvisorFixtureSecrets.rateSource
                    )
                ],
                scenario: scenario
            )
        )
    }

    func report(
        includeEvidence: Bool = true,
        missingTimeWeightedOnly: Bool = false,
        staleAfterDays: Int = 7
    ) throws
        -> DeterministicAnalysisReport {
        let selectedEvidence: AnalysisEvidenceInput
        if !includeEvidence {
            selectedEvidence = .empty
        } else if missingTimeWeightedOnly {
            selectedEvidence = try AnalysisEvidenceInput(
                timeWeightedPeriods: nil,
                moneyWeightedCashFlows: evidence.moneyWeightedCashFlows,
                volatility: evidence.volatility,
                drawdown: evidence.drawdown,
                riskContribution: evidence.riskContribution,
                stressTest: evidence.stressTest
            )
        } else {
            selectedEvidence = evidence
        }
        return try AnalysisPipeline().run(
            ledger: ledger,
            referenceDate: advisorReferenceDate,
            staleAfterDays: staleAfterDays,
            evidence: selectedEvidence
        )
    }

    func proposal() throws -> ActionPlanProposal {
        try ActionPlanProposalBuilder(timeZone: .gmt).build(
            ledger: ledger,
            referenceDate: advisorReferenceDate
        )
    }
}

extension AdvisorTestSupport {
    static func completeInput(adverse: Bool = false,
                              omitGoalPlan: Bool = false,
                              allocationWithinRange: Bool = false,
                              accountMetrics: [AdvisorMetric] = [],
                              officialNewsFacts: [AdvisorOfficialNewsFact] = []) throws -> AdvisorAnalysisInput {
        let fixture = try AdvisorBuilderFixture(
            staleValuation: adverse, adverse: adverse, omitGoalPlan: omitGoalPlan,
            allocationWithinRange: allocationWithinRange
        )
        return try AdvisorInputBuilder().build(
            report: fixture.report(), proposal: allocationWithinRange ? nil : fixture.proposal(),
            officialNewsItemIDs: [], officialNewsFacts: officialNewsFacts,
            generatedAt: advisorReferenceDate,
            accountMetrics: accountMetrics
        )
    }
}

private func advisorMetricMap(_ input: AdvisorAnalysisInput) -> [String: AdvisorMetric] {
    Dictionary(uniqueKeysWithValues: input.metrics.map { ($0.id, $0) })
}

private let advisorStressMetricIDs: Set<String> = [
    "stress.baseline.totalAssets", "stress.baseline.totalLiabilities",
    "stress.baseline.netWorth", "stress.baseline.liquidAssets",
    "stress.baseline.monthlyIncome", "stress.baseline.necessaryExpenses",
    "stress.baseline.lifestyleExpenses", "stress.baseline.monthlyDebtPayments",
    "stress.baseline.debtServicePressure",
    "stress.stressed.totalAssets", "stress.stressed.totalLiabilities",
    "stress.stressed.netWorth", "stress.stressed.liquidAssets",
    "stress.stressed.monthlyIncome", "stress.stressed.necessaryExpenses",
    "stress.stressed.lifestyleExpenses", "stress.stressed.monthlyDebtPayments",
    "stress.stressed.debtServicePressure",
    "stress.impact.netWorthChange", "stress.impact.liquidityChange",
    "stress.impact.immediateLiquidityShortfall", "stress.impact.nominalGoalGap",
    "stress.impact.maximumSustainableDuration", "stress.impact.lifestyleRunway",
    "stress.impact.survivesScenarioDuration"
]

private let advisorCompleteMetricIDs: Set<String> = [
        "balance.totalAssets", "balance.totalLiabilities", "balance.netWorth",
        "cashFlow.stableMonthlyIncome", "cashFlow.variableMonthlyIncome",
        "cashFlow.totalIncome", "cashFlow.necessaryExpenses",
        "cashFlow.discretionaryExpenses", "cashFlow.monthlyDebtPayments",
        "cashFlow.totalExpenses", "cashFlow.netCashFlow",
        "health.emergencyFundMonths", "health.debtRatio",
        "health.debtServicePressure", "health.savingsRate",
        "return.timeWeighted", "return.moneyWeighted",
        "risk.volatility.annualized", "risk.volatility.sampleCount",
        "risk.volatility.frequency", "risk.volatility.scope",
        "risk.volatility.windowStart", "risk.volatility.windowEnd",
        "risk.drawdown.maximum", "risk.drawdown.observationCount",
        "risk.drawdown.scope", "risk.drawdown.windowStart", "risk.drawdown.windowEnd",
        "risk.contribution.portfolioVolatility", "risk.contribution.sampleCount",
        "concentration.largestShare", "concentration.hhi",
        "concentration.positiveExposureCount",
        "stress.baseline.totalAssets", "stress.baseline.totalLiabilities",
        "stress.baseline.netWorth", "stress.baseline.liquidAssets",
        "stress.baseline.monthlyIncome", "stress.baseline.necessaryExpenses",
        "stress.baseline.lifestyleExpenses", "stress.baseline.monthlyDebtPayments",
        "stress.baseline.debtServicePressure",
        "stress.stressed.totalAssets", "stress.stressed.totalLiabilities",
        "stress.stressed.netWorth", "stress.stressed.liquidAssets",
        "stress.stressed.monthlyIncome", "stress.stressed.necessaryExpenses",
        "stress.stressed.lifestyleExpenses", "stress.stressed.monthlyDebtPayments",
        "stress.stressed.debtServicePressure",
        "stress.impact.netWorthChange", "stress.impact.liquidityChange",
        "stress.impact.immediateLiquidityShortfall", "stress.impact.nominalGoalGap",
        "stress.impact.maximumSustainableDuration", "stress.impact.lifestyleRunway",
        "stress.impact.survivesScenarioDuration",
        "quality.severity.info.count", "quality.severity.warning.count",
        "quality.severity.critical.count",
        "quality.kind.missingCost.count", "quality.kind.missingValuation.count",
        "quality.kind.staleValuation.count", "quality.kind.missingExchangeRate.count",
        "quality.kind.orphanValuation.count"
]

@Suite("Privacy-safe advisor input builder")
struct AdvisorInputBuilderTests {
    @Test("Complete report projects only stable aggregate financial facts")
    func completeProjection() throws {
        let fixture = try AdvisorBuilderFixture()
        let input = try AdvisorInputBuilder().build(
            report: fixture.report(),
            proposal: fixture.proposal(),
            officialNewsItemIDs: [String(repeating: "b", count: 64), String(repeating: "a", count: 64)],
            generatedAt: advisorReferenceDate
        )
        let metrics = advisorMetricMap(input)

        #expect(input.sourceLedgerRevision == 11)
        #expect(input.formulaVersion == DeterministicAnalysisReport.formulaVersion)
        #expect(input.reportingCurrency == .cny)
        #expect(input.maximumAllowedConfidence == 0.8)
        #expect(advisorCompleteMetricIDs.count == 66)
        #expect(advisorStressMetricIDs.count == 25)
        #expect(input.metrics.count == 66)
        #expect(Set(input.metrics.map(\.id)) == advisorCompleteMetricIDs)
        let staticAccountMetricIDs = Set(
            AdvisorAnalysisInputDisclosure.accountMetricIdentifiers.filter {
                !$0.contains("<opaque-sha256>")
            }
        )
        #expect(
            AdvisorInputAllowlist.metricIDs
                == advisorCompleteMetricIDs.union(staticAccountMetricIDs)
        )
        #expect(Set(input.metrics.map(\.id).filter { $0.hasPrefix("stress.") }) == advisorStressMetricIDs)
        #expect(input.dataGapIDs.isEmpty)
        #expect(input.officialNewsItemIDs == [
            String(repeating: "a", count: 64), String(repeating: "b", count: 64)
        ])
        #expect(metrics["balance.totalAssets"]?.value == "920")
        #expect(metrics["balance.totalLiabilities"]?.value == "120")
        #expect(metrics["balance.netWorth"]?.value == "800")
        #expect(metrics["cashFlow.totalIncome"]?.value == "11000")
        #expect(metrics["cashFlow.totalExpenses"]?.value == "5620")
        #expect(metrics["cashFlow.netCashFlow"]?.value == "5380")
        #expect(metrics["health.emergencyFundMonths"]?.unit == .months)
        #expect(metrics["health.debtRatio"]?.unit == .ratio)
        #expect(metrics["health.debtServicePressure"]?.unit == .ratio)
        #expect(metrics["health.savingsRate"]?.unit == .ratio)
        #expect(metrics["return.timeWeighted"] != nil)
        #expect(metrics["return.moneyWeighted"] != nil)
        #expect(metrics["risk.volatility.annualized"] != nil)
        #expect(metrics["risk.volatility.sampleCount"]?.value == "2")
        #expect(metrics["risk.volatility.windowStart"] != nil)
        #expect(metrics["risk.volatility.windowEnd"] != nil)
        #expect(metrics["risk.drawdown.maximum"]?.value == "0.2")
        #expect(metrics["risk.drawdown.observationCount"]?.value == "3")
        #expect(metrics["risk.contribution.portfolioVolatility"] != nil)
        #expect(metrics["risk.contribution.sampleCount"]?.value == "2")
        #expect(metrics["concentration.largestShare"] != nil)
        #expect(metrics["concentration.hhi"] != nil)
        #expect(metrics["concentration.positiveExposureCount"]?.value == "2")
        #expect(metrics["stress.baseline.netWorth"] != nil)
        #expect(metrics["stress.stressed.netWorth"] != nil)
        #expect(metrics["stress.impact.netWorthChange"] != nil)
        #expect(metrics["quality.severity.critical.count"]?.value == "0")
        #expect(metrics["quality.kind.staleValuation.count"]?.value == "0")

        #expect(input.allocations.map(\.category) == [
            .bond, .cash, .deposit, .fund, .insuranceCashValue, .other,
            .pension, .realEstate, .stock, .wealthManagement
        ])
        let cash = try #require(input.allocations.first { $0.category == .cash })
        #expect(cash.status == AllocationRangeStatus.aboveMaximum.rawValue)
        #expect(cash.adjustmentToBoundary != nil)
        #expect(cash.adjustmentToTarget != nil)

        let goal = try #require(input.goals.first)
        #expect(goal.id == "goal:emergencyFund:1")
        #expect(goal.kind == .emergencyFund)
        #expect(goal.priority == .high)
        #expect(goal.fundingGap == "6000")
        #expect(goal.suggestedMonthlyContribution != nil)
        #expect(goal.planStatus != "missingFundingPlan")

        let proposal = try #require(input.proposal)
        let sourceProposal = try fixture.proposal()
        #expect(proposal.fingerprint == sourceProposal.fingerprint)
        #expect(proposal.sourceLedgerRevision == 11)
        #expect(proposal.formulaVersion == input.formulaVersion)
        #expect(!proposal.tasks.isEmpty)
        #expect(proposal.tasks.allSatisfy {
            $0.id == "proposal:\(proposal.fingerprint):\($0.category.rawValue)"
        })
    }

    @Test("Canonical encoding excludes every seeded ledger secret and forbidden structure name")
    func privacyBoundary() throws {
        let fixture = try AdvisorBuilderFixture()
        let input = try AdvisorInputBuilder().build(
            report: fixture.report(),
            proposal: fixture.proposal(),
            officialNewsItemIDs: [],
            generatedAt: advisorReferenceDate
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .millisecondsSince1970
        let json = try #require(String(data: encoder.encode(input), encoding: .utf8))
        let canonicalJSON = json.lowercased()

        for secret in AdvisorFixtureSecrets.all {
            #expect(!canonicalJSON.contains(secret.lowercased()))
        }
        for forbidden in [
            "portfolioInput", "canonicalInput", "entityID", "instrumentIdentifier",
            "orderedTransactions", "allocationPolicyID", "snapshot", "portfolioAnalysis"
        ] {
            #expect(!canonicalJSON.contains(forbidden.lowercased()))
        }
    }

    @Test("Privacy seeds cover the domain-normalized transaction amount")
    func normalizedTransactionSecretIsCovered() throws {
        let money = try advisorMoney(
            AdvisorFixtureSecrets.transactionAmount,
            currency: .usd
        )
        var amount = money.amount
        let canonicalAmount = NSDecimalString(
            &amount,
            Locale(identifier: "en_US_POSIX")
        )
        #expect(canonicalAmount == "4321.12")
        #expect(AdvisorFixtureSecrets.all.contains(canonicalAmount))

        let simulatedLeak = "{\"transactionAmount\":\"\(canonicalAmount)\"}".lowercased()
        #expect(AdvisorFixtureSecrets.all.contains {
            simulatedLeak.contains($0.lowercased())
        })
    }

    @Test("Equivalent source ordering produces identical safe facts and digest")
    func deterministicSourceOrdering() throws {
        let forward = try AdvisorBuilderFixture()
        let reverse = try AdvisorBuilderFixture(reverseSourceOrder: true)
        let builder = AdvisorInputBuilder()
        let first = try builder.build(
            report: forward.report(),
            proposal: forward.proposal(),
            officialNewsItemIDs: [String(repeating: "c", count: 64)],
            generatedAt: advisorReferenceDate
        )
        let second = try builder.build(
            report: reverse.report(),
            proposal: reverse.proposal(),
            officialNewsItemIDs: [String(repeating: "c", count: 64)],
            generatedAt: advisorReferenceDate
        )

        #expect(first == second)
        #expect(first.canonicalDigest == second.canonicalDigest)
    }

    @Test("Confidence is the exact minimum of completeness freshness and consistency ceilings")
    func confidenceBranches() throws {
        let builder = AdvisorInputBuilder()
        let complete = try AdvisorBuilderFixture()
        let partial = try AdvisorBuilderFixture()
        let degraded = try AdvisorBuilderFixture(missingStockValuation: true)
        let stale = try AdvisorBuilderFixture(staleValuation: true)
        let missingFX = try AdvisorBuilderFixture(missingExchangeRate: true)

        let completeReport = try complete.report()
        let partialReport = try partial.report(missingTimeWeightedOnly: true)
        let degradedReport = try degraded.report()
        let staleReport = try stale.report()
        let missingFXReport = try missingFX.report()
        #expect(completeReport.status == .complete)
        #expect(partialReport.status == .partial)
        #expect(degradedReport.status == .degraded)
        #expect(staleReport.snapshot.qualityIssues.contains { $0.kind == .staleValuation })
        #expect(missingFXReport.snapshot.qualityIssues.contains {
            $0.severity == .critical && $0.kind == .missingExchangeRate
        })

        #expect(try builder.build(
            report: completeReport, proposal: nil, officialNewsItemIDs: [],
            generatedAt: advisorReferenceDate
        ).maximumAllowedConfidence == 0.8)
        #expect(try builder.build(
            report: partialReport, proposal: nil,
            officialNewsItemIDs: [], generatedAt: advisorReferenceDate
        ).maximumAllowedConfidence == 0.6)
        #expect(try builder.build(
            report: degradedReport, proposal: nil, officialNewsItemIDs: [],
            generatedAt: advisorReferenceDate
        ).maximumAllowedConfidence == 0.35)
        #expect(try builder.build(
            report: staleReport, proposal: nil, officialNewsItemIDs: [],
            generatedAt: advisorReferenceDate
        ).maximumAllowedConfidence == 0.5)
        #expect(try builder.build(
            report: missingFXReport, proposal: nil, officialNewsItemIDs: [],
            generatedAt: advisorReferenceDate
        ).maximumAllowedConfidence == 0.35)
    }

    @Test("Missing optional evidence, proposal and news stay explicit without fabrication")
    func missingOptionalInputs() throws {
        let fixture = try AdvisorBuilderFixture()
        let input = try AdvisorInputBuilder().build(
            report: fixture.report(includeEvidence: false),
            proposal: nil,
            officialNewsItemIDs: [],
            generatedAt: advisorReferenceDate
        )
        let ids = Set(input.metrics.map(\.id))

        #expect(input.proposal == nil)
        #expect(input.officialNewsItemIDs.isEmpty)
        #expect(!ids.contains("return.timeWeighted"))
        #expect(!ids.contains("return.moneyWeighted"))
        #expect(!ids.contains("risk.volatility.annualized"))
        #expect(!ids.contains("risk.drawdown.maximum"))
        #expect(!ids.contains("risk.contribution.portfolioVolatility"))
        #expect(!ids.contains("stress.baseline.netWorth"))
        #expect(input.dataGapIDs.contains("report.stressTest.notProvided"))
        #expect(input.maximumAllowedConfidence == 0.5)
    }

    @Test("Proposal revision formula and currency must match the report")
    func invalidProposalBindings() throws {
        let fixture = try AdvisorBuilderFixture()
        let report = try fixture.report()
        let valid = try fixture.proposal()
        let builder = AdvisorInputBuilder()

        let wrongRevision = ActionPlanProposal(
            fingerprint: valid.fingerprint,
            sourceLedgerRevision: valid.sourceLedgerRevision + 1,
            reportingCurrency: valid.reportingCurrency,
            formulaVersion: valid.formulaVersion,
            allocationPolicyID: valid.allocationPolicyID,
            generatedAt: valid.generatedAt,
            dataQuality: valid.dataQuality,
            dataGaps: valid.dataGaps,
            tasks: valid.tasks
        )
        #expect(throws: AdvisorInputBuilderError.proposalRevisionMismatch(
            expected: report.snapshot.ledgerRevision,
            actual: wrongRevision.sourceLedgerRevision
        )) {
            try builder.build(
                report: report, proposal: wrongRevision, officialNewsItemIDs: [],
                generatedAt: advisorReferenceDate
            )
        }

        let wrongFormula = ActionPlanProposal(
            fingerprint: valid.fingerprint,
            sourceLedgerRevision: valid.sourceLedgerRevision,
            reportingCurrency: valid.reportingCurrency,
            formulaVersion: "different-formula-v1",
            allocationPolicyID: valid.allocationPolicyID,
            generatedAt: valid.generatedAt,
            dataQuality: valid.dataQuality,
            dataGaps: valid.dataGaps,
            tasks: valid.tasks
        )
        #expect(throws: AdvisorInputBuilderError.proposalFormulaVersionMismatch(
            expected: report.formulaVersion,
            actual: wrongFormula.formulaVersion
        )) {
            try builder.build(
                report: report, proposal: wrongFormula, officialNewsItemIDs: [],
                generatedAt: advisorReferenceDate
            )
        }

        let wrongCurrency = ActionPlanProposal(
            fingerprint: valid.fingerprint,
            sourceLedgerRevision: valid.sourceLedgerRevision,
            reportingCurrency: .usd,
            formulaVersion: valid.formulaVersion,
            allocationPolicyID: valid.allocationPolicyID,
            generatedAt: valid.generatedAt,
            dataQuality: valid.dataQuality,
            dataGaps: valid.dataGaps,
            tasks: valid.tasks
        )
        #expect(throws: AdvisorInputBuilderError.proposalCurrencyMismatch(
            expected: report.snapshot.reportingCurrency,
            actual: .usd
        )) {
            try builder.build(
                report: report, proposal: wrongCurrency, officialNewsItemIDs: [],
                generatedAt: advisorReferenceDate
            )
        }
    }
}
