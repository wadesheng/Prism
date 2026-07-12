import Foundation
@testable import Prism

enum AdvisorTestSupport {
    static let newsA = String(repeating: "a", count: 64)
    static let newsB = String(repeating: "b", count: 64)

    static func input(
        includeProposal: Bool = true,
        degraded: Bool = false,
        officialNewsItemIDs: [String] = [newsB, newsA],
        generatedAt: Date? = nil
    ) throws -> AdvisorAnalysisInput {
        let values = try reportAndLedger(degraded: degraded)
        let proposal: ActionPlanProposal? = if includeProposal {
            try ActionPlanProposalBuilder(timeZone: .gmt).build(
                ledger: values.ledger,
                referenceDate: values.report.snapshot.referenceDate
            )
        } else {
            nil
        }
        return try AdvisorInputBuilder().build(
            report: values.report,
            proposal: proposal,
            officialNewsItemIDs: officialNewsItemIDs,
            generatedAt: generatedAt ?? values.report.snapshot.referenceDate
        )
    }

    static func report(degraded: Bool = false) throws -> DeterministicAnalysisReport {
        try reportAndLedger(degraded: degraded).report
    }

    private static func reportAndLedger(
        degraded: Bool
    ) throws -> (report: DeterministicAnalysisReport, ledger: LedgerSnapshot) {
        let base = try PreviewData.sampleSnapshot()
        let policy = try AllocationPolicy(
            id: UUID(uuidString: "72000000-0000-0000-0000-000000000001")!,
            effectiveAt: base.updatedAt,
            ranges: [
                CategoryAllocationRange(
                    category: .cash,
                    minimumWeight: Decimal(string: "0.1")!,
                    targetWeight: Decimal(string: "0.2")!,
                    maximumWeight: Decimal(string: "0.3")!
                ),
                CategoryAllocationRange(
                    category: .fund,
                    minimumWeight: Decimal(string: "0.7")!,
                    targetWeight: Decimal(string: "0.8")!,
                    maximumWeight: Decimal(string: "0.9")!
                )
            ]
        )
        let valuations = degraded
            ? Array(base.portfolio.valuations.prefix(1))
            : base.portfolio.valuations
        let ledger = try LedgerSnapshot(
            portfolio: Portfolio(
                assets: base.portfolio.assets,
                liabilities: base.portfolio.liabilities,
                valuations: valuations
            ),
            exchangeRateBook: base.exchangeRateBook,
            reportingCurrency: base.reportingCurrency,
            analysisInputState: AnalysisInputState(allocationPolicy: policy),
            revision: 7,
            updatedAt: base.updatedAt
        )
        let report = try AnalysisPipeline().run(
            ledger: ledger,
            referenceDate: base.updatedAt,
            staleAfterDays: 30,
            evidence: .empty
        )
        return (report, ledger)
    }
}
