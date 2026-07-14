import Foundation
import Testing
@testable import Prism

@Suite("Advisor Report History domain")
struct AdvisorReportHistoryDomainTests {
    @Test("Local history identity is independent from exact and semantic input digests")
    func independentIdentityAndDigests() throws {
        let firstDate = Date(timeIntervalSince1970: 1_900_000_000)
        let secondDate = firstDate.addingTimeInterval(86_400)
        let first = try latestAdvisorFixture(generatedAt: firstDate)
        let second = try latestAdvisorFixture(generatedAt: secondDate)
        let firstID = UUID(uuidString: "a1000000-0000-0000-0000-000000000001")!
        let secondID = UUID(uuidString: "a1000000-0000-0000-0000-000000000002")!

        let firstRecord = try AdvisorReportHistoryRecord(
            id: firstID,
            origin: .manual,
            report: first.1,
            input: first.0
        )
        let secondRecord = try AdvisorReportHistoryRecord(
            id: secondID,
            origin: .manual,
            report: second.1,
            input: second.0
        )

        #expect(firstRecord.id == "advisor-history:\(firstID.uuidString.lowercased())")
        #expect(secondRecord.id == "advisor-history:\(secondID.uuidString.lowercased())")
        #expect(firstRecord.id != secondRecord.id)
        #expect(firstRecord.exactInputDigest != secondRecord.exactInputDigest)
        #expect(firstRecord.semanticInputDigest == secondRecord.semanticInputDigest)
        #expect(firstRecord.legacyReportID == nil)
        #expect(firstRecord.summary.generatedAt == firstDate)
        #expect(firstRecord.summary.origin == .manual)
    }

    @Test("Semantic digest ignores ledger and proposal revision metadata")
    func semanticDigestIgnoresRevision() throws {
        let ledger = try PreviewData.sampleSnapshot()
        let revisedLedger = try LedgerSnapshot(
            portfolio: ledger.portfolio,
            exchangeRateBook: ledger.exchangeRateBook,
            reportingCurrency: ledger.reportingCurrency,
            analysisInputState: ledger.analysisInputState,
            importHistory: ledger.importHistory,
            reportHistory: ledger.reportHistory,
            actionPlanHistory: ledger.actionPlanHistory,
            institutions: ledger.institutions,
            accounts: ledger.accounts,
            transfers: ledger.transfers,
            referencedInstitutionIDs: ledger.referencedInstitutionIDs,
            referencedAccountIDs: ledger.referencedAccountIDs,
            revision: ledger.revision + 1,
            updatedAt: ledger.updatedAt
        )
        let generatedAt = Date(timeIntervalSince1970: 1_900_000_000)
        let builder = DefaultAdvisorAnalysisInputBuilder()
        let source = try builder.build(ledger: ledger, generatedAt: generatedAt, timeZone: .gmt)
        let revised = try builder.build(
            ledger: revisedLedger,
            generatedAt: generatedAt,
            timeZone: .gmt
        )

        #expect(source.canonicalDigest != revised.canonicalDigest)
        #expect(try source.semanticDigest() == revised.semanticDigest())
    }

    @Test("Date filters preserve the displayed civil day and use Beijing boundaries")
    func beijingDateFilterBoundaries() throws {
        let displayTimeZone = try #require(TimeZone(identifier: "Pacific/Kiritimati"))
        var displayCalendar = Calendar(identifier: .gregorian)
        displayCalendar.timeZone = displayTimeZone
        let selection = try #require(displayCalendar.date(from: DateComponents(
            year: 2026,
            month: 7,
            day: 14
        )))

        #expect(try AdvisorReportHistoryDateFilter.startOfBeijingDay(
            for: selection,
            displayedIn: displayTimeZone
        ) == Date(timeIntervalSince1970: 1_783_958_400))
        #expect(try AdvisorReportHistoryDateFilter.dayAfterBeijingDay(
            for: selection,
            displayedIn: displayTimeZone
        ) == Date(timeIntervalSince1970: 1_784_044_800))
    }
}
