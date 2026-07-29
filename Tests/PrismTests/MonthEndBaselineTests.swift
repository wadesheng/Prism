import Foundation
import Testing
@testable import Prism

@Suite("Month-end financial baselines")
struct MonthEndBaselineTests {
    private let cutoff = try! FinancialDate(
        year: 2026,
        month: 6,
        day: 30
    )
    private let createdAt = Date(
        timeIntervalSince1970: 1_783_036_800
    ) // 2026-07-03 UTC

    @Test("A baseline freezes only evidence and rates available by cutoff")
    func rejectsFutureBackfill() throws {
        let ledger = try makeLedger()

        let baseline = try MonthEndBaselineBuilder().build(
            ledger: ledger,
            cutoff: cutoff,
            reportingCurrency: .cny,
            createdAt: createdAt
        )

        let asset = try #require(baseline.assets.first)
        #expect(
            asset.valuation?.asOf
                == Date(
                    timeIntervalSince1970: 1_780_185_600
                )
        )
        #expect(asset.evidenceDate == (try FinancialDate(
            year: 2026,
            month: 5,
            day: 31
        )))
        #expect(
            asset.convertedValue
                == (try Money(700, currency: .cny))
        )
        #expect(baseline.exchangeRates.count == 1)
        #expect(baseline.exchangeRates.first?.rate == 7)
        #expect(baseline.status == .complete)
        #expect(baseline.coverage.coverageRatio == 1)
    }

    @Test("Missing evidence and currency conversion remain explicit and incomplete")
    func preservesCoverageGaps() throws {
        let missing = try Asset(
            name: "Unvalued",
            category: .stock,
            market: .unitedStates,
            currency: .usd,
            liquidity: .high
        )
        let ledger = try makeLedger(
            extraAssets: [missing],
            includeRate: false
        )

        let baseline = try MonthEndBaselineBuilder().build(
            ledger: ledger,
            cutoff: cutoff,
            reportingCurrency: .cny,
            createdAt: createdAt
        )

        #expect(baseline.status == .incomplete)
        #expect(
            baseline.assets.first {
                $0.id == missing.id
            }?.status == .missing
        )
        #expect(baseline.coverage.coverageRatio < 1)
        #expect(
            baseline.coverage.unconvertedValues.contains(
                try Money(100, currency: .usd)
            )
        )
    }

    @Test("A Shanghai July 1 valuation remains July evidence at the local month boundary")
    func valuationEvidenceUsesBaselineTimeZone() throws {
        let shanghai = try #require(
            TimeZone(identifier: "Asia/Shanghai")
        )
        let utcCalendar =
            BusinessDateValidator.utcGregorianCalendar()
        let valuationInstant = try #require(
            utcCalendar.date(
                from: DateComponents(
                    timeZone: .gmt,
                    year: 2026,
                    month: 6,
                    day: 30,
                    hour: 16
                )
            )
        )
        let baselineCreatedAt = try #require(
            utcCalendar.date(
                from: DateComponents(
                    timeZone: .gmt,
                    year: 2026,
                    month: 7,
                    day: 31,
                    hour: 16
                )
            )
        )
        let asset = try Asset(
            name: "上海现金",
            category: .cash,
            market: .notApplicable,
            currency: .cny,
            liquidity: .high
        )
        let valuation = try Valuation(
            assetID: asset.id,
            value: Money(10_000, currency: .cny),
            asOf: valuationInstant,
            source: "7 月 1 日零点余额",
            method: .manual
        )
        let ledger = try LedgerSnapshot(
            portfolio: Portfolio(
                assets: [asset],
                valuations: [valuation]
            ),
            exchangeRateBook: ExchangeRateBook(
                rates: [],
                snapshotDate: baselineCreatedAt
            ),
            reportingCurrency: .cny,
            revision: 1,
            updatedAt: valuationInstant
        )

        let baseline = try MonthEndBaselineBuilder().build(
            ledger: ledger,
            cutoff: FinancialDate(
                year: 2026,
                month: 7,
                day: 31
            ),
            reportingCurrency: .cny,
            createdAt: baselineCreatedAt,
            timeZone: shanghai
        )
        let fact = try #require(baseline.assets.first)

        #expect(
            fact.evidenceDate == (try FinancialDate(
                year: 2026,
                month: 7,
                day: 1
            ))
        )
        #expect(fact.reviewCadence == .monthly)
        #expect(fact.status == .notDue)
    }

    @Test("A correction creates a new immutable version and supersedes only through history")
    func correctionVersions() throws {
        let ledger = try makeLedger()
        let first = try MonthEndBaselineBuilder().build(
            ledger: ledger,
            cutoff: cutoff,
            reportingCurrency: .cny,
            createdAt: createdAt
        )
        let correction = try MonthEndBaselineBuilder().build(
            ledger: ledger,
            cutoff: cutoff,
            reportingCurrency: .cny,
            createdAt:
                createdAt.addingTimeInterval(86_400),
            correcting: first
        )
        let history = try MonthEndBaselineHistory(
            baselines: [first, correction]
        )

        #expect(first.version == 1)
        #expect(correction.version == 2)
        #expect(correction.correctsBaselineID == first.id)
        #expect(history.isSuperseded(first.id))
        #expect(
            history.effective(
                cutoff: cutoff,
                reportingCurrency: .cny
            ) == correction
        )
        let data = try JSONEncoder().encode(history)
        #expect(
            try JSONDecoder().decode(
                MonthEndBaselineHistory.self,
                from: data
            ) == history
        )
    }

    @Test("AppStore freezes one baseline in one CAS revision")
    @MainActor
    func storeFreezesAtomically() async throws {
        let base = try makeLedger()
        let reviewSession = try FinancialReviewSession(
            period: FinancialReviewPeriod(
                start: FinancialDate(
                    year: cutoff.year,
                    month: cutoff.month,
                    day: 1
                ),
                end: cutoff
            ),
            initialAccountIDs: [],
            sourceLedgerRevision: base.revision,
            completionLedgerRevision:
                base.revision,
            status: .completed,
            startedAt: base.updatedAt
        )
        let initial = try reviewLedger(
            base,
            session: reviewSession
        )
        let repository = InMemoryLedgerRepository(
            snapshot: initial
        )
        let store = AppStore(repository: repository)
        await store.load()

        #expect(
            await store.freezeMonthEndBaseline(
                cutoff: cutoff,
                reportingCurrency: .cny,
                reviewSessionID: reviewSession.id,
                at: createdAt
            )
        )
        let saved = try #require(store.snapshot)
        #expect(saved.revision == initial.revision + 1)
        #expect(
            saved.monthEndBaselineHistory.baselines.count
                == 1
        )
        #expect(
            try JSONDecoder().decode(
                LedgerSnapshot.self,
                from: JSONEncoder().encode(saved)
            ).monthEndBaselineHistory
                == saved.monthEndBaselineHistory
        )
        let csv = try ReadableLedgerExportService()
            .csv(snapshot: saved)
        let csvText = try #require(
            String(data: csv, encoding: .utf8)
        )
        #expect(csvText.contains("monthEndBaseline"))
        #expect(
            csvText.contains("monthEndBaselineAsset")
        )
        let backup = try PrismBackupService(
            iterations: 100_000
        ).seal(
            snapshot: saved,
            passphrase: "month-end-baseline",
            exportedAt: saved.updatedAt
        )
        #expect(
            try PrismBackupService(
                iterations: 100_000
            ).open(
                backup,
                passphrase: "month-end-baseline"
            ).snapshot.monthEndBaselineHistory
                == saved.monthEndBaselineHistory
        )
        let baseline = try #require(
            saved.monthEndBaselineHistory.baselines.first
        )
        let advisorInput = try
            DefaultAdvisorAnalysisInputBuilder().build(
                ledger: saved,
                generatedAt: saved.updatedAt,
                timeZone: TimeZone(secondsFromGMT: 0)!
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
            String(decoding: $0, as: UTF8.self).lowercased()
        }) {
            for forbidden in [
                baseline.id.uuidString.lowercased(),
                "monthendbaselinehistory",
                "monthendfinancialbaseline",
                "may statement",
            ] {
                #expect(!body.contains(forbidden))
            }
        }
    }

    @Test("Review-gated freeze rejects partial scope then enables a separate monthly report")
    @MainActor
    func reviewGatedFreezeAndReport() async throws {
        let base = try makeLedger()
        let assetID = try #require(
            base.portfolio.activeAssets.first?.id
        )
        let liabilityID = try #require(
            base.portfolio
                .activeLiabilities.first?.id
        )
        let period = try FinancialReviewPeriod(
            start: FinancialDate(
                year: 2026,
                month: 6,
                day: 1
            ),
            end: cutoff
        )
        let partial = try FinancialReviewSession(
            period: period,
            initialAccountIDs: [],
            initialAssetIDs: [assetID],
            initialLiabilityIDs: [liabilityID],
            sourceValuationIDs:
                base.portfolio.valuations.map(\.id),
            sourceLiabilityObservationIDs:
                base.liabilityBalanceHistory
                    .observations.map(\.id),
            sourceLedgerRevision: base.revision,
            status: .inProgress,
            startedAt: base.updatedAt
        )
        let partialLedger =
            try reviewLedger(
                base,
                session: partial
            )
        let partialStore = AppStore(
            repository:
                InMemoryLedgerRepository(
                    snapshot: partialLedger
                )
        )
        await partialStore.load()
        #expect(
            !(await partialStore
                .freezeMonthEndBaseline(
                    cutoff: cutoff,
                    reportingCurrency: .cny,
                    reviewSessionID: partial.id,
                    at: createdAt
                ))
        )
        #expect(
            partialStore.lastError
                == .financialReviewNotComplete(
                    partial.id
                )
        )

        let completed =
            try FinancialReviewSession(
                period: period,
                initialAccountIDs: [],
                initialAssetIDs: [assetID],
                initialLiabilityIDs:
                    [liabilityID],
                sourceValuationIDs: [],
                sourceLiabilityObservationIDs:
                    [],
                sourceLedgerRevision: 0,
                completionLedgerRevision:
                    base.revision,
                status: .completed,
                startedAt: base.updatedAt
            )
        let completedLedger =
            try reviewLedger(
                base,
                session: completed
            )
        let store = AppStore(
            repository:
                InMemoryLedgerRepository(
                    snapshot: completedLedger
                )
        )
        await store.load()
        #expect(
            await store.freezeMonthEndBaseline(
                cutoff: cutoff,
                reportingCurrency: .cny,
                reviewSessionID: completed.id,
                at: createdAt
            )
        )
        let baseline = try #require(
            store.snapshot?
                .monthEndBaselineHistory
                .baselines.last
        )
        #expect(baseline.status == .complete)
        #expect(
            baseline.formulaVersion
                == MonthEndFinancialBaseline
                    .formulaVersion
        )
        #expect(
            await store.generatePeriodicReport(
                kind: .monthly,
                at: max(
                    createdAt
                        .addingTimeInterval(60),
                    try #require(
                        store.snapshot?
                            .updatedAt
                    )
                )
            )
        )
        let report = try #require(
            store.snapshot?.reportHistory
                .reports.last
        )
        #expect(
            report.monthEndBaselineID
                == baseline.id
        )
        #expect(
            report.dataGaps.contains(
                .baselineMissing
            )
        )
    }

    @Test("Monthly reports reference the frozen baseline instead of later ledger facts")
    func monthlyReportUsesBaseline() throws {
        let ledger = try makeLedger()
        let baseline = try MonthEndBaselineBuilder().build(
            ledger: ledger,
            cutoff: cutoff,
            reportingCurrency: .cny,
            createdAt: createdAt
        )

        let report = try PeriodicReportGenerator(
            timeZone: TimeZone(secondsFromGMT: 0)!
        ).generate(
            kind: .monthly,
            ledger: ledger,
            generatedAt:
                createdAt.addingTimeInterval(60),
            baseline: nil,
            monthEndBaseline: baseline
        )

        #expect(report.monthEndBaselineID == baseline.id)
        #expect(report.period.end == cutoff)
        #expect(
            report.snapshot.totalAssets
                == (try Money(700, currency: .cny))
        )
        #expect(
            report.snapshot.netWorth
                == (try Money(500, currency: .cny))
        )
        #expect(
            !report.dataGaps.contains(
                .monthEndBaselineMissing
            )
        )
    }

    @Test("Twenty years of monthly baselines remain bounded through search, backup and export")
    func twentyYearHistoryPerformance() throws {
        let calendar =
            BusinessDateValidator.utcGregorianCalendar()
        let zero = try Money(0, currency: .cny)
        let coverage = try MonthEndCoverage(
            objectCount: 0,
            convertedObjectCount: 0,
            convertedAssetValue: zero,
            convertedLiabilityValue: zero,
            unconvertedValues: []
        )
        let start = try #require(
            calendar.date(
                from: DateComponents(
                    calendar: calendar,
                    timeZone: .gmt,
                    year: 2006,
                    month: 1,
                    day: 1
                )
            )
        )
        let clock = ContinuousClock()
        let began = clock.now
        let baselines = try (0..<240).map {
            offset in
            let monthStart = try #require(
                calendar.date(
                    byAdding: .month,
                    value: offset,
                    to: start
                )
            )
            let nextMonth = try #require(
                calendar.date(
                    byAdding: .month,
                    value: 1,
                    to: monthStart
                )
            )
            let cutoffInstant = try #require(
                calendar.date(
                    byAdding: .day,
                    value: -1,
                    to: nextMonth
                )
            )
            let components = try #require(
                BusinessDateValidator
                    .supportedComponents(
                        for: cutoffInstant,
                        calendar: calendar
                    )
            )
            return try MonthEndFinancialBaseline(
                cutoff: FinancialDate(
                    year: components.year,
                    month: components.month,
                    day: components.day
                ),
                reportingCurrency: .cny,
                sourceLedgerRevision: 0,
                version: 1,
                createdAt: nextMonth,
                assets: [],
                liabilities: [],
                exchangeRates: [],
                coverage: coverage
            )
        }
        let history = try MonthEndBaselineHistory(
            baselines: baselines
        )
        let searchMatches = history.baselines.filter {
            $0.cutoff.year == 2025
        }
        let updatedAt = try #require(
            calendar.date(
                from: DateComponents(
                    calendar: calendar,
                    timeZone: .gmt,
                    year: 2026,
                    month: 1,
                    day: 2
                )
            )
        )
        let ledger = try LedgerSnapshot(
            portfolio: Portfolio(),
            exchangeRateBook: ExchangeRateBook(
                rates: [],
                snapshotDate: updatedAt
            ),
            reportingCurrency: .cny,
            monthEndBaselineHistory: history,
            revision: 0,
            updatedAt: updatedAt
        )
        let csv = try ReadableLedgerExportService()
            .csv(snapshot: ledger)
        let backup = try PrismBackupService(
            iterations: 100_000
        ).seal(
            snapshot: ledger,
            passphrase: "twenty-year-history",
            exportedAt: updatedAt
        )
        let restored = try PrismBackupService(
            iterations: 100_000
        ).open(
            backup,
            passphrase: "twenty-year-history"
        )
        let elapsed = began.duration(to: clock.now)

        #expect(history.baselines.count == 240)
        #expect(searchMatches.count == 12)
        #expect(csv.count > 0)
        #expect(
            restored.snapshot.monthEndBaselineHistory
                == history
        )
        if PerformanceAssertionGate.isEnabled {
            #expect(elapsed < .seconds(10))
        }
    }

    private func makeLedger(
        extraAssets: [Asset] = [],
        includeRate: Bool = true
    ) throws -> LedgerSnapshot {
        let asset = try Asset(
            name: "ETF",
            category: .stock,
            market: .unitedStates,
            currency: .usd,
            liquidity: .high
        )
        let oldValue = try Valuation(
            assetID: asset.id,
            value: Money(100, currency: .usd),
            asOf: Date(
                timeIntervalSince1970: 1_780_185_600
            ),
            source: "May statement",
            method: .manual
        )
        let futureValue = try Valuation(
            assetID: asset.id,
            value: Money(999, currency: .usd),
            asOf: Date(
                timeIntervalSince1970: 1_783_123_200
            ),
            source: "July statement",
            method: .manual
        )
        let liability = try Liability(
            name: "Mortgage",
            kind: .mortgage,
            balance: Money(200, currency: .cny),
            annualInterestRate: 0.04
        )
        var rates: [ExchangeRate] = []
        if includeRate {
            rates = [
                try ExchangeRate(
                    base: .usd,
                    quote: .cny,
                    rate: 7,
                    asOf: Date(
                        timeIntervalSince1970:
                            1_780_185_600
                    ),
                    source: "May FX"
                ),
                try ExchangeRate(
                    base: .usd,
                    quote: .cny,
                    rate: 9,
                    asOf: Date(
                        timeIntervalSince1970:
                            1_783_123_200
                    ),
                    source: "July FX"
                ),
            ]
        }
        return try LedgerSnapshot(
            portfolio: Portfolio(
                assets: [asset] + extraAssets,
                liabilities: [liability],
                valuations: [oldValue, futureValue]
            ),
            exchangeRateBook: ExchangeRateBook(
                rates: rates,
                snapshotDate: createdAt
            ),
            reportingCurrency: .cny,
            revision: 4,
            updatedAt: Date(
                timeIntervalSince1970: 1_780_185_600
            )
        )
    }

    private func reviewLedger(
        _ base: LedgerSnapshot,
        session: FinancialReviewSession
    ) throws -> LedgerSnapshot {
        try LedgerSnapshot(
            portfolio: base.portfolio,
            exchangeRateBook:
                base.exchangeRateBook,
            reportingCurrency:
                base.reportingCurrency,
            liabilityBalanceHistory:
                base.liabilityBalanceHistory,
            financialReviewSessionHistory:
                FinancialReviewSessionHistory(
                    sessions: [session]
                ),
            revision: base.revision,
            updatedAt: base.updatedAt
        )
    }
}
