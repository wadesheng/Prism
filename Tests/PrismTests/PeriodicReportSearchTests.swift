import Foundation
import Testing
@testable import Prism

@Suite("Periodic report search")
struct PeriodicReportSearchTests {
    @Test("Financial dates never localize years with grouping separators")
    func financialDatePresentation() throws {
        let cutoff = try FinancialDate(year: 2026, month: 6, day: 30)
        let period = try PeriodicReportPeriod(
            start: FinancialDate(year: 2026, month: 6, day: 1),
            end: cutoff
        )

        #expect(PeriodicReportDatePresentation.day(cutoff) == "2026-06-30")
        #expect(PeriodicReportDatePresentation.month(cutoff) == "2026-06")
        #expect(
            PeriodicReportDatePresentation.range(period)
                == "2026-06-01 – 2026-06-30"
        )
        #expect(
            PeriodicReportDatePresentation.reviewRange(
                start: period.start,
                end: period.end
            ) == "2026-06-01 至 2026-06-30"
        )
    }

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

    @Test("A selected closed month routes to that exact review period")
    func closedMonthReviewPeriod() throws {
        let timeZone = TimeZone(secondsFromGMT: 0)!
        let selectedMonth = try #require(
            utcDate(year: 2026, month: 6, day: 18)
        )
        let asOf = try #require(
            utcDate(year: 2026, month: 7, day: 29)
        )

        let period = try FinancialReviewMonthRoute.period(
            for: selectedMonth,
            asOf: asOf,
            timeZone: timeZone
        )

        #expect(
            period.start
                == (try FinancialDate(year: 2026, month: 6, day: 1))
        )
        #expect(
            period.end
                == (try FinancialDate(year: 2026, month: 6, day: 30))
        )
    }

    @Test("The manager defaults to the latest fully closed month")
    func defaultReviewMonth() throws {
        let timeZone = TimeZone(secondsFromGMT: 0)!
        let asOf = try #require(
            utcDate(year: 2026, month: 7, day: 29)
        )

        let selectedMonth =
            FinancialReviewMonthRoute
                .defaultSelectedMonth(
                    asOf: asOf,
                    timeZone: timeZone
                )
        let calendar =
            BusinessDateValidator
                .utcGregorianCalendar()
        let components = calendar.dateComponents(
            [.year, .month, .day],
            from: selectedMonth
        )

        #expect(components.year == 2026)
        #expect(components.month == 6)
        #expect(components.day == 1)
    }

    @Test("The current selected month cannot start a drifting review")
    func currentMonthReviewPeriod() throws {
        let timeZone = TimeZone(secondsFromGMT: 0)!
        let selectedMonth = try #require(
            utcDate(year: 2026, month: 7, day: 3)
        )
        let asOf = try #require(
            utcDate(year: 2026, month: 7, day: 29)
        )

        #expect(throws: FinancialReviewSessionError.invalidPeriod) {
            _ = try FinancialReviewMonthRoute.period(
                for: selectedMonth,
                asOf: asOf,
                timeZone: timeZone
            )
        }
    }

    @Test("Month end becomes reviewable only after the next month begins")
    func justClosedMonthReviewPeriod() throws {
        let timeZone = TimeZone(secondsFromGMT: 0)!
        let selectedMonth = try #require(
            utcDate(year: 2026, month: 7, day: 3)
        )
        let asOf = try #require(
            utcDate(year: 2026, month: 8, day: 1)
        )

        let period = try FinancialReviewMonthRoute.period(
            for: selectedMonth,
            asOf: asOf,
            timeZone: timeZone
        )

        #expect(
            period.start
                == (try FinancialDate(year: 2026, month: 7, day: 1))
        )
        #expect(
            period.end
                == (try FinancialDate(year: 2026, month: 7, day: 31))
        )
    }

    @Test("A future selected month cannot start a financial review")
    func futureMonthReviewPeriod() throws {
        let timeZone = TimeZone(secondsFromGMT: 0)!
        let selectedMonth = try #require(
            utcDate(year: 2026, month: 8, day: 1)
        )
        let asOf = try #require(
            utcDate(year: 2026, month: 7, day: 29)
        )

        #expect(throws: FinancialReviewSessionError.invalidPeriod) {
            _ = try FinancialReviewMonthRoute.period(
                for: selectedMonth,
                asOf: asOf,
                timeZone: timeZone
            )
        }
    }

    private func utcDate(
        year: Int,
        month: Int,
        day: Int
    ) -> Date? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar.date(
            from: DateComponents(
                year: year,
                month: month,
                day: day
            )
        )
    }
}
