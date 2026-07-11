import Foundation
import CryptoKit
import Testing
@testable import Prism

private let pipelineCashID = UUID(uuidString: "50000000-0000-0000-0000-000000000001")!
private let pipelineStockID = UUID(uuidString: "50000000-0000-0000-0000-000000000002")!
private let pipelineGoalID = UUID(uuidString: "50000000-0000-0000-0000-000000000003")!
private let pipelinePolicyID = UUID(uuidString: "50000000-0000-0000-0000-000000000004")!
private let pipelineReferenceDate = Date(timeIntervalSince1970: 1_782_864_000)
private let pipelineMay = Date(timeIntervalSince1970: 1_777_593_600)
private let pipelineJune = Date(timeIntervalSince1970: 1_780_272_000)

private enum AnalysisPipelineTestFailure: Error {
    case expectedAvailable
    case expectedUnavailable
}

private func pipelineDecimal(_ value: String) throws -> Decimal {
    try #require(Decimal(string: value, locale: Locale(identifier: "en_US_POSIX")))
}

private func pipelineMoney(
    _ value: String,
    currency: Currency = .cny
) throws -> Money {
    try Money(pipelineDecimal(value), currency: currency)
}

private struct AnalysisPipelineFixture {
    let ledger: LedgerSnapshot
    let evidence: AnalysisEvidenceInput

    init(
        reversed: Bool = false,
        missingStockValuation: Bool = false,
        futureStockValuationMasksStale: Bool = false
    ) throws {
        let cash = try Asset(
            id: pipelineCashID,
            name: "现金",
            category: .cash,
            market: .mainlandChina,
            currency: .cny,
            liquidity: .high,
            quantity: 1,
            costBasis: pipelineMoney("500")
        )
        let stock = try Asset(
            id: pipelineStockID,
            name: "海外权益",
            category: .stock,
            market: .unitedStates,
            currency: .usd,
            liquidity: .medium,
            quantity: 1,
            costBasis: pipelineMoney("50", currency: .usd)
        )
        let cashValuation = try Valuation(
            id: UUID(uuidString: "50000000-0000-0000-0000-000000000011")!,
            assetID: cash.id,
            value: pipelineMoney("500"),
            asOf: pipelineReferenceDate,
            source: "manual",
            method: .manual
        )
        let stockValuation = try Valuation(
            id: UUID(uuidString: "50000000-0000-0000-0000-000000000012")!,
            assetID: stock.id,
            value: pipelineMoney("60", currency: .usd),
            asOf: pipelineReferenceDate,
            source: "manual",
            method: .marketPrice
        )
        var assets = [cash, stock]
        var valuations = missingStockValuation
            ? [cashValuation]
            : [cashValuation, stockValuation]
        if futureStockValuationMasksStale {
            valuations = [
                cashValuation,
                try Valuation(
                    id: stockValuation.id,
                    assetID: stock.id,
                    value: stockValuation.value,
                    asOf: pipelineReferenceDate.addingTimeInterval(-31 * 86_400),
                    source: "stale-manual",
                    method: .marketPrice
                ),
                try Valuation(
                    id: UUID(
                        uuidString: "50000000-0000-0000-0000-000000000013"
                    )!,
                    assetID: stock.id,
                    value: stockValuation.value,
                    asOf: pipelineReferenceDate.addingTimeInterval(86_400),
                    source: "future-manual",
                    method: .marketPrice
                )
            ]
        }

        let rate = try ExchangeRate(
            base: .usd,
            quote: .cny,
            rate: pipelineDecimal("7"),
            asOf: pipelineReferenceDate,
            source: "fixture-rate"
        )
        var rates = [rate]

        let tradeDate = try FinancialDate(year: 2026, month: 1, day: 1)
        let transactions = try [
            PositionTransaction(
                id: UUID(uuidString: "50000000-0000-0000-0000-000000000021")!,
                assetID: cash.id,
                tradeDate: tradeDate,
                sameDayOrder: 0,
                kind: .buy(
                    quantity: 1,
                    grossAmount: pipelineMoney("500"),
                    fee: Money.zero(currency: .cny)
                )
            ),
            PositionTransaction(
                id: UUID(uuidString: "50000000-0000-0000-0000-000000000022")!,
                assetID: stock.id,
                tradeDate: tradeDate,
                sameDayOrder: 0,
                kind: .buy(
                    quantity: 1,
                    grossAmount: pipelineMoney("50", currency: .usd),
                    fee: Money.zero(currency: .usd)
                )
            )
        ]
        var orderedTransactions = transactions

        let cashFlow = try CashFlowProfile(
            currency: .cny,
            stableMonthlyIncome: pipelineMoney("10000"),
            variableMonthlyIncome: pipelineMoney("0"),
            necessaryFixedMonthlyExpenses: pipelineMoney("3000"),
            discretionaryFixedMonthlyExpenses: pipelineMoney("1000"),
            necessaryVariableMonthlyExpenses: pipelineMoney("1000"),
            discretionaryVariableMonthlyExpenses: pipelineMoney("0"),
            monthlyDebtPayments: pipelineMoney("0"),
            asOf: pipelineReferenceDate
        )
        let goal = try FinancialGoal(
            id: pipelineGoalID,
            name: "储备目标",
            kind: .emergencyFund,
            targetAmount: pipelineMoney("12000"),
            preparedAmount: pipelineMoney("6000"),
            targetDate: FinancialDate(year: 2027, month: 7, day: 1),
            priority: .high,
            acceptableDelayDays: 30
        )
        let plan = try GoalFundingPlan(
            goalID: goal.id,
            monthlyContribution: pipelineMoney("500"),
            startsOn: FinancialDate(year: 2026, month: 8, day: 1)
        )
        let policy = try AllocationPolicy(
            id: pipelinePolicyID,
            effectiveAt: pipelineReferenceDate,
            ranges: [
                CategoryAllocationRange(
                    category: .cash,
                    minimumWeight: pipelineDecimal("0.3"),
                    targetWeight: pipelineDecimal("0.5"),
                    maximumWeight: pipelineDecimal("0.7")
                ),
                CategoryAllocationRange(
                    category: .stock,
                    minimumWeight: pipelineDecimal("0.3"),
                    targetWeight: pipelineDecimal("0.5"),
                    maximumWeight: pipelineDecimal("0.7")
                )
            ]
        )

        if reversed {
            assets.reverse()
            valuations.reverse()
            rates.reverse()
            orderedTransactions.reverse()
        }
        ledger = try LedgerSnapshot(
            portfolio: Portfolio(assets: assets, valuations: valuations),
            exchangeRateBook: ExchangeRateBook(
                rates: rates,
                snapshotDate: pipelineReferenceDate
            ),
            reportingCurrency: .cny,
            analysisInputState: AnalysisInputState(
                transactions: orderedTransactions,
                completeTransactionHistoryAssetIDs: assets.map(\.id),
                cashFlowProfile: cashFlow,
                goals: [goal],
                allocationPolicy: policy,
                goalFundingPlans: [plan]
            ),
            revision: 7,
            updatedAt: pipelineReferenceDate
        )

        let returns = try [
            PeriodReturnObservation(
                start: pipelineMay,
                end: pipelineJune,
                returnRate: pipelineDecimal("0.10")
            ),
            PeriodReturnObservation(
                start: pipelineJune,
                end: pipelineReferenceDate,
                returnRate: pipelineDecimal("-0.05")
            )
        ]
        let twr = try [
            ReturnSubperiod(
                start: pipelineMay,
                end: pipelineJune,
                openingValue: pipelineMoney("100"),
                closingValue: pipelineMoney("110"),
                netExternalCashFlow: Money.zero(currency: .cny)
            ),
            ReturnSubperiod(
                start: pipelineJune,
                end: pipelineReferenceDate,
                openingValue: pipelineMoney("110"),
                closingValue: pipelineMoney("104.5"),
                netExternalCashFlow: Money.zero(currency: .cny)
            )
        ]
        let riskContribution = try RiskContributionInput(
            series: [
                RiskAssetReturnSeries(
                    assetID: stock.id,
                    basis: .marketPrice,
                    observations: returns
                )
            ],
            weights: [RiskAssetWeight(assetID: stock.id, weight: Decimal(1))],
            frequency: .monthly,
            scope: .marketPricedAssets,
            asOf: pipelineReferenceDate
        )
        let stressScenario = try StressScenario(
            durationMonths: 6,
            marketShock: MarketShock(
                declineRate: pipelineDecimal("0.2"),
                scope: MarketShockScope(
                    categories: [.stock],
                    markets: nil,
                    industries: nil
                )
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
                DatedCashFlow(date: pipelineMay, amount: pipelineMoney("-100")),
                DatedCashFlow(
                    date: pipelineReferenceDate,
                    amount: pipelineMoney("105")
                )
            ],
            volatility: VolatilityEvidenceInput(
                observations: returns,
                frequency: .monthly,
                scope: .marketPricedAssets
            ),
            drawdown: DrawdownEvidenceInput(
                observations: [
                    PortfolioNetValueObservation(date: pipelineMay, netValue: 100),
                    PortfolioNetValueObservation(date: pipelineJune, netValue: 80),
                    PortfolioNetValueObservation(
                        date: pipelineReferenceDate,
                        netValue: 90
                    )
                ],
                scope: .wholePortfolioSynchronizedValuations
            ),
            riskContribution: riskContribution,
            stressTest: StressTestInput(
                reportingCurrency: .cny,
                referenceDate: pipelineReferenceDate,
                assets: [
                    StressAssetExposure(
                        assetID: cash.id,
                        category: cash.category,
                        market: cash.market,
                        currency: cash.currency,
                        liquidity: cash.liquidity,
                        currentValue: cashValuation.value,
                        valuationAsOf: cashValuation.asOf
                    ),
                    StressAssetExposure(
                        assetID: stock.id,
                        category: stock.category,
                        market: stock.market,
                        currency: stock.currency,
                        liquidity: stock.liquidity,
                        currentValue: stockValuation.value,
                        valuationAsOf: stockValuation.asOf
                    )
                ],
                liabilities: [],
                cashFlow: cashFlow,
                goals: [StressGoalInput(goal: goal, plan: plan)],
                fxRates: [
                    StressFXRateEvidence(
                        sourceCurrency: .usd,
                        reportingCurrency: .cny,
                        reportingCurrencyPerSourceUnit: pipelineDecimal("7"),
                        asOf: rate.asOf,
                        source: rate.source
                    )
                ],
                scenario: stressScenario
            )
        )
    }
}

private func requireEvidence<Value: Codable & Equatable & Sendable>(
    _ section: AnalysisEvidenceSection<Value>
) throws -> Value {
    guard case let .available(value) = section else {
        throw AnalysisPipelineTestFailure.expectedAvailable
    }
    return value
}

@Suite("Versioned deterministic analysis pipeline")
struct AnalysisPipelineTests {
    @Test("Snapshot binds ledger identity, formula manifest and selected rate evidence")
    func snapshotProvenance() throws {
        let fixture = try AnalysisPipelineFixture()
        let snapshot = try AnalysisPipeline().makeSnapshot(
            ledger: fixture.ledger,
            referenceDate: pipelineReferenceDate,
            staleAfterDays: 30,
            evidence: fixture.evidence
        )

        #expect(snapshot.ledgerRevision == 7)
        #expect(snapshot.ledgerUpdatedAt == pipelineReferenceDate)
        #expect(snapshot.referenceDate == pipelineReferenceDate)
        #expect(snapshot.reportingCurrency == .cny)
        #expect(snapshot.formulaManifest.bindings.count == AnalysisFormulaID.allCases.count)
        #expect(
            snapshot.formulaManifest.version(for: .profitLoss)
                == ProfitLossEngine.formulaVersion
        )
        #expect(
            snapshot.formulaManifest.version(for: .riskContributionAlignment)
                == RiskContributionEngine.alignmentPolicyVersion
        )
        let usd = try #require(
            snapshot.selectedExchangeRates.first { $0.sourceCurrency == .usd }
        )
        #expect(usd.direction == .direct)
        #expect(usd.asOf == pipelineReferenceDate)
        #expect(usd.source == "fixture-rate")
    }

    @Test("Missing optional evidence remains explicit and does not fabricate results")
    func missingEvidence() throws {
        let fixture = try AnalysisPipelineFixture()
        let report = try AnalysisPipeline().run(
            ledger: fixture.ledger,
            referenceDate: pipelineReferenceDate,
            staleAfterDays: 30,
            evidence: .empty
        )

        #expect(report.status == .partial)
        #expect(report.timeWeightedReturn == .unavailable(reason: .notProvided))
        #expect(report.moneyWeightedReturn == .unavailable(reason: .notProvided))
        #expect(report.volatility == .unavailable(reason: .notProvided))
        #expect(report.drawdown == .unavailable(reason: .notProvided))
        #expect(report.riskContribution == .unavailable(reason: .notProvided))
        #expect(report.stressTest == .unavailable(reason: .notProvided))
        #expect(report.dataGaps.map(\.section) == [
            .timeWeightedReturn,
            .moneyWeightedReturn,
            .volatility,
            .drawdown,
            .riskContribution,
            .stressTest
        ])
    }

    @Test("Provided but unusable evidence prevents a complete report")
    func unusableEvidenceIsAGap() throws {
        let fixture = try AnalysisPipelineFixture()
        let evidence = try AnalysisEvidenceInput(
            timeWeightedPeriods: [],
            moneyWeightedCashFlows: fixture.evidence.moneyWeightedCashFlows,
            volatility: fixture.evidence.volatility,
            drawdown: fixture.evidence.drawdown,
            riskContribution: fixture.evidence.riskContribution,
            stressTest: fixture.evidence.stressTest
        )

        let report = try AnalysisPipeline().run(
            ledger: fixture.ledger,
            referenceDate: pipelineReferenceDate,
            staleAfterDays: 30,
            evidence: evidence
        )

        #expect(report.status == .partial)
        #expect(report.dataGaps.map(\.section) == [.timeWeightedReturn])
    }

    @Test("Unavailable core portfolio sections prevent a complete report")
    func unavailablePortfolioSectionIsAGap() throws {
        let fixture = try AnalysisPipelineFixture()
        let state = fixture.ledger.analysisInputState
        let ledger = try LedgerSnapshot(
            portfolio: fixture.ledger.portfolio,
            exchangeRateBook: fixture.ledger.exchangeRateBook,
            reportingCurrency: fixture.ledger.reportingCurrency,
            analysisInputState: AnalysisInputState(
                transactions: state.transactions,
                voidedTransactionIDs: state.voidedTransactionIDs,
                completeTransactionHistoryAssetIDs:
                    state.completeTransactionHistoryAssetIDs,
                cashFlowProfile: nil,
                goals: state.goals,
                allocationPolicy: state.allocationPolicy,
                goalFundingPlans: state.goalFundingPlans,
                riskProfileVersion: state.riskProfileVersion
            ),
            revision: fixture.ledger.revision,
            updatedAt: fixture.ledger.updatedAt
        )

        let report = try AnalysisPipeline().run(
            ledger: ledger,
            referenceDate: pipelineReferenceDate,
            staleAfterDays: 30,
            evidence: fixture.evidence
        )

        #expect(report.status == .partial)
        #expect(report.dataGaps == [
            AnalysisReportDataGap(
                section: .financialHealth,
                reason: .calculationUnavailable
            )
        ])
    }

    @Test("Supplied evidence delegates to each deterministic engine and preserves windows")
    func suppliedEvidence() throws {
        let fixture = try AnalysisPipelineFixture()
        let report = try AnalysisPipeline().run(
            ledger: fixture.ledger,
            referenceDate: pipelineReferenceDate,
            staleAfterDays: 30,
            evidence: fixture.evidence
        )

        #expect(report.status == .complete)
        #expect(report.dataGaps.isEmpty)
        #expect(
            try requireEvidence(report.timeWeightedReturn)
                == ReturnEngine().timeWeightedReturn(
                    for: try #require(fixture.evidence.timeWeightedPeriods)
                )
        )
        let volatility = try requireEvidence(report.volatility)
        #expect(volatility.observationWindow?.start == pipelineMay)
        #expect(volatility.observationWindow?.end == pipelineReferenceDate)
        let contribution = try requireEvidence(report.riskContribution)
        #expect(contribution.observationWindow?.start == pipelineMay)
        #expect(contribution.observationWindow?.end == pipelineReferenceDate)
        #expect(contribution.formulaVersion == RiskContributionEngine.formulaVersion)
        let profitLoss = try requirePortfolioProfitLoss(report.portfolioAnalysis)
        #expect(profitLoss.map(\.assetID) == [pipelineCashID, pipelineStockID])
    }

    @Test("Critical quality issues degrade rather than erase independently available sections")
    func criticalQualityDegradesReport() throws {
        let fixture = try AnalysisPipelineFixture(missingStockValuation: true)
        let report = try AnalysisPipeline().run(
            ledger: fixture.ledger,
            referenceDate: pipelineReferenceDate,
            staleAfterDays: 30,
            evidence: .empty
        )

        #expect(report.status == .degraded)
        #expect(report.snapshot.qualityIssues.contains { issue in
            issue.severity == .critical && issue.kind == .missingValuation
        })
        #expect(report.timeWeightedReturn == .unavailable(reason: .notProvided))
    }

    @Test("Future valuations cannot hide stale as-of analysis evidence")
    func futureValuationDoesNotMaskStaleness() throws {
        let fixture = try AnalysisPipelineFixture(
            futureStockValuationMasksStale: true
        )
        let report = try AnalysisPipeline().run(
            ledger: fixture.ledger,
            referenceDate: pipelineReferenceDate,
            staleAfterDays: 30,
            evidence: .empty
        )

        #expect(report.snapshot.qualityIssues.contains { issue in
            issue.kind == .staleValuation && issue.entityID == pipelineStockID
        })
    }

    @Test("Snapshot rejects a reference instant before its captured ledger revision")
    func referenceBeforeLedger() throws {
        let fixture = try AnalysisPipelineFixture()
        #expect(throws: AnalysisSnapshotError.referencePredatesLedger) {
            try AnalysisPipeline().makeSnapshot(
                ledger: fixture.ledger,
                referenceDate: pipelineReferenceDate.addingTimeInterval(-1),
                staleAfterDays: 30,
                evidence: .empty
            )
        }
    }

    @Test("Snapshot rejects evidence observed after its reference instant")
    func futureEvidence() throws {
        let fixture = try AnalysisPipelineFixture()
        let evidence = try AnalysisEvidenceInput(
            timeWeightedPeriods: nil,
            moneyWeightedCashFlows: [
                try DatedCashFlow(
                    date: pipelineReferenceDate.addingTimeInterval(1),
                    amount: pipelineMoney("1")
                )
            ],
            volatility: nil,
            drawdown: nil,
            riskContribution: nil,
            stressTest: nil
        )

        #expect(throws: AnalysisSnapshotError.futureEvidence) {
            try AnalysisPipeline().makeSnapshot(
                ledger: fixture.ledger,
                referenceDate: pipelineReferenceDate,
                staleAfterDays: 30,
                evidence: evidence
            )
        }
    }

    @Test("Snapshot rejects future timestamps nested in risk and stress evidence")
    func nestedFutureEvidence() throws {
        let fixture = try AnalysisPipelineFixture()
        let risk = try #require(fixture.evidence.riskContribution)
        let riskSeries = try #require(risk.series.first)
        let futureRisk = try RiskContributionInput(
            series: [
                RiskAssetReturnSeries(
                    assetID: riskSeries.assetID,
                    basis: riskSeries.basis,
                    observations: [
                        try PeriodReturnObservation(
                            start: pipelineJune,
                            end: pipelineReferenceDate.addingTimeInterval(1),
                            returnRate: pipelineDecimal("0.01")
                        )
                    ]
                )
            ],
            weights: risk.weights,
            frequency: risk.frequency,
            scope: risk.scope,
            asOf: risk.asOf
        )
        let futureRiskEvidence = try AnalysisEvidenceInput(
            timeWeightedPeriods: nil,
            moneyWeightedCashFlows: nil,
            volatility: nil,
            drawdown: nil,
            riskContribution: futureRisk,
            stressTest: nil
        )
        #expect(throws: AnalysisSnapshotError.futureEvidence) {
            try AnalysisPipeline().makeSnapshot(
                ledger: fixture.ledger,
                referenceDate: pipelineReferenceDate,
                staleAfterDays: 30,
                evidence: futureRiskEvidence
            )
        }

        let stress = try #require(fixture.evidence.stressTest)
        let rate = try #require(stress.fxRates.first)
        let futureStress = try StressTestInput(
            reportingCurrency: stress.reportingCurrency,
            referenceDate: stress.referenceDate,
            assets: stress.assets,
            liabilities: stress.liabilities,
            cashFlow: stress.cashFlow,
            goals: stress.goals,
            fxRates: [
                StressFXRateEvidence(
                    sourceCurrency: rate.sourceCurrency,
                    reportingCurrency: rate.reportingCurrency,
                    reportingCurrencyPerSourceUnit: rate.reportingCurrencyPerSourceUnit,
                    asOf: pipelineReferenceDate.addingTimeInterval(1),
                    source: rate.source
                )
            ],
            scenario: stress.scenario
        )
        let futureStressEvidence = try AnalysisEvidenceInput(
            timeWeightedPeriods: nil,
            moneyWeightedCashFlows: nil,
            volatility: nil,
            drawdown: nil,
            riskContribution: nil,
            stressTest: futureStress
        )
        #expect(throws: AnalysisSnapshotError.futureEvidence) {
            try AnalysisPipeline().makeSnapshot(
                ledger: fixture.ledger,
                referenceDate: pipelineReferenceDate,
                staleAfterDays: 30,
                evidence: futureStressEvidence
            )
        }
    }

    @Test("Evidence construction and decoding enforce synchronous work budgets")
    func evidenceWorkBudgets() throws {
        let period = try ReturnSubperiod(
            start: pipelineMay,
            end: pipelineJune,
            openingValue: pipelineMoney("100"),
            closingValue: pipelineMoney("101"),
            netExternalCashFlow: pipelineMoney("0")
        )
        let oversized = Array(
            repeating: period,
            count: AnalysisEvidenceInput.maximumTimeWeightedPeriodCount + 1
        )
        #expect(throws: AnalysisEvidenceInputError.tooManyTimeWeightedPeriods(
            maximum: AnalysisEvidenceInput.maximumTimeWeightedPeriodCount,
            actual: oversized.count
        )) {
            try AnalysisEvidenceInput(
                timeWeightedPeriods: oversized,
                moneyWeightedCashFlows: nil,
                volatility: nil,
                drawdown: nil,
                riskContribution: nil,
                stressTest: nil
            )
        }

        let valid = try AnalysisEvidenceInput(
            timeWeightedPeriods: [period],
            moneyWeightedCashFlows: nil,
            volatility: nil,
            drawdown: nil,
            riskContribution: nil,
            stressTest: nil
        )
        var object = try #require(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(valid))
                as? [String: Any]
        )
        let encodedPeriod = try #require(
            (object["timeWeightedPeriods"] as? [[String: Any]])?.first
        )
        object["timeWeightedPeriods"] = Array(
            repeating: encodedPeriod,
            count: AnalysisEvidenceInput.maximumTimeWeightedPeriodCount + 1
        )
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(
                AnalysisEvidenceInput.self,
                from: JSONSerialization.data(withJSONObject: object)
            )
        }
    }

    @Test("Report Codable re-runs the pipeline and rejects derived tampering")
    func tamperResistance() throws {
        let fixture = try AnalysisPipelineFixture()
        let report = try AnalysisPipeline().run(
            ledger: fixture.ledger,
            referenceDate: pipelineReferenceDate,
            staleAfterDays: 30,
            evidence: fixture.evidence
        )
        let data = try JSONEncoder().encode(report)
        #expect(try JSONDecoder().decode(DeterministicAnalysisReport.self, from: data) == report)

        var object = try #require(
            JSONSerialization.jsonObject(with: data) as? [String: Any]
        )
        object["status"] = "partial"
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(
                DeterministicAnalysisReport.self,
                from: JSONSerialization.data(withJSONObject: object)
            )
        }

        var formulaObject = try #require(
            JSONSerialization.jsonObject(with: data) as? [String: Any]
        )
        var snapshot = try #require(formulaObject["snapshot"] as? [String: Any])
        var manifest = try #require(snapshot["formulaManifest"] as? [[String: Any]])
        manifest[0]["version"] = "tampered-formula"
        snapshot["formulaManifest"] = manifest
        formulaObject["snapshot"] = snapshot
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(
                DeterministicAnalysisReport.self,
                from: JSONSerialization.data(withJSONObject: formulaObject)
            )
        }

        let timeWeightedResult = try requireEvidence(report.timeWeightedReturn)
        var timeWeightedValue = try #require(
            JSONSerialization.jsonObject(
                with: JSONEncoder().encode(timeWeightedResult)
            ) as? [String: Any]
        )
        let encodedPeriod = try #require(
            (timeWeightedValue["orderedPeriods"] as? [[String: Any]])?.first
        )
        timeWeightedValue["orderedPeriods"] = Array(
            repeating: encodedPeriod,
            count: ReturnEngine.maximumTimeWeightedPeriodCount + 1
        )
        var rejectionDescription: String?
        do {
            _ = try JSONDecoder().decode(
                TimeWeightedReturnResult.self,
                from: JSONSerialization.data(withJSONObject: timeWeightedValue)
            )
        } catch let DecodingError.dataCorrupted(context) {
            rejectionDescription = context.debugDescription
        } catch {
            rejectionDescription = String(describing: error)
        }
        #expect(rejectionDescription?.contains("limit") == true)

        var portfolioObject = try #require(
            JSONSerialization.jsonObject(
                with: JSONEncoder().encode(report.portfolioAnalysis)
            ) as? [String: Any]
        )
        var profitLossSection = try #require(
            portfolioObject["profitLoss"] as? [String: Any]
        )
        var profitLossValues = try #require(
            profitLossSection["value"] as? [[String: Any]]
        )
        var firstProfitLoss = try #require(profitLossValues.first)
        let encodedTransaction = try #require(
            (firstProfitLoss["orderedTransactions"] as? [[String: Any]])?.first
        )
        firstProfitLoss["orderedTransactions"] = [
            encodedTransaction,
            encodedTransaction
        ]
        profitLossValues[0] = firstProfitLoss
        profitLossSection["value"] = profitLossValues
        portfolioObject["profitLoss"] = profitLossSection
        rejectionDescription = nil
        do {
            _ = try JSONDecoder().decode(
                PortfolioAnalysisResult.self,
                from: JSONSerialization.data(withJSONObject: portfolioObject)
            )
        } catch let DecodingError.dataCorrupted(context) {
            rejectionDescription = context.debugDescription
        } catch {
            rejectionDescription = String(describing: error)
        }
        #expect(rejectionDescription?.contains("limit") == true)
    }

    @Test("Canonical report JSON is byte-stable across equivalent input ordering")
    func stableJSON() throws {
        let forward = try AnalysisPipelineFixture()
        let reversed = try AnalysisPipelineFixture(reversed: true)
        let first = try AnalysisPipeline().run(
            ledger: forward.ledger,
            referenceDate: pipelineReferenceDate,
            staleAfterDays: 30,
            evidence: forward.evidence
        )
        let second = try AnalysisPipeline().run(
            ledger: reversed.ledger,
            referenceDate: pipelineReferenceDate,
            staleAfterDays: 30,
            evidence: reversed.evidence
        )

        #expect(first == second)
        #expect(
            try first.canonicalJSONData()
                == second.canonicalJSONData()
        )
    }

    @Test("Canonical report matches the version-one golden digest")
    func goldenReportDigest() throws {
        let fixture = try AnalysisPipelineFixture()
        let report = try AnalysisPipeline().run(
            ledger: fixture.ledger,
            referenceDate: pipelineReferenceDate,
            staleAfterDays: 30,
            evidence: fixture.evidence
        )
        let digest = SHA256.hash(data: try report.canonicalJSONData())
            .map { String(format: "%02x", $0) }
            .joined()

        #expect(
            digest
                == "9a58f6531c379ff12eefa96183650d1d2940929cf00332079070e4df75a6e36d"
        )
    }

    @Test("Canonical evidence ordering is total even for colliding invalid intervals")
    func collidingEvidenceOrdering() throws {
        let fixture = try AnalysisPipelineFixture()
        let firstPeriod = try ReturnSubperiod(
            start: pipelineMay,
            end: pipelineJune,
            openingValue: pipelineMoney("100"),
            closingValue: pipelineMoney("110"),
            netExternalCashFlow: pipelineMoney("0")
        )
        let secondPeriod = try ReturnSubperiod(
            start: pipelineMay,
            end: pipelineJune,
            openingValue: pipelineMoney("100"),
            closingValue: pipelineMoney("90"),
            netExternalCashFlow: pipelineMoney("0")
        )
        let forward = try AnalysisEvidenceInput(
            timeWeightedPeriods: [firstPeriod, secondPeriod],
            moneyWeightedCashFlows: nil,
            volatility: nil,
            drawdown: nil,
            riskContribution: nil,
            stressTest: nil
        )
        let reversed = try AnalysisEvidenceInput(
            timeWeightedPeriods: [secondPeriod, firstPeriod],
            moneyWeightedCashFlows: nil,
            volatility: nil,
            drawdown: nil,
            riskContribution: nil,
            stressTest: nil
        )

        let first = try AnalysisPipeline().run(
            ledger: fixture.ledger,
            referenceDate: pipelineReferenceDate,
            staleAfterDays: 30,
            evidence: forward
        )
        let second = try AnalysisPipeline().run(
            ledger: fixture.ledger,
            referenceDate: pipelineReferenceDate,
            staleAfterDays: 30,
            evidence: reversed
        )

        #expect(first == second)
        #expect(try first.canonicalJSONData() == second.canonicalJSONData())
    }

    @Test("Risk-contribution evidence is canonical before snapshot binding")
    func riskContributionEvidenceOrdering() throws {
        let fixture = try AnalysisPipelineFixture()
        let original = try #require(fixture.evidence.riskContribution)
        let reversedSeries = try original.series.reversed().map { item in
            try RiskAssetReturnSeries(
                assetID: item.assetID,
                basis: item.basis,
                observations: Array(item.observations.reversed())
            )
        }
        let reversedInput = try RiskContributionInput(
            series: reversedSeries,
            weights: Array(original.weights.reversed()),
            frequency: original.frequency,
            scope: original.scope,
            asOf: original.asOf
        )
        let reversedEvidence = try AnalysisEvidenceInput(
            timeWeightedPeriods: fixture.evidence.timeWeightedPeriods,
            moneyWeightedCashFlows: fixture.evidence.moneyWeightedCashFlows,
            volatility: fixture.evidence.volatility,
            drawdown: fixture.evidence.drawdown,
            riskContribution: reversedInput,
            stressTest: fixture.evidence.stressTest
        )

        let first = try AnalysisPipeline().run(
            ledger: fixture.ledger,
            referenceDate: pipelineReferenceDate,
            staleAfterDays: 30,
            evidence: fixture.evidence
        )
        let second = try AnalysisPipeline().run(
            ledger: fixture.ledger,
            referenceDate: pipelineReferenceDate,
            staleAfterDays: 30,
            evidence: reversedEvidence
        )

        #expect(first == second)
        #expect(try first.canonicalJSONData() == second.canonicalJSONData())
    }
}

private func requirePortfolioProfitLoss(
    _ result: PortfolioAnalysisResult
) throws -> [ProfitLossResult] {
    guard case let .available(values) = result.profitLoss else {
        throw AnalysisPipelineTestFailure.expectedAvailable
    }
    return values
}
