import Foundation
import Testing
@testable import Prism

private struct ImportFixedClock: AppClock {
    let date: Date
    func now() -> Date { date }
}

private actor ImportRecordingRepository: LedgerRepository {
    private var snapshot: LedgerSnapshot
    private var saved: [LedgerSnapshot] = []

    init(snapshot: LedgerSnapshot) {
        self.snapshot = snapshot
    }

    func load() async throws -> LedgerSnapshot { snapshot }

    func save(_ snapshot: LedgerSnapshot, expectedRevision: Int) async throws {
        guard self.snapshot.revision == expectedRevision else {
            throw LedgerRepositoryError.staleRevision(
                current: self.snapshot.revision,
                attempted: expectedRevision
            )
        }
        self.snapshot = snapshot
        saved.append(snapshot)
    }

    func saves() -> [LedgerSnapshot] { saved }
}

private actor ImportFailOnceRepository:
    LedgerRepository
{
    private var snapshot: LedgerSnapshot
    private var remainingFailures = 1
    private var saveAttempts = 0
    private var saved: [LedgerSnapshot] = []

    init(snapshot: LedgerSnapshot) {
        self.snapshot = snapshot
    }

    func load() async throws -> LedgerSnapshot {
        snapshot
    }

    func save(
        _ proposed: LedgerSnapshot,
        expectedRevision: Int
    ) async throws {
        saveAttempts += 1
        guard snapshot.revision
                == expectedRevision else {
            throw LedgerRepositoryError
                .staleRevision(
                    current: snapshot.revision,
                    attempted:
                        expectedRevision
                )
        }
        guard remainingFailures == 0 else {
            remainingFailures -= 1
            throw LedgerRepositoryError
                .saveFailed
        }
        snapshot = proposed
        saved.append(proposed)
    }

    func state() -> LedgerSnapshot {
        snapshot
    }

    func attempts() -> Int {
        saveAttempts
    }

    func saves() -> [LedgerSnapshot] {
        saved
    }
}

private actor ImportBlockingRepository:
    LedgerRepository
{
    private var snapshot: LedgerSnapshot
    private var saveContinuation:
        CheckedContinuation<Void, Never>?
    private var saveStarted = false
    private var saveAttempts = 0

    init(snapshot: LedgerSnapshot) {
        self.snapshot = snapshot
    }

    func load() async throws
        -> LedgerSnapshot
    {
        snapshot
    }

    func save(
        _ proposed: LedgerSnapshot,
        expectedRevision: Int
    ) async throws {
        saveAttempts += 1
        saveStarted = true
        await withCheckedContinuation {
            saveContinuation = $0
        }
        guard snapshot.revision
                == expectedRevision else {
            throw LedgerRepositoryError
                .staleRevision(
                    current:
                        snapshot.revision,
                    attempted:
                        expectedRevision
                )
        }
        snapshot = proposed
    }

    func waitUntilSaveIsBlocked() async {
        while !saveStarted
                || saveContinuation == nil {
            await Task.yield()
        }
    }

    func resumeSave() {
        saveContinuation?.resume()
        saveContinuation = nil
    }

    func state() -> LedgerSnapshot {
        snapshot
    }

    func attempts() -> Int {
        saveAttempts
    }
}

@Suite("Atomic asset imports")
struct AssetImportStoreTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_100)

    @Test("Generic snapshot import cannot create an unverified stock")
    @MainActor
    func rejectsUnverifiedStockImport() async throws {
        let repository = ImportRecordingRepository(
            snapshot: try snapshot()
        )
        let store = AppStore(
            repository: repository,
            clock: ImportFixedClock(date: now)
        )
        await store.load()
        let service = AssetImportService()
        let source = ImportSource(
            id: "manual",
            displayName: "Manual"
        )
        let csv = """
        name,category,market,currency,liquidity,currentValue,valuationDate,quantity
        Apple,stock,unitedStates,USD,high,100,2026-07-09T00:00:00Z,1
        """
        let proposal = try service.proposal(
            preview: service.preview(
                csv: csv,
                source: source
            ),
            source: source,
            fileName: "stock.csv",
            fileFingerprint:
                String(repeating: "e", count: 64),
            createdAt: now
        )

        #expect(
            !(await store.applyAssetImport(
                proposal
            ))
        )
        #expect(
            store.lastError
                == .invalidImportProposal
        )
        #expect(
            await repository.saves()
                .isEmpty
        )
    }

    @Test("Apply and undo each use one revision and preserve unrelated data")
    @MainActor
    func atomicApplyAndUndo() async throws {
        let existing = try Asset(
            name: "Existing",
            category: .cash,
            market: .notApplicable,
            currency: .cny,
            liquidity: .high
        )
        let original = try snapshot(assets: [existing], revision: 7)
        let repository = ImportRecordingRepository(snapshot: original)
        let store = AppStore(repository: repository, clock: ImportFixedClock(date: now))
        await store.load()
        let proposal = try makeProposal()

        #expect(await store.applyAssetImport(proposal))
        #expect(store.snapshot?.revision == 8)
        #expect(store.snapshot?.portfolio.assets.count == 2)
        #expect(store.snapshot?.portfolio.valuations.count == 1)
        #expect(store.snapshot?.importHistory.batches == [proposal.batch])
        #expect(await repository.saves().count == 1)

        #expect(await store.revertAssetImport(batchID: proposal.batch.id))
        #expect(store.snapshot?.revision == 9)
        #expect(store.snapshot?.portfolio.assets == [existing])
        #expect(store.snapshot?.portfolio.valuations.isEmpty == true)
        #expect(store.snapshot?.importHistory.batches.first?.isReverted == true)
        #expect(await repository.saves().count == 2)
    }

    @Test("Onboarding import advances its durable step in the same save")
    @MainActor
    func onboardingImportIsAtomic()
        async throws
    {
        let original = try snapshot()
        let repository =
            ImportRecordingRepository(
                snapshot: original
            )
        let store = AppStore(
            repository: repository,
            clock: ImportFixedClock(
                date: now
            )
        )
        await store.load()
        let proposal = try makeProposal()
        let progress = OnboardingProgress(
            step: 3,
            path: .importSnapshot
        )

        #expect(
            await store.applyAssetImport(
                proposal,
                advancingOnboardingTo:
                    progress
            )
        )
        #expect(
            store.snapshot?.importHistory
                .batches == [proposal.batch]
        )
        #expect(
            store.snapshot?
                .onboardingProgress
                == progress
        )
        #expect(
            await repository.saves()
                .count == 1
        )

        let reopened = AppStore(
            repository: repository,
            clock: ImportFixedClock(
                date: now
            )
        )
        await reopened.load()
        #expect(
            reopened.snapshot?
                .onboardingProgress
                == progress
        )
        #expect(
            reopened.snapshot?
                .importHistory.batches
                == [proposal.batch]
        )
    }

    @Test(
        "Failed onboarding import changes no durable domain and the same proposal can be retried"
    )
    @MainActor
    func failedOnboardingImportIsRetryable()
        async throws
    {
        let importStep =
            OnboardingProgress(
                step: 2,
                path: .importSnapshot
            )
        let original = try LedgerSnapshot(
            portfolio: Portfolio(),
            exchangeRateBook:
                ExchangeRateBook(
                    rates: [],
                    snapshotDate: now
                ),
            reportingCurrency: .cny,
            onboardingProgress:
                importStep,
            revision: 4,
            updatedAt: now
        )
        let repository =
            ImportFailOnceRepository(
                snapshot: original
            )
        let store = AppStore(
            repository: repository,
            clock: ImportFixedClock(
                date: now
            )
        )
        await store.load()
        let proposal = try makeProposal()
        var completedProgress = importStep
        completedProgress.step = 3

        #expect(
            await store.applyAssetImport(
                proposal,
                advancingOnboardingTo:
                    completedProgress
            ) == false
        )
        #expect(
            store.lastError
                == .repository(.saveFailed)
        )
        #expect(
            store.snapshot?.portfolio
                == original.portfolio
        )
        #expect(
            store.snapshot?.importHistory
                == original.importHistory
        )
        #expect(
            store.snapshot?
                .onboardingProgress
                == importStep
        )
        #expect(
            await repository.state()
                == original
        )

        #expect(
            await store.applyAssetImport(
                proposal,
                advancingOnboardingTo:
                    completedProgress
            )
        )
        #expect(
            store.snapshot?.portfolio.assets
                == proposal.batch
                    .acceptedRows.map(\.asset)
        )
        #expect(
            store.snapshot?.importHistory
                .batches == [proposal.batch]
        )
        #expect(
            store.snapshot?
                .onboardingProgress
                == completedProgress
        )
        #expect(
            await repository.attempts() == 2
        )
        #expect(
            await repository.saves().count
                == 1
        )
    }

    @Test(
        "A truly blocked import cannot be dismissed and exposes no partial ledger state"
    )
    @MainActor
    func blockedImportIsPresentedAsNonDismissible()
        async throws
    {
        let importStep =
            OnboardingProgress(
                step: 2,
                path: .importSnapshot
            )
        let original = try LedgerSnapshot(
            portfolio: Portfolio(),
            exchangeRateBook:
                ExchangeRateBook(
                    rates: [],
                    snapshotDate: now
                ),
            reportingCurrency: .cny,
            onboardingProgress:
                importStep,
            revision: 5,
            updatedAt: now
        )
        let repository =
            ImportBlockingRepository(
                snapshot: original
            )
        let store = AppStore(
            repository: repository,
            clock: ImportFixedClock(
                date: now
            )
        )
        await store.load()
        let proposal = try makeProposal()
        var completedProgress = importStep
        completedProgress.step = 3
        let saveTask = Task { @MainActor in
            await store.applyAssetImport(
                proposal,
                advancingOnboardingTo:
                    completedProgress
            )
        }
        await repository
            .waitUntilSaveIsBlocked()

        #expect(
            AssetImportView
                .dismissalDecision(
                    isWorking: true
                ) == .denyWhileWorking
        )
        #expect(store.snapshot == original)
        #expect(
            await repository.state()
                == original
        )

        await repository.resumeSave()
        #expect(await saveTask.value)
        #expect(
            AssetImportView
                .dismissalDecision(
                    isWorking: false
                ) == .allow
        )
        #expect(
            store.snapshot?
                .portfolio.assets
                == proposal.batch
                    .acceptedRows.map(\.asset)
        )
        #expect(
            store.snapshot?
                .onboardingProgress
                == completedProgress
        )
        #expect(
            await repository.attempts() == 1
        )
    }

    @Test(
        "Importer source binds cancel and interactive dismissal to the same working-state guard"
    )
    func importerDismissalSourceShape()
        throws
    {
        let root = URL(
            fileURLWithPath: #filePath
        )
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        let source = try String(
            contentsOf:
                root.appending(
                    path:
                        "Sources/Prism/Features/Import/AssetImportView.swift"
                ),
            encoding: .utf8
        )

        #expect(
            source.contains(
                ".interactiveDismissDisabled(\n            isDismissalDisabled\n        )"
            )
        )
        #expect(
            source.contains(
                "guard !isDismissalDisabled else"
            )
        )
        #expect(
            source.contains(
                ".disabled(isDismissalDisabled)"
            )
        )
    }

    @Test("Account ownership applies and safely reverts without creating containers")
    @MainActor
    func accountOwnershipApplyAndUndo() async throws {
        let account = try Account(
            name: "现金账户",
            type: .cash,
            baseCurrency: .cny,
            purpose: .dailySpending,
            accessibility: .immediatelyAvailable
        )
        let original = try snapshot(accounts: [account])
        let repository = ImportRecordingRepository(snapshot: original)
        let store = AppStore(repository: repository, clock: ImportFixedClock(date: now))
        await store.load()
        let csv = """
        name,category,market,currency,liquidity,currentValue,valuationDate,accountName
        Wallet,cash,notApplicable,CNY,high,18,2026-07-09T00:00:00Z,现金账户
        """
        let service = AssetImportService()
        let source = ImportSource(id: "manual", displayName: "Manual")
        let preview = service.preview(csv: csv, source: source, accounts: [account])
        let proposal = try service.proposal(
            preview: preview,
            source: source,
            fileName: "accounts.csv",
            fileFingerprint: String(repeating: "9", count: 64),
            createdAt: now
        )

        #expect(await store.applyAssetImport(proposal))
        #expect(store.snapshot?.portfolio.assets.first?.accountID == account.id)
        #expect(store.snapshot?.accounts == [account])
        #expect(store.snapshot?.institutions.isEmpty == true)
        #expect(await repository.saves().count == 1)

        #expect(await store.revertAssetImport(batchID: proposal.batch.id))
        #expect(store.snapshot?.portfolio.assets.isEmpty == true)
        #expect(store.snapshot?.accounts == [account])
        #expect(store.snapshot?.referencedAccountIDs == [account.id])
        #expect(await repository.saves().count == 2)
    }

    @Test("An Account archived after preview rejects the whole import atomically")
    @MainActor
    func archivedAccountRejectsPreviewedImport() async throws {
        let account = try Account(
            name: "待归档账户",
            type: .cash,
            baseCurrency: .cny,
            purpose: .other,
            accessibility: .immediatelyAvailable
        )
        let repository = ImportRecordingRepository(
            snapshot: try snapshot(accounts: [account])
        )
        let store = AppStore(repository: repository, clock: ImportFixedClock(date: now))
        await store.load()
        let service = AssetImportService()
        let source = ImportSource(id: "manual", displayName: "Manual")
        let csv = """
        name,category,market,currency,liquidity,currentValue,valuationDate,accountName
        Cash,cash,notApplicable,CNY,high,18,2026-07-09T00:00:00Z,待归档账户
        """
        let proposal = try service.proposal(
            preview: service.preview(csv: csv, source: source, accounts: [account]),
            source: source,
            fileName: "stale-account.csv",
            fileFingerprint: String(repeating: "8", count: 64),
            createdAt: now
        )
        #expect(await store.archiveAccount(id: account.id))
        let archivedSnapshot = store.snapshot

        let imported = await store.applyAssetImport(proposal)

        #expect(!imported)
        #expect(store.lastError == .inactiveAccount(account.id))
        #expect(store.snapshot == archivedSnapshot)
        #expect(await repository.saves().count == 1)
    }

    @Test("Duplicate active file is rejected before save")
    @MainActor
    func duplicateFileFailsBeforeSave() async throws {
        let proposal = try makeProposal()
        let imported = try LedgerSnapshot(
            portfolio: Portfolio(
                assets: proposal.batch.acceptedRows.map(\.asset),
                valuations: proposal.batch.acceptedRows.map(\.valuation)
            ),
            exchangeRateBook: ExchangeRateBook(rates: [], snapshotDate: now),
            reportingCurrency: .cny,
            importHistory: ImportHistory(batches: [proposal.batch]),
            revision: 3,
            updatedAt: now
        )
        let repository = ImportRecordingRepository(snapshot: imported)
        let store = AppStore(repository: repository, clock: ImportFixedClock(date: now))
        await store.load()

        #expect(await store.applyAssetImport(proposal) == false)
        #expect(store.lastError == .duplicateImportFile(proposal.batch.fileFingerprint))
        #expect(await repository.saves().isEmpty)
    }

    @Test("Undo blocks when an imported object changed")
    @MainActor
    func changedAssetBlocksUndo() async throws {
        let original = try snapshot()
        let repository = ImportRecordingRepository(snapshot: original)
        let store = AppStore(repository: repository, clock: ImportFixedClock(date: now))
        await store.load()
        let proposal = try makeProposal()
        #expect(await store.applyAssetImport(proposal))
        let imported = try #require(proposal.batch.acceptedRows.first?.asset)
        let changed = try Asset(
            id: imported.id,
            name: "Renamed after import",
            category: imported.category,
            market: imported.market,
            currency: imported.currency,
            liquidity: imported.liquidity,
            quantity: imported.quantity,
            costBasis: imported.costBasis
        )
        await store.updateAsset(changed)

        #expect(await store.revertAssetImport(batchID: proposal.batch.id) == false)
        #expect(store.lastError == .importBatchChanged(proposal.batch.id))
        #expect(store.snapshot?.portfolio.assets == [changed])
        #expect(await repository.saves().count == 2)
    }

    @Test("Undo blocks after a later valuation is attached")
    @MainActor
    func dependentValuationBlocksUndo() async throws {
        let repository = ImportRecordingRepository(snapshot: try snapshot())
        let store = AppStore(repository: repository, clock: ImportFixedClock(date: now))
        await store.load()
        let proposal = try makeProposal()
        #expect(await store.applyAssetImport(proposal))
        let imported = try #require(proposal.batch.acceptedRows.first)
        let later = try Valuation(
            assetID: imported.asset.id,
            value: Money(20, currency: .cny),
            asOf: now.addingTimeInterval(60),
            source: "Manual",
            method: .manual
        )
        await store.updateAsset(imported.asset, valuation: later)

        #expect(await store.revertAssetImport(batchID: proposal.batch.id) == false)
        #expect(store.lastError == .importBatchHasDependencies(proposal.batch.id))
        #expect(await repository.saves().count == 2)
    }

    @Test("Ledger restore carries import audit history with its portfolio")
    @MainActor
    func restoreIncludesImportHistory() async throws {
        let proposal = try makeProposal()
        let imported = try LedgerSnapshot(
            portfolio: Portfolio(
                assets: proposal.batch.acceptedRows.map(\.asset),
                valuations: proposal.batch.acceptedRows.map(\.valuation)
            ),
            exchangeRateBook: ExchangeRateBook(rates: [], snapshotDate: now),
            reportingCurrency: .cny,
            importHistory: ImportHistory(batches: [proposal.batch]),
            revision: 99,
            updatedAt: now
        )
        let repository = ImportRecordingRepository(snapshot: try snapshot(revision: 4))
        let store = AppStore(repository: repository, clock: ImportFixedClock(date: now))
        await store.load()

        #expect(await store.restoreLedger(from: imported))
        #expect(store.snapshot?.importHistory == imported.importHistory)
        #expect(store.snapshot?.revision == 5)
        #expect(await repository.saves().count == 1)
    }

    private func makeProposal() throws -> AssetImportProposal {
        let csv = "name,category,market,currency,liquidity,currentValue,valuationDate\nCash,cash,notApplicable,CNY,high,18,2026-07-09T00:00:00Z"
        let service = AssetImportService()
        let source = ImportSource(id: "manual", displayName: "Manual")
        return try service.proposal(
            preview: service.preview(csv: csv, source: source),
            source: source,
            fileName: "positions.csv",
            fileFingerprint: String(repeating: "d", count: 64),
            createdAt: now
        )
    }

    private func snapshot(
        assets: [Asset] = [],
        accounts: [Account] = [],
        revision: Int = 0
    ) throws -> LedgerSnapshot {
        try LedgerSnapshot(
            portfolio: Portfolio(assets: assets),
            exchangeRateBook: ExchangeRateBook(rates: [], snapshotDate: now),
            reportingCurrency: .cny,
            accounts: accounts,
            revision: revision,
            updatedAt: now
        )
    }
}
