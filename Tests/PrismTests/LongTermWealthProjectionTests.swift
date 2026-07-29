import Foundation
import Testing
@testable import Prism

@Suite("Deterministic long-term wealth planning")
struct LongTermWealthProjectionTests {
    @Test("Scenario versions retain an optional risk-profile reference and migrate older data")
    func riskProfileReferenceRoundTrip() throws {
        let baseline = try makeBaseline(
            balances: [.cash: 100]
        )
        let riskProfileID = UUID()
        let scenario = try makeScenario(
            baseline: baseline,
            riskProfileVersionID:
                riskProfileID
        )
        let encoded = try JSONEncoder()
            .encode(scenario)
        #expect(
            try JSONDecoder().decode(
                LongTermScenarioVersion.self,
                from: encoded
            ).riskProfileVersionID
                == riskProfileID
        )

        var legacy = try #require(
            JSONSerialization.jsonObject(
                with: encoded
            ) as? [String: Any]
        )
        legacy.removeValue(
            forKey:
                "riskProfileVersionID"
        )
        let legacyData =
            try JSONSerialization.data(
                withJSONObject: legacy
            )
        #expect(
            try JSONDecoder().decode(
                LongTermScenarioVersion.self,
                from: legacyData
            ).riskProfileVersionID == nil
        )
    }

    private let cutoff = try! FinancialDate(
        year: 2026,
        month: 12,
        day: 31
    )
    private let createdAt = Date(
        timeIntervalSince1970: 1_799_020_800
    ) // 2027-01-02 UTC

    @Test("Annual cash-flow order and nominal/real values are deterministic")
    func deterministicAnnualOrder() throws {
        let baseline = try makeBaseline(
            balances: [.cash: 1_000]
        )
        let scenario = try makeScenario(
            baseline: baseline,
            endAge: 42,
            monthlyContribution: 10,
            retirementMonthlySpending: 20,
            monthlyPensionIncome: 5
        )

        let projection = try LongTermProjectionEngine()
            .project(
                scenario: scenario,
                baseline: baseline,
                sourceLedgerRevision: 7,
                generatedAt: createdAt
            )

        #expect(projection.annual.map(\.calendarYear)
            == [2026, 2027, 2028])
        #expect(projection.annual.map {
            $0.nominalNetWorth.amount
        } == [1_000, 1_120, 940])
        #expect(
            projection.retirementNominalNetWorth.amount
                == 940
        )
        #expect(projection.endingRealNetWorth.amount == 940)
        #expect(projection.earliestShortfallYear == nil)
        #expect(
            projection.gaps
                == [.staticLiabilityAssumption]
        )
    }

    @Test("Natural drift and periodic rebalancing remain simulation-only")
    func allocationEvolution() throws {
        let baseline = try makeBaseline(
            balances: [.cash: 50, .stock: 50]
        )
        let policy = try AllocationPolicy(
            effectiveAt: cutoff.utcStartDate,
            ranges: [
                CategoryAllocationRange(
                    category: .cash,
                    minimumWeight: 0.4,
                    targetWeight: 0.5,
                    maximumWeight: 0.6
                ),
                CategoryAllocationRange(
                    category: .stock,
                    minimumWeight: 0.4,
                    targetWeight: 0.5,
                    maximumWeight: 0.6
                ),
            ]
        )
        let returns = try [
            LongTermCategoryReturn(
                category: .cash,
                annualNominalRate: 0
            ),
            LongTermCategoryReturn(
                category: .stock,
                annualNominalRate: 1
            ),
        ]
        let drift = try makeScenario(
            baseline: baseline,
            endAge: 42,
            categoryReturns: returns
        )
        let rebalanced = try makeScenario(
            baseline: baseline,
            endAge: 42,
            categoryReturns: returns,
            allocation: LongTermAllocationEvolution(
                kind: .periodicRebalancing,
                allocationPolicy: policy,
                rebalanceIntervalYears: 1
            )
        )

        let driftResult = try project(
            drift,
            baseline: baseline
        )
        let rebalancedResult = try project(
            rebalanced,
            baseline: baseline
        )

        #expect(
            driftResult.annual[1]
                .categoryBalances[.stock]?.amount == 100
        )
        #expect(
            driftResult.annual[1]
                .categoryBalances[.cash]?.amount == 50
        )
        #expect(
            rebalancedResult.annual[1]
                .categoryBalances[.stock]?.amount == 75
        )
        #expect(
            rebalancedResult.annual[1]
                .categoryBalances[.cash]?.amount == 75
        )
        #expect(
            rebalancedResult.annual[1]
                .simulatedRebalance
        )
    }

    @Test("Long multi-category contributions preserve exact annual totals")
    func longMultiCategoryContributions() throws {
        let baseline = try makeBaseline(
            balances: [
                .cash: 115_000,
                .fund: 165_600,
                .bond: 204_000,
            ]
        )
        let scenario = try makeScenario(
            baseline: baseline,
            endAge: 70,
            retirementDate: FinancialDate(
                year: 2046,
                month: 1,
                day: 1
            ),
            monthlyContribution: 8_000,
            categoryReturns: [
                LongTermCategoryReturn(
                    category: .cash,
                    annualNominalRate: 0
                ),
                LongTermCategoryReturn(
                    category: .fund,
                    annualNominalRate: 0
                ),
                LongTermCategoryReturn(
                    category: .bond,
                    annualNominalRate: 0
                ),
            ]
        )

        let projection = try project(
            scenario,
            baseline: baseline
        )

        #expect(projection.annual.count == 31)
        #expect(
            projection.annual.allSatisfy { point in
                point.categoryBalances.keys
                    .sorted {
                        $0.rawValue < $1.rawValue
                    }.reduce(Decimal.zero) {
                        $0 + point.categoryBalances[
                            $1
                        ]!.amount
                    }
                    == point.nominalAssets.amount
            }
        )
    }

    @Test("Goals use only the frozen remaining gap and reject retirement duplication")
    func goalBoundaries() throws {
        let baseline = try makeBaseline(
            balances: [.cash: 1_000]
        )
        let goal = try FinancialGoal(
            name: "Education",
            kind: .education,
            targetAmount: Money(300, currency: .cny),
            preparedAmount: Money(
                100,
                currency: .cny
            ),
            targetDate: FinancialDate(
                year: 2028,
                month: 6,
                day: 1
            ),
            priority: .high,
            acceptableDelayDays: 0
        )
        let assumption = try LongTermGoalAssumption(
            goal: goal,
            fundingMode: .lumpSum
        )
        let scenario = try makeScenario(
            baseline: baseline,
            endAge: 42,
            goals: [assumption]
        )
        let result = try project(
            scenario,
            baseline: baseline
        )

        #expect(
            result.annual.last?
                .annualGoalSpending.amount == 200
        )
        #expect(
            result.endingNominalNetWorth.amount == 800
        )

        let retirement = try FinancialGoal(
            name: "Retirement",
            kind: .retirement,
            targetAmount: Money(1, currency: .cny),
            preparedAmount: Money.zero(currency: .cny),
            targetDate: FinancialDate(
                year: 2028,
                month: 1,
                day: 1
            ),
            priority: .critical,
            acceptableDelayDays: 0
        )
        #expect(throws: LongTermWealthError.invalidGoal) {
            try LongTermGoalAssumption(
                goal: retirement,
                fundingMode: .lumpSum
            )
        }
        #expect(throws: LongTermWealthError.self) {
            try makeScenario(
                baseline: baseline,
                goals: [assumption, assumption]
            )
        }
    }

    @Test("Funding solver returns a bounded Decimal interval and explicit terminal states")
    func fundingSolver() throws {
        let baseline = try makeBaseline(
            balances: [.cash: 1_000]
        )
        let scenario = try makeScenario(
            baseline: baseline,
            endAge: 43,
            retirementMonthlySpending: 100
        )
        let solved = try LongTermFundingCoverageSolver()
            .solve(
                scenario: scenario,
                baseline: baseline,
                sourceLedgerRevision: 7,
                generatedAt: createdAt,
                maximumMonthlyContribution: Money(
                    500,
                    currency: .cny
                ),
                tolerance: Money(
                    0.01,
                    currency: .cny
                )
            )
        let lower = try #require(
            solved.coverage
                .requiredMonthlyLowerBound?.amount
        )
        let upper = try #require(
            solved.coverage
                .requiredMonthlyUpperBound?.amount
        )
        #expect(solved.coverage.status == .solved)
        #expect(lower < upper)
        #expect(upper - lower <= 0.01)
        #expect(solved.coverage.iterations <= 128)

        let unreachable = try LongTermFundingCoverageSolver()
            .solve(
                scenario: scenario,
                baseline: baseline,
                sourceLedgerRevision: 7,
                generatedAt: createdAt,
                maximumMonthlyContribution: Money(
                    1,
                    currency: .cny
                ),
                tolerance: Money(
                    0.01,
                    currency: .cny
                )
            )
        #expect(unreachable.coverage.status == .unreachable)
        #expect(
            unreachable.coverage
                .requiredMonthlyUpperBound == nil
        )
    }

    @Test("Negative returns, high inflation, and a 100-year horizon remain bounded")
    func extremesAndPerformance() throws {
        let baseline = try makeBaseline(
            balances: [.cash: 1_000]
        )
        let negative = try makeScenario(
            baseline: baseline,
            endAge: 42,
            categoryReturns: [
                LongTermCategoryReturn(
                    category: .cash,
                    annualNominalRate: -0.5
                )
            ],
            inflation: 0.5
        )
        let result = try project(
            negative,
            baseline: baseline
        )
        #expect(
            result.annual.map {
                $0.nominalNetWorth.amount
            } == [1_000, 500, 250]
        )
        #expect(
            (result.annual.last?
                .realNetWorth.amount ?? 0) > 111
        )
        #expect(
            (result.annual.last?
                .realNetWorth.amount ?? 0) < 112
        )

        let century = try makeScenario(
            baseline: baseline,
            endAge: 120,
            currentAge: 20,
            categoryReturns: [
                LongTermCategoryReturn(
                    category: .cash,
                    annualNominalRate: 0.02
                )
            ]
        )
        let clock = ContinuousClock()
        let start = clock.now
        let centuryResult = try project(
            century,
            baseline: baseline
        )
        let elapsed = start.duration(to: clock.now)
        #expect(centuryResult.annual.count == 101)
        #expect(
            centuryResult.annual.last?.age == 120
        )
        if PerformanceAssertionGate.isEnabled {
            #expect(elapsed < .milliseconds(250))
        }
    }

    @Test("Primary scenario reaches Dashboard, reminder, and frozen report surfaces")
    func reviewLoopSurfaces() throws {
        let baseline = try makeBaseline(
            balances: [.cash: 1_000]
        )
        let scenario = try makeScenario(
            baseline: baseline,
            endAge: 43,
            retirementMonthlySpending: 100
        )
        let projection = try project(
            scenario,
            baseline: baseline
        )
        let history = try LongTermWealthHistory(
            scenarios: [scenario],
            projections: [projection],
            primaryScenarioVersionID: scenario.id
        )
        let ledger = try LedgerSnapshot(
            portfolio: Portfolio(),
            exchangeRateBook: ExchangeRateBook(
                rates: [],
                snapshotDate: createdAt
            ),
            reportingCurrency: .cny,
            monthEndBaselineHistory:
                MonthEndBaselineHistory(
                    baselines: [baseline]
                ),
            longTermWealthHistory: history,
            revision: 7,
            updatedAt: createdAt
        )

        let dashboard = DashboardPresenter()
            .present(
                ledger,
                referenceDate: createdAt
            )
        #expect(
            dashboard.longTerm?.scenarioVersionID
                == scenario.id
        )
        #expect(
            dashboard.longTerm?.baselineCutoff
                == baseline.cutoff
        )

        let later = createdAt.addingTimeInterval(
            400 * 86_400
        )
        let reminders = FinancialReminderEngine()
            .evaluate(
                ledger: ledger,
                referenceDate: later,
                timeZone:
                    TimeZone(secondsFromGMT: 0)!
            )
        #expect(reminders.contains {
            $0.kind == .longTermBaselineStale
                && $0.entityID == scenario.id
        })
        #expect(reminders.contains {
            $0.kind == .longTermScenarioReview
                && $0.entityID == scenario.id
        })
        #expect(reminders.contains {
            $0.kind == .longTermShortfall
                && $0.entityID == scenario.id
        })

        let report = try PeriodicReportGenerator(
            timeZone: TimeZone(secondsFromGMT: 0)!
        ).generate(
            kind: .annual,
            ledger: ledger,
            generatedAt:
                createdAt.addingTimeInterval(60),
            baseline: nil
        )
        #expect(
            report.longTermFact?.projectionID
                == projection.id
        )
        #expect(
            report.longTermFact?
                .comparisonMode == nil
        )
        let markdown = try #require(
            String(
                data:
                    PeriodicReportMarkdownExporter()
                        .export(report),
                encoding: .utf8
            )
        )
        #expect(markdown.contains("长期财富覆盖"))
        #expect(
            markdown.contains(
                projection.id.uuidString
            )
        )
    }

    @Test(
        "Dashboard follows the primary scenario instead of a newer non-primary projection"
    )
    func dashboardUsesPrimaryScenarioProjection()
        throws
    {
        let baseline = try makeBaseline(
            balances: [.cash: 1_000]
        )
        let primary = try makeScenario(
            baseline: baseline,
            name: "Primary A",
            retirementMonthlySpending: 100
        )
        let alternative = try makeScenario(
            baseline: baseline,
            name: "Alternative B",
            createdAt:
                createdAt.addingTimeInterval(2)
        )
        let primaryProjection = try project(
            primary,
            baseline: baseline,
            generatedAt:
                createdAt.addingTimeInterval(1)
        )
        let alternativeProjection = try project(
            alternative,
            baseline: baseline,
            generatedAt:
                createdAt.addingTimeInterval(3)
        )
        let shortfallYear = try #require(
            primaryProjection
                .earliestShortfallYear
        )
        #expect(
            alternativeProjection
                .earliestShortfallYear == nil
        )
        let history = try LongTermWealthHistory(
            scenarios: [
                primary,
                alternative,
            ],
            projections: [
                primaryProjection,
                alternativeProjection,
            ],
            primaryScenarioVersionID:
                primary.id
        )
        #expect(
            history.projections.last?.id
                == alternativeProjection.id
        )
        let updatedAt =
            createdAt.addingTimeInterval(3)
        let ledger = try LedgerSnapshot(
            portfolio: Portfolio(),
            exchangeRateBook:
                ExchangeRateBook(
                    rates: [],
                    snapshotDate: updatedAt
                ),
            reportingCurrency: .cny,
            monthEndBaselineHistory:
                MonthEndBaselineHistory(
                    baselines: [baseline]
                ),
            longTermWealthHistory: history,
            revision: 7,
            updatedAt: updatedAt
        )

        let dashboard =
            DashboardPresenter().present(
                ledger,
                referenceDate: updatedAt
            )

        #expect(
            dashboard.longTerm?
                .scenarioVersionID
                == primary.id
        )
        #expect(
            dashboard.longTerm?.status
                == .shortfall(shortfallYear)
        )
    }

    @Test(
        "Dashboard prioritizes incomplete primary projection evidence over positive amounts",
        arguments: [
            LongTermProjectionGap
                .baselineIncomplete,
            LongTermProjectionGap
                .unconvertedBaselineFacts,
        ]
    )
    func dashboardPrioritizesIncompleteEvidence(
        gap: LongTermProjectionGap
    ) throws {
        let baseline =
            try makePositiveBaseline(
                with: gap
            )
        let primary = try makeScenario(
            baseline: baseline,
            name: "Primary A"
        )
        let incompleteProjection = try project(
            primary,
            baseline: baseline
        )
        #expect(
            incompleteProjection
                .earliestShortfallYear == nil
        )
        #expect(
            incompleteProjection
                .retirementRealNetWorth
                .amount > .zero
        )
        #expect(
            incompleteProjection.gaps
                .contains(gap)
        )
        let history = try LongTermWealthHistory(
            scenarios: [primary],
            projections:
                [incompleteProjection],
            primaryScenarioVersionID:
                primary.id
        )
        let ledger = try LedgerSnapshot(
            portfolio: Portfolio(),
            exchangeRateBook:
                ExchangeRateBook(
                    rates: [],
                    snapshotDate: createdAt
                ),
            reportingCurrency: .cny,
            monthEndBaselineHistory:
                MonthEndBaselineHistory(
                    baselines: [baseline]
                ),
            longTermWealthHistory: history,
            revision: 7,
            updatedAt: createdAt
        )

        let dashboard =
            DashboardPresenter().present(
                ledger,
                referenceDate: createdAt
            )

        #expect(
            dashboard.longTerm?
                .scenarioVersionID
                == primary.id
        )
        #expect(
            dashboard.longTerm?.status
                == .incomplete
        )
        let report = try
            PeriodicReportGenerator(
                timeZone: .gmt
            ).generate(
                kind: .annual,
                ledger: ledger,
                generatedAt:
                    createdAt
                        .addingTimeInterval(60),
                baseline: nil
            )
        #expect(report.longTermFact == nil)
        #expect(
            report.dataGaps.contains(
                .longTermProjectionIncomplete
            )
        )
        #expect(
            !report.dataGaps.contains(
                .longTermProjectionMissing
            )
        )
    }

    @Test(
        "Store refuses to generate or solve projections from an incomplete baseline"
    )
    @MainActor
    func storeRejectsIncompleteBaseline()
        async throws
    {
        let baseline =
            try makePositiveBaseline(
                with: .baselineIncomplete
            )
        #expect(baseline.status == .incomplete)
        let scenario = try makeScenario(
            baseline: baseline
        )
        let ledger = try LedgerSnapshot(
            portfolio: Portfolio(),
            exchangeRateBook:
                ExchangeRateBook(
                    rates: [],
                    snapshotDate: createdAt
                ),
            reportingCurrency: .cny,
            monthEndBaselineHistory:
                MonthEndBaselineHistory(
                    baselines: [baseline]
                ),
            longTermWealthHistory:
                LongTermWealthHistory(
                    scenarios: [scenario]
                ),
            revision: 7,
            updatedAt: createdAt
        )
        let store = AppStore(
            repository:
                InMemoryLedgerRepository(
                    snapshot: ledger
                )
        )
        await store.load()

        #expect(
            await store
                .generateLongTermProjection(
                    scenarioVersionID:
                        scenario.id,
                    baselineID: baseline.id,
                    at: createdAt
                ) == false
        )
        #expect(
            store.lastError
                == .monthEndBaselineCoverageIncomplete
        )

        let maximumContribution = try Money(
            10_000,
            currency: .cny
        )
        let tolerance = try Money(
            0.01,
            currency: .cny
        )
        #expect(
            await store
                .solveLongTermFundingCoverage(
                    scenarioVersionID:
                        scenario.id,
                    baselineID: baseline.id,
                    maximumMonthlyContribution:
                        maximumContribution,
                    tolerance:
                        tolerance,
                    at: createdAt
                ) == false
        )
        #expect(
            store.lastError
                == .monthEndBaselineCoverageIncomplete
        )
        #expect(
            store.snapshot?
                .longTermWealthHistory
                .projections.isEmpty == true
        )
    }

    @Test(
        "Projection baseline selection excludes incomplete and superseded baselines and repairs stale state"
    )
    func projectionBaselineSelectionRepair()
        throws
    {
        let original = try makeBaseline(
            balances: [.cash: 1_000]
        )
        let correction = try makeBaseline(
            balances: [.cash: 1_100],
            revision: 8,
            createdAt:
                createdAt.addingTimeInterval(60),
            version: 2,
            correctsBaselineID:
                original.id
        )
        let scenario = try makeScenario(
            baseline: original
        )
        let history = try MonthEndBaselineHistory(
            baselines: [
                original,
                correction,
            ]
        )
        let selector =
            LongTermProjectionBaselineSelector()

        #expect(
            selector.compatibleBaselines(
                in: history,
                for: scenario
            ).map(\.id) == [correction.id]
        )
        #expect(
            selector.reconciledSelection(
                original.id,
                in: history,
                for: scenario
            ) == correction.id
        )
        #expect(
            selector.reconciledSelection(
                correction.id,
                in: history,
                for: scenario
            ) == correction.id
        )

        let incomplete =
            try makePositiveBaseline(
                with: .baselineIncomplete
            )
        let incompleteScenario =
            try makeScenario(
                baseline: incomplete
            )
        let incompleteHistory =
            try MonthEndBaselineHistory(
                baselines: [incomplete]
            )
        #expect(
            selector.compatibleBaselines(
                in: incompleteHistory,
                for: incompleteScenario
            ).isEmpty
        )
        #expect(
            selector.reconciledSelection(
                incomplete.id,
                in: incompleteHistory,
                for: incompleteScenario
            ) == nil
        )
    }

    @Test("Comparison mode never mixes assumptions with financial facts")
    func comparisonModes() throws {
        let firstBaseline = try makeBaseline(
            balances: [.cash: 1_000]
        )
        let secondBaseline = try makeBaseline(
            cutoff: FinancialDate(
                year: 2027,
                month: 1,
                day: 31
            ),
            balances: [.cash: 1_100],
            revision: 8,
            createdAt:
                createdAt.addingTimeInterval(86_400),
            id: UUID()
        )
        let firstScenario = try makeScenario(
            baseline: firstBaseline,
            familyID: UUID()
        )
        let secondScenario = try makeScenario(
            baseline: firstBaseline,
            familyID: firstScenario.familyID,
            version: 2,
            parentVersionID: firstScenario.id,
            monthlyContribution: 20,
            changedFields: [.contribution],
            createdAt:
                createdAt.addingTimeInterval(1)
        )
        let firstProjection = try project(
            firstScenario,
            baseline: firstBaseline,
            generatedAt:
                createdAt.addingTimeInterval(2)
        )
        let assumptionProjection = try project(
            secondScenario,
            baseline: firstBaseline,
            generatedAt:
                createdAt.addingTimeInterval(3)
        )
        let factProjection = try project(
            firstScenario,
            baseline: secondBaseline,
            revision: 8,
            generatedAt:
                createdAt.addingTimeInterval(86_401)
        )
        let history = try LongTermWealthHistory(
            scenarios: [firstScenario, secondScenario],
            projections: [
                firstProjection,
                assumptionProjection,
                factProjection,
            ]
        )
        let baselines = try MonthEndBaselineHistory(
            baselines: [firstBaseline, secondBaseline]
        )
        let service =
            LongTermProjectionComparisonService()

        #expect(
            try service.compare(
                left: firstProjection,
                right: assumptionProjection,
                mode: .assumptionChange,
                history: history,
                baselines: baselines
            ).changedAssumptions == [.contribution]
        )
        #expect(
            try service.compare(
                left: firstProjection,
                right: factProjection,
                mode: .financialFactChange,
                history: history,
                baselines: baselines
            ).changedAssumptions.isEmpty
        )
        #expect(
            throws:
                LongTermComparisonIncompatibility.self
        ) {
            try service.compare(
                left: assumptionProjection,
                right: factProjection,
                mode: .financialFactChange,
                history: history,
                baselines: baselines
            )
        }
    }

    @Test("Persistence rejects derived-result tampering and keeps planning data local")
    func persistenceAndPrivacy() throws {
        let baseline = try makeBaseline(
            balances: [.cash: 1_000]
        )
        let scenario = try makeScenario(
            baseline: baseline,
            name: "PRIVATE-LONG-TERM-7F02",
            monthlyContribution: 1_234_567,
            retirementMonthlySpending: 765_432
        )
        let projection = try project(
            scenario,
            baseline: baseline
        )
        var object = try #require(
            JSONSerialization.jsonObject(
                with: JSONEncoder().encode(projection)
            ) as? [String: Any]
        )
        var ending = try #require(
            object["endingNominalNetWorth"]
                as? [String: Any]
        )
        ending["amount"] = 999_999
        object["endingNominalNetWorth"] = ending
        let tampered = try JSONSerialization.data(
            withJSONObject: object
        )
        #expect(throws: (any Error).self) {
            try JSONDecoder().decode(
                LongTermProjectionResult.self,
                from: tampered
            )
        }

        let ledger = try LedgerSnapshot(
            portfolio: Portfolio(),
            exchangeRateBook: ExchangeRateBook(
                rates: [],
                snapshotDate: createdAt
            ),
            reportingCurrency: .cny,
            monthEndBaselineHistory:
                MonthEndBaselineHistory(
                    baselines: [baseline]
                ),
            longTermWealthHistory:
                LongTermWealthHistory(
                    scenarios: [scenario],
                    projections: [projection]
                ),
            revision: 7,
            updatedAt: createdAt
        )
        #expect(
            try JSONDecoder().decode(
                LedgerSnapshot.self,
                from: JSONEncoder().encode(ledger)
            ).longTermWealthHistory == ledger
                .longTermWealthHistory
        )
        let backup = try PrismBackupService(
            iterations: 100_000
        ).seal(
            snapshot: ledger,
            passphrase: "long-term-local-2027",
            exportedAt: createdAt
        )
        #expect(
            try PrismBackupService(
                iterations: 100_000
            ).open(
                backup,
                passphrase: "long-term-local-2027"
            ).snapshot.longTermWealthHistory
                == ledger.longTermWealthHistory
        )
        let csv = try ReadableLedgerExportService()
            .csv(snapshot: ledger)
        let csvText = try #require(
            String(data: csv, encoding: .utf8)
        )
        #expect(csvText.contains("longTermScenario"))
        #expect(csvText.contains("longTermProjection"))

        let advisorInput = try
            DefaultAdvisorAnalysisInputBuilder().build(
                ledger: ledger,
                generatedAt: createdAt,
                timeZone:
                    TimeZone(secondsFromGMT: 0)!
            )
        for body in try [
            OpenAIAdvisorRequestFactory().make(
                input: advisorInput,
                apiKey: "test"
            ).httpBody,
            DeepSeekAdvisorRequestFactory().make(
                input: advisorInput,
                apiKey: "test"
            ).httpBody,
        ].compactMap({ $0 }).map({
            String(decoding: $0, as: UTF8.self)
                .lowercased()
        }) {
            #expect(!body.contains("private-long-term"))
            #expect(
                !body.contains(
                    scenario.id.uuidString.lowercased()
                )
            )
            #expect(
                !body.contains(
                    projection.id.uuidString.lowercased()
                )
            )
            #expect(!body.contains("longtermwealth"))
            #expect(!body.contains("1234567"))
            #expect(!body.contains("765432"))
            #expect(!body.contains("naturaldrift"))
        }
    }

    @Test("Maximum version and projection history remains searchable, comparable, backed up and exportable")
    func maximumHistoryPerformance() throws {
        let baseline = try makeBaseline(
            balances: [.cash: 1_000]
        )
        let familyID = UUID()
        var scenarios:
            [LongTermScenarioVersion] = []
        var projections:
            [LongTermProjectionResult] = []
        var parentID: UUID?
        var comparisonLeft:
            LongTermProjectionResult?
        var comparisonRight:
            LongTermProjectionResult?
        let clock = ContinuousClock()
        let began = clock.now

        for index in 0..<500 {
            let scenario = try makeScenario(
                baseline: baseline,
                name: "Scenario \(index)",
                familyID: familyID,
                version: index + 1,
                parentVersionID: parentID,
                endAge: 42,
                currentAge: 40,
                monthlyContribution:
                    Decimal(index),
                changedFields:
                    index == 0
                    ? [] : [.contribution],
                createdAt:
                    createdAt.addingTimeInterval(
                        TimeInterval(index + 1)
                    )
            )
            scenarios.append(scenario)
            parentID = scenario.id
            for copy in 0..<2 {
                let projection = try project(
                    scenario,
                    baseline: baseline,
                    generatedAt:
                        createdAt.addingTimeInterval(
                            TimeInterval(
                                2_000
                                    + index * 2
                                    + copy
                            )
                        )
                )
                projections.append(projection)
                if index == 498 && copy == 0 {
                    comparisonLeft = projection
                }
                if index == 499 && copy == 0 {
                    comparisonRight = projection
                }
            }
        }
        let history = try LongTermWealthHistory(
            scenarios: scenarios,
            projections: projections,
            primaryScenarioVersionID:
                scenarios.last?.id
        )
        let left = try #require(comparisonLeft)
        let right = try #require(comparisonRight)
        let comparison = try
            LongTermProjectionComparisonService()
                .compare(
                    left: left,
                    right: right,
                    mode: .assumptionChange,
                    history: history,
                    baselines:
                        MonthEndBaselineHistory(
                            baselines: [baseline]
                        )
                )
        let matches = history.scenarios.filter {
            WorkspaceSearch.matches(
                query: "Scenario 499",
                fields: [
                    $0.name,
                    "v\($0.version)",
                    $0.baselineID.uuidString,
                ]
            )
        }
        let updatedAt =
            createdAt.addingTimeInterval(10_000)
        let ledger = try LedgerSnapshot(
            portfolio: Portfolio(),
            exchangeRateBook: ExchangeRateBook(
                rates: [],
                snapshotDate: updatedAt
            ),
            reportingCurrency: .cny,
            monthEndBaselineHistory:
                MonthEndBaselineHistory(
                    baselines: [baseline]
                ),
            longTermWealthHistory: history,
            revision: 7,
            updatedAt: updatedAt
        )
        let csv = try ReadableLedgerExportService()
            .csv(snapshot: ledger)
        let backup = try PrismBackupService(
            iterations: 100_000
        ).seal(
            snapshot: ledger,
            passphrase: "maximum-long-term-history",
            exportedAt: updatedAt
        )
        let restored = try PrismBackupService(
            iterations: 100_000
        ).open(
            backup,
            passphrase: "maximum-long-term-history"
        )
        let elapsed = began.duration(to: clock.now)

        #expect(history.scenarios.count == 500)
        #expect(history.projections.count == 1_000)
        #expect(matches.count == 1)
        #expect(
            comparison.changedAssumptions
                == [.contribution]
        )
        #expect(csv.count > 0)
        #expect(
            restored.snapshot.longTermWealthHistory
                == history
        )
        if PerformanceAssertionGate.isEnabled {
            #expect(elapsed < .seconds(20))
        }
    }

    private func project(
        _ scenario: LongTermScenarioVersion,
        baseline: MonthEndFinancialBaseline,
        revision: Int = 7,
        generatedAt: Date? = nil
    ) throws -> LongTermProjectionResult {
        try LongTermProjectionEngine().project(
            scenario: scenario,
            baseline: baseline,
            sourceLedgerRevision: revision,
            generatedAt: generatedAt ?? createdAt
        )
    }

    @Test("Explicit deletion refuses report references and version-chain breaks")
    func deletionConstraints() throws {
        let baseline = try makeBaseline(
            balances: [.cash: 1_000]
        )
        let first = try makeScenario(
            baseline: baseline,
            familyID: UUID()
        )
        let second = try makeScenario(
            baseline: baseline,
            familyID: first.familyID,
            version: 2,
            parentVersionID: first.id,
            monthlyContribution: 1,
            changedFields: [.contribution],
            createdAt:
                createdAt.addingTimeInterval(1)
        )
        let projection = try project(
            second,
            baseline: baseline,
            generatedAt:
                createdAt.addingTimeInterval(2)
        )
        let history = try LongTermWealthHistory(
            scenarios: [first, second],
            projections: [projection]
        )

        #expect(throws: LongTermWealthError.self) {
            try history.deletingProjection(
                id: projection.id,
                referencedProjectionIDs:
                    [projection.id]
            )
        }
        #expect(throws: LongTermWealthError.self) {
            try history.deletingScenario(
                id: first.id,
                referencedScenarioIDs: []
            )
        }
        let withoutProjection =
            try history.deletingProjection(
                id: projection.id,
                referencedProjectionIDs: []
            )
        let withoutSecond =
            try withoutProjection.deletingScenario(
                id: second.id,
                referencedScenarioIDs: []
            )
        let empty = try withoutSecond.deletingScenario(
            id: first.id,
            referencedScenarioIDs: []
        )
        #expect(empty.scenarios.isEmpty)
        #expect(empty.projections.isEmpty)
    }

    private func makeScenario(
        baseline: MonthEndFinancialBaseline,
        name: String = "Baseline",
        familyID: UUID = UUID(),
        version: Int = 1,
        parentVersionID: UUID? = nil,
        riskProfileVersionID: UUID? = nil,
        endAge: Int = 43,
        currentAge: Int = 40,
        retirementDate: FinancialDate? = nil,
        monthlyContribution: Decimal = 0,
        retirementMonthlySpending: Decimal = 0,
        monthlyPensionIncome: Decimal = 0,
        categoryReturns:
            [LongTermCategoryReturn]? = nil,
        inflation: Decimal = 0,
        allocation: LongTermAllocationEvolution? = nil,
        goals: [LongTermGoalAssumption] = [],
        changedFields:
            [LongTermScenarioChangeField] = [],
        createdAt: Date? = nil
    ) throws -> LongTermScenarioVersion {
        let categories = Set(
            baseline.assets.map {
                $0.asset.category
            }
        )
        let returns = try categoryReturns
            ?? categories.map {
                try LongTermCategoryReturn(
                    category: $0,
                    annualNominalRate: 0
                )
            }
        let assumptions = try
            LongTermScenarioAssumptions(
                currentAge: currentAge,
                retirementDate: retirementDate
                    ?? FinancialDate(
                        year: 2028,
                        month: 1,
                        day: 1
                    ),
                endAge: endAge,
                monthlyContribution: Money(
                    monthlyContribution,
                    currency: .cny
                ),
                contributionAnnualGrowthRate: 0,
                retirementMonthlySpending: Money(
                    retirementMonthlySpending,
                    currency: .cny
                ),
                spendingAnnualGrowthRate: 0,
                monthlyPensionIncome: Money(
                    monthlyPensionIncome,
                    currency: .cny
                ),
                pensionAnnualGrowthRate: 0,
                categoryReturns: returns,
                annualInflationRate: inflation,
                allocationEvolution: allocation
                    ?? LongTermAllocationEvolution(
                        kind: .naturalDrift
                    ),
                goals: goals
            )
        return try LongTermScenarioVersion(
            familyID: familyID,
            version: version,
            parentVersionID: parentVersionID,
            name: name,
            kind: .baseline,
            baseline: baseline,
            sourceLedgerRevision:
                baseline.sourceLedgerRevision,
            riskProfileVersionID:
                riskProfileVersionID,
            assumptions: assumptions,
            changedFields: changedFields,
            createdAt: createdAt ?? self.createdAt
        )
    }

    private func makeBaseline(
        cutoff: FinancialDate? = nil,
        balances: [AssetCategory: Decimal],
        revision: Int = 7,
        createdAt: Date? = nil,
        id: UUID = UUID(),
        version: Int = 1,
        correctsBaselineID:
            UUID? = nil
    ) throws -> MonthEndFinancialBaseline {
        let cutoff = cutoff ?? self.cutoff
        let facts = try balances.map {
            category,
            amount in
            let asset = try Asset(
                name: category.rawValue,
                category: category,
                market: .notApplicable,
                currency: .cny,
                liquidity: .high
            )
            return MonthEndAssetFact(
                asset: asset,
                ownership: MonthEndAccountOwnership(
                    accountID: nil,
                    accountName: nil,
                    institutionID: nil,
                    institutionName: nil
                ),
                valuation: nil,
                evidenceDate: cutoff,
                reviewCadence: .monthly,
                status: .reconciled,
                reviewConfirmation: nil,
                convertedValue: try Money(
                    amount,
                    currency: .cny
                )
            )
        }.sorted { $0.id.uuidString < $1.id.uuidString }
        let total = balances.values.reduce(
            Decimal.zero,
            +
        )
        return try MonthEndFinancialBaseline(
            id: id,
            cutoff: cutoff,
            reportingCurrency: .cny,
            sourceLedgerRevision: revision,
            version: version,
            createdAt: createdAt ?? self.createdAt,
            correctsBaselineID:
                correctsBaselineID,
            assets: facts,
            liabilities: [],
            exchangeRates: [],
            coverage: MonthEndCoverage(
                objectCount: facts.count,
                convertedObjectCount: facts.count,
                convertedAssetValue: Money(
                    total,
                    currency: .cny
                ),
                convertedLiabilityValue:
                    Money.zero(currency: .cny),
                unconvertedValues: []
            )
        )
    }

    private func makePositiveBaseline(
        with gap: LongTermProjectionGap
    ) throws -> MonthEndFinancialBaseline {
        let complete = try makeBaseline(
            balances: [.cash: 1_000]
        )
        let assets: [MonthEndAssetFact]
        let unconvertedValues: [Money]
        switch gap {
        case .baselineIncomplete:
            let missingAsset = try Asset(
                name: "Missing fund",
                category: .fund,
                market: .notApplicable,
                currency: .usd,
                liquidity: .medium
            )
            let missingFact =
                MonthEndAssetFact(
                    asset: missingAsset,
                    ownership:
                        MonthEndAccountOwnership(
                            accountID: nil,
                            accountName: nil,
                            institutionID: nil,
                            institutionName: nil
                        ),
                    valuation: nil,
                    evidenceDate: nil,
                    reviewCadence: .monthly,
                    status: .missing,
                    reviewConfirmation: nil,
                    convertedValue: nil
                )
            assets = (
                complete.assets
                    + [missingFact]
            ).sorted {
                $0.id.uuidString
                    < $1.id.uuidString
            }
            unconvertedValues = []
        case .unconvertedBaselineFacts:
            assets = complete.assets
            unconvertedValues = [
                try Money(
                    100,
                    currency: .usd
                ),
            ]
        default:
            throw LongTermWealthError
                .invalidBaseline
        }
        return try MonthEndFinancialBaseline(
            cutoff: complete.cutoff,
            reportingCurrency:
                complete.reportingCurrency,
            sourceLedgerRevision:
                complete
                .sourceLedgerRevision,
            version: 1,
            createdAt: complete.createdAt,
            assets: assets,
            liabilities: [],
            exchangeRates: [],
            coverage: MonthEndCoverage(
                objectCount: assets.count,
                convertedObjectCount:
                    complete.coverage
                    .convertedObjectCount,
                convertedAssetValue:
                    complete.coverage
                    .convertedAssetValue,
                convertedLiabilityValue:
                    complete.coverage
                    .convertedLiabilityValue,
                unconvertedValues:
                    unconvertedValues
            )
        )
    }
}
