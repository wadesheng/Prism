import Foundation
import Testing
@testable import Prism

private actor LifecycleRepository: LedgerRepository {
    private var current: LedgerSnapshot
    private let failSaves: Bool
    private var suspendSaves: Bool
    private var continuation: CheckedContinuation<Void, Never>?
    private(set) var saved: [LedgerSnapshot] = []

    init(
        _ snapshot: LedgerSnapshot,
        failSaves: Bool = false,
        suspendSaves: Bool = false
    ) {
        current = snapshot
        self.failSaves = failSaves
        self.suspendSaves = suspendSaves
    }

    func load() async throws -> LedgerSnapshot { current }

    func save(_ snapshot: LedgerSnapshot, expectedRevision: Int) async throws {
        if suspendSaves {
            await withCheckedContinuation { continuation = $0 }
        }
        guard !failSaves else { throw LedgerRepositoryError.saveFailed }
        guard current.revision == expectedRevision else {
            throw LedgerRepositoryError.staleRevision(
                current: current.revision,
                attempted: expectedRevision
            )
        }
        current = snapshot
        saved.append(snapshot)
    }

    func waitUntilSaveSuspends() async {
        while continuation == nil { await Task.yield() }
    }

    func resumeSave() {
        suspendSaves = false
        continuation?.resume()
        continuation = nil
    }
}

@Suite("Account and Institution lifecycle")
struct AccountLifecycleStoreTests {
    private let referenceDate = Date(timeIntervalSinceReferenceDate: 100)

    @Test("Existing snapshots infer lifecycle history on first decode")
    func existingSnapshotsInferReferenceHistory() throws {
        let institution = try Institution(name: "既有机构")
        let account = try makeAccount(
            name: "既有账户",
            institutionID: institution.id
        )
        let asset = try makeAsset(name: "既有资产", accountID: account.id)
        let snapshot = try makeSnapshot(
            assets: [asset],
            institutions: [institution],
            accounts: [account]
        )
        var object = try #require(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(snapshot))
                as? [String: Any]
        )
        object.removeValue(forKey: "referencedInstitutionIDs")
        object.removeValue(forKey: "referencedAccountIDs")

        let decoded = try JSONDecoder().decode(
            LedgerSnapshot.self,
            from: JSONSerialization.data(withJSONObject: object)
        )

        #expect(decoded.referencedInstitutionIDs == [institution.id])
        #expect(decoded.referencedAccountIDs == [account.id])
    }

    @Test("Unused empty Account and Institution can be permanently deleted")
    @MainActor
    func deletesUnusedEntities() async throws {
        let institution = try Institution(name: "误建机构")
        let account = try makeAccount(name: "误建账户")
        let original = try makeSnapshot(
            institutions: [institution],
            accounts: [account]
        )
        let repository = LifecycleRepository(original)
        let store = AppStore(repository: repository)
        await store.load()

        #expect(await store.deleteAccount(id: account.id))
        #expect(await store.deleteInstitution(id: institution.id))

        #expect(store.snapshot?.accounts.isEmpty == true)
        #expect(store.snapshot?.institutions.isEmpty == true)
        #expect(store.snapshot?.revision == 2)
        #expect(await repository.saved.count == 2)
    }

    @Test("Historical references require archival and retain stable identities")
    @MainActor
    func referencedEntitiesArchive() async throws {
        let institution = try Institution(name: "历史机构")
        let account = try makeAccount(name: "历史账户", institutionID: institution.id)
        let historicalAsset = try makeAsset(
            name: "已归档存款",
            accountID: account.id,
            isArchived: true
        )
        let original = try makeSnapshot(
            assets: [historicalAsset],
            institutions: [institution],
            accounts: [account]
        )
        let repository = LifecycleRepository(original)
        let store = AppStore(repository: repository)
        await store.load()

        let accountDeleted = await store.deleteAccount(id: account.id)
        #expect(!accountDeleted)
        #expect(store.lastError == .accountHasAssetHistory(account.id))
        #expect(await store.archiveAccount(id: account.id))
        #expect(store.snapshot?.accounts.first?.isArchived == true)
        #expect(store.snapshot?.portfolio.assets.first?.accountID == account.id)

        let institutionDeleted = await store.deleteInstitution(id: institution.id)
        #expect(!institutionDeleted)
        #expect(store.lastError == .institutionHasAccountHistory(institution.id))
        #expect(await store.archiveInstitution(id: institution.id))
        #expect(store.snapshot?.institutions.first?.isArchived == true)
        #expect(store.snapshot?.accounts.first?.institutionID == institution.id)
    }

    @Test("Past references still require archival after ownership changes")
    @MainActor
    func pastReferencesRemainProtected() async throws {
        let institution = try Institution(name: "原机构")
        let account = try makeAccount(name: "原账户", institutionID: institution.id)
        let asset = try makeAsset(name: "现金", accountID: account.id)
        let original = try makeSnapshot(
            assets: [asset],
            institutions: [institution],
            accounts: [account]
        )
        let repository = LifecycleRepository(original)
        let store = AppStore(repository: repository)
        await store.load()
        let unassignedAsset = try Asset(
            id: asset.id,
            name: asset.name,
            category: asset.category,
            market: asset.market,
            currency: asset.currency,
            liquidity: asset.liquidity,
            accountID: nil
        )
        await store.updateAsset(unassignedAsset)
        let detachedAccount = try Account(
            id: account.id,
            name: account.name,
            institutionID: nil,
            type: account.type,
            baseCurrency: account.baseCurrency,
            purpose: account.purpose,
            accessibility: account.accessibility
        )
        #expect(await store.updateAccount(detachedAccount))

        let accountDeleted = await store.deleteAccount(id: account.id)
        #expect(!accountDeleted)
        #expect(store.lastError == .accountHasAssetHistory(account.id))
        let institutionDeleted = await store.deleteInstitution(id: institution.id)
        #expect(!institutionDeleted)
        #expect(store.lastError == .institutionHasAccountHistory(institution.id))
        #expect(store.snapshot?.referencedAccountIDs == [account.id])
        #expect(store.snapshot?.referencedInstitutionIDs == [institution.id])
    }

    @Test("An Account with active Assets cannot be archived")
    @MainActor
    func activeAssetsBlockArchival() async throws {
        let account = try makeAccount(name: "使用中账户")
        let asset = try makeAsset(name: "活期存款", accountID: account.id)
        let original = try makeSnapshot(assets: [asset], accounts: [account])
        let repository = LifecycleRepository(original)
        let store = AppStore(repository: repository)
        await store.load()

        let archived = await store.archiveAccount(id: account.id)

        #expect(!archived)
        #expect(store.lastError == .accountHasActiveAssets(accountID: account.id, count: 1))
        #expect(
            AccountWorkspacePresentation.activeAssetArchiveBlockReason(count: 1)
                == store.lastError?.userFacingDescription
        )
        #expect(store.snapshot == original)
        #expect(await repository.saved.isEmpty)
    }

    @Test("Archived Accounts reject newly assigned Assets")
    @MainActor
    func archivedAccountRejectsAsset() async throws {
        let account = try makeAccount(name: "已归档账户", isArchived: true)
        let original = try makeSnapshot(accounts: [account])
        let repository = LifecycleRepository(original)
        let store = AppStore(repository: repository)
        await store.load()
        let asset = try makeAsset(name: "新增现金", accountID: account.id)

        await store.addAsset(asset)

        #expect(store.lastError == .inactiveAccount(account.id))
        #expect(store.snapshot == original)
        #expect(await repository.saved.isEmpty)
    }

    @Test("Assets cannot be reassigned to an archived Account")
    @MainActor
    func archivedAccountRejectsReassignment() async throws {
        let account = try makeAccount(name: "已归档账户", isArchived: true)
        let unassigned = try makeAsset(name: "待归属现金", accountID: nil)
        let original = try makeSnapshot(assets: [unassigned], accounts: [account])
        let repository = LifecycleRepository(original)
        let store = AppStore(repository: repository)
        await store.load()
        let reassigned = try Asset(
            id: unassigned.id,
            name: unassigned.name,
            category: unassigned.category,
            market: unassigned.market,
            currency: unassigned.currency,
            liquidity: unassigned.liquidity,
            accountID: account.id
        )

        await store.updateAsset(reassigned)

        #expect(store.lastError == .inactiveAccount(account.id))
        #expect(store.snapshot == original)
        #expect(await repository.saved.isEmpty)
    }

    @Test("Archived names do not block a new active identity")
    @MainActor
    func archivedNamesAreReusable() async throws {
        let archivedInstitution = try Institution(name: "旧机构", isArchived: true)
        let archivedAccount = try makeAccount(name: "旧账户", isArchived: true)
        let original = try makeSnapshot(
            institutions: [archivedInstitution],
            accounts: [archivedAccount]
        )
        let repository = LifecycleRepository(original)
        let store = AppStore(repository: repository)
        await store.load()

        #expect(await store.addInstitution(try Institution(name: "旧机构")))
        #expect(await store.addAccount(try makeAccount(name: "旧账户")))
        #expect(store.snapshot?.institutions.count == 2)
        #expect(store.snapshot?.accounts.count == 2)
    }

    @Test("Save failure and concurrent lifecycle actions remain atomic")
    @MainActor
    func lifecycleAtomicity() async throws {
        let institution = try Institution(name: "待归档机构")
        let original = try makeSnapshot(institutions: [institution])
        let failingRepository = LifecycleRepository(original, failSaves: true)
        let failingStore = AppStore(repository: failingRepository)
        await failingStore.load()

        let archived = await failingStore.archiveInstitution(id: institution.id)
        #expect(!archived)
        #expect(failingStore.snapshot == original)
        #expect(failingStore.lastError == .repository(.saveFailed))

        let suspendedRepository = LifecycleRepository(original, suspendSaves: true)
        let suspendedStore = AppStore(repository: suspendedRepository)
        await suspendedStore.load()
        let archiveTask = Task { @MainActor in
            await suspendedStore.archiveInstitution(id: institution.id)
        }
        await suspendedRepository.waitUntilSaveSuspends()

        let concurrentDelete = await suspendedStore.deleteInstitution(id: institution.id)

        #expect(!concurrentDelete)
        #expect(suspendedStore.lastError == .busy)
        await suspendedRepository.resumeSave()
        #expect(await archiveTask.value)
        #expect(suspendedStore.snapshot?.institutions.first?.isArchived == true)
        #expect(await suspendedRepository.saved.count == 1)
    }

    @Test("General edits cannot bypass lifecycle actions or rewrite archived identities")
    @MainActor
    func editsRespectLifecycle() async throws {
        let activeInstitution = try Institution(name: "活跃机构")
        let archivedInstitution = try Institution(name: "归档机构", isArchived: true)
        let activeAccount = try makeAccount(name: "活跃账户")
        let archivedAccount = try makeAccount(name: "归档账户", isArchived: true)
        let original = try makeSnapshot(
            institutions: [activeInstitution, archivedInstitution],
            accounts: [activeAccount, archivedAccount]
        )
        let repository = LifecycleRepository(original)
        let store = AppStore(repository: repository)
        await store.load()

        let newArchivedInstitution = try Institution(
            name: "直接归档的新机构",
            isArchived: true
        )
        let archivedInstitutionAdded = await store.addInstitution(newArchivedInstitution)
        #expect(!archivedInstitutionAdded)
        #expect(store.lastError == .institutionLifecycleRequiresDedicatedAction(
            newArchivedInstitution.id
        ))
        let newArchivedAccount = try makeAccount(
            name: "直接归档的新账户",
            isArchived: true
        )
        let archivedAccountAdded = await store.addAccount(newArchivedAccount)
        #expect(!archivedAccountAdded)
        #expect(store.lastError == .accountLifecycleRequiresDedicatedAction(
            newArchivedAccount.id
        ))

        let directInstitutionArchive = try Institution(
            id: activeInstitution.id,
            name: activeInstitution.name,
            isArchived: true
        )
        let directInstitutionSaved = await store.updateInstitution(directInstitutionArchive)
        #expect(!directInstitutionSaved)
        #expect(store.lastError == .institutionLifecycleRequiresDedicatedAction(
            activeInstitution.id
        ))

        let renamedArchivedInstitution = try Institution(
            id: archivedInstitution.id,
            name: "被改写的机构",
            isArchived: true
        )
        let archivedInstitutionSaved = await store.updateInstitution(
            renamedArchivedInstitution
        )
        #expect(!archivedInstitutionSaved)
        #expect(store.lastError == .archivedInstitutionImmutable(archivedInstitution.id))

        let directAccountArchive = try Account(
            id: activeAccount.id,
            name: activeAccount.name,
            type: activeAccount.type,
            baseCurrency: activeAccount.baseCurrency,
            purpose: activeAccount.purpose,
            accessibility: activeAccount.accessibility,
            isArchived: true
        )
        let directAccountSaved = await store.updateAccount(directAccountArchive)
        #expect(!directAccountSaved)
        #expect(store.lastError == .accountLifecycleRequiresDedicatedAction(activeAccount.id))

        let renamedArchivedAccount = try Account(
            id: archivedAccount.id,
            name: "被改写的账户",
            type: archivedAccount.type,
            baseCurrency: archivedAccount.baseCurrency,
            purpose: archivedAccount.purpose,
            accessibility: archivedAccount.accessibility,
            isArchived: true
        )
        let archivedAccountSaved = await store.updateAccount(renamedArchivedAccount)
        #expect(!archivedAccountSaved)
        #expect(store.lastError == .archivedAccountImmutable(archivedAccount.id))
        #expect(store.snapshot == original)
        #expect(await repository.saved.isEmpty)
    }

    private func makeAccount(
        name: String,
        institutionID: UUID? = nil,
        isArchived: Bool = false
    ) throws -> Account {
        try Account(
            name: name,
            institutionID: institutionID,
            type: .bank,
            baseCurrency: .cny,
            purpose: .other,
            accessibility: .immediatelyAvailable,
            isArchived: isArchived
        )
    }

    private func makeAsset(
        name: String,
        accountID: UUID?,
        isArchived: Bool = false
    ) throws -> Asset {
        try Asset(
            name: name,
            category: .cash,
            market: .notApplicable,
            currency: .cny,
            liquidity: .high,
            accountID: accountID,
            isArchived: isArchived
        )
    }

    private func makeSnapshot(
        assets: [Asset] = [],
        institutions: [Institution] = [],
        accounts: [Account] = []
    ) throws -> LedgerSnapshot {
        try LedgerSnapshot(
            portfolio: Portfolio(assets: assets),
            exchangeRateBook: ExchangeRateBook(rates: [], snapshotDate: referenceDate),
            reportingCurrency: .cny,
            institutions: institutions,
            accounts: accounts,
            revision: 0,
            updatedAt: referenceDate
        )
    }
}
