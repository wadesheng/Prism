import Foundation
import Testing
@testable import Prism

@Suite("Deterministic action plan builders")
struct ActionPlanProposalTests {
    private let referenceDate = Date(timeIntervalSince1970: 1_783_843_200)
    private let utc = TimeZone(secondsFromGMT: 0)!

    @Test("Proposal contains only out-of-range categories in stable priority order")
    func deterministicProposal() throws {
        let ledger = try makeLedger(revision: 12)
        let builder = ActionPlanProposalBuilder(timeZone: utc)
        let first = try builder.build(ledger: ledger, referenceDate: referenceDate)
        let second = try builder.build(ledger: ledger, referenceDate: referenceDate)

        #expect(first.tasks.map(\.categorySnapshot.category) == [.cash, .stock])
        #expect(first.tasks.map(\.priority) == [.critical, .critical])
        #expect(first.fingerprint == second.fingerprint)
        #expect(first.fingerprint.count == 64)
        #expect(first.dataGaps.contains(.executionEvidenceMissing))

        let changedRevision = try builder.build(
            ledger: makeLedger(revision: 13),
            referenceDate: referenceDate
        )
        #expect(changedRevision.fingerprint != first.fingerprint)
    }

    @Test("Proposal reports missing prerequisites instead of inventing tasks")
    func unavailableProposal() throws {
        let ledger = try makeLedger(revision: 12, includePolicy: false)
        #expect(throws: ActionPlanProposalError.allocationPolicyMissing) {
            try ActionPlanProposalBuilder(timeZone: utc).build(
                ledger: ledger,
                referenceDate: referenceDate
            )
        }
    }

    @Test("Reviews compare category facts and expose attribution and compatibility gaps")
    func honestReview() throws {
        let ledger = try makeLedger(revision: 12)
        let proposal = try ActionPlanProposalBuilder(timeZone: utc).build(
            ledger: ledger,
            referenceDate: referenceDate
        )
        let targetDate = try FinancialDate(year: 2026, month: 8, day: 10)
        let reviewDate = try FinancialDate(year: 2026, month: 7, day: 25)
        let tasks = try proposal.tasks.enumerated().map { index, proposed in
            try ActionPlanTask(
                id: UUID(uuidString: String(
                    format: "70000000-0000-0000-0000-%012d",
                    index + 1
                ))!,
                categorySnapshot: proposed.categorySnapshot,
                priority: proposed.priority,
                status: .pending,
                statusUpdatedAt: referenceDate,
                targetDate: targetDate,
                reviewDate: reviewDate
            )
        }
        let plan = try ActionPlan(
            id: UUID(),
            title: "复核资产配置",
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

        let reviewedAt = referenceDate.addingTimeInterval(60)
        let review = try ActionPlanReviewBuilder(timeZone: utc).build(
            plan: plan,
            ledger: ledger,
            reviewedAt: reviewedAt
        )
        #expect(review.changes.allSatisfy { $0.valueChange.amount == .zero })
        #expect(review.changes.allSatisfy { $0.weightChange == .zero })
        #expect(review.gaps == [.attributionUnavailable])

        let incompatible = try ActionPlanReviewBuilder(timeZone: utc).build(
            plan: plan,
            ledger: makeLedger(revision: 13, reportingCurrency: .usd),
            reviewedAt: reviewedAt
        )
        #expect(incompatible.currentCategories.isEmpty)
        #expect(incompatible.gaps == [.attributionUnavailable, .reportingCurrencyChanged])
    }

    private func makeLedger(
        revision: Int,
        includePolicy: Bool = true,
        reportingCurrency: Currency = .cny
    ) throws -> LedgerSnapshot {
        let cash = try Asset(
            id: UUID(uuidString: "71000000-0000-0000-0000-000000000001")!,
            name: "现金",
            category: .cash,
            market: .notApplicable,
            currency: .cny,
            liquidity: .high
        )
        let stock = try Asset(
            id: UUID(uuidString: "71000000-0000-0000-0000-000000000002")!,
            name: "权益",
            category: .stock,
            market: .mainlandChina,
            currency: .cny,
            liquidity: .low
        )
        let valuations = [
            try Valuation(
                assetID: cash.id,
                value: Money(20_000, currency: .cny),
                asOf: referenceDate,
                source: "手动",
                method: .manual
            ),
            try Valuation(
                assetID: stock.id,
                value: Money(80_000, currency: .cny),
                asOf: referenceDate,
                source: "手动",
                method: .manual
            ),
        ]
        let policy = try AllocationPolicy(
            id: UUID(uuidString: "72000000-0000-0000-0000-000000000001")!,
            effectiveAt: referenceDate,
            ranges: [
                CategoryAllocationRange(
                    category: .cash,
                    minimumWeight: Decimal(string: "0.3")!,
                    targetWeight: Decimal(string: "0.4")!,
                    maximumWeight: Decimal(string: "0.5")!
                ),
                CategoryAllocationRange(
                    category: .stock,
                    minimumWeight: Decimal(string: "0.5")!,
                    targetWeight: Decimal(string: "0.6")!,
                    maximumWeight: Decimal(string: "0.7")!
                ),
            ]
        )
        return try LedgerSnapshot(
            portfolio: Portfolio(assets: [cash, stock], valuations: valuations),
            exchangeRateBook: ExchangeRateBook(rates: [], snapshotDate: referenceDate),
            reportingCurrency: reportingCurrency,
            analysisInputState: AnalysisInputState(
                allocationPolicy: includePolicy ? policy : nil
            ),
            revision: revision,
            updatedAt: referenceDate
        )
    }
}
