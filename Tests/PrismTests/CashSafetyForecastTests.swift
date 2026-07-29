import Foundation
import Testing
@testable import Prism

@Suite("90-day explicit cash safety forecast")
struct CashSafetyForecastTests {
    private let analysisDate = try! FinancialDate(
        year: 2026,
        month: 7,
        day: 1
    )
    private let createdAt = Date(
        timeIntervalSince1970: 1_782_907_200
    ) // 2026-07-01 12:00 UTC

    @Test("Incomplete forecast recovery routes each evidence type to an executable destination")
    func incompleteRecoveryDestinations() throws {
        let assetID = UUID(
            uuidString:
                "00000000-0000-0000-0000-000000000001"
        )!
        let secondAssetID = UUID(
            uuidString:
                "00000000-0000-0000-0000-000000000002"
        )!
        let eventID = UUID()
        let presenter =
            CashSafetyRecoveryPresenter()

        #expect(
            presenter.destinations(
                for: [.missingMonthEndBaseline]
            ) == [.financialReview]
        )
        #expect(
            presenter.destinations(
                for: [
                    .missingEventExchangeRate(
                        eventVersionID: eventID,
                        currency: .usd
                    ),
                ]
            ) == [.marketDataSettings]
        )
        #expect(
            presenter.destinations(
                for: [
                    .staleCashEvidence(assetID),
                ]
            ) == [.assetValuation(assetID)]
        )
        #expect(
            presenter.destinations(
                for: [
                    .staleMonthEndBaseline(
                        UUID()
                    ),
                    .incompleteMonthEndBaseline(
                        UUID()
                    ),
                    .missingCashValuation(
                        secondAssetID
                    ),
                    .staleCashEvidence(
                        assetID
                    ),
                    .missingExchangeRate(
                        assetID: assetID,
                        currency: .hkd
                    ),
                    .missingEventExchangeRate(
                        eventVersionID:
                            eventID,
                        currency: .usd
                    ),
                    .missingCashValuation(
                        assetID
                    ),
                ]
            ) == [
                .financialReview,
                .assetValuation(assetID),
                .assetValuation(
                    secondAssetID
                ),
                .marketDataSettings,
            ]
        )

        let shanghai = try #require(
            TimeZone(
                identifier: "Asia/Shanghai"
            )
        )
        let july29 = try #require(
            Calendar(
                identifier: .gregorian
            ).date(
                from: DateComponents(
                    timeZone: shanghai,
                    year: 2026,
                    month: 7,
                    day: 29,
                    hour: 12
                )
            )
        )
        let period = try #require(
            CashSafetyReviewPeriodResolver()
                .previousClosedMonth(
                    before: july29,
                    timeZone: shanghai
                )
        )
        #expect(
            period.start
                == (try FinancialDate(
                    year: 2026,
                    month: 6,
                    day: 1
                ))
        )
        #expect(
            period.end
                == (try FinancialDate(
                    year: 2026,
                    month: 6,
                    day: 30
                ))
        )
    }

    @Test("Intervals remain intervals and exactly zero is not a shortfall")
    func rangeAndZeroBoundary() throws {
        let available = try cashAsset(
            name: "Daily cash",
            amount: 1_000,
            accessibility: .immediatelyAvailable
        )
        let restricted = try cashAsset(
            name: "Restricted cash",
            amount: 999,
            accessibility: .restricted
        )
        let outflow = try event(
            name: "Tax",
            direction: .outflow,
            minimum: 200,
            maximum: 300,
            day: 10
        )
        let inflow = try event(
            name: "Refund",
            direction: .inflow,
            minimum: 50,
            maximum: 100,
            day: 15
        )
        let exactOutflow = try event(
            name: "Final payment",
            direction: .outflow,
            minimum: 750,
            maximum: 750,
            day: 20
        )
        let ledger = try ledger(
            assets: [available.asset, restricted.asset],
            valuations: [
                available.valuation,
                restricted.valuation,
            ],
            accounts: [
                available.account,
                restricted.account,
            ],
            events: [outflow, inflow, exactOutflow]
        )

        let forecast = try CashSafetyForecastEngine()
            .forecast(
                ledger: ledger,
                analysisDate: analysisDate,
                reportingCurrency: .cny,
                createdAt: createdAt,
                timeZone: .gmt
            )

        #expect(forecast.points[0].lowerBalance.amount == 1_000)
        #expect(forecast.points[1].lowerBalance.amount == 700)
        #expect(forecast.points[1].upperBalance.amount == 800)
        #expect(forecast.points[2].lowerBalance.amount == 750)
        #expect(forecast.points[2].upperBalance.amount == 900)
        #expect(forecast.points[3].lowerBalance.amount == 0)
        #expect(forecast.points[3].upperBalance.amount == 150)
        #expect(forecast.minimumLowerBalance.amount == 0)
        #expect(forecast.earliestShortfallDate == nil)
    }

    @Test("Cross-currency events use explicit FX and missing FX remains a gap")
    func exchangeRateEvidence() throws {
        let converted = try event(
            name: "USD expense",
            direction: .outflow,
            minimum: 10,
            maximum: 20,
            day: 10,
            currency: .usd
        )
        let ledgerWithRate = try ledger(
            events: [converted],
            rates: [
                try ExchangeRate(
                    base: .usd,
                    quote: .cny,
                    rate: 7,
                    asOf: analysisDate.utcStartDate,
                    source: "test"
                )
            ]
        )
        let withRate = try CashSafetyForecastEngine()
            .forecast(
                ledger: ledgerWithRate,
                analysisDate: analysisDate,
                reportingCurrency: .cny,
                createdAt: createdAt,
                timeZone: .gmt
            )
        #expect(withRate.points[1].lowerBalance.amount == -140)
        #expect(withRate.points[1].upperBalance.amount == -70)

        let withoutRate = try CashSafetyForecastEngine()
            .forecast(
                ledger: try ledger(events: [converted]),
                analysisDate: analysisDate,
                reportingCurrency: .cny,
                createdAt: createdAt,
                timeZone: .gmt
            )
        #expect(
            withoutRate.gaps.contains(
                .missingEventExchangeRate(
                    eventVersionID: converted.id,
                    currency: .usd
                )
            )
        )
        #expect(withoutRate.points.allSatisfy {
            $0.lowerBalance.amount == 0
                && $0.upperBalance.amount == 0
        })
    }

    @Test("A forecast keeps the exact event version after later edits")
    @MainActor
    func stableVersionReferences() async throws {
        let first = try event(
            name: "Original",
            direction: .outflow,
            minimum: 100,
            maximum: 100,
            day: 10,
            createdAt: createdAt
        )
        let mutationTime =
            createdAt.addingTimeInterval(60)
        let initial = try ledger(events: [first])
        let repository = InMemoryLedgerRepository(
            snapshot: initial
        )
        let store = AppStore(
            repository: repository,
            clock: CashSafetyFixedClock(mutationTime)
        )
        await store.load()

        #expect(
            await store.generateCashSafetyForecast(
                analysisDate: analysisDate,
                reportingCurrency: .cny,
                at: mutationTime
            )
        )
        #expect(
            await store.updateExpectedCashEvent(
                eventID: first.eventID,
                name: "Corrected",
                direction: .outflow,
                amount: try ExpectedCashAmountRange(
                    try Money(200, currency: .cny)
                ),
                occurrenceDate: first.occurrenceDate,
                necessity: .necessary,
                at: mutationTime
            )
        )

        let saved = try #require(store.snapshot)
        let forecast = try #require(
            saved.cashSafetyForecastHistory
                .forecasts.first
        )
        #expect(forecast.eventVersionIDs == [first.id])
        #expect(
            saved.expectedCashEventHistory.latest
                .first?.version == 2
        )
        #expect(
            saved.expectedCashEventHistory.latest
                .first?.name == "Corrected"
        )
        #expect(
            CashSafetyForecastSelector()
                .availability(
                    in: saved,
                    analysisDate: analysisDate
                ) == .stale
        )
        let dashboard = DashboardPresenter()
            .present(
                saved,
                referenceDate: mutationTime
            )
        #expect(dashboard.cashSafety == nil)
        #expect(
            dashboard.cashSafetyNeedsRecalculation
        )
        let reminders =
            FinancialReminderEngine()
                .evaluate(
                    ledger: saved,
                    referenceDate:
                        mutationTime,
                    timeZone:
                        TimeZone(
                            secondsFromGMT: 0
                        )!
                )
        #expect(
            reminders.contains {
                $0.kind == .cashForecastStale
            }
        )
        #expect(
            !reminders.contains {
                $0.kind
                    == .cashOverallShortfall
                    || $0.kind
                        == .cashAccountShortfall
            }
        )
        let report = try PeriodicReportGenerator(
            timeZone:
                TimeZone(secondsFromGMT: 0)!
        ).generate(
            kind: .monthly,
            ledger: saved,
            generatedAt:
                mutationTime.addingTimeInterval(60),
            baseline: nil
        )
        #expect(report.cashSafetyFact == nil)
        #expect(
            report.dataGaps.contains(
                .cashSafetyForecastMissing
            )
        )
        #expect(
            try JSONDecoder().decode(
                LedgerSnapshot.self,
                from: JSONEncoder().encode(saved)
            ).cashSafetyForecastHistory == saved
                .cashSafetyForecastHistory
        )
    }

    @Test("Changing reporting currency expires the forecast everywhere")
    @MainActor
    func reportingCurrencyExpiresForecast() async throws {
        let planned = try event(
            name: "Planned expense",
            direction: .outflow,
            minimum: 100,
            maximum: 100,
            day: 10,
            createdAt: createdAt
        )
        let mutationTime =
            createdAt.addingTimeInterval(60)
        let store = AppStore(
            repository: InMemoryLedgerRepository(
                snapshot: try ledger(
                    events: [planned]
                )
            ),
            clock:
                CashSafetyFixedClock(
                    mutationTime
                )
        )
        await store.load()

        #expect(
            await store.generateCashSafetyForecast(
                analysisDate: analysisDate,
                reportingCurrency: .cny,
                at: mutationTime
            )
        )
        let generated = try #require(
            store.snapshot
        )
        guard case .incomplete =
                CashSafetyForecastSelector()
                    .availability(
                        in: generated,
                        analysisDate: analysisDate
                    ) else {
            Issue.record(
                "A compatible forecast without a month-end baseline should be incomplete, not stale."
            )
            return
        }

        #expect(
            await store.updateReportingCurrency(
                .usd
            )
        )
        let switched = try #require(
            store.snapshot
        )
        #expect(
            CashSafetyForecastSelector()
                .availability(
                    in: switched,
                    analysisDate: analysisDate
                ) == .stale
        )
        let dashboard = DashboardPresenter()
            .present(
                switched,
                referenceDate: mutationTime
            )
        #expect(dashboard.cashSafety == nil)
        #expect(
            dashboard.cashSafetyNeedsRecalculation
        )
        let reminders =
            FinancialReminderEngine()
                .evaluate(
                    ledger: switched,
                    referenceDate:
                        mutationTime,
                    timeZone:
                        TimeZone(
                            secondsFromGMT: 0
                        )!
                )
        #expect(
            reminders.contains {
                $0.kind == .cashForecastStale
            }
        )
        #expect(
            !reminders.contains {
                $0.kind
                    == .cashOverallShortfall
                    || $0.kind
                        == .cashAccountShortfall
            }
        )
        let report = try PeriodicReportGenerator(
            timeZone:
                TimeZone(secondsFromGMT: 0)!
        ).generate(
            kind: .monthly,
            ledger: switched,
            generatedAt:
                mutationTime.addingTimeInterval(60),
            baseline: nil
        )
        #expect(report.cashSafetyFact == nil)
        #expect(
            report.dataGaps.contains(
                .cashSafetyForecastMissing
            )
        )
    }

    @Test("A newly generated forecast stays compatible across the Shanghai midnight boundary")
    @MainActor
    func shanghaiBusinessDateConsistency()
        async throws
    {
        let shanghai = try #require(
            TimeZone(
                identifier: "Asia/Shanghai"
            )
        )
        var calendar =
            Calendar(identifier: .gregorian)
        calendar.timeZone = shanghai
        let localOneAM = try #require(
            calendar.date(
                from: DateComponents(
                    year: 2026,
                    month: 7,
                    day: 1,
                    hour: 1
                )
            )
        )
        let planned = try event(
            name: "月初支出",
            direction: .outflow,
            minimum: 100,
            maximum: 100,
            day: 10,
            createdAt: localOneAM
        )
        let store = AppStore(
            repository:
                InMemoryLedgerRepository(
                    snapshot: try ledger(
                        events: [planned]
                    )
                ),
            clock:
                CashSafetyFixedClock(
                    localOneAM
                )
        )
        await store.load()

        #expect(
            await store
                .generateCashSafetyForecast(
                    analysisDate:
                        analysisDate,
                    reportingCurrency:
                        .cny,
                    timeZone:
                        shanghai,
                    at: localOneAM
                )
        )
        let saved = try #require(
            store.snapshot
        )
        guard case .incomplete =
                CashSafetyForecastSelector()
                    .availability(
                        in: saved,
                        referenceDate:
                            localOneAM,
                        timeZone:
                            shanghai
                    ) else {
            Issue.record(
                "The selector must retain the same Shanghai business date and report only the independent baseline gap."
            )
            return
        }
        let reminders =
            FinancialReminderEngine()
                .evaluate(
                    ledger: saved,
                    referenceDate:
                        localOneAM,
                    timeZone:
                        shanghai
                )
        #expect(
            reminders.contains {
                $0.kind
                    == .cashForecastStale
                    && $0.title.contains(
                        "数据不完整"
                    )
            }
        )
        #expect(
            !reminders.contains {
                $0.title.contains(
                    "已过期"
                )
            }
        )
    }

    @Test("A Shanghai cash valuation from the same business day is available")
    func shanghaiSameDayCashValuation()
        throws
    {
        let shanghai = try #require(
            TimeZone(
                identifier: "Asia/Shanghai"
            )
        )
        var calendar =
            Calendar(identifier: .gregorian)
        calendar.timeZone = shanghai
        let valuationTime = try #require(
            calendar.date(
                from: DateComponents(
                    year: 2026,
                    month: 7,
                    day: 1,
                    hour: 20
                )
            )
        )
        let forecastTime = try #require(
            calendar.date(
                from: DateComponents(
                    year: 2026,
                    month: 7,
                    day: 1,
                    hour: 21
                )
            )
        )
        let cash = try cashAsset(
            name: "当日现金",
            amount: 1_000,
            accessibility:
                .immediatelyAvailable,
            asOf: valuationTime
        )

        let forecast = try
            CashSafetyForecastEngine()
                .forecast(
                    ledger: try ledger(
                        assets: [cash.asset],
                        valuations: [
                            cash.valuation
                        ],
                        accounts: [
                            cash.account
                        ]
                    ),
                    analysisDate:
                        analysisDate,
                    reportingCurrency:
                        .cny,
                    createdAt:
                        forecastTime,
                    timeZone:
                        shanghai
                )

        #expect(
            forecast.points.first?
                .lowerBalance.amount == 1_000
        )
        #expect(
            !forecast.gaps.contains(
                .missingCashValuation(
                    cash.asset.id
                )
            )
        )
    }

    @Test("An unconverted outflow never becomes a current cash safety conclusion")
    @MainActor
    func incompleteForecastSuppressesSafetyConclusions()
        async throws
    {
        let outflow = try event(
            name: "美元大额支出",
            direction: .outflow,
            minimum: 100_000,
            maximum: 100_000,
            day: 10,
            currency: .usd,
            createdAt: createdAt
        )
        let generatedAt =
            createdAt.addingTimeInterval(60)
        let store = AppStore(
            repository:
                InMemoryLedgerRepository(
                    snapshot: try ledger(
                        events: [outflow]
                    )
                ),
            clock:
                CashSafetyFixedClock(
                    generatedAt
                )
        )
        await store.load()

        #expect(
            await store
                .generateCashSafetyForecast(
                    analysisDate:
                        analysisDate,
                    reportingCurrency:
                        .cny,
                    timeZone: .gmt,
                    at: generatedAt
                )
        )
        let saved = try #require(
            store.snapshot
        )
        let incompleteForecast:
            CashSafetyForecast
        switch CashSafetyForecastSelector()
            .availability(
                in: saved,
                analysisDate: analysisDate
            ) {
        case .incomplete(let forecast):
            incompleteForecast = forecast
        case .current:
            Issue.record(
                "A forecast that omitted an unconverted outflow was exposed as current."
            )
            return
        case .stale, .missing:
            Issue.record(
                "The persisted forecast should remain compatible but explicitly incomplete."
            )
            return
        }
        #expect(
            incompleteForecast.gaps.contains(
                .missingEventExchangeRate(
                    eventVersionID: outflow.id,
                    currency: .usd
                )
            )
        )

        let dashboard = DashboardPresenter()
            .present(
                saved,
                referenceDate: generatedAt
            )
        #expect(dashboard.cashSafety == nil)
        guard case .incomplete =
                dashboard.cashSafetyAttention
        else {
            Issue.record(
                "Dashboard should expose an incomplete-evidence state."
            )
            return
        }

        let reminders =
            FinancialReminderEngine()
                .evaluate(
                    ledger: saved,
                    referenceDate:
                        generatedAt,
                    timeZone: .gmt
                )
        #expect(
            reminders.contains {
                $0.kind
                    == .cashForecastStale
                    && $0.title.contains(
                        "数据不完整"
                    )
            }
        )
        #expect(
            !reminders.contains {
                $0.kind
                    == .cashOverallShortfall
                    || $0.kind
                        == .cashAccountShortfall
            }
        )

        let report = try
            PeriodicReportGenerator(
                timeZone: .gmt
            ).generate(
                kind: .monthly,
                ledger: saved,
                generatedAt:
                    generatedAt
                        .addingTimeInterval(
                            60
                        ),
                baseline: nil
            )
        #expect(report.cashSafetyFact == nil)
        #expect(
            report.dataGaps.contains(
                .cashSafetyForecastIncomplete
            )
        )
        #expect(
            !report.dataGaps.contains(
                .cashSafetyForecastMissing
            )
        )
    }

    @Test("Tampered derived summaries are rejected during decode")
    func rejectsTamperedSummary() throws {
        let forecast = try CashSafetyForecastEngine()
            .forecast(
                ledger: try ledger(),
                analysisDate: analysisDate,
                reportingCurrency: .cny,
                createdAt: createdAt,
                timeZone: .gmt
            )
        var object = try #require(
            JSONSerialization.jsonObject(
                with: JSONEncoder().encode(forecast)
            ) as? [String: Any]
        )
        var minimum = try #require(
            object["minimumLowerBalance"]
                as? [String: Any]
        )
        minimum["amount"] = 99
        object["minimumLowerBalance"] = minimum
        let tampered = try JSONSerialization.data(
            withJSONObject: object
        )

        #expect(throws: (any Error).self) {
            try JSONDecoder().decode(
                CashSafetyForecast.self,
                from: tampered
            )
        }
    }

    @Test("Planning facts round-trip locally, export readably, and stay out of cloud requests")
    func localPersistenceAndPrivacy() throws {
        let secretName =
            "PRIVATE-CASH-EVENT-9F64A2"
        let secretAccount = try Account(
            name: "PRIVATE-CASH-ACCOUNT-6B31",
            type: .bank,
            baseCurrency: .cny,
            purpose: .dailySpending,
            accessibility: .immediatelyAvailable
        )
        let secret = try event(
            name: secretName,
            direction: .inflow,
            minimum: 12_345_678,
            maximum: 12_345_679,
            day: 12,
            recurrence: ExpectedCashRecurrenceRule(
                frequency: .quarterly,
                interval: 3,
                endDate: FinancialDate(
                    year: 2027,
                    month: 7,
                    day: 12
                )
            ),
            accountID: secretAccount.id
        )
        let base = try ledger(
            accounts: [secretAccount],
            events: [secret]
        )
        let forecast = try CashSafetyForecastEngine()
            .forecast(
                ledger: base,
                analysisDate: analysisDate,
                reportingCurrency: .cny,
                createdAt: createdAt,
                timeZone: .gmt
            )
        let snapshot = try LedgerSnapshot(
            portfolio: base.portfolio,
            exchangeRateBook: base.exchangeRateBook,
            reportingCurrency: base.reportingCurrency,
            expectedCashEventHistory:
                base.expectedCashEventHistory,
            cashSafetyForecastHistory:
                CashSafetyForecastHistory(
                    forecasts: [forecast]
                ),
            accounts: base.accounts,
            revision: base.revision,
            updatedAt: base.updatedAt
        )

        let encoded = try JSONEncoder().encode(snapshot)
        #expect(
            try JSONDecoder().decode(
                LedgerSnapshot.self,
                from: encoded
            ) == snapshot
        )
        let csv = try ReadableLedgerExportService()
            .csv(snapshot: snapshot)
        let csvText = try #require(
            String(data: csv, encoding: .utf8)
        )
        #expect(
            csvText.contains(
                "expectedCashEventVersion"
            )
        )
        #expect(csvText.contains("cashSafetyForecast"))
        #expect(csvText.contains(secretName))
        let backup = try PrismBackupService(
            iterations: 100_000
        ).seal(
            snapshot: snapshot,
            passphrase: "cash-safety-local-2026",
            exportedAt: snapshot.updatedAt
        )
        #expect(
            try PrismBackupService(
                iterations: 100_000
            ).open(
                backup,
                passphrase: "cash-safety-local-2026"
            ).snapshot.expectedCashEventHistory
                == snapshot.expectedCashEventHistory
        )

        let advisorInput = try
            DefaultAdvisorAnalysisInputBuilder().build(
                ledger: snapshot,
                generatedAt: snapshot.updatedAt,
                timeZone:
                    TimeZone(secondsFromGMT: 0)!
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
            String(decoding: $0, as: UTF8.self)
        }) {
            #expect(!body.contains(secretName))
            #expect(!body.contains(secret.id.uuidString))
            #expect(
                !body.contains(
                    secret.eventID.uuidString
                )
            )
            #expect(!body.contains("12345678"))
            #expect(
                !body.contains(
                    secretAccount.id.uuidString
                )
            )
            #expect(
                !body.contains(
                    secretAccount.name
                )
            )
            #expect(!body.contains("quarterly"))
        }
    }

    @Test("Dashboard, reminders and reports keep one compact forecast fact")
    func reviewLoopSurfaces() throws {
        let account = try Account(
            name: "Payment account",
            type: .bank,
            baseCurrency: .cny,
            purpose: .dailySpending,
            accessibility: .immediatelyAvailable
        )
        let dueEvent = try ExpectedCashEventVersion(
            version: 1,
            name: "Due item",
            direction: .outflow,
            amount: ExpectedCashAmountRange(
                try Money(50, currency: .cny)
            ),
            occurrenceDate: analysisDate,
            necessity: .necessary,
            accountID: account.id,
            createdAt:
                createdAt.addingTimeInterval(-120)
        )
        let dueOccurrence = try ExpectedCashOccurrence(
            eventID: dueEvent.eventID,
            eventVersionID: dueEvent.id,
            scheduledDate: analysisDate,
            accountID: account.id,
            createdAt:
                createdAt.addingTimeInterval(-60)
        )
        let shortfallDate = try FinancialDate(
            year: 2026,
            month: 7,
            day: 10
        )
        let forecastEvent =
            try ExpectedCashEventVersion(
                version: 1,
                name: "Forecast item",
                direction: .outflow,
                amount:
                    ExpectedCashAmountRange(
                        try Money(
                            50,
                            currency: .cny
                        )
                    ),
                occurrenceDate: shortfallDate,
                necessity: .necessary,
                accountID: account.id,
                createdAt:
                    createdAt.addingTimeInterval(
                        -119
                    )
            )
        let forecastOccurrence =
            try ExpectedCashOccurrence(
                eventID:
                    forecastEvent.eventID,
                eventVersionID:
                    forecastEvent.id,
                scheduledDate:
                    shortfallDate,
                accountID: account.id,
                createdAt:
                    createdAt.addingTimeInterval(
                        -59
                    )
            )
        let horizon = try FinancialDate(
            year: 2026,
            month: 9,
            day: 29
        )
        let points = try [
            CashSafetyPoint(
                date: analysisDate,
                lowerBalance:
                    Money(10, currency: .cny),
                upperBalance:
                    Money(10, currency: .cny)
            ),
            CashSafetyPoint(
                date: shortfallDate,
                lowerBalance:
                    Money(-40, currency: .cny),
                upperBalance:
                    Money(-40, currency: .cny)
            ),
            CashSafetyPoint(
                date: horizon,
                lowerBalance:
                    Money(-40, currency: .cny),
                upperBalance:
                    Money(-40, currency: .cny)
            ),
        ]
        let accountResult =
            try AccountCashSafetyForecast(
                accountID: account.id,
                points: points,
                isComplete: true
            )
        let forecast = try CashSafetyForecast(
            baselineID: nil,
            sourceLedgerRevision: 0,
            analysisDate: analysisDate,
            reportingCurrency: .cny,
            createdAt: createdAt,
            eventVersionIDs:
                [forecastEvent.id],
            occurrenceIDs:
                [forecastOccurrence.id],
            points: points,
            accountForecasts: [accountResult],
            gaps: []
        )
        let snapshot = try LedgerSnapshot(
            portfolio: Portfolio(),
            exchangeRateBook: ExchangeRateBook(
                rates: [],
                snapshotDate: createdAt
            ),
            reportingCurrency: .cny,
            expectedCashEventHistory:
                ExpectedCashEventHistory(
                    versions: [
                        dueEvent,
                        forecastEvent,
                    ]
                ),
            expectedCashOccurrenceHistory:
                ExpectedCashOccurrenceHistory(
                    occurrences: [
                        dueOccurrence,
                        forecastOccurrence,
                    ]
                ),
            cashSafetyForecastHistory:
                CashSafetyForecastHistory(
                    forecasts: [forecast]
                ),
            accounts: [account],
            revision: 1,
            updatedAt: createdAt
        )

        let dashboard = DashboardPresenter()
            .present(
                snapshot,
                referenceDate: createdAt
            )
        #expect(
            dashboard.cashSafety?
                .earliestShortfallDate
                == shortfallDate
        )
        #expect(
            dashboard.cashSafety?
                .affectedAccountCount == 1
        )

        let reminders = FinancialReminderEngine()
            .evaluate(
                ledger: snapshot,
                referenceDate: createdAt,
                timeZone:
                    TimeZone(secondsFromGMT: 0)!
            )
        #expect(
            reminders.contains {
                $0.kind == .cashOverallShortfall
            }
        )
        #expect(
            reminders.contains {
                $0.kind == .cashAccountShortfall
                    && $0.entityID == account.id
            }
        )
        #expect(
            reminders.contains {
                $0.kind
                    == .expectedCashOccurrenceDue
                    && $0.entityID
                        == dueOccurrence.id
            }
        )

        let report = try PeriodicReportGenerator(
            timeZone: TimeZone(secondsFromGMT: 0)!
        ).generate(
            kind: .quarterly,
            ledger: snapshot,
            generatedAt:
                createdAt.addingTimeInterval(60),
            baseline: nil
        )
        #expect(
            report.cashSafetyFact
                == PeriodicCashSafetyFact(forecast)
        )
        let markdown = try
            PeriodicReportMarkdownExporter()
                .export(report)
        #expect(
            String(decoding: markdown, as: UTF8.self)
                .contains("90 天现金安全")
        )
    }

    private func ledger(
        assets: [Asset] = [],
        valuations: [Valuation] = [],
        accounts: [Account] = [],
        events: [ExpectedCashEventVersion] = [],
        rates: [ExchangeRate] = []
    ) throws -> LedgerSnapshot {
        try LedgerSnapshot(
            portfolio: Portfolio(
                assets: assets,
                valuations: valuations
            ),
            exchangeRateBook: ExchangeRateBook(
                rates: rates,
                snapshotDate: analysisDate.utcStartDate
            ),
            reportingCurrency: .cny,
            expectedCashEventHistory:
                ExpectedCashEventHistory(
                    versions: events
                ),
            accounts: accounts,
            revision: 0,
            updatedAt: createdAt
        )
    }

    private func event(
        name: String,
        direction: ExpectedCashEventDirection,
        minimum: Decimal,
        maximum: Decimal,
        day: Int,
        currency: Currency = .cny,
        recurrence: ExpectedCashRecurrenceRule? = nil,
        accountID: UUID? = nil,
        createdAt: Date? = nil
    ) throws -> ExpectedCashEventVersion {
        try ExpectedCashEventVersion(
            version: 1,
            name: name,
            direction: direction,
            amount: ExpectedCashAmountRange(
                minimum: Money(
                    minimum,
                    currency: currency
                ),
                maximum: Money(
                    maximum,
                    currency: currency
                )
            ),
            occurrenceDate: FinancialDate(
                year: 2026,
                month: 7,
                day: day
            ),
            necessity: .necessary,
            recurrence: recurrence,
            accountID: accountID,
            createdAt: createdAt
                ?? self.createdAt
                    .addingTimeInterval(-60)
        )
    }

    private func cashAsset(
        name: String,
        amount: Decimal,
        accessibility: AccountAccessibility,
        asOf: Date? = nil
    ) throws -> (
        asset: Asset,
        valuation: Valuation,
        account: Account
    ) {
        let account = try Account(
            name: "\(name) account",
            type: .bank,
            baseCurrency: .cny,
            purpose: .dailySpending,
            accessibility: accessibility
        )
        let asset = try Asset(
            name: name,
            category: .cash,
            market: .notApplicable,
            currency: .cny,
            liquidity: .high,
            accountID: account.id
        )
        return (
            asset,
            try Valuation(
                assetID: asset.id,
                value: Money(
                    amount,
                    currency: .cny
                ),
                asOf: asOf
                    ?? analysisDate.utcStartDate,
                source: "test",
                method: .manual
            ),
            account
        )
    }
}

private struct CashSafetyFixedClock: AppClock {
    let value: Date

    init(_ value: Date) {
        self.value = value
    }

    func now() -> Date { value }
}
