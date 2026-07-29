import Foundation
import Testing
@testable import Prism

@Suite("Liability balance reconciliation")
struct LiabilityReconciliationTests {
    private let initialInstant = Date(timeIntervalSince1970: 1_767_225_600)
    private let confirmationInstant = Date(timeIntervalSince1970: 1_767_312_000)

    @Test(
        "The liability picker keeps the Shanghai business date before 08:00"
    )
    @MainActor
    func shanghaiBusinessDate() throws {
        let timeZone = try #require(
            TimeZone(
                identifier: "Asia/Shanghai"
            )
        )
        var calendar =
            Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let instant = try #require(
            calendar.date(
                from: DateComponents(
                    year: 2026,
                    month: 6,
                    day: 30,
                    hour: 1
                )
            )
        )

        let actual = try LiabilityReconciliationView
            .financialDate(
                from: instant,
                timeZone: timeZone
            )
        let expected = try FinancialDate(
            year: 2026,
            month: 6,
            day: 30
        )
        #expect(actual == expected)
    }

    @Test("Legacy liability balance migrates once into a deterministic initial observation")
    func migratesLegacyBalanceIdempotently() throws {
        let liability = try makeLiability(balance: 8_000)
        let snapshot = try makeSnapshot(liability: liability)
        let encoder = JSONEncoder()
        var object = try #require(
            JSONSerialization.jsonObject(with: encoder.encode(snapshot))
                as? [String: Any]
        )
        object.removeValue(forKey: "liabilityBalanceHistory")
        let legacy = try JSONSerialization.data(withJSONObject: object)

        let first = try JSONDecoder().decode(LedgerSnapshot.self, from: legacy)
        let second = try JSONDecoder().decode(LedgerSnapshot.self, from: legacy)
        let observation = try #require(
            first.liabilityBalanceHistory.observations.only
        )
        let expectedDate = try FinancialDate(year: 2026, month: 1, day: 1)

        #expect(first == second)
        #expect(observation.liabilityID == liability.id)
        #expect(observation.balance == liability.balance)
        #expect(observation.sourceType == .legacyMigration)
        #expect(observation.asOf == expectedDate)
        #expect(first.liabilityBalanceHistory.reconciliationRecords.isEmpty)
    }

    @Test("Preview is side-effect free and confirmation atomically appends an immutable balance fact and record")
    @MainActor
    func confirmsAtomically() async throws {
        let liability = try makeLiability(balance: 8_000)
        let original = try makeSnapshot(liability: liability)
        let repository = InMemoryLedgerRepository(snapshot: original)
        let store = AppStore(
            repository: repository,
            clock: LiabilityFixedClock(date: confirmationInstant)
        )
        await store.load()
        let input = try LiabilityReconciliationInput(
            liabilityID: liability.id,
            asOf: FinancialDate(year: 2026, month: 1, day: 2),
            balance: Money(7_500, currency: .cny),
            sourceLabel: "个人账单"
        )

        let preview = try store.previewLiabilityReconciliation(input)
        let expectedDifference = try Money(-500, currency: .cny)

        #expect(store.snapshot == original)
        #expect(preview.previousObservation?.balance == liability.balance)
        #expect(preview.observation.balance == input.balance)
        #expect(preview.balanceDifference == expectedDifference)
        #expect(preview.sourceLedgerRevision == original.revision)

        #expect(await store.confirmLiabilityReconciliation(preview))
        let saved = try #require(store.snapshot)
        #expect(saved.revision == original.revision + 1)
        #expect(saved.portfolio.liabilities.only?.balance == input.balance)
        #expect(saved.liabilityBalanceHistory.observations.count == 2)
        let record = try #require(
            saved.liabilityBalanceHistory.reconciliationRecords.only
        )
        #expect(record.observationID == preview.observation.id)
        #expect(record.previousObservationID == preview.previousObservation?.id)
        #expect(record.balanceDifference == preview.balanceDifference)
        #expect(record.sourceLedgerRevision == original.revision)
        #expect(record.resultLedgerRevision == original.revision + 1)
        #expect(saved.analysisInputState == original.analysisInputState)
        #expect(saved.transfers == original.transfers)

        let workspace = LiabilityWorkspacePresenter().present(
            saved,
            query: "个人账单"
        )
        #expect(workspace.visibleLiabilities == saved.portfolio.liabilities)
        #expect(
            workspace.observationsByLiabilityID[liability.id]?.count == 2
        )

        let readable = ReadableLedgerExportService()
        let csv = try readable.csv(snapshot: saved)
        let records = try CSVParser().parse(
            try #require(String(data: csv, encoding: .utf8))
        )
        let headers = try #require(records.first?.fields)
        let sourceIndex = try #require(headers.firstIndex(of: "source"))
        let observationRow = try #require(records.first {
            $0.fields.first == "liabilityBalanceObservation"
                && $0.fields[sourceIndex] == "manualReconciliation"
        }?.fields)
        #expect(observationRow[
            try #require(headers.firstIndex(of: "liabilityId"))
        ] == liability.id.uuidString)
        #expect(observationRow[
            try #require(headers.firstIndex(of: "name"))
        ] == "个人账单")
        let reconciliationRow = try #require(records.first {
            $0.fields.first == "liabilityReconciliation"
        }?.fields)
        #expect(reconciliationRow[
            try #require(headers.firstIndex(of: "resultRevision"))
        ] == String(saved.revision))

        let json = try readable.json(
            snapshot: saved,
            advisorReportHistory: [],
            exportedAt: confirmationInstant
        )
        #expect(
            try readable.decodeJSON(json).snapshot.liabilityBalanceHistory
                == saved.liabilityBalanceHistory
        )
        let backup = try PrismBackupService(iterations: 100_000).seal(
            snapshot: saved,
            passphrase: "liability history",
            exportedAt: confirmationInstant
        )
        #expect(
            try PrismBackupService(iterations: 100_000).open(
                backup,
                passphrase: "liability history"
            ).snapshot.liabilityBalanceHistory == saved.liabilityBalanceHistory
        )

        let advisorInput = try DefaultAdvisorAnalysisInputBuilder().build(
            ledger: saved,
            generatedAt: confirmationInstant,
            timeZone: TimeZone(identifier: "Asia/Shanghai")!
        )
        let bodies = try [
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
        for body in bodies {
            for forbidden in [
                "liabilitybalancehistory",
                "liabilitybalanceobservation",
                "liabilityreconciliation",
                "manualreconciliation",
                "个人账单",
                preview.observation.id.uuidString.lowercased(),
                record.id.uuidString.lowercased(),
            ] {
                #expect(!body.contains(forbidden))
            }
        }
    }

    @Test("Same-date facts, future dates, currency mismatch, archived targets and stale previews fail closed")
    @MainActor
    func rejectsUnsafeReconciliation() async throws {
        let liability = try makeLiability(balance: 8_000)
        let original = try makeSnapshot(liability: liability)
        let store = AppStore(
            repository: InMemoryLedgerRepository(snapshot: original),
            clock: LiabilityFixedClock(date: confirmationInstant)
        )
        await store.load()
        let valid = try LiabilityReconciliationInput(
            liabilityID: liability.id,
            asOf: FinancialDate(year: 2026, month: 1, day: 2),
            balance: Money(7_500, currency: .cny),
            sourceLabel: nil
        )
        let preview = try store.previewLiabilityReconciliation(valid)

        #expect(await store.confirmLiabilityReconciliation(preview))
        #expect(throws: AppStoreError.liabilityObservationDateConflict(
            liabilityID: liability.id,
            asOf: valid.asOf
        )) {
            try store.previewLiabilityReconciliation(valid)
        }
        #expect(await store.confirmLiabilityReconciliation(preview) == false)
        #expect(store.lastError == .staleLiabilityReconciliationPreview)
        #expect(throws: AppStoreError.futureLiabilityObservationDate) {
            try store.previewLiabilityReconciliation(
                LiabilityReconciliationInput(
                    liabilityID: liability.id,
                    asOf: FinancialDate(year: 2026, month: 1, day: 3),
                    balance: Money(7_000, currency: .cny),
                    sourceLabel: nil
                )
            )
        }
        #expect(throws: AppStoreError.liabilityObservationCurrencyMismatch(
            expected: .cny,
            actual: .usd
        )) {
            try store.previewLiabilityReconciliation(
                LiabilityReconciliationInput(
                    liabilityID: liability.id,
                    asOf: FinancialDate(year: 2026, month: 1, day: 1),
                    balance: Money(7_000, currency: .usd),
                    sourceLabel: nil
                )
            )
        }

        let archived = try Liability(
            id: liability.id,
            name: liability.name,
            kind: liability.kind,
            balance: liability.balance,
            annualInterestRate: liability.annualInterestRate,
            monthlyPayment: liability.monthlyPayment,
            dueDate: liability.dueDate,
            isArchived: true
        )
        let archivedStore = AppStore(
            repository: InMemoryLedgerRepository(
                snapshot: try makeSnapshot(liability: archived)
            ),
            clock: LiabilityFixedClock(date: confirmationInstant)
        )
        await archivedStore.load()
        #expect(throws: AppStoreError.inactiveLiability(liability.id)) {
            try archivedStore.previewLiabilityReconciliation(valid)
        }
    }

    @Test("Editing a balance appends an observation while metadata-only edits do not")
    @MainActor
    func editorAppendsBalanceObservation() async throws {
        let liability = try makeLiability(balance: 8_000)
        let original = try makeSnapshot(liability: liability)
        let store = AppStore(
            repository: InMemoryLedgerRepository(snapshot: original),
            clock: LiabilityFixedClock(date: confirmationInstant)
        )
        await store.load()
        let changed = try Liability(
            id: liability.id,
            name: "房贷（更新）",
            kind: liability.kind,
            balance: Money(7_900, currency: .cny),
            annualInterestRate: liability.annualInterestRate,
            monthlyPayment: liability.monthlyPayment,
            dueDate: liability.dueDate
        )

        await store.updateLiability(changed)

        #expect(store.lastError == nil)
        #expect(store.snapshot?.liabilityBalanceHistory.observations.count == 2)
        #expect(store.snapshot?.liabilityBalanceHistory.observations.last?.sourceType
            == .editorUpdate)

        let metadataOnly = try Liability(
            id: changed.id,
            name: "房贷（仅改名）",
            kind: changed.kind,
            balance: changed.balance,
            annualInterestRate: changed.annualInterestRate,
            monthlyPayment: changed.monthlyPayment,
            dueDate: changed.dueDate
        )
        await store.updateLiability(metadataOnly)
        #expect(store.snapshot?.liabilityBalanceHistory.observations.count == 2)

        await store.archiveLiability(id: liability.id)
        #expect(store.snapshot?.portfolio.liabilities.only?.isArchived == true)
        #expect(store.snapshot?.liabilityBalanceHistory.observations.count == 2)
    }

    @Test("A repository failure rolls back both the observation and reconciliation record")
    @MainActor
    func saveFailureRollsBack() async throws {
        let liability = try makeLiability(balance: 8_000)
        let original = try makeSnapshot(liability: liability)
        let store = AppStore(
            repository: LiabilityFailingRepository(snapshot: original),
            clock: LiabilityFixedClock(date: confirmationInstant)
        )
        await store.load()
        let preview = try store.previewLiabilityReconciliation(
            LiabilityReconciliationInput(
                liabilityID: liability.id,
                asOf: FinancialDate(year: 2026, month: 1, day: 2),
                balance: Money(7_500, currency: .cny),
                sourceLabel: "不会保存"
            )
        )

        #expect(await store.confirmLiabilityReconciliation(preview) == false)
        #expect(store.snapshot == original)
        #expect(store.lastError == .repository(.saveFailed))
    }

    @Test("Restore preserves high-revision liability history in a fresh low-revision ledger")
    @MainActor
    func restorePreservesHistory() async throws {
        let liability = try makeLiability(balance: 8_000)
        let sourceStore = AppStore(
            repository: InMemoryLedgerRepository(
                snapshot: try makeSnapshot(liability: liability)
            ),
            clock: LiabilityFixedClock(date: confirmationInstant)
        )
        await sourceStore.load()
        let preview = try sourceStore.previewLiabilityReconciliation(
            LiabilityReconciliationInput(
                liabilityID: liability.id,
                asOf: FinancialDate(year: 2026, month: 1, day: 2),
                balance: Money(7_500, currency: .cny),
                sourceLabel: "恢复测试"
            )
        )
        #expect(await sourceStore.confirmLiabilityReconciliation(preview))
        let imported = try #require(sourceStore.snapshot)
        #expect(imported.revision == 5)

        let empty = try LedgerSnapshot(
            portfolio: Portfolio(),
            exchangeRateBook: ExchangeRateBook(
                rates: [],
                snapshotDate: initialInstant
            ),
            reportingCurrency: .cny,
            revision: 0,
            updatedAt: initialInstant
        )
        let destination = AppStore(
            repository: InMemoryLedgerRepository(snapshot: empty),
            clock: LiabilityFixedClock(date: confirmationInstant)
        )
        await destination.load()

        #expect(await destination.restoreLedger(from: imported))
        #expect(destination.snapshot?.revision == 1)
        #expect(
            destination.snapshot?.restoredHistorySourceRevisionCeiling == 5
        )
        #expect(
            destination.snapshot?.liabilityBalanceHistory
                == imported.liabilityBalanceHistory
        )
        #expect(destination.snapshot?.portfolio == imported.portfolio)
    }

    private func makeLiability(balance: Decimal) throws -> Liability {
        try Liability(
            name: "房贷",
            kind: .mortgage,
            balance: Money(balance, currency: .cny),
            annualInterestRate: 0.035,
            monthlyPayment: Money(1_000, currency: .cny)
        )
    }

    private func makeSnapshot(liability: Liability) throws -> LedgerSnapshot {
        try LedgerSnapshot(
            portfolio: Portfolio(liabilities: [liability]),
            exchangeRateBook: ExchangeRateBook(
                rates: [],
                snapshotDate: initialInstant
            ),
            reportingCurrency: .cny,
            revision: 4,
            updatedAt: initialInstant
        )
    }
}

private struct LiabilityFixedClock: AppClock {
    let date: Date
    func now() -> Date { date }
}

private actor LiabilityFailingRepository: LedgerRepository {
    let snapshot: LedgerSnapshot

    init(snapshot: LedgerSnapshot) {
        self.snapshot = snapshot
    }

    func load() async throws -> LedgerSnapshot { snapshot }

    func save(
        _ snapshot: LedgerSnapshot,
        expectedRevision: Int
    ) async throws {
        throw LedgerRepositoryError.saveFailed
    }
}

private extension Collection {
    var only: Element? { count == 1 ? first : nil }
}
