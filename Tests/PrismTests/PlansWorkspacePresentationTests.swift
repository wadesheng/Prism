import Foundation
import Testing
@testable import Prism

@Suite("Plans workspace presentation")
struct PlansWorkspacePresentationTests {
    private let utc = TimeZone(secondsFromGMT: 0)!

    @Test("Empty ledger reports known zeroes without inventing plan progress")
    func emptyLedger() throws {
        let referenceDate = try date(2026, 7, 11)
        let ledger = try snapshot(referenceDate: referenceDate)

        let presentation = PlansWorkspacePresenter().present(
            ledger: ledger,
            referenceDate: referenceDate,
            displayTimeZone: utc
        )

        #expect(presentation.goals.isEmpty)
        #expect(presentation.activeGoalCount == 0)
        #expect(presentation.goalRiskCoverage.knownRiskCount == 0)
        #expect(presentation.goalRiskCoverage.needsPlanCount == 0)
        #expect(presentation.goalRiskCoverage.unavailableCount == 0)
        #expect(presentation.goalRiskCoverage.assessedCount == 0)
        #expect(presentation.actionProgress == nil)
        #expect(presentation.nearestMilestone == nil)
    }

    @Test("A sparse goal keeps priority, timing, preparation, and missing-plan risk distinct")
    func sparseGoal() throws {
        let referenceDate = try date(2026, 7, 11)
        let goalID = try #require(
            UUID(uuidString: "00000000-0000-0000-0000-000000000031")
        )
        let goal = try FinancialGoal(
            id: goalID,
            name: "首套房首付",
            kind: .housing,
            targetAmount: Money(100_000, currency: .cny),
            preparedAmount: Money(20_000, currency: .cny),
            targetDate: FinancialDate(year: 2027, month: 7, day: 11),
            priority: .high,
            acceptableDelayDays: 30
        )
        let ledger = try snapshot(referenceDate: referenceDate, goals: [goal])

        let presentation = PlansWorkspacePresenter().present(
            ledger: ledger,
            referenceDate: referenceDate,
            displayTimeZone: utc
        )
        let item = try #require(presentation.goals.first)
        let milestone = try #require(presentation.nearestMilestone)

        #expect(presentation.activeGoalCount == 1)
        #expect(presentation.goalRiskCoverage.knownRiskCount == 0)
        #expect(presentation.goalRiskCoverage.needsPlanCount == 1)
        #expect(presentation.goalRiskCoverage.unavailableCount == 0)
        #expect(presentation.goalRiskCoverage.assessedCount == 0)
        #expect(item.id == goalID)
        #expect(item.priority == .high)
        #expect(item.preparationProgress == 0.2)
        #expect(item.assessment == .needsPlan)
        #expect(item.targetTiming == .upcoming(days: 365))
        #expect(milestone.target == .financialGoal(goalID))
        #expect(milestone.kind == .financialGoal)
        #expect(milestone.timing == .upcoming(days: 365))
    }

    @Test("A populated ledger summarizes assessed risk, manual task progress, and the nearest milestone")
    func populatedLedger() throws {
        let referenceDate = try date(2026, 7, 11)
        let fundedGoal = try makeGoal(
            id: "00000000-0000-0000-0000-000000000041",
            name: "应急金",
            prepared: 60_000,
            target: 60_000,
            targetDate: FinancialDate(year: 2026, month: 9, day: 11)
        )
        let onTrackGoal = try makeGoal(
            id: "00000000-0000-0000-0000-000000000042",
            name: "进修预算",
            prepared: 0,
            target: 300,
            targetDate: FinancialDate(year: 2026, month: 10, day: 11)
        )
        let stalledGoal = try makeGoal(
            id: "00000000-0000-0000-0000-000000000043",
            name: "长期置业",
            prepared: 0,
            target: 10_000,
            targetDate: FinancialDate(year: 2026, month: 12, day: 11)
        )
        let archivedGoal = try FinancialGoal(
            id: try #require(
                UUID(uuidString: "00000000-0000-0000-0000-000000000044")
            ),
            name: "已归档目标",
            kind: .custom,
            targetAmount: Money(1_000, currency: .cny),
            preparedAmount: Money(0, currency: .cny),
            targetDate: FinancialDate(year: 2026, month: 8, day: 1),
            priority: .low,
            acceptableDelayDays: 0,
            isArchived: true
        )
        let fundingPlans = [
            try GoalFundingPlan(
                goalID: onTrackGoal.id,
                monthlyContribution: Money(100, currency: .cny),
                startsOn: FinancialDate(year: 2026, month: 7, day: 11)
            ),
            try GoalFundingPlan(
                goalID: stalledGoal.id,
                monthlyContribution: Money(0, currency: .cny),
                startsOn: FinancialDate(year: 2026, month: 7, day: 11)
            ),
        ]
        let planFixture = try actionPlanFixture(referenceDate: referenceDate)
        let ledger = try LedgerSnapshot(
            portfolio: planFixture.ledger.portfolio,
            exchangeRateBook: planFixture.ledger.exchangeRateBook,
            reportingCurrency: .cny,
            analysisInputState: AnalysisInputState(
                goals: [fundedGoal, onTrackGoal, stalledGoal, archivedGoal],
                allocationPolicy: planFixture.ledger.analysisInputState.allocationPolicy,
                goalFundingPlans: fundingPlans
            ),
            actionPlanHistory: try ActionPlanHistory(plans: [planFixture.plan]),
            revision: 18,
            updatedAt: referenceDate
        )

        let presentation = PlansWorkspacePresenter().present(
            ledger: ledger,
            referenceDate: referenceDate,
            displayTimeZone: utc
        )
        let progress = try #require(presentation.actionProgress)
        let milestone = try #require(presentation.nearestMilestone)

        #expect(presentation.activeGoalCount == 3)
        #expect(presentation.goalRiskCoverage.knownRiskCount == 1)
        #expect(presentation.goalRiskCoverage.needsPlanCount == 0)
        #expect(presentation.goalRiskCoverage.unavailableCount == 0)
        #expect(presentation.goalRiskCoverage.assessedCount == 3)
        #expect(presentation.goals.map(\.assessment) == [.alreadyFunded, .onTrack, .stalled])
        #expect(progress.currentPlanCount == 1)
        #expect(progress.handledTaskCount == 1)
        #expect(progress.totalTaskCount == 2)
        #expect(progress.fraction == 0.5)
        #expect(milestone.target == .actionPlan(planFixture.plan.id))
        #expect(milestone.kind == .actionPlanReview)
        #expect(milestone.timing == .upcoming(days: 14))
    }

    @Test("Non-terminating preparation ratios remain factual")
    func nonTerminatingPreparationRatio() throws {
        let referenceDate = try date(2026, 7, 11)
        let goal = try makeGoal(
            id: "00000000-0000-0000-0000-000000000046",
            name: "三分之一进度",
            prepared: 1,
            target: 3,
            targetDate: FinancialDate(year: 2027, month: 7, day: 11)
        )
        let ledger = try snapshot(referenceDate: referenceDate, goals: [goal])

        let item = try #require(
            PlansWorkspacePresenter().present(
                ledger: ledger,
                referenceDate: referenceDate,
                displayTimeZone: utc
            ).goals.first
        )

        #expect(abs(item.preparationProgress - (1.0 / 3.0)) < 0.000_000_001)
    }

    @Test("Goal analysis uses UTC while visible timing uses the display time zone")
    func analysisAndDisplayTimeZones() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utc
        let referenceDate = try #require(calendar.date(from: DateComponents(
            year: 2026,
            month: 7,
            day: 10,
            hour: 16,
            minute: 30
        )))
        let goal = try makeGoal(
            id: "00000000-0000-0000-0000-000000000047",
            name: "UTC 日界线目标",
            prepared: 0,
            target: 3,
            targetDate: FinancialDate(year: 2026, month: 7, day: 10)
        )
        let fundingPlan = try GoalFundingPlan(
            goalID: goal.id,
            monthlyContribution: Money(0, currency: .cny),
            startsOn: FinancialDate(year: 2026, month: 7, day: 1)
        )
        let ledger = try snapshot(
            referenceDate: referenceDate,
            goals: [goal],
            fundingPlans: [fundingPlan]
        )
        let shanghai = try #require(TimeZone(identifier: "Asia/Shanghai"))

        let item = try #require(
            PlansWorkspacePresenter().present(
                ledger: ledger,
                referenceDate: referenceDate,
                displayTimeZone: shanghai
            ).goals.first
        )

        #expect(item.assessment == .stalled)
        #expect(item.targetTiming == .overdue(days: 1))
    }

    @Test("Split workspaces fit the minimum and default app windows")
    func splitWorkspaceWindowWidths() {
        #expect(PlansWorkspaceLayout.supportsSplit(
            windowWidth: 980,
            navigationWidth: 274
        ))
        #expect(PlansWorkspaceLayout.supportsSplit(
            windowWidth: 1_180,
            navigationWidth: 340
        ))
        #expect(!PlansWorkspaceLayout.supportsSplit(
            windowWidth: 979,
            navigationWidth: 274
        ))
    }

    private func snapshot(
        referenceDate: Date,
        goals: [FinancialGoal] = [],
        fundingPlans: [GoalFundingPlan] = []
    ) throws -> LedgerSnapshot {
        try LedgerSnapshot(
            portfolio: Portfolio(assets: [], valuations: []),
            exchangeRateBook: ExchangeRateBook(rates: [], snapshotDate: referenceDate),
            reportingCurrency: .cny,
            analysisInputState: AnalysisInputState(
                goals: goals,
                goalFundingPlans: fundingPlans
            ),
            revision: 0,
            updatedAt: referenceDate
        )
    }

    private func makeGoal(
        id: String,
        name: String,
        prepared: Decimal,
        target: Decimal,
        targetDate: FinancialDate
    ) throws -> FinancialGoal {
        try FinancialGoal(
            id: #require(UUID(uuidString: id)),
            name: name,
            kind: .custom,
            targetAmount: Money(target, currency: .cny),
            preparedAmount: Money(prepared, currency: .cny),
            targetDate: targetDate,
            priority: .high,
            acceptableDelayDays: 0
        )
    }

    private func actionPlanFixture(
        referenceDate: Date
    ) throws -> (ledger: LedgerSnapshot, plan: ActionPlan) {
        let assets = try [AssetCategory.cash, .stock].enumerated().map { index, category in
            try Asset(
                name: "计划资产 \(index)",
                category: category,
                market: .notApplicable,
                currency: .cny,
                liquidity: .low
            )
        }
        let policy = try AllocationPolicy(
            effectiveAt: referenceDate,
            ranges: [
                CategoryAllocationRange(
                    category: .cash,
                    minimumWeight: 0.3,
                    targetWeight: 0.4,
                    maximumWeight: 0.5
                ),
                CategoryAllocationRange(
                    category: .stock,
                    minimumWeight: 0.5,
                    targetWeight: 0.6,
                    maximumWeight: 0.7
                ),
            ]
        )
        let ledger = try LedgerSnapshot(
            portfolio: Portfolio(
                assets: assets,
                valuations: [
                    try Valuation(
                        assetID: assets[0].id,
                        value: Money(20_000, currency: .cny),
                        asOf: referenceDate,
                        source: "手动",
                        method: .manual
                    ),
                    try Valuation(
                        assetID: assets[1].id,
                        value: Money(80_000, currency: .cny),
                        asOf: referenceDate,
                        source: "手动",
                        method: .manual
                    ),
                ]
            ),
            exchangeRateBook: ExchangeRateBook(rates: [], snapshotDate: referenceDate),
            reportingCurrency: .cny,
            analysisInputState: AnalysisInputState(allocationPolicy: policy),
            revision: 17,
            updatedAt: referenceDate
        )
        let proposal = try ActionPlanProposalBuilder(timeZone: utc).build(
            ledger: ledger,
            referenceDate: referenceDate
        )
        let reviewDate = try FinancialDate(year: 2026, month: 7, day: 25)
        let targetDate = try FinancialDate(year: 2026, month: 8, day: 10)
        let tasks = try proposal.tasks.enumerated().map { index, task in
            try ActionPlanTask(
                id: UUID(),
                categorySnapshot: task.categorySnapshot,
                priority: task.priority,
                status: index == 0 ? .completed : .pending,
                statusUpdatedAt: referenceDate,
                targetDate: targetDate,
                reviewDate: reviewDate
            )
        }
        let plan = try ActionPlan(
            id: #require(
                UUID(uuidString: "00000000-0000-0000-0000-000000000045")
            ),
            title: "配置复核",
            createdAt: referenceDate,
            targetDate: targetDate,
            reviewDate: reviewDate,
            sourceLedgerRevision: proposal.sourceLedgerRevision,
            reportingCurrency: proposal.reportingCurrency,
            formulaVersion: proposal.formulaVersion,
            allocationPolicyID: proposal.allocationPolicyID,
            proposalFingerprint: proposal.fingerprint,
            dataQuality: proposal.dataQuality,
            dataGaps: proposal.dataGaps,
            tasks: tasks,
            reviews: [],
            archivedAt: nil
        )
        return (ledger, plan)
    }

    private func date(_ year: Int, _ month: Int, _ day: Int) throws -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utc
        return try #require(
            calendar.date(from: DateComponents(year: year, month: month, day: day))
        )
    }
}
