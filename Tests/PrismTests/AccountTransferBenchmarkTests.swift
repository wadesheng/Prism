import Foundation
import Testing
@testable import Prism

@Suite("Account and Transfer performance benchmark", .serialized)
struct AccountTransferBenchmarkTests {
    @Test("500 Accounts and 10,000 Transfers remain bounded")
    func maximumSupportedAccountLedger() throws {
        let date = try FinancialDate(year: 2026, month: 7, day: 14)
        let accounts = try (0..<LedgerSnapshot.maximumAccountCount).map { index in
            try Account(
                id: benchmarkUUID(index),
                name: "性能账户 \(index)",
                type: .bank,
                baseCurrency: .cny,
                purpose: .dailySpending,
                accessibility: .immediatelyAvailable
            )
        }
        let transfers = try (0..<LedgerSnapshot.maximumTransferCount).map { index in
            try Transfer(
                id: benchmarkUUID(1_000 + index),
                date: date,
                sourceAccountID: accounts[index % accounts.count].id,
                destinationAccountID: accounts[(index + 1) % accounts.count].id,
                sentAmount: Money(1, currency: .cny),
                receivedAmount: Money(1, currency: .cny)
            )
        }

        let started = ContinuousClock.now
        let ledger = try LedgerSnapshot(
            portfolio: Portfolio(),
            exchangeRateBook: ExchangeRateBook(
                rates: [],
                snapshotDate: Date(timeIntervalSince1970: 1_768_176_000)
            ),
            reportingCurrency: .cny,
            accounts: accounts,
            transfers: transfers,
            revision: 1,
            updatedAt: Date(timeIntervalSince1970: 1_768_176_000)
        )
        let history = ledger.transferHistory(matching: TransferHistoryFilter(
            sourceAccountID: accounts[0].id
        ))
        let milliseconds = durationMilliseconds(since: started)

        #expect(ledger.accounts.count == LedgerSnapshot.maximumAccountCount)
        #expect(ledger.transfers.count == LedgerSnapshot.maximumTransferCount)
        #expect(history.count == LedgerSnapshot.maximumTransferCount / accounts.count)
        let formattedMilliseconds = String(format: "%.3f", milliseconds)
        print(
            "ACCOUNT_TRANSFER_BENCHMARK accounts=500 transfers=10000 "
                + "snapshot_and_filter_ms=\(formattedMilliseconds)"
        )
        if PerformanceAssertionGate.isEnabled {
            #expect(milliseconds < 5_000)
        }
    }

    private func benchmarkUUID(_ value: Int) -> UUID {
        let suffix = String(format: "%012x", value)
        return UUID(uuidString: "72000000-0000-0000-0000-\(suffix)")!
    }

    private func durationMilliseconds(since started: ContinuousClock.Instant) -> Double {
        let elapsed = started.duration(to: .now)
        return Double(elapsed.components.seconds) * 1_000
            + Double(elapsed.components.attoseconds) / 1e15
    }
}
