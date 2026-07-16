import Foundation
import Testing
@testable import Prism

@Suite("Action plan presentation")
struct ActionPlanPresentationTests {
    private let referenceDate = Date(timeIntervalSince1970: 1_783_756_800)
    private let utc = TimeZone(secondsFromGMT: 0)!

    @Test("Confirmation defaults to review in 14 days and target in 30 days")
    func confirmationDefaults() throws {
        var draft = try ActionPlanConfirmationDraft(
            referenceDate: referenceDate,
            timeZone: utc
        )
        let expectedReview = try FinancialDate(year: 2026, month: 7, day: 25)
        let expectedTarget = try FinancialDate(year: 2026, month: 8, day: 10)
        #expect(draft.reviewDate == expectedReview)
        #expect(draft.targetDate == expectedTarget)
        #expect(draft.validationMessage == nil)

        draft.title = "   "
        #expect(draft.validationMessage == "请输入计划名称。")
        draft.title = "配置复核"
        draft.reviewDate = try FinancialDate(year: 2026, month: 8, day: 11)
        #expect(draft.validationMessage == "复盘日不能晚于目标日。")
        draft.reviewDate = try FinancialDate(year: 2026, month: 7, day: 10)
        draft.targetDate = try FinancialDate(year: 2026, month: 7, day: 10)
        #expect(draft.validationMessage == "复盘日和目标日不能早于确认日。")
    }

    @Test("Status and unavailable copy stay explicit and honest")
    func statusAndCopy() {
        #expect(ActionPlanPresenter.status(
            archived: false,
            complete: false,
            requiresReconfirmation: false
        ) == .active)
        #expect(ActionPlanPresenter.status(
            archived: false,
            complete: true,
            requiresReconfirmation: false
        ) == .completed)
        #expect(ActionPlanPresenter.status(
            archived: true,
            complete: false,
            requiresReconfirmation: false
        ) == .archived)
        #expect(ActionPlanPresenter.status(
            archived: false,
            complete: false,
            requiresReconfirmation: true
        ) == .reconfirmationRequired)
        #expect(ActionPlanPresenter.status(
            archived: false,
            complete: true,
            requiresReconfirmation: true
        ) == .completed)
        #expect(ActionPlanPresenter.unavailableReason(
            for: .allocationPolicyMissing
        ) == "请先设置类别配置区间。")
        #expect(ActionPlanPresenter.reviewGapText(
            .attributionUnavailable
        ) == "缺少执行证据，无法区分市场变化、现金流变化与用户操作，不能归因于该计划。")
    }

    @Test("Schedule facts stay visible and progress reflects only manual task states")
    func visibleScheduleAndManualProgress() throws {
        let fixture = try actionPlanFixture()
        let presenter = ActionPlanPresenter()
        let row = try #require(presenter.listRows(
            history: ActionPlanHistory(plans: [fixture.plan]),
            ledger: fixture.ledger,
            referenceDate: referenceDate,
            timeZone: utc
        ).first)
        let detail = presenter.detail(
            plan: fixture.plan,
            ledger: fixture.ledger,
            referenceDate: referenceDate,
            timeZone: utc
        )

        #expect(row.targetDateText == "2026-08-10")
        #expect(row.progressText == "1/2 项已处理")
        #expect(row.progress == 0.5)
        #expect(detail.createdAtText == "创建 2026-07-11 08:00")
        #expect(detail.tasks.map(\.status) == [.completed, .inProgress])
        #expect(Set(detail.tasks.map(\.targetRange)) == [
            "30.0%–50.0%",
            "50.0%–70.0%",
        ])
    }

    private func actionPlanFixture() throws -> (ledger: LedgerSnapshot, plan: ActionPlan) {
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
            revision: 12,
            updatedAt: referenceDate
        )
        let proposal = try ActionPlanProposalBuilder(timeZone: utc).build(
            ledger: ledger,
            referenceDate: referenceDate
        )
        let reviewDate = try FinancialDate(year: 2026, month: 7, day: 25)
        let targetDate = try FinancialDate(year: 2026, month: 8, day: 10)
        let tasks = try proposal.tasks.enumerated().map { index, proposed in
            try ActionPlanTask(
                id: UUID(),
                categorySnapshot: proposed.categorySnapshot,
                priority: proposed.priority,
                status: index == 0 ? .completed : .inProgress,
                statusUpdatedAt: referenceDate,
                targetDate: targetDate,
                reviewDate: reviewDate
            )
        }
        let plan = try ActionPlan(
            id: UUID(),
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
}
