import Foundation
import Testing
@testable import Prism

@Suite("ManualCashReconciliationTests")
struct ManualCashReconciliationTests {
    private let initialInstant = Date(timeIntervalSince1970: 1_767_225_600)
    private let confirmationInstant = Date(timeIntervalSince1970: 1_767_312_000)

    @Test("Preview is side-effect free and confirmation saves the cash fact and immutable record in one revision")
    @MainActor
    func confirmsExistingCashAssetAtomically() async throws {
        let account = try makeAccount()
        let asset = try makeCashAsset(accountID: account.id)
        let oldValuation = try Valuation(
            assetID: asset.id,
            value: Money(800, currency: .cny),
            asOf: initialInstant,
            source: "手动录入",
            method: .manual
        )
        let original = try makeSnapshot(
            account: account,
            asset: asset,
            valuation: oldValuation,
            revision: 7
        )
        let repository = InMemoryLedgerRepository(snapshot: original)
        let store = AppStore(
            repository: repository,
            clock: ReconciliationFixedClock(date: confirmationInstant)
        )
        await store.load()
        let input = try ManualCashReconciliationInput(
            accountID: account.id,
            asOf: FinancialDate(year: 2026, month: 1, day: 2),
            balance: Money(1_000, currency: .cny)
        )
        let oldBalance = try Money(800, currency: .cny)
        let expectedBalance = try Money(1_000, currency: .cny)
        let expectedDifference = try Money(200, currency: .cny)

        let preview = try store.previewManualCashReconciliation(input)

        #expect(store.snapshot == original)
        #expect(try store.snapshot?.accountTotal(for: account.id).value == oldBalance)
        #expect(preview.sourceLedgerRevision == 7)
        #expect(preview.snapshot.accountID == account.id)
        #expect(preview.snapshot.balance == expectedBalance)
        #expect(preview.change.previousBalance == oldBalance)
        #expect(preview.change.balanceDifference == expectedDifference)
        #expect(preview.change.previousEvidenceDate == initialInstant)
        #expect(preview.change.reconciliationDate == input.asOf)

        #expect(await store.confirmManualCashReconciliation(preview))

        let saved = try #require(store.snapshot)
        #expect(saved.revision == 8)
        #expect(saved.portfolio.assets == [asset])
        #expect(saved.portfolio.valuations.count == 2)
        #expect(saved.portfolio.latestValuation(for: asset.id)?.value == input.balance)
        #expect(try saved.accountTotal(for: account.id).value == expectedBalance)
        let record = try #require(saved.reconciliationHistory.records.only)
        #expect(record.id == preview.recordID)
        #expect(record.accountID == account.id)
        #expect(record.status == .reconciled)
        #expect(record.sourceLedgerRevision == 7)
        #expect(record.resultLedgerRevision == 8)
        #expect(record.createdAt == confirmationInstant)
        #expect(record.snapshot == preview.snapshot)
        #expect(record.confirmedChange == preview.change)
        let workspace = AccountWorkspacePresenter().present(saved, query: "")
        #expect(workspace.reconciliationRecordsByAccountID[account.id] == [record])

        let csv = try ReadableLedgerExportService().csv(snapshot: saved)
        let csvRecords = try CSVParser().parse(
            try #require(String(data: csv, encoding: .utf8))
        )
        let headers = try #require(csvRecords.first?.fields)
        let reconciliationRow = try #require(csvRecords.dropFirst().first {
            $0.fields.first == "reconciliation"
        }?.fields)
        #expect(reconciliationRow[try #require(headers.firstIndex(of: "id"))]
            == record.id.uuidString)
        #expect(reconciliationRow[try #require(headers.firstIndex(of: "accountId"))]
            == account.id.uuidString)
        #expect(reconciliationRow[try #require(headers.firstIndex(of: "amount"))]
            == "1000.00")
        #expect(reconciliationRow[try #require(headers.firstIndex(of: "asOf"))]
            == "2026-01-02")
        let search = WorkspaceSearch.results(query: "2026-01-02", in: saved)
        #expect(search.reconciliationRecords == [record])

        let readable = ReadableLedgerExportService()
        let json = try readable.json(
            snapshot: saved,
            advisorReportHistory: [],
            exportedAt: confirmationInstant
        )
        #expect(try readable.decodeJSON(json).snapshot.reconciliationHistory.records
            == [record])
        let encryptedBackup = try PrismBackupService(iterations: 100_000).seal(
            snapshot: saved,
            passphrase: "personal reconciliation backup",
            exportedAt: confirmationInstant
        )
        let restored = try PrismBackupService(iterations: 100_000).open(
            encryptedBackup,
            passphrase: "personal reconciliation backup"
        )
        #expect(restored.snapshot.reconciliationHistory.records == [record])
        #expect(!encryptedBackup.contains(Data(account.name.utf8)))
        #expect(!encryptedBackup.contains(Data("1000.00".utf8)))

        let advisorInput = try DefaultAdvisorAnalysisInputBuilder().build(
            ledger: saved,
            generatedAt: confirmationInstant,
            timeZone: TimeZone(identifier: "Asia/Shanghai")!
        )
        let cloudBodies = try [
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
        for body in cloudBodies {
            for forbidden in [
                "reconciliationhistory",
                "reconciliationsnapshot",
                "reconciliationrecord",
                "manualcash",
                record.id.uuidString.lowercased(),
                record.snapshot.id.uuidString.lowercased(),
                account.name.lowercased(),
                asset.name.lowercased(),
            ] {
                #expect(!body.contains(forbidden))
            }
        }
    }

    @Test("An account without matching cash requires a named Asset candidate and never creates it during preview")
    @MainActor
    func requiresExplicitNewCashAssetCandidate() async throws {
        let account = try makeAccount()
        let original = try LedgerSnapshot(
            portfolio: Portfolio(),
            exchangeRateBook: ExchangeRateBook(rates: [], snapshotDate: initialInstant),
            reportingCurrency: .cny,
            accounts: [account],
            revision: 2,
            updatedAt: initialInstant
        )
        let repository = InMemoryLedgerRepository(snapshot: original)
        let store = AppStore(
            repository: repository,
            clock: ReconciliationFixedClock(date: confirmationInstant)
        )
        await store.load()
        let date = try FinancialDate(year: 2026, month: 1, day: 2)
        let balance = try Money(320, currency: .usd)

        let incomplete = try ManualCashReconciliationInput(
            accountID: account.id,
            asOf: date,
            balance: balance
        )
        #expect(throws: AppStoreError.cashAssetNameRequired) {
            try store.previewManualCashReconciliation(incomplete)
        }
        #expect(store.snapshot == original)

        let complete = try ManualCashReconciliationInput(
            accountID: account.id,
            asOf: date,
            balance: balance,
            newCashAssetName: "美元备用金"
        )
        let preview = try store.previewManualCashReconciliation(complete)

        #expect(preview.change.createsAsset)
        #expect(preview.change.asset.name == "美元备用金")
        #expect(preview.change.asset.accountID == account.id)
        #expect(preview.change.asset.category == .cash)
        #expect(preview.change.asset.currency == .usd)
        #expect(store.snapshot == original)

        #expect(await store.confirmManualCashReconciliation(preview))
        #expect(store.snapshot?.portfolio.assets == [preview.change.asset])
        #expect(store.snapshot?.portfolio.valuations == [preview.change.valuation])
        #expect(store.snapshot?.reconciliationHistory.records.count == 1)
    }

    @Test("Manual entry rejects blank, signed, exponent, NaN and infinite balance text")
    func rejectsInvalidManualBalanceText() throws {
        let accountID = UUID()
        let asOf = Date(timeIntervalSince1970: 1_767_312_000)

        for invalid in ["", " ", "-1", "+1", "1e3", "NaN", "Infinity", "∞", "1,000"] {
            let draft = ManualCashReconciliationDraft(
                asOf: asOf,
                currency: .cny,
                balanceText: invalid,
                newCashAssetName: ""
            )
            #expect(throws: ManualCashReconciliationDraftError.invalidBalance) {
                try draft.build(accountID: accountID)
            }
        }

        let valid = ManualCashReconciliationDraft(
            asOf: asOf,
            currency: .cny,
            balanceText: "1000.25",
            newCashAssetName: "  现金备用金  "
        )
        let input = try valid.build(accountID: accountID)
        #expect(input.asOf == FinancialDateValue.januarySecond2026)
        #expect(input.balance == tryMoney(1000.25, currency: .cny))
        #expect(input.newCashAssetName == "现金备用金")
    }

    @Test(
        "A local early-morning date keeps its Shanghai business day"
    )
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
        let input =
            try ManualCashReconciliationDraft(
                asOf: instant,
                currency: .cny,
                balanceText: "100"
            ).build(
                accountID: UUID(),
                timeZone: timeZone
            )

        let expected = try FinancialDate(
            year: 2026,
            month: 6,
            day: 30
        )
        #expect(input.asOf == expected)
    }

    @Test("A preview is bound to its source revision and cannot be confirmed twice")
    @MainActor
    func rejectsStaleAndRepeatedConfirmation() async throws {
        let account = try makeAccount()
        let asset = try makeCashAsset(accountID: account.id)
        let valuation = try Valuation(
            assetID: asset.id,
            value: Money(50, currency: .cny),
            asOf: initialInstant,
            source: "手动录入",
            method: .manual
        )
        let original = try makeSnapshot(
            account: account,
            asset: asset,
            valuation: valuation,
            revision: 3
        )
        let store = AppStore(
            repository: InMemoryLedgerRepository(snapshot: original),
            clock: ReconciliationFixedClock(date: confirmationInstant)
        )
        await store.load()
        let input = try ManualCashReconciliationInput(
            accountID: account.id,
            asOf: FinancialDate(year: 2026, month: 1, day: 2),
            balance: Money(75, currency: .cny)
        )
        let stalePreview = try store.previewManualCashReconciliation(input)
        let unrelated = try Asset(
            name: "收藏品",
            category: .other,
            market: .notApplicable,
            currency: .cny,
            liquidity: .low
        )
        await store.addAsset(unrelated)

        #expect(await store.confirmManualCashReconciliation(stalePreview) == false)
        #expect(store.lastError == .staleReconciliationPreview(expected: 3, actual: 4))
        #expect(store.snapshot?.reconciliationHistory.records.isEmpty == true)
        #expect(store.snapshot?.portfolio.latestValuation(for: asset.id) == valuation)

        let freshPreview = try store.previewManualCashReconciliation(input)
        #expect(await store.confirmManualCashReconciliation(freshPreview))
        let confirmed = store.snapshot

        #expect(await store.confirmManualCashReconciliation(freshPreview) == false)
        #expect(store.lastError == .staleReconciliationPreview(expected: 4, actual: 5))
        #expect(store.snapshot == confirmed)
        #expect(store.snapshot?.reconciliationHistory.records.count == 1)
    }

    @Test("A failed save rolls back both the cash fact and Reconciliation Record")
    @MainActor
    func rollsBackFailedConfirmation() async throws {
        let fixture = try makeExistingCashFixture(revision: 9)
        let repository = ReconciliationControllableRepository(
            snapshot: fixture.snapshot,
            failSaves: true
        )
        let store = AppStore(
            repository: repository,
            clock: ReconciliationFixedClock(date: confirmationInstant)
        )
        await store.load()
        let preview = try store.previewManualCashReconciliation(
            ManualCashReconciliationInput(
                accountID: fixture.account.id,
                asOf: FinancialDate(year: 2026, month: 1, day: 2),
                balance: Money(125, currency: .cny)
            )
        )

        #expect(await store.confirmManualCashReconciliation(preview) == false)
        #expect(store.lastError == .repository(.saveFailed))
        #expect(store.snapshot == fixture.snapshot)
        #expect(store.snapshot?.portfolio.valuations == [fixture.valuation])
        #expect(store.snapshot?.reconciliationHistory.records.isEmpty == true)
    }

    @Test("A pending confirmation makes a second mutation busy without publishing partial state")
    @MainActor
    func rejectsConcurrentConfirmationAsBusy() async throws {
        let fixture = try makeExistingCashFixture(revision: 11)
        let repository = ReconciliationControllableRepository(
            snapshot: fixture.snapshot,
            suspendSaves: true
        )
        let store = AppStore(
            repository: repository,
            clock: ReconciliationFixedClock(date: confirmationInstant)
        )
        await store.load()
        let preview = try store.previewManualCashReconciliation(
            ManualCashReconciliationInput(
                accountID: fixture.account.id,
                asOf: FinancialDate(year: 2026, month: 1, day: 2),
                balance: Money(150, currency: .cny)
            )
        )

        let first = Task { @MainActor in
            await store.confirmManualCashReconciliation(preview)
        }
        await repository.waitUntilSaveSuspends()
        #expect(store.snapshot == fixture.snapshot)

        #expect(await store.confirmManualCashReconciliation(preview) == false)
        #expect(store.lastError == .busy)
        #expect(store.snapshot == fixture.snapshot)

        await repository.resumeSave()
        #expect(await first.value)
        #expect(store.snapshot?.revision == 12)
        #expect(store.snapshot?.reconciliationHistory.records.count == 1)
    }

    @Test("Preview rejects missing, archived, future and ambiguous Account targets")
    @MainActor
    func rejectsUnsafeTargetsAndDates() async throws {
        let active = try makeAccount()
        let firstCash = try makeCashAsset(accountID: active.id)
        let secondCash = try Asset(
            name: "零钱",
            category: .cash,
            market: .notApplicable,
            currency: .cny,
            liquidity: .high,
            accountID: active.id
        )
        let firstValue = try Valuation(
            assetID: firstCash.id,
            value: Money(10, currency: .cny),
            asOf: initialInstant,
            source: "手动录入",
            method: .manual
        )
        let secondValue = try Valuation(
            assetID: secondCash.id,
            value: Money(20, currency: .cny),
            asOf: initialInstant,
            source: "手动录入",
            method: .manual
        )
        let ambiguousSnapshot = try LedgerSnapshot(
            portfolio: Portfolio(
                assets: [firstCash, secondCash],
                valuations: [firstValue, secondValue]
            ),
            exchangeRateBook: ExchangeRateBook(rates: [], snapshotDate: initialInstant),
            reportingCurrency: .cny,
            accounts: [active],
            revision: 1,
            updatedAt: initialInstant
        )
        let store = AppStore(
            repository: InMemoryLedgerRepository(snapshot: ambiguousSnapshot),
            clock: ReconciliationFixedClock(date: confirmationInstant)
        )
        await store.load()

        let missingID = UUID()
        #expect(throws: AppStoreError.missingAccount(missingID)) {
            try store.previewManualCashReconciliation(
                ManualCashReconciliationInput(
                    accountID: missingID,
                    asOf: FinancialDate(year: 2026, month: 1, day: 2),
                    balance: Money(30, currency: .cny)
                )
            )
        }
        #expect(throws: AppStoreError.futureReconciliationDate) {
            try store.previewManualCashReconciliation(
                ManualCashReconciliationInput(
                    accountID: active.id,
                    asOf: FinancialDate(year: 2026, month: 1, day: 4),
                    balance: Money(30, currency: .cny)
                )
            )
        }
        #expect(throws: AppStoreError.ambiguousCashAssets(
            accountID: active.id,
            currency: .cny
        )) {
            try store.previewManualCashReconciliation(
                ManualCashReconciliationInput(
                    accountID: active.id,
                    asOf: FinancialDate(year: 2026, month: 1, day: 2),
                    balance: Money(30, currency: .cny)
                )
            )
        }

        let archived = try Account(
            name: "历史账户",
            type: .bank,
            baseCurrency: .cny,
            purpose: .dailySpending,
            accessibility: .immediatelyAvailable,
            isArchived: true
        )
        let archivedSnapshot = try LedgerSnapshot(
            portfolio: Portfolio(),
            exchangeRateBook: ExchangeRateBook(rates: [], snapshotDate: initialInstant),
            reportingCurrency: .cny,
            accounts: [archived],
            revision: 1,
            updatedAt: initialInstant
        )
        let archivedStore = AppStore(
            repository: InMemoryLedgerRepository(snapshot: archivedSnapshot),
            clock: ReconciliationFixedClock(date: confirmationInstant)
        )
        await archivedStore.load()
        #expect(throws: AppStoreError.inactiveAccount(archived.id)) {
            try archivedStore.previewManualCashReconciliation(
                ManualCashReconciliationInput(
                    accountID: archived.id,
                    asOf: FinancialDate(year: 2026, month: 1, day: 2),
                    balance: Money(30, currency: .cny),
                    newCashAssetName: "不会创建"
                )
            )
        }

        let securities = try Account(
            name: "证券账户",
            type: .securities,
            baseCurrency: .cny,
            purpose: .investment,
            accessibility: .restricted
        )
        let securitiesSnapshot = try LedgerSnapshot(
            portfolio: Portfolio(),
            exchangeRateBook: ExchangeRateBook(rates: [], snapshotDate: initialInstant),
            reportingCurrency: .cny,
            accounts: [securities],
            revision: 1,
            updatedAt: initialInstant
        )
        let securitiesStore = AppStore(
            repository: InMemoryLedgerRepository(snapshot: securitiesSnapshot),
            clock: ReconciliationFixedClock(date: confirmationInstant)
        )
        await securitiesStore.load()
        let securitiesCashPreview =
            try securitiesStore.previewManualCashReconciliation(
                ManualCashReconciliationInput(
                    accountID: securities.id,
                    asOf: FinancialDate(year: 2026, month: 1, day: 2),
                    balance: Money(30, currency: .cny),
                    newCashAssetName: "证券账户现金"
                )
            )
        #expect(securitiesCashPreview.change.createsAsset)
        #expect(
            securitiesCashPreview.change.asset.accountID
                == securities.id
        )
    }

    @Test("A pre-reconciliation ledger decodes with empty history and no fabricated records")
    func oldLedgerMigrationDefaultsToEmptyHistory() throws {
        let fixture = try makeExistingCashFixture(revision: 4)
        let encoder = JSONEncoder()
        let encoded = try encoder.encode(fixture.snapshot)
        var object = try #require(
            JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        )
        object.removeValue(forKey: "reconciliationHistory")
        let legacy = try JSONSerialization.data(withJSONObject: object)

        let decoded = try JSONDecoder().decode(LedgerSnapshot.self, from: legacy)

        #expect(decoded.reconciliationHistory == .empty)
        #expect(decoded.portfolio == fixture.snapshot.portfolio)
        #expect(decoded.accounts == fixture.snapshot.accounts)
        #expect(decoded.revision == fixture.snapshot.revision)
    }

    @Test("Confirmed reconciliation persists in the encrypted ledger without plaintext leakage")
    @MainActor
    func encryptedLedgerRoundTrip() async throws {
        let fixture = try makeExistingCashFixture(revision: 0)
        let store = AppStore(
            repository: InMemoryLedgerRepository(snapshot: fixture.snapshot),
            clock: ReconciliationFixedClock(date: confirmationInstant)
        )
        await store.load()
        let preview = try store.previewManualCashReconciliation(
            ManualCashReconciliationInput(
                accountID: fixture.account.id,
                asOf: FinancialDate(year: 2026, month: 1, day: 2),
                balance: Money(432_109.87, currency: .cny)
            )
        )
        #expect(await store.confirmManualCashReconciliation(preview))
        let confirmed = try #require(store.snapshot)

        let directory = FileManager.default.temporaryDirectory.appending(
            path: "PrismReconciliationEncrypted-\(UUID().uuidString)",
            directoryHint: .isDirectory
        )
        let databaseURL = directory.appending(path: "ledger.sqlite3")
        defer { try? FileManager.default.removeItem(at: directory) }
        var repository: EncryptedSQLiteLedgerRepository? =
            try await EncryptedSQLiteLedgerRepository.open(
            databaseURL: databaseURL,
            keyProvider: FixedLedgerKeyProvider(key: Data(repeating: 0x4A, count: 32)),
            initialSnapshot: confirmed
        )
        #expect(try await repository?.load() == confirmed)
        await repository?.close()
        repository = nil

        let reopened = try await EncryptedSQLiteLedgerRepository.open(
            databaseURL: databaseURL,
            keyProvider: FixedLedgerKeyProvider(key: Data(repeating: 0x4A, count: 32)),
            initialSnapshot: fixture.snapshot
        )
        #expect(try await reopened.load() == confirmed)
        await reopened.close()
        for url in [
            databaseURL,
            URL(filePath: databaseURL.path + "-wal"),
            URL(filePath: databaseURL.path + "-shm"),
        ] where FileManager.default.fileExists(atPath: url.path) {
            let bytes = try Data(contentsOf: url)
            #expect(!bytes.contains(Data(fixture.account.name.utf8)))
            #expect(!bytes.contains(Data("432109.87".utf8)))
            #expect(!bytes.contains(Data("manualCash".utf8)))
        }
    }

    @Test("Atomic restore keeps the complete Reconciliation History")
    @MainActor
    func restorePreservesReconciliationHistory() async throws {
        let fixture = try makeExistingCashFixture(revision: 0)
        let sourceStore = AppStore(
            repository: InMemoryLedgerRepository(snapshot: fixture.snapshot),
            clock: ReconciliationFixedClock(date: confirmationInstant)
        )
        await sourceStore.load()
        let preview = try sourceStore.previewManualCashReconciliation(
            ManualCashReconciliationInput(
                accountID: fixture.account.id,
                asOf: FinancialDate(year: 2026, month: 1, day: 2),
                balance: Money(222, currency: .cny)
            )
        )
        #expect(await sourceStore.confirmManualCashReconciliation(preview))
        let imported = try #require(sourceStore.snapshot)

        let destinationStore = AppStore(
            repository: InMemoryLedgerRepository(
                snapshot: try LedgerSnapshot(
                    portfolio: Portfolio(),
                    exchangeRateBook: ExchangeRateBook(
                        rates: [],
                        snapshotDate: initialInstant
                    ),
                    reportingCurrency: .cny,
                    revision: 20,
                    updatedAt: confirmationInstant
                )
            ),
            clock: ReconciliationFixedClock(date: confirmationInstant)
        )
        await destinationStore.load()

        #expect(await destinationStore.restoreLedger(from: imported))
        #expect(destinationStore.snapshot?.reconciliationHistory
            == imported.reconciliationHistory)
        #expect(destinationStore.snapshot?.portfolio == imported.portfolio)
        #expect(destinationStore.snapshot?.accounts == imported.accounts)
        #expect(destinationStore.snapshot?.revision == 21)
    }

    @Test("Candidate decoding cannot forge its derived cash difference")
    func candidateRejectsForgedDifference() throws {
        let account = try makeAccount()
        let asset = try makeCashAsset(accountID: account.id)
        let date = try FinancialDate(year: 2026, month: 1, day: 2)
        let valuation = try Valuation(
            assetID: asset.id,
            value: Money(150, currency: .cny),
            asOf: date.utcStartDate,
            source: "手工对账",
            method: .manual
        )

        #expect(throws: ReconciliationDomainError.invalidBalanceDifference) {
            try ReconciliationCandidateChange(
                asset: asset,
                valuation: valuation,
                createsAsset: false,
                previousBalance: Money(100, currency: .cny),
                previousEvidenceDate: initialInstant,
                balanceDifference: Money(51, currency: .cny),
                reconciliationDate: date
            )
        }
    }

    @Test("Ledger validation rejects a Reconciliation Record whose confirmed Valuation was replaced")
    func ledgerRejectsReconciliationValuationTampering() throws {
        let account = try makeAccount()
        let asset = try makeCashAsset(accountID: account.id)
        let date = try FinancialDate(year: 2026, month: 1, day: 2)
        let valuation = try Valuation(
            assetID: asset.id,
            value: Money(150, currency: .cny),
            asOf: date.utcStartDate,
            source: "手工对账",
            method: .manual
        )
        let evidence = try ReconciliationSnapshot(
            accountID: account.id,
            asOf: date,
            balance: valuation.value,
            sourceType: .manualCash
        )
        let change = try ReconciliationCandidateChange(
            asset: asset,
            valuation: valuation,
            createsAsset: true,
            previousBalance: nil,
            previousEvidenceDate: nil,
            balanceDifference: valuation.value,
            reconciliationDate: date
        )
        let record = try ReconciliationRecord(
            id: UUID(),
            accountID: account.id,
            status: .reconciled,
            snapshot: evidence,
            confirmedChange: change,
            sourceLedgerRevision: 0,
            resultLedgerRevision: 1,
            createdAt: confirmationInstant
        )
        let history = try ReconciliationHistory(records: [record])
        let replacedValuation = try Valuation(
            id: valuation.id,
            assetID: asset.id,
            value: Money(151, currency: .cny),
            asOf: valuation.asOf,
            source: valuation.source,
            method: valuation.method
        )
        #expect(throws: LedgerSnapshotError.mismatchedValuationForReconciliation(
            recordID: record.id,
            valuationID: valuation.id
        )) {
            try LedgerSnapshot(
                portfolio: Portfolio(
                    assets: [asset],
                    valuations: [replacedValuation]
                ),
                exchangeRateBook: ExchangeRateBook(
                    rates: [],
                    snapshotDate: confirmationInstant
                ),
                reportingCurrency: .cny,
                reconciliationHistory: history,
                accounts: [account],
                revision: 1,
                updatedAt: confirmationInstant
            )
        }
    }

    @Test("A later Asset rename preserves the immutable confirmed candidate snapshot")
    @MainActor
    func laterAssetRenamePreservesRecord() async throws {
        let fixture = try makeExistingCashFixture(revision: 0)
        let store = AppStore(
            repository: InMemoryLedgerRepository(snapshot: fixture.snapshot),
            clock: ReconciliationFixedClock(date: confirmationInstant)
        )
        await store.load()
        let preview = try store.previewManualCashReconciliation(
            ManualCashReconciliationInput(
                accountID: fixture.account.id,
                asOf: FinancialDate(year: 2026, month: 1, day: 2),
                balance: Money(150, currency: .cny)
            )
        )
        #expect(await store.confirmManualCashReconciliation(preview))
        let record = try #require(store.snapshot?.reconciliationHistory.records.first)
        let renamed = try Asset(
            id: fixture.asset.id,
            name: "更名后的现金",
            category: fixture.asset.category,
            market: fixture.asset.market,
            currency: fixture.asset.currency,
            liquidity: fixture.asset.liquidity,
            accountID: fixture.asset.accountID
        )

        await store.updateAsset(renamed)

        #expect(store.lastError == nil)
        #expect(store.snapshot?.portfolio.assets.first?.name == renamed.name)
        #expect(store.snapshot?.reconciliationHistory.records == [record])
        #expect(record.confirmedChange.asset.name == fixture.asset.name)
    }

    private func makeSnapshot(
        account: Account,
        asset: Asset,
        valuation: Valuation,
        revision: Int
    ) throws -> LedgerSnapshot {
        try LedgerSnapshot(
            portfolio: Portfolio(assets: [asset], valuations: [valuation]),
            exchangeRateBook: ExchangeRateBook(rates: [], snapshotDate: initialInstant),
            reportingCurrency: .cny,
            accounts: [account],
            revision: revision,
            updatedAt: initialInstant
        )
    }

    private func makeAccount() throws -> Account {
        try Account(
            name: "日常现金",
            type: .bank,
            baseCurrency: .cny,
            purpose: .dailySpending,
            accessibility: .immediatelyAvailable
        )
    }

    private func makeCashAsset(accountID: UUID) throws -> Asset {
        try Asset(
            name: "人民币现金",
            category: .cash,
            market: .notApplicable,
            currency: .cny,
            liquidity: .high,
            accountID: accountID
        )
    }

    private func makeExistingCashFixture(
        revision: Int
    ) throws -> (snapshot: LedgerSnapshot, account: Account, asset: Asset, valuation: Valuation) {
        let account = try makeAccount()
        let asset = try makeCashAsset(accountID: account.id)
        let valuation = try Valuation(
            assetID: asset.id,
            value: Money(100, currency: .cny),
            asOf: initialInstant,
            source: "手动录入",
            method: .manual
        )
        return (
            try makeSnapshot(
                account: account,
                asset: asset,
                valuation: valuation,
                revision: revision
            ),
            account,
            asset,
            valuation
        )
    }
}

private struct ReconciliationFixedClock: AppClock {
    let date: Date
    func now() -> Date { date }
}

private actor ReconciliationControllableRepository: LedgerRepository {
    private var snapshot: LedgerSnapshot
    private let failSaves: Bool
    private var suspendSaves: Bool
    private var saveContinuation: CheckedContinuation<Void, Never>?

    init(
        snapshot: LedgerSnapshot,
        failSaves: Bool = false,
        suspendSaves: Bool = false
    ) {
        self.snapshot = snapshot
        self.failSaves = failSaves
        self.suspendSaves = suspendSaves
    }

    func load() async throws -> LedgerSnapshot {
        snapshot
    }

    func save(_ snapshot: LedgerSnapshot, expectedRevision: Int) async throws {
        if suspendSaves {
            await withCheckedContinuation { continuation in
                saveContinuation = continuation
            }
        }
        guard !failSaves else {
            throw LedgerRepositoryError.saveFailed
        }
        guard self.snapshot.revision == expectedRevision else {
            throw LedgerRepositoryError.staleRevision(
                current: self.snapshot.revision,
                attempted: expectedRevision
            )
        }
        self.snapshot = snapshot
    }

    func waitUntilSaveSuspends() async {
        while saveContinuation == nil {
            await Task.yield()
        }
    }

    func resumeSave() {
        suspendSaves = false
        saveContinuation?.resume()
        saveContinuation = nil
    }
}

private extension Collection {
    var only: Element? {
        count == 1 ? first : nil
    }
}

private enum FinancialDateValue {
    static let januarySecond2026 = try! FinancialDate(year: 2026, month: 1, day: 2)
}

private func tryMoney(_ amount: Decimal, currency: Currency) -> Money {
    try! Money(amount, currency: currency)
}
