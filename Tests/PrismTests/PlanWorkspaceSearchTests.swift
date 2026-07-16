import Foundation
import Testing
@testable import Prism

@Suite("Plan workspace search")
struct PlanWorkspaceSearchTests {
    @Test("Goal fields expose title, kind, priority, risk basis, and timing")
    func goalFields() throws {
        let goal = try FinancialGoal(
            name: "大学储备",
            kind: .education,
            targetAmount: Money(500_000, currency: .cny),
            preparedAmount: Money(80_000, currency: .cny),
            targetDate: FinancialDate(year: 2035, month: 9, day: 1),
            priority: .high,
            acceptableDelayDays: 30
        )
        let item = PlanGoalPresentation(
            id: goal.id,
            name: goal.name,
            kind: goal.kind,
            priority: goal.priority,
            targetDate: goal.targetDate,
            targetTiming: .upcoming(days: 90),
            preparationProgress: 0.16,
            preparedAmount: goal.preparedAmount,
            targetAmount: goal.targetAmount,
            fundingGap: try Money(420_000, currency: .cny),
            suggestedMonthlyContribution: try Money(3_500, currency: .cny),
            hasFundingPlan: false,
            assessment: .needsPlan
        )

        let fields = PlansWorkspaceNavigator.goalSearchFields(for: item)

        #expect(fields == [
            "大学储备",
            GoalKind.education.displayName,
            "高优先级",
            "尚未设置计划",
            "目标缺口可见，但尚未设置月度投入计划。",
            "90 天后",
        ])
        #expect(!WorkspaceSearch.matches(query: "教育", fields: [item.name]))
        #expect(WorkspaceSearch.matches(query: "教育", fields: fields))
        #expect(WorkspaceSearch.matches(query: "高优先级", fields: fields))
        #expect(WorkspaceSearch.matches(query: "90 天后", fields: fields))
    }

    @Test("Action-plan fields expose summary text and localized task categories")
    func actionPlanFields() throws {
        let (row, plan) = try actionPlanFixture()

        let fields = PlansWorkspaceNavigator.actionPlanSearchFields(
            row: row,
            plan: plan
        )

        #expect(fields == [
            "降低权益集中度",
            "执行中",
            "0/2 项已处理",
            "14 天后复盘",
            "2026-08-10",
            "现金",
            "股票",
        ])
        #expect(WorkspaceSearch.matches(query: "执行中", fields: fields))
        #expect(WorkspaceSearch.matches(query: "股票", fields: fields))
    }

    @Test("Action-plan category fields match the category labels shown in plan details")
    func actionPlanCategoryFieldsMatchVisibleDetail() throws {
        let (row, plan) = try actionPlanFixture(categories: [.realEstate, .other])

        let fields = PlansWorkspaceNavigator.actionPlanSearchFields(
            row: row,
            plan: plan
        )

        #expect(WorkspaceSearch.matches(query: "房产", fields: fields))
        #expect(WorkspaceSearch.matches(query: "其他资产", fields: fields))
    }

    private func actionPlanFixture(
        categories: [AssetCategory] = [.cash, .stock]
    ) throws -> (ActionPlanListRowPresentation, ActionPlan) {
        #expect(categories.count == 2)
        let referenceDate = Date(timeIntervalSince1970: 1_783_843_200)
        let assets = try categories.enumerated().map { index, category in
            try Asset(
                name: "测试资产 \(index)",
                category: category,
                market: .notApplicable,
                currency: .cny,
                liquidity: .low
            )
        }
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
            analysisInputState: AnalysisInputState(
                allocationPolicy: try AllocationPolicy(
                    effectiveAt: referenceDate,
                    ranges: [
                        CategoryAllocationRange(
                            category: categories[0],
                            minimumWeight: 0.3,
                            targetWeight: 0.4,
                            maximumWeight: 0.5
                        ),
                        CategoryAllocationRange(
                            category: categories[1],
                            minimumWeight: 0.5,
                            targetWeight: 0.6,
                            maximumWeight: 0.7
                        ),
                    ]
                )
            ),
            revision: 12,
            updatedAt: referenceDate
        )
        let proposal = try ActionPlanProposalBuilder(timeZone: TimeZone(secondsFromGMT: 0)!)
            .build(ledger: ledger, referenceDate: referenceDate)
        let reviewDate = try FinancialDate(year: 2026, month: 7, day: 25)
        let targetDate = try FinancialDate(year: 2026, month: 8, day: 10)
        let tasks = try proposal.tasks.map {
            try ActionPlanTask(
                id: UUID(),
                categorySnapshot: $0.categorySnapshot,
                priority: $0.priority,
                status: .pending,
                statusUpdatedAt: referenceDate,
                targetDate: targetDate,
                reviewDate: reviewDate
            )
        }
        let plan = try ActionPlan(
            id: UUID(),
            title: "降低权益集中度",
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
        let row = ActionPlanListRowPresentation(
            id: plan.id,
            title: plan.title,
            status: .active,
            progress: 0,
            progressText: "0/2 项已处理",
            reviewLabel: "14 天后复盘",
            targetDateText: "2026-08-10"
        )
        return (row, plan)
    }
}
