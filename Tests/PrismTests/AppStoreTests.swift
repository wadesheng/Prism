import Foundation
import Testing
@testable import Prism

private struct FixedClock: AppClock {
    let date: Date

    func now() -> Date { date }
}

private actor ControllableRepository: LedgerRepository {
    enum LoadBehavior: Sendable {
        case succeed(LedgerSnapshot)
        case fail
    }

    private var loadBehavior: LoadBehavior
    private var savedSnapshots: [LedgerSnapshot] = []
    private var failSaves = false
    private var suspendSaves = false
    private var suspendLoads = false
    private var saveContinuation: CheckedContinuation<Void, Never>?
    private var loadContinuation: CheckedContinuation<Void, Never>?
    private var loadCount = 0
    private var expectedRevisions: [Int] = []

    init(
        loadBehavior: LoadBehavior,
        failSaves: Bool = false,
        suspendSaves: Bool = false,
        suspendLoads: Bool = false
    ) {
        self.loadBehavior = loadBehavior
        self.failSaves = failSaves
        self.suspendSaves = suspendSaves
        self.suspendLoads = suspendLoads
    }

    func load() async throws -> LedgerSnapshot {
        loadCount += 1
        if suspendLoads {
            await withCheckedContinuation { continuation in
                loadContinuation = continuation
            }
        }
        switch loadBehavior {
        case .succeed(let snapshot): return snapshot
        case .fail: throw LedgerRepositoryError.loadFailed
        }
    }

    func save(_ snapshot: LedgerSnapshot, expectedRevision: Int) async throws {
        expectedRevisions.append(expectedRevision)
        if suspendSaves {
            await withCheckedContinuation { continuation in
                saveContinuation = continuation
            }
        }
        guard !failSaves else { throw LedgerRepositoryError.saveFailed }
        savedSnapshots.append(snapshot)
    }

    func waitUntilSaveSuspends() async {
        while saveContinuation == nil {
            await Task.yield()
        }
    }

    func waitUntilLoadSuspends() async {
        while loadContinuation == nil {
            await Task.yield()
        }
    }

    func resumeSave() {
        suspendSaves = false
        saveContinuation?.resume()
        saveContinuation = nil
    }

    func resumeLoad() {
        suspendLoads = false
        loadContinuation?.resume()
        loadContinuation = nil
    }

    func saves() -> [LedgerSnapshot] { savedSnapshots }
    func saveExpectations() -> [Int] { expectedRevisions }
    func loads() -> Int { loadCount }

    func setLoadFailureForTesting() {
        loadBehavior = .fail
    }
}

private actor StoreBackupGate {
    private var entered = false
    private var entryWaiters: [CheckedContinuation<Void, Never>] = []
    private var released = false
    private var releaseWaiters: [CheckedContinuation<Void, Never>] = []

    func enterAndWait() async {
        entered = true
        entryWaiters.forEach { $0.resume() }
        entryWaiters.removeAll()
        if !released {
            await withCheckedContinuation { releaseWaiters.append($0) }
        }
    }

    func waitUntilEntered() async {
        if entered { return }
        await withCheckedContinuation { entryWaiters.append($0) }
    }

    func release() {
        released = true
        releaseWaiters.forEach { $0.resume() }
        releaseWaiters.removeAll()
    }
}

@Suite("AppStoreTests")
struct AppStoreTests {
    private let initialDate = Date(timeIntervalSinceReferenceDate: 100)
    private let mutationDate = Date(timeIntervalSinceReferenceDate: 200)

    @Test("Snapshot validates revision and updated date through init and decoding")
    func snapshotValidation() throws {
        let portfolio = try Portfolio()
        let book = try ExchangeRateBook(rates: [], snapshotDate: initialDate)

        #expect(throws: LedgerSnapshotError.invalidRevision) {
            try LedgerSnapshot(portfolio: portfolio, exchangeRateBook: book, reportingCurrency: .cny, revision: -1, updatedAt: initialDate)
        }
        #expect(throws: LedgerSnapshotError.invalidUpdatedAt) {
            try LedgerSnapshot(portfolio: portfolio, exchangeRateBook: book, reportingCurrency: .cny, revision: 0, updatedAt: Date(timeIntervalSinceReferenceDate: .infinity))
        }

        let encoded = try JSONEncoder().encode(try makeSnapshot())
        let object = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        var negativeRevision = object
        negativeRevision["revision"] = -1
        #expect(throws: LedgerSnapshotError.invalidRevision) {
            try JSONDecoder().decode(LedgerSnapshot.self, from: JSONSerialization.data(withJSONObject: negativeRevision))
        }

        let invalidDate = Data(#"{"portfolio":{"assets":[],"liabilities":[],"valuations":[]},"exchangeRateBook":{"rates":[],"snapshotDate":100},"reportingCurrency":"CNY","revision":0,"updatedAt":200}"#.utf8)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            decoder.codingPath.last?.stringValue == "updatedAt"
                ? Date(timeIntervalSinceReferenceDate: .infinity)
                : Date(timeIntervalSinceReferenceDate: 100)
        }
        #expect(throws: LedgerSnapshotError.invalidUpdatedAt) {
            try decoder.decode(LedgerSnapshot.self, from: invalidDate)
        }
    }

    @Test("Snapshot canonicalizes updatedAt to an integer Unix millisecond")
    func snapshotCanonicalizesUpdatedAt() throws {
        let input = Date(timeIntervalSince1970: 1_700_000_000.123_789)

        let snapshot = try makeSnapshot(updatedAt: input)

        #expect(snapshot.updatedAt.timeIntervalSince1970 == 1_700_000_000.123)
        #expect(snapshot.updatedAtMillisecondsSince1970 == 1_700_000_000_123)
    }

    @Test("Snapshot accepts a current wall-clock date and keeps a stable millisecond representation")
    func snapshotCanonicalizesCurrentDate() throws {
        let snapshot = try makeSnapshot(updatedAt: Date())
        let milliseconds = snapshot.updatedAtMillisecondsSince1970

        #expect(milliseconds == Int64(snapshot.updatedAt.timeIntervalSince1970 * 1_000))
        #expect(snapshot.updatedAt == Date(timeIntervalSince1970: Double(milliseconds) / 1_000))
    }

    @Test("Load succeeds and clears an earlier load error")
    @MainActor
    func loadSuccess() async throws {
        let snapshot = try makeSnapshot(revision: 4)
        let repository = ControllableRepository(loadBehavior: .succeed(snapshot))
        let store = AppStore(repository: repository, clock: FixedClock(date: mutationDate))

        await store.load()

        #expect(store.snapshot == snapshot)
        #expect(store.loadState == .loaded)
        #expect(store.lastError == nil)
    }

    @Test("Load failure preserves the previously loaded snapshot")
    @MainActor
    func loadFailurePreservesSnapshot() async throws {
        let original = try makeSnapshot(revision: 2)
        let repository = ControllableRepository(loadBehavior: .succeed(original))
        let store = AppStore(repository: repository, clock: FixedClock(date: mutationDate))
        await store.load()
        await repository.setLoadFailureForTesting()

        await store.load()

        #expect(store.snapshot == original)
        #expect(store.loadState == .failed(.repository(.loadFailed)))
        #expect(store.lastError == .repository(.loadFailed))
    }

    @Test("Adding an asset saves and then publishes a new revision")
    @MainActor
    func addAsset() async throws {
        let original = try makeSnapshot(revision: 3)
        let repository = ControllableRepository(loadBehavior: .succeed(original))
        let store = AppStore(repository: repository, clock: FixedClock(date: mutationDate))
        await store.load()
        let asset = try makeAsset(name: "Cash")

        await store.addAsset(asset)

        #expect(store.snapshot?.portfolio.assets == [asset])
        #expect(store.snapshot?.revision == 4)
        #expect(store.snapshot?.updatedAt == mutationDate)
        #expect(await repository.saves().last == store.snapshot)
        #expect(await repository.saveExpectations() == [3])
    }

    @Test("Atomic asset and valuation add saves before one revision is published")
    @MainActor
    func addAssetWithValuationAtomically() async throws {
        let original = try makeSnapshot(revision: 3)
        let repository = ControllableRepository(loadBehavior: .succeed(original), suspendSaves: true)
        let store = AppStore(repository: repository, clock: FixedClock(date: mutationDate))
        await store.load()
        let asset = try makeAsset(name: "Cash")
        let valuation = try Valuation(assetID: asset.id, value: Money(50, currency: .cny), asOf: mutationDate, source: "手动录入", method: .manual)

        let task = Task { @MainActor in await store.addAsset(asset, initialValuation: valuation) }
        await repository.waitUntilSaveSuspends()
        #expect(store.snapshot == original)
        await repository.resumeSave()
        await task.value

        #expect(store.snapshot?.portfolio.assets == [asset])
        #expect(store.snapshot?.portfolio.valuations == [valuation])
        #expect(store.snapshot?.revision == 4)
        #expect(await repository.saves().count == 1)
    }

    @Test("Atomic asset update rejects mismatched valuation and rolls back save failure")
    @MainActor
    func updateAssetWithValuationValidationAndRollback() async throws {
        let asset = try makeAsset(name: "Cash")
        let originalValuation = try Valuation(assetID: asset.id, value: Money(20, currency: .cny), asOf: initialDate, source: "old", method: .manual)
        let original = try LedgerSnapshot(
            portfolio: Portfolio(assets: [asset], valuations: [originalValuation]),
            exchangeRateBook: ExchangeRateBook(rates: [], snapshotDate: initialDate),
            reportingCurrency: .cny, revision: 6, updatedAt: initialDate
        )
        let repository = ControllableRepository(loadBehavior: .succeed(original), failSaves: true)
        let store = AppStore(repository: repository, clock: FixedClock(date: mutationDate))
        await store.load()
        let updated = try makeAsset(id: asset.id, name: "Updated")
        let valuation = try Valuation(assetID: asset.id, value: Money(30, currency: .cny), asOf: mutationDate, source: "new", method: .manual)

        await store.updateAsset(updated, valuation: valuation)

        #expect(store.snapshot == original)
        #expect(store.lastError == .repository(.saveFailed))
        #expect(await repository.saves().isEmpty)

        let wrong = try Valuation(assetID: UUID(), value: Money(30, currency: .cny), asOf: mutationDate, source: "wrong", method: .manual)
        await store.updateAsset(updated, valuation: wrong)
        #expect(store.lastError == .valuationAssetMismatch)
    }

    @Test("Atomic asset update replaces the edited valuation at the same timestamp")
    @MainActor
    func updateAssetReplacesSameTimestampValuation() async throws {
        let asset = try makeAsset(name: "Cash")
        let old = try Valuation(assetID: asset.id, value: Money(20, currency: .cny), asOf: initialDate, source: "old", method: .manual)
        let original = try LedgerSnapshot(
            portfolio: Portfolio(assets: [asset], valuations: [old]),
            exchangeRateBook: ExchangeRateBook(rates: [], snapshotDate: initialDate),
            reportingCurrency: .cny, revision: 4, updatedAt: initialDate
        )
        let repository = ControllableRepository(loadBehavior: .succeed(original))
        let store = AppStore(repository: repository, clock: FixedClock(date: mutationDate))
        await store.load()
        let updated = try makeAsset(id: asset.id, name: "Updated")
        let replacement = try Valuation(id: old.id, assetID: asset.id, value: Money(30, currency: .cny), asOf: initialDate, source: "new", method: .manual)

        await store.updateAsset(updated, valuation: replacement)

        #expect(store.snapshot?.portfolio.valuations == [replacement])
        #expect(store.snapshot?.revision == 5)
        #expect(await repository.saves().count == 1)
    }

    @Test("Atomic asset update rejects a valuation identifier owned by another asset")
    @MainActor
    func updateAssetRejectsCrossAssetValuationIdentifier() async throws {
        let firstAsset = try makeAsset(name: "Cash")
        let secondAsset = try makeAsset(name: "Deposit")
        let firstValuation = try Valuation(assetID: firstAsset.id, value: Money(10, currency: .cny), asOf: initialDate, source: "first", method: .manual)
        let secondValuation = try Valuation(assetID: secondAsset.id, value: Money(20, currency: .cny), asOf: initialDate, source: "second", method: .manual)
        let original = try LedgerSnapshot(
            portfolio: Portfolio(
                assets: [firstAsset, secondAsset],
                valuations: [firstValuation, secondValuation]
            ),
            exchangeRateBook: ExchangeRateBook(rates: [], snapshotDate: initialDate),
            reportingCurrency: .cny, revision: 4, updatedAt: initialDate
        )
        let repository = ControllableRepository(loadBehavior: .succeed(original))
        let store = AppStore(repository: repository, clock: FixedClock(date: mutationDate))
        await store.load()
        let updated = try makeAsset(id: firstAsset.id, name: "Updated")
        let stolenIdentifier = try Valuation(
            id: secondValuation.id,
            assetID: firstAsset.id,
            value: Money(30, currency: .cny),
            asOf: mutationDate,
            source: "wrong owner",
            method: .manual
        )

        await store.updateAsset(updated, valuation: stolenIdentifier)

        #expect(store.lastError == .valuationAssetMismatch)
        #expect(store.snapshot == original)
        #expect(await repository.saves().isEmpty)
        #expect(await repository.saveExpectations().isEmpty)
    }

    @Test("Atomic asset update appends a valuation whose identifier is new")
    @MainActor
    func updateAssetAppendsNewValuationIdentifier() async throws {
        let asset = try makeAsset(name: "Cash")
        let existing = try Valuation(assetID: asset.id, value: Money(10, currency: .cny), asOf: initialDate, source: "first", method: .manual)
        let original = try LedgerSnapshot(
            portfolio: Portfolio(assets: [asset], valuations: [existing]),
            exchangeRateBook: ExchangeRateBook(rates: [], snapshotDate: initialDate),
            reportingCurrency: .cny, revision: 4, updatedAt: initialDate
        )
        let repository = ControllableRepository(loadBehavior: .succeed(original))
        let store = AppStore(repository: repository, clock: FixedClock(date: mutationDate))
        await store.load()
        let updated = try makeAsset(id: asset.id, name: "Updated")
        let appended = try Valuation(assetID: asset.id, value: Money(30, currency: .cny), asOf: mutationDate, source: "new", method: .manual)

        await store.updateAsset(updated, valuation: appended)

        #expect(store.snapshot?.portfolio.valuations == [existing, appended])
        #expect(store.lastError == nil)
        #expect(await repository.saves().count == 1)
    }

    @Test("Atomic asset update moves the edited valuation date and preserves other history")
    @MainActor
    func updateAssetMovesEditedValuationDate() async throws {
        let asset = try makeAsset(name: "Cash")
        let first = try Valuation(assetID: asset.id, value: Money(10, currency: .cny), asOf: initialDate, source: "first", method: .manual)
        let latestDate = initialDate.addingTimeInterval(60)
        let latest = try Valuation(assetID: asset.id, value: Money(20, currency: .cny), asOf: latestDate, source: "latest", method: .manual)
        let original = try LedgerSnapshot(
            portfolio: Portfolio(assets: [asset], valuations: [first, latest]),
            exchangeRateBook: ExchangeRateBook(rates: [], snapshotDate: latestDate),
            reportingCurrency: .cny, revision: 4, updatedAt: latestDate
        )
        let repository = ControllableRepository(loadBehavior: .succeed(original))
        let store = AppStore(repository: repository, clock: FixedClock(date: mutationDate))
        await store.load()
        let updated = try makeAsset(id: asset.id, name: "Updated")
        let movedDate = latestDate.addingTimeInterval(60)
        let moved = try Valuation(id: latest.id, assetID: asset.id, value: Money(30, currency: .cny), asOf: movedDate, source: "moved", method: .manual)

        await store.updateAsset(updated, valuation: moved)

        let valuations = try #require(store.snapshot?.portfolio.valuations)
        #expect(valuations == [first, moved])
        #expect(!valuations.contains(where: { $0.asOf == latestDate }))
        #expect(Set(valuations.map(\.id)).count == valuations.count)
        #expect(Set(valuations.map(\.asOf)).count == valuations.count)
        #expect(await repository.saves().count == 1)
    }

    @Test("Atomic asset update rejects moving a valuation onto another valuation date")
    @MainActor
    func updateAssetRejectsValuationDateConflict() async throws {
        let asset = try makeAsset(name: "Cash")
        let first = try Valuation(assetID: asset.id, value: Money(10, currency: .cny), asOf: initialDate, source: "first", method: .manual)
        let latestDate = initialDate.addingTimeInterval(60)
        let latest = try Valuation(assetID: asset.id, value: Money(20, currency: .cny), asOf: latestDate, source: "latest", method: .manual)
        let original = try LedgerSnapshot(
            portfolio: Portfolio(assets: [asset], valuations: [first, latest]),
            exchangeRateBook: ExchangeRateBook(rates: [], snapshotDate: latestDate),
            reportingCurrency: .cny, revision: 4, updatedAt: latestDate
        )
        let repository = ControllableRepository(loadBehavior: .succeed(original))
        let store = AppStore(repository: repository, clock: FixedClock(date: mutationDate))
        await store.load()
        let updated = try makeAsset(id: asset.id, name: "Updated")
        let conflicting = try Valuation(id: latest.id, assetID: asset.id, value: Money(30, currency: .cny), asOf: first.asOf, source: "conflict", method: .manual)

        await store.updateAsset(updated, valuation: conflicting)

        #expect(store.lastError == .valuationDateConflict(assetID: asset.id, asOf: first.asOf))
        #expect(store.lastError?.userFacingDescription == "该日期已有另一条估值记录，请选择其他日期。")
        #expect(store.snapshot == original)
        #expect(await repository.saves().isEmpty)
        #expect(await repository.saveExpectations().isEmpty)
    }

    @Test("Asset currency change with valuation history requires migration")
    @MainActor
    func assetCurrencyChangeRequiresMigration() async throws {
        let asset = try makeAsset(name: "Fund")
        let first = try Valuation(assetID: asset.id, value: Money(20, currency: .cny), asOf: initialDate, source: "first", method: .manual)
        let secondDate = initialDate.addingTimeInterval(60)
        let second = try Valuation(assetID: asset.id, value: Money(30, currency: .cny), asOf: secondDate, source: "second", method: .manual)
        let original = try LedgerSnapshot(
            portfolio: Portfolio(assets: [asset], valuations: [first, second]),
            exchangeRateBook: ExchangeRateBook(rates: [], snapshotDate: secondDate),
            reportingCurrency: .cny, revision: 8, updatedAt: secondDate
        )
        let repository = ControllableRepository(loadBehavior: .succeed(original))
        let store = AppStore(repository: repository, clock: FixedClock(date: mutationDate))
        await store.load()
        let changed = try Asset(id: asset.id, name: asset.name, category: asset.category, market: asset.market, currency: .usd, liquidity: asset.liquidity)
        let valuation = try Valuation(assetID: asset.id, value: Money(40, currency: .usd), asOf: mutationDate, source: "new", method: .manual)

        await store.updateAsset(changed, valuation: valuation)

        #expect(store.lastError == .assetCurrencyChangeRequiresMigration)
        #expect(store.snapshot == original)
        #expect(await repository.saves().isEmpty)
    }

    @Test("Duplicate asset and missing asset update are rejected without saving")
    @MainActor
    func validatesAssetIdentifiers() async throws {
        let asset = try makeAsset(name: "Cash")
        let original = try makeSnapshot(assets: [asset])
        let repository = ControllableRepository(loadBehavior: .succeed(original))
        let store = AppStore(repository: repository, clock: FixedClock(date: mutationDate))
        await store.load()

        await store.addAsset(asset)
        #expect(store.lastError == .duplicateAsset(asset.id))
        await store.updateAsset(try makeAsset(id: UUID(), name: "Missing"))
        #expect(store.lastError.map { if case .missingAsset = $0 { true } else { false } } == true)
        #expect(store.snapshot == original)
        #expect(await repository.saves().isEmpty)
    }

    @Test("Updating an asset replaces its fields and saves the next revision")
    @MainActor
    func updateAsset() async throws {
        let originalAsset = try makeAsset(name: "Original")
        let original = try makeSnapshot(assets: [originalAsset], revision: 7)
        let repository = ControllableRepository(loadBehavior: .succeed(original))
        let store = AppStore(repository: repository, clock: FixedClock(date: mutationDate))
        await store.load()
        let replacement = try Asset(
            id: originalAsset.id,
            name: "Replacement",
            category: .stock,
            market: .unitedStates,
            currency: .usd,
            liquidity: .medium,
            instrumentIdentifier:
                InstrumentIdentifier(
                    venue: .nasdaq,
                    symbol: "AAPL"
                ),
            quantity: 12,
            costBasis: Money(345, currency: .usd)
        )

        await store.updateAsset(replacement)

        #expect(store.snapshot?.portfolio.assets == [replacement])
        #expect(store.snapshot?.revision == 8)
        #expect(store.snapshot?.updatedAt == mutationDate)
        #expect(await repository.saves() == [store.snapshot])
    }

    @Test("Archiving an asset preserves every other field")
    @MainActor
    func archiveAssetPreservesFields() async throws {
        let cost = try Money(25, currency: .usd)
        let maturityDate = try FinancialDate(year: 2027, month: 3, day: 15)
        let renewalDate = try FinancialDate(year: 2026, month: 11, day: 30)
        let asset = try Asset(
            name: "Brokerage",
            category: .stock,
            market: .unitedStates,
            currency: .usd,
            liquidity: .medium,
            quantity: 3,
            costBasis: cost,
            maturityDate: maturityDate,
            renewalDate: renewalDate
        )
        let original = try makeSnapshot(assets: [asset])
        let repository = ControllableRepository(loadBehavior: .succeed(original))
        let store = AppStore(repository: repository, clock: FixedClock(date: mutationDate))
        await store.load()

        await store.archiveAsset(id: asset.id)

        let archived = try #require(store.snapshot?.portfolio.assets.first)
        #expect(archived.id == asset.id)
        #expect(archived.name == asset.name)
        #expect(archived.category == asset.category)
        #expect(archived.market == asset.market)
        #expect(archived.currency == asset.currency)
        #expect(archived.liquidity == asset.liquidity)
        #expect(archived.quantity == asset.quantity)
        #expect(archived.costBasis == asset.costBasis)
        #expect(archived.maturityDate == asset.maturityDate)
        #expect(archived.renewalDate == asset.renewalDate)
        #expect(archived.isArchived)
    }

    @Test("Repository save failure rolls an asset mutation back")
    @MainActor
    func saveFailureRollback() async throws {
        let original = try makeSnapshot()
        let repository = ControllableRepository(loadBehavior: .succeed(original), failSaves: true)
        let store = AppStore(repository: repository, clock: FixedClock(date: mutationDate))
        await store.load()

        await store.addAsset(try makeAsset(name: "Unsaved"))

        #expect(store.snapshot == original)
        #expect(store.loadState == .failed(.repository(.saveFailed)))
    }

    @Test("Liabilities can be added updated and archived")
    @MainActor
    func liabilityLifecycle() async throws {
        let original = try makeSnapshot()
        let repository = ControllableRepository(loadBehavior: .succeed(original))
        let store = AppStore(repository: repository, clock: FixedClock(date: mutationDate))
        await store.load()
        let liability = try makeLiability(name: "Card", balance: 100)
        await store.addLiability(liability)
        let updated = try makeLiability(id: liability.id, name: "Card updated", balance: 75, monthlyPayment: 10, dueDate: initialDate)
        await store.updateLiability(updated)
        await store.archiveLiability(id: liability.id)

        let archived = try #require(store.snapshot?.portfolio.liabilities.first)
        let expectedBalance = try Money(75, currency: .cny)
        let expectedPayment = try Money(10, currency: .cny)
        #expect(archived.name == "Card updated")
        #expect(archived.balance == expectedBalance)
        #expect(archived.monthlyPayment == expectedPayment)
        #expect(archived.dueDate == initialDate)
        #expect(archived.isArchived)
        #expect(store.snapshot?.revision == 3)
    }

    @Test("Duplicate liability and missing liability operations are rejected")
    @MainActor
    func validatesLiabilityIdentifiers() async throws {
        let liability = try makeLiability(name: "Loan", balance: 5)
        let original = try makeSnapshot(liabilities: [liability])
        let repository = ControllableRepository(loadBehavior: .succeed(original))
        let store = AppStore(repository: repository, clock: FixedClock(date: mutationDate))
        await store.load()

        await store.addLiability(liability)
        #expect(store.lastError == .duplicateLiability(liability.id))
        let missingID = UUID()
        await store.archiveLiability(id: missingID)
        #expect(store.lastError == .missingLiability(missingID))
        #expect(await repository.saves().isEmpty)
    }

    @Test("A mutation attempted during an async save is rejected as busy")
    @MainActor
    func mutationBusy() async throws {
        let original = try makeSnapshot()
        let repository = ControllableRepository(loadBehavior: .succeed(original), suspendSaves: true)
        let store = AppStore(repository: repository, clock: FixedClock(date: mutationDate))
        await store.load()
        let first = try makeAsset(name: "First")
        let second = try makeAsset(name: "Second")

        let firstTask = Task { @MainActor in await store.addAsset(first) }
        await repository.waitUntilSaveSuspends()

        #expect(store.snapshot == original)
        #expect(store.snapshot?.revision == 0)
        #expect(store.snapshot?.portfolio.assets.isEmpty == true)
        #expect(store.isMutating)

        await store.addAsset(second)
        #expect(store.lastError == .busy)
        #expect(store.snapshot == original)
        await repository.resumeSave()
        await firstTask.value

        #expect(store.snapshot?.portfolio.assets == [first])
        #expect(store.snapshot?.revision == 1)
        #expect(store.isMutating == false)
        #expect(store.loadState == .loaded)
        #expect(store.lastError == nil)
    }

    @Test("A mutation is busy while load is suspended and load eventually publishes")
    @MainActor
    func mutationDuringLoadIsBusy() async throws {
        let loaded = try makeSnapshot(revision: 4)
        let repository = ControllableRepository(loadBehavior: .succeed(loaded), suspendLoads: true)
        let store = AppStore(repository: repository, clock: FixedClock(date: mutationDate))
        let loadTask = Task { @MainActor in await store.load() }
        await repository.waitUntilLoadSuspends()

        #expect(store.operation == .loading)
        #expect(store.snapshot == nil)
        await store.addAsset(try makeAsset(name: "Busy"))
        #expect(store.lastError == .busy)
        #expect(store.operation == .loading)
        #expect(await repository.saves().isEmpty)

        await repository.resumeLoad()
        await loadTask.value
        #expect(store.snapshot == loaded)
        #expect(store.operation == .none)
        #expect(store.loadState == .loaded)
        #expect(store.lastError == nil)
    }

    @Test("Load is busy while save is suspended and cannot overwrite the write")
    @MainActor
    func loadDuringMutationIsBusy() async throws {
        let original = try makeSnapshot(revision: 2)
        let repository = ControllableRepository(loadBehavior: .succeed(original), suspendSaves: true)
        let store = AppStore(repository: repository, clock: FixedClock(date: mutationDate))
        await store.load()
        let asset = try makeAsset(name: "Saved")
        let mutation = Task { @MainActor in await store.addAsset(asset) }
        await repository.waitUntilSaveSuspends()

        #expect(store.operation == .mutating)
        await store.load()
        #expect(store.lastError == .busy)
        #expect(store.operation == .mutating)
        #expect(store.snapshot == original)
        #expect(await repository.loads() == 1)

        await repository.resumeSave()
        await mutation.value
        #expect(store.snapshot?.portfolio.assets == [asset])
        #expect(store.snapshot?.revision == 3)
        #expect(store.operation == .none)
        #expect(store.loadState == .loaded)
        #expect(store.lastError == nil)
    }

    @Test("A second load is busy while the first load is suspended")
    @MainActor
    func secondLoadIsBusy() async throws {
        let loaded = try makeSnapshot()
        let repository = ControllableRepository(loadBehavior: .succeed(loaded), suspendLoads: true)
        let store = AppStore(repository: repository, clock: FixedClock(date: mutationDate))
        let firstLoad = Task { @MainActor in await store.load() }
        await repository.waitUntilLoadSuspends()

        await store.load()
        #expect(store.lastError == .busy)
        #expect(store.operation == .loading)
        #expect(await repository.loads() == 1)

        await repository.resumeLoad()
        await firstLoad.value
        #expect(store.snapshot == loaded)
        #expect(store.operation == .none)
        #expect(store.lastError == nil)
    }

    @Test("Two stores use compare-and-swap so stale writer keeps its old snapshot")
    @MainActor
    func staleWriterAcrossStores() async throws {
        let initial = try makeSnapshot(revision: 5)
        let repository = InMemoryLedgerRepository(snapshot: initial)
        let firstStore = AppStore(repository: repository, clock: FixedClock(date: mutationDate))
        let secondStore = AppStore(repository: repository, clock: FixedClock(date: mutationDate))
        await firstStore.load()
        await secondStore.load()
        let firstAsset = try makeAsset(name: "First")
        let secondAsset = try makeAsset(name: "Second")

        await firstStore.addAsset(firstAsset)
        await secondStore.addAsset(secondAsset)

        #expect(firstStore.snapshot?.portfolio.assets == [firstAsset])
        #expect(secondStore.snapshot == initial)
        #expect(secondStore.lastError == .repository(.staleRevision(current: 6, attempted: 5)))
        #expect(secondStore.loadState == .failed(.repository(.staleRevision(current: 6, attempted: 5))))
        #expect(try await repository.load().portfolio.assets == [firstAsset])
    }

    @Test("Mutation at maximum revision reports overflow without saving")
    @MainActor
    func revisionOverflow() async throws {
        let maximum = try makeSnapshot(revision: .max)
        let repository = ControllableRepository(loadBehavior: .succeed(maximum))
        let store = AppStore(repository: repository, clock: FixedClock(date: mutationDate))
        await store.load()

        await store.addAsset(try makeAsset(name: "Overflow"))

        #expect(store.snapshot == maximum)
        #expect(store.lastError == .revisionOverflow)
        #expect(store.loadState == .failed(.revisionOverflow))
        #expect(await repository.saves().isEmpty)
        #expect(store.operation == .none)
    }

    @Test("A clock rollback keeps updatedAt monotonic")
    @MainActor
    func updatedAtDoesNotMoveBackward() async throws {
        let future = Date(timeIntervalSinceReferenceDate: 500)
        let original = try makeSnapshot(revision: 1, updatedAt: future)
        let repository = ControllableRepository(loadBehavior: .succeed(original))
        let store = AppStore(repository: repository, clock: FixedClock(date: mutationDate))
        await store.load()

        await store.addAsset(try makeAsset(name: "Clock rollback"))

        #expect(store.snapshot?.updatedAt == future)
        #expect(store.snapshot?.revision == 2)
    }

    @Test("Updating to the current reporting currency is a successful no-op")
    @MainActor
    func reportingCurrencyNoOp() async throws {
        let original = try makeSnapshot(reportingCurrency: .cny, revision: 3)
        let repository = ControllableRepository(loadBehavior: .succeed(original))
        let store = AppStore(repository: repository, clock: FixedClock(date: mutationDate))
        await store.load()

        let succeeded = await store.updateReportingCurrency(.cny)

        #expect(succeeded)
        #expect(store.snapshot == original)
        #expect(await repository.saves().isEmpty)
        #expect(await repository.saveExpectations().isEmpty)
    }

    @Test("Reporting currency saves with CAS even when conversion rates are missing")
    @MainActor
    func reportingCurrencyUpdate() async throws {
        let asset = try makeAsset(name: "CNY cash")
        let valuation = try Valuation(
            assetID: asset.id,
            value: Money(100, currency: .cny),
            asOf: initialDate,
            source: "manual",
            method: .manual
        )
        let original = try LedgerSnapshot(
            portfolio: Portfolio(assets: [asset], valuations: [valuation]),
            exchangeRateBook: ExchangeRateBook(rates: [], snapshotDate: initialDate),
            reportingCurrency: .cny,
            revision: 6,
            updatedAt: initialDate
        )
        let repository = ControllableRepository(loadBehavior: .succeed(original))
        let store = AppStore(repository: repository, clock: FixedClock(date: mutationDate))
        await store.load()

        let succeeded = await store.updateReportingCurrency(.usd)

        #expect(succeeded)
        #expect(store.snapshot?.reportingCurrency == .usd)
        #expect(store.snapshot?.revision == 7)
        #expect(store.snapshot?.updatedAt == mutationDate)
        #expect(await repository.saves() == [store.snapshot])
        #expect(await repository.saveExpectations() == [6])
    }

    @Test("Reporting currency save failure keeps the prior snapshot")
    @MainActor
    func reportingCurrencySaveFailure() async throws {
        let original = try makeSnapshot(reportingCurrency: .cny, revision: 4)
        let repository = ControllableRepository(
            loadBehavior: .succeed(original),
            failSaves: true
        )
        let store = AppStore(repository: repository, clock: FixedClock(date: mutationDate))
        await store.load()

        let succeeded = await store.updateReportingCurrency(.hkd)

        #expect(succeeded == false)
        #expect(store.snapshot == original)
        #expect(store.lastError == .repository(.saveFailed))
        #expect(await repository.saves().isEmpty)
        #expect(await repository.saveExpectations() == [4])
    }

    @Test("A second reporting currency update is rejected while the first save is busy")
    @MainActor
    func reportingCurrencyBusy() async throws {
        let original = try makeSnapshot(reportingCurrency: .cny, revision: 2)
        let repository = ControllableRepository(
            loadBehavior: .succeed(original),
            suspendSaves: true
        )
        let store = AppStore(repository: repository, clock: FixedClock(date: mutationDate))
        await store.load()

        let firstUpdate = Task { @MainActor in
            await store.updateReportingCurrency(.usd)
        }
        await repository.waitUntilSaveSuspends()

        let secondSucceeded = await store.updateReportingCurrency(.hkd)
        #expect(secondSucceeded == false)
        #expect(store.lastError == .busy)
        #expect(store.snapshot == original)
        #expect(await repository.saveExpectations() == [2])

        await repository.resumeSave()
        #expect(await firstUpdate.value)
        #expect(store.snapshot?.reportingCurrency == .usd)
        #expect(store.snapshot?.revision == 3)
    }

    @Test("In-memory repository rejects stale and conflicting saves")
    func inMemoryRevisionRules() async throws {
        let initial = try makeSnapshot(revision: 2)
        let repository = InMemoryLedgerRepository(snapshot: initial)
        let stale = try makeSnapshot(revision: 1)
        await #expect(throws: LedgerRepositoryError.staleRevision(current: 2, attempted: 1)) {
            try await repository.save(stale, expectedRevision: 1)
        }
        let conflict = try makeSnapshot(reportingCurrency: .usd, revision: 2)
        await #expect(throws: LedgerRepositoryError.invalidRevisionTransition(expected: 2, proposed: 2)) {
            try await repository.save(conflict, expectedRevision: 2)
        }
        #expect(try await repository.load() == initial)
    }

    @Test("In-memory repository rejects revision jumps atomically")
    func inMemoryRevisionTransition() async throws {
        let initial = try makeSnapshot(revision: 2)
        let repository = InMemoryLedgerRepository(snapshot: initial)
        let jump = try makeSnapshot(revision: 4)

        await #expect(throws: LedgerRepositoryError.invalidRevisionTransition(expected: 2, proposed: 4)) {
            try await repository.save(jump, expectedRevision: 2)
        }
        #expect(try await repository.load() == initial)
    }

    @Test("Restore rebases imported ledger data onto one local CAS revision")
    @MainActor
    func restoreRebasesImportedLedger() async throws {
        let current = try makeSnapshot(revision: 4, updatedAt: initialDate)
        let importedAsset = try makeAsset(name: "Imported asset")
        let importedLiability = try makeLiability(name: "Imported debt", balance: 500)
        let imported = try makeSnapshot(
            assets: [importedAsset],
            liabilities: [importedLiability],
            reportingCurrency: .usd,
            revision: 99,
            updatedAt: Date(timeIntervalSinceReferenceDate: 1_000)
        )
        let repository = ControllableRepository(loadBehavior: .succeed(current))
        let store = AppStore(repository: repository, clock: FixedClock(date: mutationDate))
        await store.load()

        let succeeded = await store.restoreLedger(from: imported)

        #expect(succeeded)
        #expect(store.snapshot?.portfolio == imported.portfolio)
        #expect(store.snapshot?.exchangeRateBook == imported.exchangeRateBook)
        #expect(store.snapshot?.reportingCurrency == imported.reportingCurrency)
        #expect(store.snapshot?.analysisInputState == imported.analysisInputState)
        #expect(store.snapshot?.revision == 5)
        #expect(store.snapshot?.updatedAt == mutationDate)
        #expect(await repository.saveExpectations() == [4])
        #expect(await repository.saves() == [store.snapshot])
    }

    @Test("Restore failure and revision overflow preserve the current ledger")
    @MainActor
    func restoreFailsAtomically() async throws {
        let current = try makeSnapshot(revision: 4)
        let imported = try makeSnapshot(
            assets: [makeAsset(name: "Imported")],
            revision: 99
        )
        let failingRepository = ControllableRepository(
            loadBehavior: .succeed(current),
            failSaves: true
        )
        let failingStore = AppStore(
            repository: failingRepository,
            clock: FixedClock(date: mutationDate)
        )
        await failingStore.load()

        #expect(await failingStore.restoreLedger(from: imported) == false)
        #expect(failingStore.snapshot == current)
        #expect(failingStore.lastError == .repository(.saveFailed))

        let maximum = try makeSnapshot(revision: .max)
        let maximumRepository = ControllableRepository(loadBehavior: .succeed(maximum))
        let maximumStore = AppStore(
            repository: maximumRepository,
            clock: FixedClock(date: mutationDate)
        )
        await maximumStore.load()
        #expect(await maximumStore.restoreLedger(from: imported) == false)
        #expect(maximumStore.snapshot == maximum)
        #expect(maximumStore.lastError == .revisionOverflow)
        #expect(await maximumRepository.saves().isEmpty)
    }

    @Test("A stale repository revision tells the user how to recover")
    func staleRevisionRecoveryMessage() {
        let message =
            AppStoreError.repository(
                .staleRevision(
                    current: 8,
                    attempted: 7
                )
            ).userFacingDescription

        #expect(
            message.contains("未保存")
        )
        #expect(
            message.contains("重新载入")
        )
        #expect(
            message.contains("重试")
        )
    }

    @Test("Concurrent restore is rejected while the first atomic save is pending")
    @MainActor
    func concurrentRestoreIsBusy() async throws {
        let current = try makeSnapshot(revision: 2)
        let firstImported = try makeSnapshot(
            assets: [makeAsset(name: "First import")],
            revision: 40
        )
        let secondImported = try makeSnapshot(
            assets: [makeAsset(name: "Second import")],
            revision: 50
        )
        let repository = ControllableRepository(
            loadBehavior: .succeed(current),
            suspendSaves: true
        )
        let store = AppStore(repository: repository, clock: FixedClock(date: mutationDate))
        await store.load()

        let first = Task { @MainActor in
            await store.restoreLedger(from: firstImported)
        }
        await repository.waitUntilSaveSuspends()

        #expect(await store.restoreLedger(from: secondImported) == false)
        #expect(store.lastError == .busy)
        #expect(store.snapshot == current)

        await repository.resumeSave()
        #expect(await first.value)
        #expect(store.snapshot?.portfolio == firstImported.portfolio)
        #expect(store.snapshot?.revision == 3)
    }

    @Test("Backup snapshot lease blocks ledger mutations until history capture finishes")
    @MainActor
    func backupSnapshotLeaseBlocksMutations() async throws {
        let current = try makeSnapshot(revision: 2)
        let imported = try makeSnapshot(
            assets: [makeAsset(name: "Must stay outside backup")],
            revision: 20
        )
        let repository = ControllableRepository(loadBehavior: .succeed(current))
        let store = AppStore(repository: repository, clock: FixedClock(date: mutationDate))
        await store.load()
        let gate = StoreBackupGate()

        let capture = Task { @MainActor in
            try await store.withBackupSnapshot { snapshot in
                await gate.enterAndWait()
                return snapshot
            }
        }
        await gate.waitUntilEntered()

        #expect(await store.restoreLedger(from: imported) == false)
        #expect(store.lastError == .busy)
        #expect(store.snapshot == current)

        await gate.release()
        #expect(try await capture.value == current)
    }

    @Test("Completing onboarding saves currency, clears progress, and does not invent a risk profile")
    @MainActor
    func onboardingConfigurationIsAtomic() async throws {
        let base = try makeSnapshot(revision: 4)
        let original = try LedgerSnapshot(
            portfolio: base.portfolio,
            exchangeRateBook:
                base.exchangeRateBook,
            reportingCurrency:
                base.reportingCurrency,
            onboardingProgress:
                OnboardingProgress(step: 3),
            revision: base.revision,
            updatedAt: base.updatedAt
        )
        let repository = ControllableRepository(loadBehavior: .succeed(original))
        let store = AppStore(repository: repository, clock: FixedClock(date: mutationDate))
        await store.load()

        #expect(
            await store.completeOnboarding(
                reportingCurrency: .usd
            )
        )
        #expect(store.snapshot?.reportingCurrency == .usd)
        #expect(
            store.snapshot?.onboardingProgress
                == nil
        )
        #expect(
            store.snapshot?.analysisInputState
                .riskProfileVersion == nil
        )
        #expect(store.snapshot?.revision == 5)
        #expect(await repository.saves().count == 1)
        #expect(await repository.saveExpectations() == [4])
    }

    private func makeSnapshot(
        assets: [Asset] = [],
        liabilities: [Liability] = [],
        reportingCurrency: Currency = .cny,
        revision: Int = 0,
        updatedAt: Date? = nil
    ) throws -> LedgerSnapshot {
        try LedgerSnapshot(
            portfolio: Portfolio(assets: assets, liabilities: liabilities),
            exchangeRateBook: ExchangeRateBook(rates: [], snapshotDate: initialDate),
            reportingCurrency: reportingCurrency,
            revision: revision,
            updatedAt: updatedAt ?? initialDate
        )
    }

    private func makeAsset(id: UUID = UUID(), name: String) throws -> Asset {
        try Asset(id: id, name: name, category: .cash, market: .notApplicable, currency: .cny, liquidity: .high)
    }

    private func makeLiability(
        id: UUID = UUID(),
        name: String,
        balance: Decimal,
        monthlyPayment: Decimal? = nil,
        dueDate: Date? = nil
    ) throws -> Liability {
        try Liability(
            id: id,
            name: name,
            kind: .creditCard,
            balance: Money(balance, currency: .cny),
            annualInterestRate: 0,
            monthlyPayment: try monthlyPayment.map { try Money($0, currency: .cny) },
            dueDate: dueDate
        )
    }
}
