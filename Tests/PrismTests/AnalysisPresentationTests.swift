import Foundation
import Testing
@testable import Prism

private let presentationReferenceDate = Date(timeIntervalSince1970: 1_767_225_600)
private let presentationGoalID = UUID(
    uuidString: "60000000-0000-0000-0000-000000000001"
)!

private struct AnalysisFixedClock: AppClock {
    let value: Date

    func now() -> Date { value }
}

private func presentationMoney(
    _ amount: Decimal,
    currency: Currency = .cny
) throws -> Money {
    try Money(amount, currency: currency)
}

private func presentationLedger(monthlyIncome: Decimal = 10_000) throws
    -> LedgerSnapshot {
    let base = try PreviewData.sampleSnapshot()
    let cashFlow = try CashFlowProfile(
        currency: .cny,
        stableMonthlyIncome: presentationMoney(monthlyIncome),
        variableMonthlyIncome: presentationMoney(0),
        necessaryFixedMonthlyExpenses: presentationMoney(3_000),
        discretionaryFixedMonthlyExpenses: presentationMoney(1_000),
        necessaryVariableMonthlyExpenses: presentationMoney(1_000),
        discretionaryVariableMonthlyExpenses: presentationMoney(500),
        monthlyDebtPayments: presentationMoney(500),
        asOf: presentationReferenceDate
    )
    let goal = try FinancialGoal(
        id: presentationGoalID,
        name: "应急储备",
        kind: .emergencyFund,
        targetAmount: presentationMoney(60_000),
        preparedAmount: presentationMoney(12_000),
        targetDate: FinancialDate(year: 2027, month: 1, day: 1),
        priority: .high,
        acceptableDelayDays: 30
    )
    let plan = try GoalFundingPlan(
        goalID: goal.id,
        monthlyContribution: presentationMoney(2_000),
        startsOn: FinancialDate(year: 2026, month: 2, day: 1)
    )
    let policy = try AllocationPolicy(
        id: UUID(uuidString: "60000000-0000-0000-0000-000000000002")!,
        effectiveAt: presentationReferenceDate,
        ranges: [
            CategoryAllocationRange(
                category: .cash,
                minimumWeight: 0.2,
                targetWeight: 0.35,
                maximumWeight: 0.5
            ),
            CategoryAllocationRange(
                category: .fund,
                minimumWeight: 0.35,
                targetWeight: 0.65,
                maximumWeight: 0.8
            )
        ]
    )
    let state = try AnalysisInputState(
        cashFlowProfile: cashFlow,
        goals: [goal],
        allocationPolicy: policy,
        goalFundingPlans: [plan]
    )
    let ledger = try LedgerSnapshot(
        portfolio: base.portfolio,
        exchangeRateBook: base.exchangeRateBook,
        reportingCurrency: base.reportingCurrency,
        analysisInputState: state,
        revision: base.revision,
        updatedAt: base.updatedAt
    )
    return ledger
}

private func presentationReport(monthlyIncome: Decimal = 10_000) throws
    -> DeterministicAnalysisReport {
    try AnalysisPipeline().run(
        ledger: presentationLedger(monthlyIncome: monthlyIncome),
        referenceDate: presentationReferenceDate,
        staleAfterDays: 30,
        evidence: .empty
    )
}

@Suite("Analysis presentation")
struct AnalysisPresentationTests {
    @Test("Status and data gaps stay explicit and deterministically ordered")
    func statusAndGaps() throws {
        let presentation = AnalysisPresenter().present(
            try presentationReport()
        )

        #expect(presentation.status.severity == .warning)
        #expect(presentation.status.title == "分析数据待补充")
        #expect(presentation.gaps.map(\.section) == [
            .profitLoss,
            .timeWeightedReturn,
            .moneyWeightedReturn,
            .volatility,
            .drawdown,
            .riskContribution,
            .stressTest
        ])
        #expect(presentation.gaps.allSatisfy { !$0.explanation.isEmpty })
        #expect(presentation.returnsAndRisk.metrics.map(\.id) == [
            "timeWeightedReturn",
            "moneyWeightedReturn",
            "volatility",
            "drawdown",
            "riskContribution"
        ])
        #expect(
            presentation.returnsAndRisk.metrics.allSatisfy {
                !$0.display.isAvailable && !$0.display.text.isEmpty
            }
        )
        #expect(presentation.stress.display.isAvailable == false)
        #expect(presentation.completeness.map(\.title) == [
            "必填", "选填（增强分析）",
        ])
        #expect(presentation.completeness.first?.isComplete == true)
        #expect(presentation.completeness.last?.missingItems.count == 7)
    }

    @Test("Health metrics preserve formula order and explain unavailable values")
    func healthMetrics() throws {
        let available = AnalysisPresenter().present(try presentationReport())
        #expect(available.healthMetrics.map(\.id) == FinancialHealthMetricID.allCases)
        #expect(available.healthMetrics.allSatisfy { $0.display.isAvailable })
        #expect(available.healthMetrics.allSatisfy { !$0.formulaExplanation.isEmpty })
        #expect(available.healthMetrics.allSatisfy { $0.statusTitle == "已计算" })
        #expect(
            available.financialHealthGuidance
                == "4 项指标已按当前账本与现金流计算，无需再次评估；修改并保存数据后会自动更新。"
        )
        #expect(available.financialHealthActionTitle == "修改现金流")

        let zeroIncome = AnalysisPresenter().present(
            try presentationReport(monthlyIncome: 0)
        )
        let debtService = try #require(
            zeroIncome.healthMetrics.first { $0.id == .debtServicePressure }
        )
        #expect(debtService.severity == .warning)
        #expect(debtService.statusTitle == "需补数据")
        #expect(
            debtService.display
                == .unavailable(explanation: "没有可用月收入，无法计算该比例。")
        )
        #expect(
            zeroIncome.financialHealthGuidance
                == "2 项指标缺少可计算输入。查看指标原因，补齐并保存后会自动更新，无需重新生成云端报告。"
        )
        #expect(zeroIncome.financialHealthActionTitle == "补充现金流")
    }

    @Test("Concentration and rebalancing charts use stable financial order")
    func deterministicCharts() throws {
        let presentation = AnalysisPresenter().present(try presentationReport())

        #expect(presentation.concentration.map(\.label) == ["基金", "现金"])
        #expect(
            presentation.concentration.map(\.value)
                == presentation.concentration.map(\.value).sorted(by: >)
        )
        #expect(presentation.rebalancing.map(\.category) == AssetCategory.allCases)
    }

    @Test("Goal status maps domain outcomes to honest severity and amounts")
    func goals() throws {
        let presentation = AnalysisPresenter().present(try presentationReport())
        let goal = try #require(presentation.goals.first)

        #expect(goal.id == presentationGoalID)
        #expect(goal.name == "应急储备")
        #expect(goal.severity == .critical)
        #expect(goal.statusTitle == "计划不足")
        let expectedGap = try presentationMoney(48_000)
        #expect(goal.fundingGap == expectedGap)
        #expect(goal.suggestedMonthlyContribution != nil)
    }

    @Test("Stress presentation exposes decision-critical outputs")
    func stressOutputs() throws {
        let ledger = try presentationLedger()
        let stressInput = try StressInputFactory().make(
            snapshot: ledger,
            referenceDate: presentationReferenceDate,
            durationMonths: 12,
            marketDeclineRate: 0.2,
            incomeReductionRate: 0.1,
            expenseIncreaseRate: 0.1,
            foreignCurrencyChangeRate: -0.1,
            realEstateDeclineRate: 0.15,
            interestRateBasisPoints: nil,
            immediateExpenseText: "5000"
        )
        let report = try AnalysisPipeline().run(
            ledger: ledger,
            referenceDate: presentationReferenceDate,
            staleAfterDays: 30,
            evidence: AnalysisEvidenceInput(
                timeWeightedPeriods: nil,
                moneyWeightedCashFlows: nil,
                volatility: nil,
                drawdown: nil,
                riskContribution: nil,
                stressTest: stressInput
            )
        )
        let stress = AnalysisPresenter().present(report).stress

        #expect(stress.display.isAvailable)
        #expect(stress.metrics.map(\.id) == [
            "liquidityChange",
            "immediateLiquidityShortfall",
            "nominalGoalGap",
            "maximumSustainableDuration",
            "lifestyleRunway",
            "debtServicePressure"
        ])
        #expect(stress.metrics.allSatisfy { !$0.display.text.isEmpty })
        #expect(stress.assumptions.contains { $0.contains("持续时间") })
        #expect(stress.assumptions.contains { $0.contains("价格下降") })
    }

    @Test("Complete validation fixture fills every local analysis module")
    func completeValidationFixture() throws {
        let ledger = try PreviewData.completeAnalysisSnapshot()
        let evidence = try PreviewData.completeAnalysisEvidence(
            snapshot: ledger,
            referenceDate: PreviewData.completeAnalysisReferenceDate
        )
        let report = try AnalysisPipeline().run(
            ledger: ledger,
            referenceDate: PreviewData.completeAnalysisReferenceDate,
            staleAfterDays: 30,
            evidence: evidence
        )
        let presentation = AnalysisPresenter().present(report)
        #expect(report.status == .complete)
        #expect(report.dataGaps.isEmpty)
        #expect(presentation.completeness.allSatisfy { $0.isComplete })
        #expect(presentation.healthMetrics.count ==
            FinancialHealthMetricID.allCases.count)
        #expect(presentation.healthMetrics.allSatisfy {
            $0.display.isAvailable
        })
        #expect(presentation.goals.count == 1)
        #expect(presentation.goals.allSatisfy {
            $0.fundingGap != nil
                && $0.suggestedMonthlyContribution != nil
        })
        #expect(presentation.returnsAndRisk.metrics.allSatisfy {
            $0.display.isAvailable
        })
        #expect(presentation.returnsAndRisk.riskContributions.count == 2)
        #expect(presentation.profitLoss.count == 3)
        #expect(presentation.profitLoss.allSatisfy { $0.total.isAvailable })
        #expect(presentation.concentration.map(\.category) == [.bond, .fund, .cash])
        #expect(!presentation.rebalancing.isEmpty)
        #expect(presentation.stress.display.isAvailable)
        #expect(presentation.stress.dataGapCount == 0)
        #expect(presentation.stress.assumptions.count >= 5)
        let baseline = try #require(
            ledger.monthEndBaselineHistory.baselines.last
        )
        #expect(baseline.status == .complete)
        #expect(
            ledger.expectedCashEventHistory.latest.count == 3
        )
        let forecast = try #require(
            ledger.cashSafetyForecastHistory.forecasts.last
        )
        #expect(forecast.baselineID == baseline.id)
        #expect(forecast.eventVersionIDs.count == 3)
        #expect(forecast.gaps.isEmpty)
        let scenario = try #require(
            ledger.longTermWealthHistory.scenarios.last
        )
        let projection = try #require(
            ledger.longTermWealthHistory.projections.last
        )
        #expect(
            ledger.longTermWealthHistory
                .primaryScenarioVersionID == scenario.id
        )
        #expect(
            projection.scenarioVersionID == scenario.id
        )
        #expect(projection.annual.count == 31)
        #expect(
            !projection.gaps.contains(.baselineIncomplete)
        )
    }

    @Test("Debug seed survives store restore and remains fully analyzable")
    @MainActor
    func debugSeedRestore() async throws {
        let now = PreviewData.completeAnalysisReferenceDate
        let empty = try LedgerSnapshot(
            portfolio: Portfolio(),
            exchangeRateBook: ExchangeRateBook(
                rates: [],
                snapshotDate: now
            ),
            reportingCurrency: .cny,
            revision: 0,
            updatedAt: now.addingTimeInterval(-60)
        )
        let store = AppStore(
            repository:
                InMemoryLedgerRepository(snapshot: empty),
            clock: AnalysisFixedClock(value: now)
        )
        await store.load()
        let fixture = try PreviewData
            .completeAnalysisSnapshot()

        #expect(
            await store.restoreLedger(
                from: fixture
            )
        )
        let saved = try #require(store.snapshot)
        #expect(saved.revision == 1)
        #expect(
            saved.cashSafetyForecastHistory
                .forecasts.count == 1
        )
        #expect(
            saved.longTermWealthHistory
                .projections.count == 1
        )

        let report = try AnalysisPipeline().run(
            ledger: saved,
            referenceDate: now,
            staleAfterDays: 30,
            evidence:
                PreviewData.completeAnalysisEvidence(
                    snapshot: saved,
                    referenceDate: now
                )
        )
        #expect(report.status == .complete)
        #expect(report.dataGaps.isEmpty)
    }
}
