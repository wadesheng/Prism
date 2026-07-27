import Foundation
import Testing
@testable import Prism

private struct ReviewCadenceFixedClock: AppClock {
    let date: Date
    func now() -> Date { date }
}

@Suite("Review cadence")
struct ReviewCadenceTests {
    private let utc = TimeZone(secondsFromGMT: 0)!

    @Test("Monthly, quarterly and annual cadence clamps calendar boundaries deterministically")
    func calendarBoundaries() throws {
        let evaluator = ReviewCadenceEvaluator()
        let jan2027 = try FinancialDate(
            year: 2027, month: 1, day: 31
        )
        let feb2027 = try FinancialDate(
            year: 2027, month: 2, day: 28
        )
        let jan2028 = try FinancialDate(
            year: 2028, month: 1, day: 31
        )
        let feb2028 = try FinancialDate(
            year: 2028, month: 2, day: 29
        )
        let nov2027 = try FinancialDate(
            year: 2027, month: 11, day: 30
        )
        let feb2029 = try FinancialDate(
            year: 2029, month: 2, day: 28
        )

        #expect(evaluator.nextDueDate(
            after: jan2027,
            cadence: .monthly,
            timeZone: utc
        ) == feb2027)
        #expect(evaluator.nextDueDate(
            after: jan2028,
            cadence: .monthly,
            timeZone: utc
        ) == feb2028)
        #expect(evaluator.nextDueDate(
            after: nov2027,
            cadence: .quarterly,
            timeZone: utc
        ) == feb2028)
        #expect(evaluator.nextDueDate(
            after: feb2028,
            cadence: .annual,
            timeZone: utc
        ) == feb2029)
        #expect(evaluator.nextDueDate(
            after: feb2028,
            cadence: .onDemand,
            timeZone: utc
        ) == nil)
    }

    @Test("Defaults are explicit by object type and on-demand never becomes time-due")
    func defaultsAndOnDemand() throws {
        let account = try Account(
            name: "证券账户",
            type: .securities,
            baseCurrency: .usd,
            purpose: .investment,
            accessibility: .conditional
        )
        let liability = try Liability(
            name: "信用卡",
            kind: .creditCard,
            balance: Money(100, currency: .cny),
            annualInterestRate: 0
        )
        let asset = try Asset(
            name: "房产",
            category: .realEstate,
            market: .notApplicable,
            currency: .cny,
            liquidity: .illiquid
        )
        var ledger = try snapshot(
            accounts: [account],
            assets: [asset],
            liabilities: [liability]
        )

        #expect(ledger.reviewCadence(for: account) == .quarterly)
        #expect(ledger.reviewCadence(for: liability) == .monthly)
        #expect(ledger.reviewCadence(for: asset) == .annual)

        let onDemand = try ReviewCadenceSetting(
            subjectID: asset.id,
            subjectKind: .unassignedAsset,
            version: 1,
            cadence: .onDemand,
            configuredAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        ledger = try snapshot(
            accounts: [account],
            assets: [asset],
            liabilities: [liability],
            reviewHistory: ReviewCadenceHistory(settings: [onDemand])
        )
        let due = ReviewCadenceEvaluator().dueReviews(
            ledger: ledger,
            referenceDate: Date(timeIntervalSince1970: 2_000_000_000),
            timeZone: utc
        )

        #expect(!due.contains { $0.subjectID == asset.id })
        #expect(due.contains { $0.subjectID == account.id })
        #expect(due.contains { $0.subjectID == liability.id })

        let archivedAccount = try Account(
            id: account.id,
            name: account.name,
            type: account.type,
            baseCurrency: account.baseCurrency,
            purpose: account.purpose,
            accessibility: account.accessibility,
            isArchived: true
        )
        let archivedLiability = try Liability(
            id: liability.id,
            name: liability.name,
            kind: liability.kind,
            balance: liability.balance,
            annualInterestRate: liability.annualInterestRate,
            isArchived: true
        )
        let archivedAsset = try Asset(
            id: asset.id,
            name: asset.name,
            category: asset.category,
            market: asset.market,
            currency: asset.currency,
            liquidity: asset.liquidity,
            isArchived: true
        )
        let archivedLedger = try snapshot(
            accounts: [archivedAccount],
            assets: [archivedAsset],
            liabilities: [archivedLiability],
            reviewHistory: ledger.reviewCadenceHistory
        )
        #expect(ReviewCadenceEvaluator().dueReviews(
            ledger: archivedLedger,
            referenceDate: Date(timeIntervalSince1970: 2_000_000_000),
            timeZone: utc
        ).isEmpty)
    }

    @Test("A completed reconciliation resets cadence while a latest partial reconciliation stays due")
    func reconciliationEvidenceControlsDueState() throws {
        let account = try Account(
            name: "投资账户",
            type: .securities,
            baseCurrency: .usd,
            purpose: .investment,
            accessibility: .conditional
        )
        let monthly = try ReviewCadenceSetting(
            subjectID: account.id,
            subjectKind: .account,
            version: 1,
            cadence: .monthly,
            configuredAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let cashAsset = try Asset(
            name: "现金",
            category: .cash,
            market: .notApplicable,
            currency: .usd,
            liquidity: .high,
            accountID: account.id
        )
        let valuation = try Valuation(
            assetID: cashAsset.id,
            value: Money(100, currency: .usd),
            asOf: try FinancialDate(
                year: 2028,
                month: 1,
                day: 31
            ).utcStartDate,
            source: "对账",
            method: .manual
        )
        let cashSnapshot = try ReconciliationSnapshot(
            accountID: account.id,
            asOf: FinancialDate(year: 2028, month: 1, day: 31),
            balance: Money(100, currency: .usd),
            sourceType: .manualCash
        )
        let change = try ReconciliationCandidateChange(
            asset: cashAsset,
            valuation: valuation,
            createsAsset: false,
            previousBalance: nil,
            previousEvidenceDate: nil,
            balanceDifference: Money(100, currency: .usd),
            reconciliationDate: cashSnapshot.asOf
        )
        let completed = try ReconciliationRecord(
            id: UUID(),
            accountID: account.id,
            status: .reconciled,
            snapshot: cashSnapshot,
            confirmedChange: change,
            sourceLedgerRevision: 0,
            resultLedgerRevision: 1,
            createdAt: Date(timeIntervalSince1970: 1_769_817_600)
        )
        let ledger = try snapshot(
            accounts: [account],
            assets: [cashAsset],
            valuations: [valuation],
            reconciliationHistory: ReconciliationHistory(
                records: [completed]
            ),
            reviewHistory: ReviewCadenceHistory(settings: [monthly]),
            revision: 1,
            updatedAt: Date(timeIntervalSince1970: 1_769_817_600)
        )
        let evaluator = ReviewCadenceEvaluator()

        #expect(!evaluator.dueReviews(
            ledger: ledger,
            referenceDate: try FinancialDate(
                year: 2028,
                month: 2,
                day: 28
            ).utcStartDate.addingTimeInterval(-1),
            timeZone: utc
        ).contains { $0.subjectID == account.id })
        let due = evaluator.dueReviews(
            ledger: ledger,
            referenceDate: try FinancialDate(
                year: 2028,
                month: 2,
                day: 29
            ).utcStartDate,
            timeZone: utc
        )
        let fact = try #require(due.first { $0.subjectID == account.id })
        let expectedDue = try FinancialDate(
            year: 2028,
            month: 2,
            day: 29
        )
        #expect(fact.evidenceDate == cashSnapshot.asOf)
        #expect(fact.dueDate == expectedDue)
        #expect(fact.reason == .cadenceElapsed)

        let reminders = FinancialReminderEngine().evaluate(
            ledger: ledger,
            referenceDate: try FinancialDate(
                year: 2028,
                month: 2,
                day: 29
            ).utcStartDate,
            timeZone: utc
        )
        let reminder = try #require(reminders.first {
            $0.kind == .accountReview
                && $0.entityID == account.id
        })
        #expect(reminder.dueDate == expectedDue)
        #expect(reminder.id.contains("accountReview"))
        #expect(reminder.detail.contains("不会自动同步"))

        let partialDate = try FinancialDate(
            year: 2028,
            month: 3,
            day: 1
        )
        let unresolvedSnapshot = SecuritiesPositionSnapshot(
            asOf: partialDate,
            name: "未匹配持仓",
            marketNamespace: "US",
            code: "UNKNOWN",
            instrumentIdentifier: nil,
            identifierMatchRule: nil,
            currency: .usd,
            quantity: 1,
            currentValue: try Money(10, currency: .usd),
            unitPrice: try Money(10, currency: .usd),
            totalCost: nil,
            unitCost: nil
        )
        let unresolved = SecuritiesReconciliationDecision(
            sourceRow: 2,
            snapshot: unresolvedSnapshot,
            outcome: .unresolved,
            matchRule: nil,
            assetID: nil,
            valuationID: nil,
            quantityDifference: nil,
            totalCostDifference: nil
        )
        let partial = try SecuritiesReconciliationRecord(
            id: UUID(),
            accountID: account.id,
            status: .partial,
            fileFingerprint: String(repeating: "0", count: 64),
            sourceLabel: "partial.csv",
            decisions: [unresolved],
            invalidRowCount: 0,
            cashRowCount: 0,
            unresolvedRowCount: 1,
            sourceLedgerRevision: 1,
            resultLedgerRevision: 2,
            createdAt: partialDate.utcStartDate
        )
        let partialLedger = try snapshot(
            accounts: [account],
            assets: [cashAsset],
            valuations: [valuation],
            reconciliationHistory: ReconciliationHistory(
                records: [completed]
            ),
            securitiesReconciliationHistory:
                SecuritiesReconciliationHistory(records: [partial]),
            reviewHistory: ReviewCadenceHistory(settings: [monthly]),
            revision: 2,
            updatedAt: partialDate.utcStartDate
        )
        let partialReference = partialDate.utcStartDate
            .addingTimeInterval(86_400)
        let partialFact = try #require(
            evaluator.dueReviews(
                ledger: partialLedger,
                referenceDate: partialReference,
                timeZone: utc
            ).first { $0.subjectID == account.id }
        )
        #expect(partialFact.reason == .partialReconciliation)
        #expect(
            FinancialReminderEngine().evaluate(
                ledger: partialLedger,
                referenceDate: partialReference,
                timeZone: utc
            ).contains {
                $0.kind == .accountReview
                    && $0.entityID == account.id
            }
        )
    }

    @Test("Settings save in one CAS revision, migrate empty, export, search and stay outside cloud prompts")
    @MainActor
    func persistenceAndPrivacy() async throws {
        let account = try Account(
            name: "Private Account",
            type: .bank,
            baseCurrency: .cny,
            purpose: .dailySpending,
            accessibility: .immediatelyAvailable
        )
        let initial = try snapshot(accounts: [account])
        let store = AppStore(
            repository: InMemoryLedgerRepository(snapshot: initial),
            clock: ReviewCadenceFixedClock(
                date: Date(timeIntervalSince1970: 1_800_000_000)
            )
        )
        await store.load()

        #expect(await store.setReviewCadence(
            .annual,
            subjectKind: .account,
            subjectID: account.id
        ))
        let saved = try #require(store.snapshot)
        #expect(saved.revision == 1)
        #expect(saved.reviewCadence(for: account) == .annual)
        #expect(saved.reviewCadenceHistory.settings.count == 1)
        #expect(
            WorkspaceSearch.results(query: "annual", in: saved)
                .accounts == [account]
        )
        let csv = try ReadableLedgerExportService().csv(snapshot: saved)
        #expect(
            String(decoding: csv, as: UTF8.self)
                .contains("reviewCadence")
        )
        let backup = try PrismBackupService(
            iterations: 100_000
        ).seal(
            snapshot: saved,
            passphrase: "cadence backup",
            exportedAt: saved.updatedAt
        )
        #expect(
            try PrismBackupService(iterations: 100_000).open(
                backup,
                passphrase: "cadence backup"
            ).snapshot.reviewCadenceHistory == saved.reviewCadenceHistory
        )

        let input = try DefaultAdvisorAnalysisInputBuilder().build(
            ledger: saved,
            generatedAt: saved.updatedAt,
            timeZone: utc
        )
        let body = String(
            decoding: try #require(
                OpenAIAdvisorRequestFactory().make(
                    input: input,
                    apiKey: "test"
                ).httpBody
            ),
            as: UTF8.self
        ).lowercased()
        for forbidden in [
            "reviewcadence",
            "private account",
            "annual",
        ] {
            #expect(!body.contains(forbidden))
        }

        let encoded = try JSONEncoder().encode(saved)
        var legacy = try #require(
            JSONSerialization.jsonObject(with: encoded)
                as? [String: Any]
        )
        legacy.removeValue(forKey: "reviewCadenceHistory")
        let legacyData = try JSONSerialization.data(
            withJSONObject: legacy
        )
        #expect(
            try JSONDecoder().decode(
                LedgerSnapshot.self,
                from: legacyData
            ).reviewCadenceHistory == .empty
        )
    }

    private func snapshot(
        accounts: [Account] = [],
        assets: [Asset] = [],
        liabilities: [Liability] = [],
        valuations: [Valuation] = [],
        reconciliationHistory: ReconciliationHistory = .empty,
        securitiesReconciliationHistory:
            SecuritiesReconciliationHistory = .empty,
        reviewHistory: ReviewCadenceHistory = .empty,
        revision: Int = 0,
        updatedAt: Date = Date(timeIntervalSince1970: 1_700_000_000)
    ) throws -> LedgerSnapshot {
        try LedgerSnapshot(
            portfolio: Portfolio(
                assets: assets,
                liabilities: liabilities,
                valuations: valuations
            ),
            exchangeRateBook: ExchangeRateBook(
                rates: [],
                snapshotDate: updatedAt
            ),
            reportingCurrency: .cny,
            reconciliationHistory: reconciliationHistory,
            securitiesReconciliationHistory:
                securitiesReconciliationHistory,
            reviewCadenceHistory: reviewHistory,
            accounts: accounts,
            revision: revision,
            updatedAt: updatedAt
        )
    }
}
