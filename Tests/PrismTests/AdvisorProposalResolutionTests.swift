import Foundation
import Testing
@testable import Prism

@Suite("Advisor current proposal resolution")
struct AdvisorProposalResolutionTests {
    @Test("A first unsaved proposal resolves from the current ledger")
    func firstUnsavedProposal() throws {
        let fixture = try makeFixture(includeArchivedHistory: false)
        let resolved = AdvisorProposalResolver.resolve(
            proposalTaskID: fixture.proposalTaskID,
            ledger: fixture.ledger,
            generatedAt: fixture.generatedAt,
            timeZone: .gmt
        )
        #expect(resolved == fixture.proposal)
        #expect(fixture.ledger.actionPlanHistory.plans.isEmpty)
    }

    @Test("Archived history is irrelevant to current proposal confirmation")
    func archivedHistoryIsIrrelevant() throws {
        let fixture = try makeFixture(includeArchivedHistory: true)
        #expect(fixture.ledger.actionPlanHistory.plans.first?.archivedAt != nil)
        #expect(AdvisorProposalResolver.resolve(
            proposalTaskID: fixture.proposalTaskID,
            ledger: fixture.ledger,
            generatedAt: fixture.generatedAt,
            timeZone: .gmt
        ) == fixture.proposal)
    }

    @Test("Mismatched task identity or changed ledger disables confirmation")
    func mismatchFailsClosed() throws {
        let fixture = try makeFixture(includeArchivedHistory: false)
        #expect(AdvisorProposalResolver.resolve(
            proposalTaskID: "proposal:\(fixture.proposal.fingerprint):other",
            ledger: fixture.ledger,
            generatedAt: fixture.generatedAt,
            timeZone: .gmt
        ) == nil)
        let changed = try replacingRevision(fixture.ledger)
        #expect(AdvisorProposalResolver.resolve(
            proposalTaskID: fixture.proposalTaskID,
            ledger: changed,
            generatedAt: fixture.generatedAt,
            timeZone: .gmt
        ) == nil)
    }

    @Test("Preparing once serves every report plan without rerunning the pipeline")
    func onePreparationForManyPlans() throws {
        let fixture = try makeFixture(includeArchivedHistory: false)
        var buildCount = 0
        let prepared = AdvisorProposalResolver.prepare(
            ledger: fixture.ledger,
            generatedAt: fixture.generatedAt,
            timeZone: .gmt
        ) { _, _, _ in
            buildCount += 1
            return fixture.proposal
        }
        let taskIDs = fixture.proposal.tasks.map {
            "proposal:\(fixture.proposal.fingerprint):\($0.categorySnapshot.category.rawValue)"
        }
        for taskID in taskIDs {
            #expect(AdvisorProposalResolver.resolve(
                proposalTaskID: taskID,
                prepared: prepared
            ) == fixture.proposal)
        }
        #expect(buildCount == 1)
    }

    private struct Fixture {
        let ledger: LedgerSnapshot
        let proposal: ActionPlanProposal
        let proposalTaskID: String
        let generatedAt: Date
    }

    private func makeFixture(includeArchivedHistory: Bool) throws -> Fixture {
        let generatedAt = Date(timeIntervalSince1970: 1_783_843_200)
        let cash = try Asset(
            name: "现金", category: .cash, market: .notApplicable,
            currency: .cny, liquidity: .high
        )
        let stock = try Asset(
            name: "股票", category: .stock, market: .notApplicable,
            currency: .cny, liquidity: .medium
        )
        let policy = try AllocationPolicy(
            id: UUID(), effectiveAt: generatedAt,
            ranges: [
                CategoryAllocationRange(
                    category: .cash, minimumWeight: 0.3,
                    targetWeight: 0.4, maximumWeight: 0.5
                ),
                CategoryAllocationRange(
                    category: .stock, minimumWeight: 0.5,
                    targetWeight: 0.6, maximumWeight: 0.7
                ),
            ]
        )
        let portfolio = try Portfolio(
            assets: [cash, stock],
            valuations: [
                try Valuation(
                    assetID: cash.id, value: Money(20_000, currency: .cny),
                    asOf: generatedAt, source: "手动", method: .manual
                ),
                try Valuation(
                    assetID: stock.id, value: Money(80_000, currency: .cny),
                    asOf: generatedAt, source: "手动", method: .manual
                ),
            ]
        )
        let empty = try LedgerSnapshot(
            portfolio: portfolio,
            exchangeRateBook: ExchangeRateBook(rates: [], snapshotDate: generatedAt),
            reportingCurrency: .cny,
            analysisInputState: AnalysisInputState(allocationPolicy: policy),
            revision: 12,
            updatedAt: generatedAt
        )
        let proposal = try ActionPlanProposalBuilder(timeZone: .gmt).build(
            ledger: empty,
            referenceDate: generatedAt
        )
        let task = try #require(proposal.tasks.first)
        let history: ActionPlanHistory
        if includeArchivedHistory {
            let reviewDate = try FinancialDate(year: 2026, month: 7, day: 25)
            let targetDate = try FinancialDate(year: 2026, month: 8, day: 10)
            let planTasks = try proposal.tasks.map {
                try ActionPlanTask(
                    id: UUID(), categorySnapshot: $0.categorySnapshot,
                    priority: $0.priority, status: .pending,
                    statusUpdatedAt: generatedAt,
                    targetDate: targetDate, reviewDate: reviewDate
                )
            }
            let plan = try ActionPlan(
                id: UUID(), title: "已归档", createdAt: generatedAt,
                targetDate: targetDate, reviewDate: reviewDate,
                sourceLedgerRevision: proposal.sourceLedgerRevision,
                reportingCurrency: proposal.reportingCurrency,
                formulaVersion: proposal.formulaVersion,
                allocationPolicyID: proposal.allocationPolicyID,
                proposalFingerprint: proposal.fingerprint,
                dataQuality: proposal.dataQuality, dataGaps: proposal.dataGaps,
                tasks: planTasks, reviews: [], archivedAt: generatedAt
            )
            history = try ActionPlanHistory(plans: [plan])
        } else {
            history = .empty
        }
        let ledger = try LedgerSnapshot(
            portfolio: portfolio,
            exchangeRateBook: empty.exchangeRateBook,
            reportingCurrency: .cny,
            analysisInputState: empty.analysisInputState,
            actionPlanHistory: history,
            revision: 12,
            updatedAt: generatedAt
        )
        return Fixture(
            ledger: ledger,
            proposal: proposal,
            proposalTaskID: "proposal:\(proposal.fingerprint):\(task.categorySnapshot.category.rawValue)",
            generatedAt: generatedAt
        )
    }

    private func replacingRevision(_ ledger: LedgerSnapshot) throws -> LedgerSnapshot {
        try LedgerSnapshot(
            portfolio: ledger.portfolio,
            exchangeRateBook: ledger.exchangeRateBook,
            reportingCurrency: ledger.reportingCurrency,
            analysisInputState: ledger.analysisInputState,
            actionPlanHistory: ledger.actionPlanHistory,
            revision: ledger.revision + 1,
            updatedAt: ledger.updatedAt.addingTimeInterval(1)
        )
    }
}
