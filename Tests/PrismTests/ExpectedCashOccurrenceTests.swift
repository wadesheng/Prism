import Foundation
import Testing
@testable import Prism

@Suite("Recurring cash occurrences and account safety")
struct ExpectedCashOccurrenceTests {
    private let createdAt = Date(
        timeIntervalSince1970: 1_767_268_800
    ) // 2026-01-01 UTC

    @Test("Monthly schedules clamp month-end, respect leap years and stop at end date")
    func calendarBoundaries() throws {
        let event = try recurringEvent(
            first: FinancialDate(
                year: 2027,
                month: 12,
                day: 31
            ),
            end: FinancialDate(
                year: 2028,
                month: 3,
                day: 31
            )
        )
        let history = try
            ExpectedCashOccurrenceHistory.empty
                .refreshing(
                    eventHistory:
                        ExpectedCashEventHistory(
                            versions: [event]
                        ),
                    analysisDate: FinancialDate(
                        year: 2027,
                        month: 12,
                        day: 1
                    ),
                    horizonDays: 150,
                    createdAt: createdAt
                )

        #expect(
            history.occurrences.map(\.scheduledDate)
                == [
                    try FinancialDate(
                        year: 2027,
                        month: 12,
                        day: 31
                    ),
                    try FinancialDate(
                        year: 2028,
                        month: 1,
                        day: 31
                    ),
                    try FinancialDate(
                        year: 2028,
                        month: 2,
                        day: 29
                    ),
                    try FinancialDate(
                        year: 2028,
                        month: 3,
                        day: 31
                    ),
                ]
        )
    }

    @Test("Due items wait for confirmation; skip and reschedule preserve history")
    func stateTransitions() throws {
        let event = try recurringEvent(
            first: FinancialDate(
                year: 2026,
                month: 1,
                day: 31
            ),
            end: nil
        )
        let eventHistory = try ExpectedCashEventHistory(
            versions: [event]
        )
        let expanded = try
            ExpectedCashOccurrenceHistory.empty
                .refreshing(
                    eventHistory: eventHistory,
                    analysisDate: FinancialDate(
                        year: 2026,
                        month: 1,
                        day: 1
                    ),
                    horizonDays: 90,
                    createdAt: createdAt
                )
        let january = try #require(
            expanded.occurrences.first
        )
        #expect(
            expanded.status(
                for: january,
                on: try FinancialDate(
                    year: 2026,
                    month: 1,
                    day: 31
                )
            ) == .dueConfirmation
        )
        let skipped = try expanded.resolving(
            occurrenceID: january.id,
            as: .skipped,
            eventHistory: eventHistory,
            at: createdAt.addingTimeInterval(60)
        )
        #expect(
            skipped.status(
                for: january,
                on: january.scheduledDate
            ) == .skipped
        )

        let february = try #require(
            expanded.occurrences.dropFirst().first
        )
        let newDate = try FinancialDate(
            year: 2026,
            month: 3,
            day: 5
        )
        let rescheduled = try skipped.resolving(
            occurrenceID: february.id,
            as: .rescheduled,
            rescheduledTo: newDate,
            eventHistory: eventHistory,
            at: createdAt.addingTimeInterval(120)
        )
        let replacement = try #require(
            rescheduled.occurrences.first {
                $0.reschedulesOccurrenceID
                    == february.id
            }
        )
        #expect(replacement.scheduledDate == newDate)
        #expect(
            rescheduled.transitions.first {
                $0.occurrenceID == february.id
            }?.replacementOccurrenceID
                == replacement.id
        )
    }

    @Test("Account shortage remains distinct from sufficient overall cash")
    func accountLocationRisk() throws {
        let checking = try Account(
            name: "Checking",
            type: .bank,
            baseCurrency: .cny,
            purpose: .dailySpending,
            accessibility: .immediatelyAvailable
        )
        let reserve = try Account(
            name: "Reserve",
            type: .bank,
            baseCurrency: .cny,
            purpose: .emergencyReserve,
            accessibility: .immediatelyAvailable
        )
        let checkingCash = try cash(
            name: "Checking cash",
            amount: 100,
            accountID: checking.id
        )
        let reserveCash = try cash(
            name: "Reserve cash",
            amount: 900,
            accountID: reserve.id
        )
        let event = try ExpectedCashEventVersion(
            version: 1,
            name: "Rent",
            direction: .outflow,
            amount: ExpectedCashAmountRange(
                try Money(200, currency: .cny)
            ),
            occurrenceDate: FinancialDate(
                year: 2026,
                month: 1,
                day: 10
            ),
            necessity: .necessary,
            accountID: checking.id,
            createdAt: createdAt
        )
        let eventHistory = try ExpectedCashEventHistory(
            versions: [event]
        )
        let occurrences = try
            ExpectedCashOccurrenceHistory.empty
                .refreshing(
                    eventHistory: eventHistory,
                    analysisDate: FinancialDate(
                        year: 2026,
                        month: 1,
                        day: 1
                    ),
                    horizonDays: 90,
                    createdAt: createdAt
                )
        let ledger = try LedgerSnapshot(
            portfolio: Portfolio(
                assets: [
                    checkingCash.asset,
                    reserveCash.asset,
                ],
                valuations: [
                    checkingCash.valuation,
                    reserveCash.valuation,
                ]
            ),
            exchangeRateBook: ExchangeRateBook(
                rates: [],
                snapshotDate: createdAt
            ),
            reportingCurrency: .cny,
            expectedCashEventHistory: eventHistory,
            expectedCashOccurrenceHistory:
                occurrences,
            institutions: [],
            accounts: [checking, reserve],
            revision: 0,
            updatedAt: createdAt
        )
        let forecast = try CashSafetyForecastEngine()
            .forecast(
                ledger: ledger,
                analysisDate: FinancialDate(
                    year: 2026,
                    month: 1,
                    day: 1
                ),
                reportingCurrency: .cny,
                createdAt: createdAt,
                timeZone: .gmt,
                occurrenceHistory: occurrences
            )

        #expect(forecast.earliestShortfallDate == nil)
        let account = try #require(
            forecast.accountForecasts.first {
                $0.accountID == checking.id
            }
        )
        #expect(
            account.earliestShortfallDate
                == event.occurrenceDate
        )
        #expect(account.minimumLowerBalance.amount == -100)
        #expect(forecast.unassignedOccurrenceCount == 0)
    }

    @Test("Archived accounts reject new event associations")
    @MainActor
    func archivedAccountGuard() async throws {
        let archived = try Account(
            name: "Closed",
            type: .bank,
            baseCurrency: .cny,
            purpose: .other,
            accessibility: .restricted,
            isArchived: true
        )
        let snapshot = try LedgerSnapshot(
            portfolio: Portfolio(),
            exchangeRateBook: ExchangeRateBook(
                rates: [],
                snapshotDate: createdAt
            ),
            reportingCurrency: .cny,
            accounts: [archived],
            revision: 0,
            updatedAt: createdAt
        )
        let repository = InMemoryLedgerRepository(
            snapshot: snapshot
        )
        let store = AppStore(
            repository: repository,
            clock: ExpectedCashOccurrenceClock(
                createdAt
            )
        )
        await store.load()
        let amount = try ExpectedCashAmountRange(
            Money(10, currency: .cny)
        )
        let occurrenceDate = try FinancialDate(
            year: 2026,
            month: 1,
            day: 2
        )
        #expect(
            await store.addExpectedCashEvent(
                name: "Should fail",
                direction: .outflow,
                amount: amount,
                occurrenceDate: occurrenceDate,
                necessity: .optional,
                accountID: archived.id,
                at: createdAt
            ) == false
        )
        #expect(
            store.lastError
                == .inactiveAccount(archived.id)
        )
    }

    @Test("One thousand explicit events expand and forecast within the bounded gate")
    func thousandEventPerformance() throws {
        let analysisDate = try FinancialDate(
            year: 2026,
            month: 1,
            day: 1
        )
        let occurrenceDate = try FinancialDate(
            year: 2026,
            month: 1,
            day: 15
        )
        let versions = try (0..<1_000).map {
            index in
            try ExpectedCashEventVersion(
                version: 1,
                name: "Event \(index)",
                direction:
                    index.isMultiple(of: 2)
                    ? .inflow
                    : .outflow,
                amount: ExpectedCashAmountRange(
                    Money(
                        1,
                        currency: .cny
                    )
                ),
                occurrenceDate: occurrenceDate,
                necessity: .necessary,
                createdAt: createdAt
            )
        }
        let events = try ExpectedCashEventHistory(
            versions: versions
        )
        let base = try LedgerSnapshot(
            portfolio: Portfolio(),
            exchangeRateBook: ExchangeRateBook(
                rates: [],
                snapshotDate: createdAt
            ),
            reportingCurrency: .cny,
            expectedCashEventHistory: events,
            revision: 1,
            updatedAt: createdAt
        )
        let clock = ContinuousClock()
        let start = clock.now
        let occurrences = try
            ExpectedCashOccurrenceHistory.empty
                .refreshing(
                    eventHistory: events,
                    analysisDate: analysisDate,
                    horizonDays: 90,
                    createdAt: createdAt
                )
        let forecast = try CashSafetyForecastEngine()
            .forecast(
                ledger: base,
                analysisDate: analysisDate,
                reportingCurrency: .cny,
                createdAt: createdAt,
                timeZone: .gmt,
                occurrenceHistory: occurrences
            )
        let elapsed = start.duration(to: clock.now)

        #expect(occurrences.occurrences.count == 1_000)
        #expect(forecast.occurrenceIDs.count == 1_000)
        #expect(forecast.points.last?.lowerBalance.amount == 0)
        #expect(forecast.points.last?.upperBalance.amount == 0)
        if PerformanceAssertionGate.isEnabled {
            #expect(elapsed < .seconds(1))
        }
    }

    private func recurringEvent(
        first: FinancialDate,
        end: FinancialDate?
    ) throws -> ExpectedCashEventVersion {
        try ExpectedCashEventVersion(
            version: 1,
            name: "Monthly",
            direction: .outflow,
            amount: ExpectedCashAmountRange(
                try Money(100, currency: .cny)
            ),
            occurrenceDate: first,
            necessity: .necessary,
            recurrence: ExpectedCashRecurrenceRule(
                frequency: .monthly,
                endDate: end
            ),
            createdAt: createdAt
        )
    }

    private func cash(
        name: String,
        amount: Decimal,
        accountID: UUID
    ) throws -> (asset: Asset, valuation: Valuation) {
        let asset = try Asset(
            name: name,
            category: .cash,
            market: .notApplicable,
            currency: .cny,
            liquidity: .high,
            accountID: accountID
        )
        return (
            asset,
            try Valuation(
                assetID: asset.id,
                value: Money(
                    amount,
                    currency: .cny
                ),
                asOf: FinancialDate(
                    year: 2026,
                    month: 1,
                    day: 1
                ).utcStartDate,
                source: "test",
                method: .manual
            )
        )
    }
}

private struct ExpectedCashOccurrenceClock: AppClock {
    let value: Date

    init(_ value: Date) {
        self.value = value
    }

    func now() -> Date { value }
}
