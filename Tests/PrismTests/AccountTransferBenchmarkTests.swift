import Foundation
import Testing
@testable import Prism

@Suite("Account and Transfer performance benchmark", .serialized)
struct AccountTransferBenchmarkTests {
    @Test("100 Institutions, 500 Accounts, and 10,000 Transfers remain bounded")
    func maximumSupportedAccountLedger() throws {
        let date = try FinancialDate(year: 2026, month: 7, day: 14)
        let institutions = try (0..<LedgerSnapshot.maximumInstitutionCount).map { index in
            try Institution(
                id: institutionUUID(index),
                name: "性能机构 \(index)"
            )
        }
        let accounts = try (0..<LedgerSnapshot.maximumAccountCount).map { index in
            try Account(
                id: benchmarkUUID(index),
                name: "性能账户 \(index)",
                institutionID: institutions[index % institutions.count].id,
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
            institutions: institutions,
            accounts: accounts,
            transfers: transfers,
            revision: 1,
            updatedAt: Date(timeIntervalSince1970: 1_768_176_000)
        )
        let advisorInput = try DefaultAdvisorAnalysisInputBuilder().build(
            ledger: ledger,
            generatedAt: Date(timeIntervalSince1970: 1_768_176_050),
            timeZone: TimeZone(identifier: "Asia/Shanghai")!
        )
        let advisorRequest = try OpenAIAdvisorRequestFactory().make(
            input: advisorInput,
            apiKey: "benchmark-key"
        )
        let advisorRequestBody = try #require(advisorRequest.httpBody)
        let history = ledger.transferHistory(matching: TransferHistoryFilter(
            sourceAccountID: accounts[0].id
        ))
        let exportService = ReadableLedgerExportService()
        let json = try exportService.json(
            snapshot: ledger,
            advisorReportHistory: [],
            exportedAt: Date(timeIntervalSince1970: 1_768_176_100)
        )
        let csv = try exportService.csv(snapshot: ledger)
        let backupService = PrismBackupService()
        let backup = try backupService.seal(
            snapshot: ledger,
            passphrase: "correct horse battery staple",
            exportedAt: Date(timeIntervalSince1970: 1_768_176_200)
        )
        let reopened = try backupService.open(
            backup,
            passphrase: "correct horse battery staple"
        ).snapshot
        let milliseconds = durationMilliseconds(since: started)

        #expect(ledger.institutions.count == LedgerSnapshot.maximumInstitutionCount)
        #expect(ledger.accounts.count == LedgerSnapshot.maximumAccountCount)
        #expect(ledger.transfers.count == LedgerSnapshot.maximumTransferCount)
        #expect(advisorInput.metrics.contains {
            $0.id == "account.active.count" && $0.value == "500"
        })
        #expect(advisorRequestBody.count <= OpenAIAdvisorRequestFactory.maximumRequestBytes)
        #expect(history.count == LedgerSnapshot.maximumTransferCount / accounts.count)
        #expect(try exportService.decodeJSON(json).snapshot == ledger)
        #expect(reopened == ledger)
        let formattedMilliseconds = String(format: "%.3f", milliseconds)
        print(
            "ACCOUNT_TRANSFER_BENCHMARK institutions=100 accounts=500 transfers=10000 "
                + "ownership_chain_ms=\(formattedMilliseconds) "
                + "json_bytes=\(json.count) csv_bytes=\(csv.count) "
                + "backup_bytes=\(backup.count) advisor_request_bytes=\(advisorRequestBody.count)"
        )
        if PerformanceAssertionGate.isEnabled {
            #expect(milliseconds < 5_000)
        }
    }

    private func benchmarkUUID(_ value: Int) -> UUID {
        let suffix = String(format: "%012x", value)
        return UUID(uuidString: "72000000-0000-0000-0000-\(suffix)")!
    }

    private func institutionUUID(_ value: Int) -> UUID {
        let suffix = String(format: "%012x", value)
        return UUID(uuidString: "73000000-0000-0000-0000-\(suffix)")!
    }

    private func durationMilliseconds(since started: ContinuousClock.Instant) -> Double {
        let elapsed = started.duration(to: .now)
        return Double(elapsed.components.seconds) * 1_000
            + Double(elapsed.components.attoseconds) / 1e15
    }
}
