import Foundation
import Testing
@testable import Prism

@Suite("Immutable cash Transfer")
struct TransferTests {
    @Test("Transfer editor records independently selected actual currencies")
    func editorBuildsMoneyFromExplicitCurrencies() throws {
        let source = try makeAccount(name: "同币种来源", currency: .cny)
        let destination = try makeAccount(name: "同币种目标", currency: .cny)
        var draft = TransferEditorDraft(accounts: [source, destination])
        draft.date = Date(timeIntervalSince1970: 1_768_176_000)
        draft.sentAmount = "100"
        draft.receivedAmount = "14"
        draft.sentCurrency = .cny
        draft.receivedCurrency = .usd

        let transfer = try draft.build(accounts: [source, destination])

        #expect(transfer.sentAmount == (try Money(100, currency: .cny)))
        #expect(transfer.receivedAmount == (try Money(14, currency: .usd)))
    }

    @Test("Transfer enforces distinct Accounts, positive amounts, and same-currency equality")
    func validatesStructuralFacts() throws {
        let sourceID = UUID()
        let destinationID = UUID()
        let date = try FinancialDate(year: 2026, month: 7, day: 14)

        let transfer = try Transfer(
            date: date,
            sourceAccountID: sourceID,
            destinationAccountID: destinationID,
            sentAmount: Money(100, currency: .cny),
            receivedAmount: Money(100, currency: .cny)
        )

        #expect(transfer.sourceAccountID == sourceID)
        #expect(transfer.destinationAccountID == destinationID)
        #expect(transfer.sentAmount == (try Money(100, currency: .cny)))
        #expect(transfer.receivedAmount == (try Money(100, currency: .cny)))
        #expect(!transfer.isVoided)
        #expect(throws: TransferError.sameAccount) {
            try Transfer(
                date: date,
                sourceAccountID: sourceID,
                destinationAccountID: sourceID,
                sentAmount: Money(1, currency: .cny),
                receivedAmount: Money(1, currency: .cny)
            )
        }
        #expect(throws: TransferError.nonPositiveSentAmount) {
            try Transfer(
                date: date,
                sourceAccountID: sourceID,
                destinationAccountID: destinationID,
                sentAmount: Money.zero(currency: .cny),
                receivedAmount: Money(1, currency: .cny)
            )
        }
        #expect(throws: TransferError.nonPositiveReceivedAmount) {
            try Transfer(
                date: date,
                sourceAccountID: sourceID,
                destinationAccountID: destinationID,
                sentAmount: Money(1, currency: .cny),
                receivedAmount: Money.zero(currency: .cny)
            )
        }
        #expect(throws: TransferError.sameCurrencyAmountsDiffer) {
            try Transfer(
                date: date,
                sourceAccountID: sourceID,
                destinationAccountID: destinationID,
                sentAmount: Money(100, currency: .cny),
                receivedAmount: Money(99, currency: .cny)
            )
        }

        let crossCurrency = try Transfer(
            date: date,
            sourceAccountID: sourceID,
            destinationAccountID: destinationID,
            sentAmount: Money(100, currency: .cny),
            receivedAmount: Money(14, currency: .usd)
        )
        #expect(crossCurrency.sentAmount.amount == 100)
        #expect(crossCurrency.receivedAmount.amount == 14)
    }

    @Test("Ledger persists Transfer references and legacy ledgers migrate to no Transfers")
    func ledgerPersistenceAndMigration() throws {
        let source = try makeAccount(name: "来源账户", currency: .cny)
        let destination = try makeAccount(name: "目标账户", currency: .usd)
        let transfer = try Transfer(
            date: FinancialDate(year: 2026, month: 7, day: 13),
            sourceAccountID: source.id,
            destinationAccountID: destination.id,
            sentAmount: Money(700, currency: .cny),
            receivedAmount: Money(100, currency: .usd)
        )
        let snapshot = try makeSnapshot(
            accounts: [source, destination],
            transfers: [transfer]
        )

        #expect(snapshot.transfers == [transfer])
        #expect(Set(snapshot.referencedAccountIDs) == [source.id, destination.id])

        let encoded = try JSONEncoder().encode(snapshot)
        #expect(try JSONDecoder().decode(LedgerSnapshot.self, from: encoded) == snapshot)

        var legacyObject = try #require(
            JSONSerialization.jsonObject(with: encoded)
                as? [String: Any]
        )
        legacyObject.removeValue(forKey: "transfers")
        legacyObject.removeValue(forKey: "referencedAccountIDs")
        let legacy = try JSONDecoder().decode(
            LedgerSnapshot.self,
            from: JSONSerialization.data(withJSONObject: legacyObject)
        )

        #expect(legacy.transfers.isEmpty)
        #expect(legacy.referencedAccountIDs.isEmpty)
    }

    @Test("Transfer History filters by date and Accounts while effective flow excludes voids")
    func historyFilteringAndEffectiveFlow() throws {
        let source = try makeAccount(name: "历史来源", currency: .cny)
        let destination = try makeAccount(name: "历史目标", currency: .cny)
        let first = try Transfer(
            date: FinancialDate(year: 2026, month: 7, day: 13),
            sourceAccountID: source.id,
            destinationAccountID: destination.id,
            sentAmount: Money(100, currency: .cny),
            receivedAmount: Money(100, currency: .cny),
            isVoided: true
        )
        let second = try Transfer(
            date: FinancialDate(year: 2026, month: 7, day: 14),
            sourceAccountID: destination.id,
            destinationAccountID: source.id,
            sentAmount: Money(40, currency: .cny),
            receivedAmount: Money(40, currency: .cny)
        )
        let snapshot = try makeSnapshot(
            accounts: [
                try makeAccount(
                    id: source.id,
                    name: source.name,
                    currency: source.baseCurrency,
                    isArchived: true
                ),
                destination
            ],
            transfers: [first, second]
        )

        #expect(snapshot.transferHistory().map(\.id) == [second.id, first.id])
        #expect(snapshot.transferHistory(matching: TransferHistoryFilter(
            date: first.date,
            sourceAccountID: source.id,
            destinationAccountID: destination.id
        )).map(\.id) == [first.id])
        #expect(snapshot.effectiveTransfers == [second])
        #expect(snapshot.accounts.first { $0.id == first.sourceAccountID }?.name == "历史来源")
    }

    @Test("Transfers are neutral to existing financial analysis inputs")
    func financialAnalysisNeutrality() throws {
        let source = try makeAccount(name: "来源", currency: .cny)
        let destination = try makeAccount(name: "目标", currency: .cny)
        let transfer = try Transfer(
            date: FinancialDate(year: 2026, month: 7, day: 14),
            sourceAccountID: source.id,
            destinationAccountID: destination.id,
            sentAmount: Money(100, currency: .cny),
            receivedAmount: Money(100, currency: .cny)
        )
        let withTransfer = try makeSnapshot(
            accounts: [source, destination],
            transfers: [transfer]
        )
        let withoutTransfer = try makeSnapshot(
            accounts: [source, destination],
            transfers: []
        )
        let referenceDate = Date(timeIntervalSince1970: 1_752_513_600)
        let pipeline = AnalysisPipeline()

        let transferInput = try pipeline.makeSnapshot(
            ledger: withTransfer,
            referenceDate: referenceDate,
            staleAfterDays: 30,
            evidence: .empty
        )
        let baselineInput = try pipeline.makeSnapshot(
            ledger: withoutTransfer,
            referenceDate: referenceDate,
            staleAfterDays: 30,
            evidence: .empty
        )

        #expect(transferInput == baselineInput)
        #expect(try withTransfer.accountTotal(for: source.id)
            == withoutTransfer.accountTotal(for: source.id))
        #expect(try withTransfer.accountTotal(for: destination.id)
            == withoutTransfer.accountTotal(for: destination.id))
    }

    private func makeAccount(
        id: UUID = UUID(),
        name: String,
        currency: Currency,
        isArchived: Bool = false
    ) throws -> Account {
        try Account(
            id: id,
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
        transfers: [Transfer]
    ) throws -> LedgerSnapshot {
        let updatedAt = Date(timeIntervalSince1970: 1_752_427_200)
        return try LedgerSnapshot(
            portfolio: Portfolio(),
            exchangeRateBook: ExchangeRateBook(rates: [], snapshotDate: updatedAt),
            reportingCurrency: .cny,
            accounts: accounts,
            transfers: transfers,
            revision: 0,
            updatedAt: updatedAt
        )
    }
}
