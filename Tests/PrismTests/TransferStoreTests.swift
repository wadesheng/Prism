import Foundation
import Testing
@testable import Prism

private struct TransferClock: AppClock {
    let instant: Date
    func now() -> Date { instant }
}

@Suite("Atomic Transfer workflow")
struct TransferStoreTests {
    @Test("Saving a Transfer uses the explicit business time zone and never changes Assets or Valuations")
    @MainActor
    func savesOnlyOccurredTransferFacts() async throws {
        let now = try #require(
            ISO8601DateFormatter().date(from: "2026-07-14T16:30:00Z")
        )
        let shanghai = try #require(
            TimeZone(
                identifier: "Asia/Shanghai"
            )
        )
        let source = try makeAccount(name: "来源", currency: .cny)
        let destination = try makeAccount(name: "目标", currency: .usd)
        let archived = try makeAccount(name: "归档", currency: .cny, isArchived: true)
        let cash = try Asset(
            name: "现金",
            category: .cash,
            market: .notApplicable,
            currency: .cny,
            liquidity: .high,
            accountID: source.id
        )
        let valuation = try Valuation(
            assetID: cash.id,
            value: Money(1_000, currency: .cny),
            asOf: now,
            source: "fixture",
            method: .manual
        )
        let original = try makeSnapshot(
            accounts: [source, destination, archived],
            portfolio: Portfolio(assets: [cash], valuations: [valuation]),
            updatedAt: now
        )
        let repository = InMemoryLedgerRepository(snapshot: original)
        let store = AppStore(
            repository: repository,
            clock: TransferClock(instant: now)
        )
        await store.load()
        let transfer = try Transfer(
            date: FinancialDate(year: 2026, month: 7, day: 15),
            sourceAccountID: source.id,
            destinationAccountID: destination.id,
            sentAmount: Money(700, currency: .cny),
            receivedAmount: Money(100, currency: .usd)
        )

        #expect(
            await store.addTransfer(
                transfer,
                timeZone: shanghai
            )
        )
        #expect(store.snapshot?.transfers == [transfer])
        #expect(store.snapshot?.portfolio == original.portfolio)
        #expect(store.snapshot?.revision == 1)
        #expect(
            !(await store.addTransfer(
                transfer,
                timeZone: shanghai
            ))
        )
        #expect(store.lastError == .duplicateTransfer(transfer.id))
        #expect(store.snapshot?.revision == 1)

        let future = try Transfer(
            date: FinancialDate(year: 2026, month: 7, day: 16),
            sourceAccountID: source.id,
            destinationAccountID: destination.id,
            sentAmount: Money(1, currency: .cny),
            receivedAmount: Money(1, currency: .cny)
        )
        #expect(
            !(await store.addTransfer(
                future,
                timeZone: shanghai
            ))
        )
        #expect(store.lastError == .futureTransferDate)

        let inactive = try Transfer(
            date: FinancialDate(year: 2026, month: 7, day: 15),
            sourceAccountID: archived.id,
            destinationAccountID: destination.id,
            sentAmount: Money(1, currency: .cny),
            receivedAmount: Money(1, currency: .usd)
        )
        #expect(
            !(await store.addTransfer(
                inactive,
                timeZone: shanghai
            ))
        )
        #expect(store.lastError == .inactiveAccount(archived.id))
        #expect(store.snapshot?.transfers == [transfer])
        #expect(store.snapshot?.portfolio == original.portfolio)
        #expect(store.snapshot?.revision == 1)
    }

    @Test("Voiding preserves audit history and used Accounts can only be archived")
    @MainActor
    func voidsWithoutOverwritingHistory() async throws {
        let now = try #require(
            ISO8601DateFormatter().date(from: "2026-07-14T02:00:00Z")
        )
        let source = try makeAccount(name: "来源", currency: .cny)
        let destination = try makeAccount(name: "目标", currency: .cny)
        let transfer = try Transfer(
            date: FinancialDate(year: 2026, month: 7, day: 14),
            sourceAccountID: source.id,
            destinationAccountID: destination.id,
            sentAmount: Money(100, currency: .cny),
            receivedAmount: Money(100, currency: .cny)
        )
        let original = try makeSnapshot(
            accounts: [source, destination],
            portfolio: Portfolio(),
            transfers: [transfer],
            updatedAt: now
        )
        let store = AppStore(
            repository: InMemoryLedgerRepository(snapshot: original),
            clock: TransferClock(instant: now)
        )
        await store.load()

        #expect(!(await store.deleteAccount(id: source.id)))
        #expect(store.lastError == .accountHasTransferHistory(source.id))
        #expect(await store.voidTransfer(id: transfer.id))
        let voided = try #require(store.snapshot?.transfers.first)
        #expect(voided.id == transfer.id)
        #expect(voided.date == transfer.date)
        #expect(voided.sourceAccountID == transfer.sourceAccountID)
        #expect(voided.destinationAccountID == transfer.destinationAccountID)
        #expect(voided.sentAmount == transfer.sentAmount)
        #expect(voided.receivedAmount == transfer.receivedAmount)
        #expect(voided.isVoided)
        #expect(!(await store.voidTransfer(id: transfer.id)))
        #expect(store.lastError == .voidedTransfer(transfer.id))
        #expect(store.snapshot?.revision == 1)

        #expect(await store.archiveAccount(id: source.id))
        #expect(store.snapshot?.accounts.first { $0.id == source.id }?.isArchived == true)
        #expect(store.snapshot?.transfers.first?.sourceAccountID == source.id)
        #expect(store.snapshot?.revision == 2)
    }

    @Test("Voided Transfers count toward capacity and history is never evicted")
    @MainActor
    func enforcesCapacityWithoutEviction() async throws {
        let now = try #require(
            ISO8601DateFormatter().date(from: "2026-07-14T02:00:00Z")
        )
        let source = try makeAccount(name: "来源", currency: .cny)
        let destination = try makeAccount(name: "目标", currency: .cny)
        let date = try FinancialDate(year: 2026, month: 7, day: 14)
        let transfers = try (0..<(LedgerSnapshot.maximumTransferCount - 1)).map { _ in
            try Transfer(
                date: date,
                sourceAccountID: source.id,
                destinationAccountID: destination.id,
                sentAmount: Money(1, currency: .cny),
                receivedAmount: Money(1, currency: .cny)
            )
        }
        let original = try makeSnapshot(
            accounts: [source, destination],
            portfolio: Portfolio(),
            transfers: transfers,
            updatedAt: now
        )
        let store = AppStore(
            repository: InMemoryLedgerRepository(snapshot: original),
            clock: TransferClock(instant: now)
        )
        await store.load()

        #expect(await store.voidTransfer(id: transfers[0].id))
        let lastAllowed = try Transfer(
            date: date,
            sourceAccountID: source.id,
            destinationAccountID: destination.id,
            sentAmount: Money(2, currency: .cny),
            receivedAmount: Money(2, currency: .cny)
        )
        #expect(await store.addTransfer(lastAllowed))
        let overflow = try Transfer(
            date: date,
            sourceAccountID: source.id,
            destinationAccountID: destination.id,
            sentAmount: Money(3, currency: .cny),
            receivedAmount: Money(3, currency: .cny)
        )
        #expect(!(await store.addTransfer(overflow)))
        #expect(store.lastError == .transferLimitReached)
        #expect(store.snapshot?.transfers.count == LedgerSnapshot.maximumTransferCount)
        #expect(store.snapshot?.transfers.first?.id == transfers.first?.id)
        #expect(store.snapshot?.transfers.first?.isVoided == true)
        #expect(store.snapshot?.revision == 2)
    }

    private func makeAccount(
        name: String,
        currency: Currency,
        isArchived: Bool = false
    ) throws -> Account {
        try Account(
            name: name,
            type: .bank,
            baseCurrency: currency,
            purpose: .dailySpending,
            accessibility: .immediatelyAvailable,
            isArchived: isArchived
        )
    }

    private func makeSnapshot(
        accounts: [Account],
        portfolio: Portfolio,
        transfers: [Transfer] = [],
        updatedAt: Date
    ) throws -> LedgerSnapshot {
        try LedgerSnapshot(
            portfolio: portfolio,
            exchangeRateBook: ExchangeRateBook(rates: [], snapshotDate: updatedAt),
            reportingCurrency: .cny,
            accounts: accounts,
            transfers: transfers,
            revision: 0,
            updatedAt: updatedAt
        )
    }
}
