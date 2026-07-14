import Foundation
import Testing
@testable import Prism

@Suite("Account data ownership capacity")
struct AccountDataOwnershipCapacityTests {
    private let passphrase = "correct horse battery staple"

    @Test("Maximum Account domain survives backup, restore, JSON, and CSV without eviction")
    @MainActor
    func maximumCapacityOwnershipChain() async throws {
        let snapshot = try maximumSnapshot()
        let backupService = PrismBackupService(iterations: 100_000)
        let backup = try backupService.seal(
            snapshot: snapshot,
            passphrase: passphrase,
            exportedAt: Date(timeIntervalSince1970: 1_800_000_100)
        )
        let opened = try backupService.open(backup, passphrase: passphrase).snapshot

        #expect(opened == snapshot)
        let repository = InMemoryLedgerRepository(snapshot: try emptySnapshot())
        let store = AppStore(repository: repository)
        await store.load()
        #expect(await store.restoreLedger(from: opened))
        #expect(store.snapshot?.institutions.count == LedgerSnapshot.maximumInstitutionCount)
        #expect(store.snapshot?.accounts.count == LedgerSnapshot.maximumAccountCount)
        #expect(store.snapshot?.transfers.count == LedgerSnapshot.maximumTransferCount)
        #expect(store.snapshot?.revision == 1)

        let exportService = ReadableLedgerExportService()
        let json = try exportService.json(
            snapshot: opened,
            advisorReportHistory: [],
            exportedAt: Date(timeIntervalSince1970: 1_800_000_200)
        )
        #expect(try exportService.decodeJSON(json).snapshot == snapshot)

        let csv = try exportService.csv(snapshot: opened)
        let text = try #require(String(data: csv, encoding: .utf8))
        let rows = text.components(separatedBy: "\r\n")
        #expect(rows.count { $0.hasPrefix("\"institution\",") }
            == LedgerSnapshot.maximumInstitutionCount)
        #expect(rows.count { $0.hasPrefix("\"account\",") }
            == LedgerSnapshot.maximumAccountCount)
        #expect(rows.count { $0.hasPrefix("\"transfer\",") }
            == LedgerSnapshot.maximumTransferCount)
        #expect(rows.count { $0.hasPrefix("\"completeSnapshot\",") } == 1)
    }

    @Test("Decoding rejects every Account collection above its hard limit")
    func decodingCapacity() throws {
        let snapshot = try maximumSnapshot()
        let encoded = try JSONEncoder().encode(snapshot)

        for key in ["institutions", "accounts", "transfers"] {
            var object = try #require(
                JSONSerialization.jsonObject(with: encoded) as? [String: Any]
            )
            var values = try #require(object[key] as? [Any])
            values.append(try #require(values.first))
            object[key] = values
            let oversized = try JSONSerialization.data(withJSONObject: object)

            #expect(throws: DecodingError.self) {
                try JSONDecoder().decode(LedgerSnapshot.self, from: oversized)
            }
        }
    }

    private func maximumSnapshot() throws -> LedgerSnapshot {
        let institutions = try (0..<LedgerSnapshot.maximumInstitutionCount).map { index in
            try Institution(
                id: fixtureUUID(prefix: "93000000", value: index),
                name: "容量机构 \(index)"
            )
        }
        let accounts = try (0..<LedgerSnapshot.maximumAccountCount).map { index in
            try Account(
                id: fixtureUUID(prefix: "94000000", value: index),
                name: "容量账户 \(index)",
                institutionID: institutions[index % institutions.count].id,
                type: .bank,
                baseCurrency: .cny,
                purpose: .dailySpending,
                accessibility: .immediatelyAvailable,
                targetCashCeiling: index.isMultiple(of: 10)
                    ? Money(1_000, currency: .cny)
                    : nil
            )
        }
        let date = try FinancialDate(year: 2026, month: 7, day: 14)
        let transfers = try (0..<LedgerSnapshot.maximumTransferCount).map { index in
            try Transfer(
                id: fixtureUUID(prefix: "95000000", value: index),
                date: date,
                sourceAccountID: accounts[index % accounts.count].id,
                destinationAccountID: accounts[(index + 1) % accounts.count].id,
                sentAmount: Money(1, currency: .cny),
                receivedAmount: Money(1, currency: .cny),
                isVoided: index.isMultiple(of: 10)
            )
        }
        return try LedgerSnapshot(
            portfolio: Portfolio(),
            exchangeRateBook: ExchangeRateBook(
                rates: [],
                snapshotDate: Date(timeIntervalSince1970: 1_800_000_000)
            ),
            reportingCurrency: .cny,
            institutions: institutions,
            accounts: accounts,
            transfers: transfers,
            revision: 7,
            updatedAt: Date(timeIntervalSince1970: 1_800_000_000)
        )
    }

    private func emptySnapshot() throws -> LedgerSnapshot {
        try LedgerSnapshot(
            portfolio: Portfolio(),
            exchangeRateBook: ExchangeRateBook(
                rates: [],
                snapshotDate: Date(timeIntervalSince1970: 1_700_000_000)
            ),
            reportingCurrency: .cny,
            revision: 0,
            updatedAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
    }

    private func fixtureUUID(prefix: String, value: Int) -> UUID {
        let suffix = String(format: "%012x", value)
        return UUID(uuidString: "\(prefix)-0000-0000-0000-\(suffix)")!
    }
}
