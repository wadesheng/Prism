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
    private var saveContinuation: CheckedContinuation<Void, Never>?

    init(loadBehavior: LoadBehavior, failSaves: Bool = false, suspendSaves: Bool = false) {
        self.loadBehavior = loadBehavior
        self.failSaves = failSaves
        self.suspendSaves = suspendSaves
    }

    func load() async throws -> LedgerSnapshot {
        switch loadBehavior {
        case .succeed(let snapshot): snapshot
        case .fail: throw LedgerRepositoryError.loadFailed
        }
    }

    func save(_ snapshot: LedgerSnapshot) async throws {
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

    func resumeSave() {
        suspendSaves = false
        saveContinuation?.resume()
        saveContinuation = nil
    }

    func saves() -> [LedgerSnapshot] { savedSnapshots }

    func setLoadFailureForTesting() {
        loadBehavior = .fail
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
        let asset = try Asset(name: "Brokerage", category: .stock, market: .unitedStates, currency: .usd, liquidity: .medium, quantity: 3, costBasis: cost)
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
    }

    @Test("In-memory repository rejects stale and conflicting saves")
    func inMemoryRevisionRules() async throws {
        let initial = try makeSnapshot(revision: 2)
        let repository = InMemoryLedgerRepository(snapshot: initial)
        let stale = try makeSnapshot(revision: 1)
        await #expect(throws: LedgerRepositoryError.staleRevision(current: 2, attempted: 1)) {
            try await repository.save(stale)
        }
        let conflict = try makeSnapshot(reportingCurrency: .usd, revision: 2)
        await #expect(throws: LedgerRepositoryError.conflict(revision: 2)) {
            try await repository.save(conflict)
        }
        #expect(try await repository.load() == initial)
    }

    private func makeSnapshot(
        assets: [Asset] = [],
        liabilities: [Liability] = [],
        reportingCurrency: Currency = .cny,
        revision: Int = 0
    ) throws -> LedgerSnapshot {
        try LedgerSnapshot(
            portfolio: Portfolio(assets: assets, liabilities: liabilities),
            exchangeRateBook: ExchangeRateBook(rates: [], snapshotDate: initialDate),
            reportingCurrency: reportingCurrency,
            revision: revision,
            updatedAt: initialDate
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
