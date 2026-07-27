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
        timeIntervalSince1970: 1_783_076_400
    ) // 2026-07-01 12:00 UTC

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
                createdAt: createdAt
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
                createdAt: createdAt
            )
        #expect(withRate.points[1].lowerBalance.amount == -140)
        #expect(withRate.points[1].upperBalance.amount == -70)

        let withoutRate = try CashSafetyForecastEngine()
            .forecast(
                ledger: try ledger(events: [converted]),
                analysisDate: analysisDate,
                reportingCurrency: .cny,
                createdAt: createdAt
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
            try JSONDecoder().decode(
                LedgerSnapshot.self,
                from: JSONEncoder().encode(saved)
            ).cashSafetyForecastHistory == saved
                .cashSafetyForecastHistory
        )
    }

    @Test("Tampered derived summaries are rejected during decode")
    func rejectsTamperedSummary() throws {
        let forecast = try CashSafetyForecastEngine()
            .forecast(
                ledger: try ledger(),
                analysisDate: analysisDate,
                reportingCurrency: .cny,
                createdAt: createdAt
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
                createdAt: createdAt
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
        let occurrence = try ExpectedCashOccurrence(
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
            eventVersionIDs: [dueEvent.id],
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
                    versions: [dueEvent]
                ),
            expectedCashOccurrenceHistory:
                ExpectedCashOccurrenceHistory(
                    occurrences: [occurrence]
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
                    && $0.entityID == occurrence.id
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
        accessibility: AccountAccessibility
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
                asOf: analysisDate.utcStartDate,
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
