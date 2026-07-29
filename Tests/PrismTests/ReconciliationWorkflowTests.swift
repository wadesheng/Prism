import Foundation
import Testing
@testable import Prism

private struct ReconciliationWorkflowFixedClock: AppClock {
    let date: Date
    func now() -> Date { date }
}

@Suite("Unified reconciliation workflow")
struct ReconciliationWorkflowTests {
    private let createdAt = Date(
        timeIntervalSince1970: 1_800_000_000
    )

    @Test("Drafts preserve blocking scope without changing financial facts")
    func draftIsProgressOnly() throws {
        let targetID = UUID()
        let draft = try ReconciliationDraft(
            targetKind: .securitiesAccount,
            targetID: targetID,
            sourceLedgerRevision: 7,
            blockingScopes: [
                ReconciliationBlockedScope(
                    kind: .ambiguousMatch,
                    itemCount: 2,
                    value: try Money(500, currency: .usd)
                ),
                ReconciliationBlockedScope(
                    kind: .invalidValue,
                    itemCount: 1,
                    value: nil
                ),
            ],
            createdAt: createdAt,
            updatedAt: createdAt
        )
        let history = try ReconciliationWorkflowHistory(
            drafts: [draft]
        )

        #expect(history.status(for: draft.id) == .draft)
        #expect(history.drafts.count == 1)
        #expect(history.drafts.first?.targetID == targetID)
        #expect(history.events.isEmpty)
    }

    @Test("AppStore saves a draft in one CAS revision without changing the portfolio")
    @MainActor
    func storeSavesDraftWithoutFacts() async throws {
        let account = try Account(
            name: "Broker",
            type: .securities,
            baseCurrency: .usd,
            purpose: .investment,
            accessibility: .conditional
        )
        let initial = try LedgerSnapshot(
            portfolio: Portfolio(),
            exchangeRateBook: ExchangeRateBook(
                rates: [],
                snapshotDate: createdAt
            ),
            reportingCurrency: .usd,
            accounts: [account],
            revision: 7,
            updatedAt: createdAt
        )
        let store = AppStore(
            repository: InMemoryLedgerRepository(
                snapshot: initial
            ),
            clock: ReconciliationWorkflowFixedClock(
                date: createdAt
            )
        )
        await store.load()
        let draft = try ReconciliationDraft(
            targetKind: .securitiesAccount,
            targetID: account.id,
            sourceLedgerRevision: 7,
            blockingScopes: [
                ReconciliationBlockedScope(
                    kind: .ambiguousMatch,
                    itemCount: 1,
                    value: nil
                )
            ],
            retainedFields: [
                "mapping": "date,name,market,code"
            ],
            createdAt: createdAt,
            updatedAt: createdAt
        )

        #expect(await store.saveReconciliationDraft(draft))
        let saved = try #require(store.snapshot)
        #expect(saved.revision == 8)
        #expect(saved.portfolio == initial.portfolio)
        #expect(
            saved.reconciliationWorkflowHistory.drafts
                == [draft]
        )
        #expect(saved.reconciliationHistory == .empty)
        #expect(
            saved.securitiesReconciliationHistory == .empty
        )
        #expect(
            saved.liabilityBalanceHistory
                .reconciliationRecords.isEmpty
        )
    }

    @Test("A dependency-free cash reconciliation undoes atomically while retaining audit history")
    @MainActor
    func undoCashReconciliation() async throws {
        let account = try Account(
            name: "Cash",
            type: .bank,
            baseCurrency: .usd,
            purpose: .dailySpending,
            accessibility: .immediatelyAvailable
        )
        let initial = try LedgerSnapshot(
            portfolio: Portfolio(),
            exchangeRateBook: ExchangeRateBook(
                rates: [],
                snapshotDate: createdAt
            ),
            reportingCurrency: .usd,
            accounts: [account],
            revision: 0,
            updatedAt: createdAt
        )
        let store = AppStore(
            repository: InMemoryLedgerRepository(
                snapshot: initial
            ),
            clock: ReconciliationWorkflowFixedClock(
                date: createdAt
            )
        )
        await store.load()
        let preview = try store.previewManualCashReconciliation(
            ManualCashReconciliationInput(
                accountID: account.id,
                asOf: FinancialDate(
                    year: 2027,
                    month: 1,
                    day: 1
                ),
                balance: Money(250, currency: .usd),
                newCashAssetName: "Cash position"
            )
        )
        #expect(
            await store.confirmManualCashReconciliation(
                preview
            )
        )

        #expect(await store.undoReconciliation(
            recordID: preview.recordID
        ))
        let saved = try #require(store.snapshot)
        #expect(saved.revision == 2)
        #expect(saved.portfolio.assets.isEmpty)
        #expect(saved.portfolio.valuations.isEmpty)
        #expect(saved.reconciliationHistory.records.count == 1)
        #expect(
            saved.reconciliationWorkflowHistory.status(
                for: preview.recordID
            ) == .undone
        )
        #expect(saved.reconciliationWorkflowHistory.events.count == 2)
    }

    @Test("A dependency-free securities reconciliation removes only its exact writes")
    @MainActor
    func undoSecuritiesReconciliation() async throws {
        let account = try Account(
            name: "Broker",
            type: .securities,
            baseCurrency: .usd,
            purpose: .investment,
            accessibility: .conditional
        )
        let asset = try Asset(
            name: "Apple",
            category: .stock,
            market: .unitedStates,
            currency: .usd,
            liquidity: .high,
            instrumentIdentifier: InstrumentIdentifier(
                venue: .nasdaq,
                symbol: "AAPL"
            ),
            quantity: 1,
            costBasis: Money(100, currency: .usd),
            accountID: account.id
        )
        let initial = try LedgerSnapshot(
            portfolio: Portfolio(assets: [asset]),
            exchangeRateBook: ExchangeRateBook(
                rates: [],
                snapshotDate: createdAt
            ),
            reportingCurrency: .usd,
            accounts: [account],
            revision: 0,
            updatedAt: createdAt
        )
        let store = AppStore(
            repository: InMemoryLedgerRepository(
                snapshot: initial
            ),
            clock: ReconciliationWorkflowFixedClock(
                date: createdAt
            )
        )
        await store.load()
        let csv = """
        date,name,market,code,externalId,currency,quantity,currentValue,unitPrice,totalCost,unitCost,rowType
        2027-01-01,Apple,XNAS,AAPL,XNAS:AAPL,USD,1,250,,,,position
        """
        let preview = SecuritiesReconciliationCSVService()
            .preview(
                csv: csv,
                fileFingerprint: String(
                    repeating: "a",
                    count: 64
                ),
                account: account,
                mapping: .standard,
                assets: [asset],
                valuations: [],
                sourceLedgerRevision: 0
            )
        let proposal = try preview.proposal()
        #expect(
            await store.confirmSecuritiesReconciliation(
                proposal
            )
        )

        #expect(
            await store.undoReconciliation(
                recordID: proposal.recordID
            )
        )
        let saved = try #require(store.snapshot)
        #expect(saved.portfolio.assets == [asset])
        #expect(saved.portfolio.valuations.isEmpty)
        #expect(
            saved.securitiesReconciliationHistory.records.count
                == 1
        )
        #expect(
            saved.reconciliationWorkflowHistory.status(
                for: proposal.recordID
            ) == .undone
        )
    }

    @Test("A dependency-free liability reconciliation restores the prior effective balance")
    @MainActor
    func undoLiabilityReconciliation() async throws {
        let liability = try Liability(
            name: "Mortgage",
            kind: .mortgage,
            balance: Money(1_000, currency: .usd),
            annualInterestRate: 0.04
        )
        let initial = try LedgerSnapshot(
            portfolio: Portfolio(liabilities: [liability]),
            exchangeRateBook: ExchangeRateBook(
                rates: [],
                snapshotDate:
                    createdAt.addingTimeInterval(-86_400)
            ),
            reportingCurrency: .usd,
            revision: 0,
            updatedAt: createdAt.addingTimeInterval(-86_400)
        )
        let store = AppStore(
            repository: InMemoryLedgerRepository(
                snapshot: initial
            ),
            clock: ReconciliationWorkflowFixedClock(
                date: createdAt
            )
        )
        await store.load()
        let preview = try store.previewLiabilityReconciliation(
            LiabilityReconciliationInput(
                liabilityID: liability.id,
                asOf: FinancialDate(
                    year: 2027,
                    month: 1,
                    day: 15
                ),
                balance: Money(900, currency: .usd),
                sourceLabel: "Statement"
            )
        )
        #expect(
            await store.confirmLiabilityReconciliation(preview)
        )

        let didUndo = await store.undoReconciliation(
            recordID: preview.recordID
        )
        #expect(didUndo)
        #expect(store.lastError == nil)
        let saved = try #require(store.snapshot)
        #expect(saved.portfolio.liabilities.count == 1)
        #expect(
            saved.portfolio.liabilities.first?.balance
                == liability.balance
        )
        #expect(
            saved.liabilityBalanceHistory.observations.count == 2
        )
        #expect(
            saved.liabilityBalanceHistory
                .reconciliationRecords.count == 1
        )
        #expect(
            saved.reconciliationWorkflowHistory.status(
                for: preview.recordID
            ) == .undone
        )
    }

    @Test("Only partial or reconciled confirmation can transition once to undone")
    func legalUndoTransition() throws {
        let recordID = UUID()
        let initial = try ReconciliationWorkflowEvent(
            recordID: recordID,
            targetKind: .cashAccount,
            targetID: UUID(),
            sequence: 1,
            status: .reconciled,
            blockingScopes: [],
            sourceLedgerRevision: 3,
            resultLedgerRevision: 4,
            occurredAt: createdAt
        )
        var history = try ReconciliationWorkflowHistory(
            events: [initial]
        )
        history = try history.markingUndone(
            recordID: recordID,
            sourceLedgerRevision: 4,
            resultLedgerRevision: 5,
            occurredAt: createdAt.addingTimeInterval(1)
        )

        #expect(history.status(for: recordID) == .undone)
        #expect(history.events.count == 2)
        #expect(throws: ReconciliationWorkflowError
            .invalidTransition(
                recordID: recordID,
                from: .undone,
                to: .undone
            )) {
            try history.markingUndone(
                recordID: recordID,
                sourceLedgerRevision: 5,
                resultLedgerRevision: 6,
                occurredAt: createdAt.addingTimeInterval(2)
            )
        }
    }

    @Test("Correction keeps the original and links both sides of supersession")
    func correctionLinksImmutableRecords() throws {
        let originalID = UUID()
        let replacementID = UUID()
        let original = try ReconciliationWorkflowEvent(
            recordID: originalID,
            targetKind: .liability,
            targetID: UUID(),
            sequence: 1,
            status: .reconciled,
            blockingScopes: [],
            sourceLedgerRevision: 1,
            resultLedgerRevision: 2,
            occurredAt: createdAt
        )
        let replacement = try ReconciliationWorkflowEvent(
            recordID: replacementID,
            targetKind: original.targetKind,
            targetID: original.targetID,
            sequence: 1,
            status: .reconciled,
            blockingScopes: [],
            sourceLedgerRevision: 2,
            resultLedgerRevision: 3,
            occurredAt: createdAt.addingTimeInterval(1),
            correctsRecordID: originalID
        )
        let history = try ReconciliationWorkflowHistory(
            events: [original, replacement]
        ).markingSuperseded(
            recordID: originalID,
            replacementRecordID: replacementID,
            sourceLedgerRevision: 3,
            resultLedgerRevision: 4,
            occurredAt: createdAt.addingTimeInterval(2)
        )

        #expect(history.status(for: originalID) == .superseded)
        #expect(history.status(for: replacementID) == .reconciled)
        #expect(
            history.latestEvent(for: originalID)?
                .replacementRecordID == replacementID
        )
        #expect(
            history.firstEvent(for: replacementID)?
                .correctsRecordID == originalID
        )
    }

    @Test("AppStore confirms a correction and supersedes its original in one revision")
    @MainActor
    func storeConfirmsCorrectionAtomically() async throws {
        let account = try Account(
            name: "Cash",
            type: .bank,
            baseCurrency: .usd,
            purpose: .dailySpending,
            accessibility: .immediatelyAvailable
        )
        let initial = try LedgerSnapshot(
            portfolio: Portfolio(),
            exchangeRateBook: ExchangeRateBook(
                rates: [],
                snapshotDate: createdAt
            ),
            reportingCurrency: .usd,
            accounts: [account],
            revision: 0,
            updatedAt: createdAt
        )
        let store = AppStore(
            repository: InMemoryLedgerRepository(
                snapshot: initial
            ),
            clock: ReconciliationWorkflowFixedClock(
                date: createdAt
            )
        )
        await store.load()
        let original = try store
            .previewManualCashReconciliation(
                ManualCashReconciliationInput(
                    accountID: account.id,
                    asOf: FinancialDate(
                        year: 2027,
                        month: 1,
                        day: 1
                    ),
                    balance: Money(100, currency: .usd),
                    newCashAssetName: "Cash position"
                )
            )
        #expect(
            await store.confirmManualCashReconciliation(
                original
            )
        )
        let correction = try store
            .previewManualCashReconciliation(
                ManualCashReconciliationInput(
                    accountID: account.id,
                    asOf: FinancialDate(
                        year: 2027,
                        month: 1,
                        day: 2
                    ),
                    balance: Money(125, currency: .usd)
                )
            )

        #expect(
            await store.confirmManualCashReconciliation(
                correction,
                correcting: original.recordID
            )
        )
        let saved = try #require(store.snapshot)
        #expect(saved.revision == 2)
        #expect(saved.reconciliationHistory.records.count == 2)
        #expect(
            saved.reconciliationWorkflowHistory.status(
                for: original.recordID
            ) == .superseded
        )
        #expect(
            saved.reconciliationWorkflowHistory.status(
                for: correction.recordID
            ) == .reconciled
        )
        #expect(
            saved.reconciliationWorkflowHistory.firstEvent(
                for: correction.recordID
            )?.correctsRecordID == original.recordID
        )
        #expect(
            saved.reconciliationWorkflowHistory.latestEvent(
                for: original.recordID
            )?.replacementRecordID == correction.recordID
        )
        #expect(
            WorkspaceSearch.results(
                query: "已取代",
                in: saved
            ).reconciliationRecords.map(\.id)
                == [original.recordID]
        )
        let csv = try ReadableLedgerExportService()
            .csv(snapshot: saved)
        let csvText = try #require(
            String(data: csv, encoding: .utf8)
        )
        #expect(csvText.contains(
            "reconciliationWorkflowEvent"
        ))
        #expect(csvText.contains("superseded"))
        #expect(csvText.contains(original.recordID.uuidString))
        #expect(csvText.contains(correction.recordID.uuidString))
        let json = try ReadableLedgerExportService().json(
            snapshot: saved,
            advisorReportHistory: [],
            exportedAt: createdAt
        )
        #expect(
            try ReadableLedgerExportService().decodeJSON(json)
                .snapshot.reconciliationWorkflowHistory
                == saved.reconciliationWorkflowHistory
        )
        let advisorInput = try
            DefaultAdvisorAnalysisInputBuilder().build(
                ledger: saved,
                generatedAt: createdAt,
                timeZone: TimeZone(
                    identifier: "Asia/Shanghai"
                )!
            )
        let requestBodies = try [
            OpenAIAdvisorRequestFactory().make(
                input: advisorInput,
                apiKey: "test-key"
            ).httpBody,
            DeepSeekAdvisorRequestFactory().make(
                input: advisorInput,
                apiKey: "test-key"
            ).httpBody,
        ].compactMap { $0 }.map {
            String(decoding: $0, as: UTF8.self).lowercased()
        }
        for body in requestBodies {
            for forbidden in [
                "reconciliationworkflowhistory",
                "correctsrecordid",
                "replacementrecordid",
                original.recordID.uuidString.lowercased(),
                correction.recordID.uuidString.lowercased(),
            ] {
                #expect(!body.contains(forbidden))
            }
        }
    }

    @Test("A frozen month-end baseline blocks destructive reconciliation undo")
    @MainActor
    func baselineBlocksUndo() async throws {
        let baselineCreatedAt = Date(
            timeIntervalSince1970: 1_801_440_000
        )
        let account = try Account(
            name: "Cash",
            type: .bank,
            baseCurrency: .usd,
            purpose: .dailySpending,
            accessibility: .immediatelyAvailable
        )
        let initial = try LedgerSnapshot(
            portfolio: Portfolio(),
            exchangeRateBook: ExchangeRateBook(
                rates: [],
                snapshotDate: createdAt
            ),
            reportingCurrency: .usd,
            accounts: [account],
            revision: 0,
            updatedAt: createdAt
        )
        let store = AppStore(
            repository: InMemoryLedgerRepository(
                snapshot: initial
            ),
            clock: ReconciliationWorkflowFixedClock(
                date: baselineCreatedAt
            )
        )
        await store.load()
        let cutoff = try FinancialDate(
            year: 2027,
            month: 1,
            day: 31
        )
        let period = try FinancialReviewPeriod(
            start: FinancialDate(
                year: 2027,
                month: 1,
                day: 1
            ),
            end: cutoff
        )
        #expect(
            await store.startFinancialReview(
                period: period,
                timeZone:
                    TimeZone(secondsFromGMT: 0)!
            )
        )
        let preview = try store
            .previewManualCashReconciliation(
                ManualCashReconciliationInput(
                    accountID: account.id,
                    asOf: FinancialDate(
                        year: 2027,
                        month: 1,
                        day: 15
                    ),
                    balance: Money(100, currency: .usd),
                    newCashAssetName: "Cash"
                )
            )
        #expect(
            await store.confirmManualCashReconciliation(
                preview
            )
        )
        let reviewSession = try #require(
            store.snapshot?
                .financialReviewSessionHistory
                .sessions.last {
                    $0.period == period
                        && $0.status == .completed
                }
        )
        #expect(
            await store.freezeMonthEndBaseline(
                cutoff: cutoff,
                reportingCurrency: .usd,
                reviewSessionID:
                    reviewSession.id,
                at: baselineCreatedAt
            )
        )

        #expect(
            await store.undoReconciliation(
                recordID: preview.recordID
            ) == false
        )
        #expect(
            store.lastError
                == .reconciliationUndoHasDependencies(
                    preview.recordID
                )
        )
    }
}
