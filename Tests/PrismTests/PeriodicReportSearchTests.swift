import Foundation
import Testing
@testable import Prism

@Suite("Periodic report search")
struct PeriodicReportSearchTests {
    @Test("A hidden generated report cannot replace the visible selection")
    func hiddenPreferredSelection() {
        let visibleIDs = ["visible-a", "visible-c"]

        #expect(
            PeriodicReportSearch.reconciledSelection(
                current: "visible-a",
                preferred: "hidden-b",
                visibleIDs: visibleIDs
            ) == "visible-a"
        )
        #expect(
            PeriodicReportSearch.reconciledSelection(
                current: "hidden-old",
                preferred: "hidden-b",
                visibleIDs: visibleIDs
            ) == "visible-a"
        )
    }

    @Test("Visible report metadata is searchable")
    func visibleMetadata() throws {
        let generatedAt = Date(timeIntervalSince1970: 1_783_756_800)
        let ledger = try LedgerSnapshot(
            portfolio: Portfolio(assets: [], liabilities: [], valuations: []),
            exchangeRateBook: ExchangeRateBook(rates: [], snapshotDate: generatedAt),
            reportingCurrency: .usd,
            revision: 17,
            updatedAt: generatedAt.addingTimeInterval(-1)
        )
        let report = try PeriodicReportGenerator(
            timeZone: TimeZone(secondsFromGMT: 0)!
        ).generate(
            kind: .quarterly,
            ledger: ledger,
            generatedAt: generatedAt,
            baseline: nil
        )

        let fields = PeriodicReportSearch.fields(for: report)
        let currencyLabel = PeriodicReportSearch.currencyLabel(for: report)

        #expect(fields.contains("季报"))
        #expect(fields.contains("2026-07-01 – 2026-07-11"))
        #expect(fields.contains("部分可用"))
        #expect(currencyLabel == "报告币种 USD")
        #expect(fields.contains(currencyLabel))
        #expect(fields.contains("修订 17"))
        #expect(WorkspaceSearch.matches(query: "季报", fields: fields))
        #expect(WorkspaceSearch.matches(query: "07-11", fields: fields))
        #expect(WorkspaceSearch.matches(query: "部分可", fields: fields))
        #expect(WorkspaceSearch.matches(query: "报告币种 usd", fields: fields))
        #expect(WorkspaceSearch.matches(query: "修订 17", fields: fields))
    }
}
