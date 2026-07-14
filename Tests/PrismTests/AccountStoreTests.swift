import Foundation
import Testing
@testable import Prism

private struct AccountFixedClock: AppClock {
    let date: Date
    func now() -> Date { date }
}

private actor AccountRepository: LedgerRepository {
    private var current: LedgerSnapshot
    private let failSaves: Bool
    private(set) var saved: [LedgerSnapshot] = []

    init(_ snapshot: LedgerSnapshot, failSaves: Bool = false) {
        current = snapshot
        self.failSaves = failSaves
    }

    func load() async throws -> LedgerSnapshot { current }

    func save(_ snapshot: LedgerSnapshot, expectedRevision: Int) async throws {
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
}

private actor LegacyAccountRepository: LedgerRepository {
    let payload: Data

    init(payload: Data) {
        self.payload = payload
    }

    func load() async throws -> LedgerSnapshot {
        try JSONDecoder().decode(LedgerSnapshot.self, from: payload)
    }

    func save(_ snapshot: LedgerSnapshot, expectedRevision: Int) async throws {
        throw LedgerRepositoryError.saveFailed
    }
}

@Suite("AccountStoreTests")
struct AccountStoreTests {
    private let initialDate = Date(timeIntervalSinceReferenceDate: 100)
    private let mutationDate = Date(timeIntervalSinceReferenceDate: 200)

    @Test("Legacy snapshots decode with no institutions, accounts, or ownership")
    @MainActor
    func legacySnapshotDecoding() async throws {
        let asset = try Asset(
            name: "活期存款",
            category: .deposit,
            market: .notApplicable,
            currency: .cny,
            liquidity: .high
        )
        let snapshot = try makeSnapshot(assets: [asset])
        let encoded = try JSONEncoder().encode(snapshot)
        var root = try #require(
            JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        )
        root.removeValue(forKey: "institutions")
        root.removeValue(forKey: "accounts")
        var portfolio = try #require(root["portfolio"] as? [String: Any])
        var assets = try #require(portfolio["assets"] as? [[String: Any]])
        assets[0].removeValue(forKey: "accountID")
        portfolio["assets"] = assets
        root["portfolio"] = portfolio

        let repository = LegacyAccountRepository(
            payload: try JSONSerialization.data(withJSONObject: root)
        )
        let store = AppStore(repository: repository)

        await store.load()

        #expect(store.loadState == .loaded)
        #expect(store.snapshot?.institutions.isEmpty == true)
        #expect(store.snapshot?.accounts.isEmpty == true)
        #expect(store.snapshot?.portfolio.assets.first?.accountID == nil)
    }

    @Test("Account and institution decoding revalidates domain invariants")
    func entityDecodingValidation() throws {
        let institution = try Institution(name: "招商银行")
        let account = try Account(
            name: "储蓄账户",
            type: .bank,
            baseCurrency: .cny,
            purpose: .savingsGoal,
            accessibility: .immediatelyAvailable,
            targetCashCeiling: Money(50_000, currency: .cny)
        )
        let encoder = JSONEncoder()
        var institutionObject = try #require(
            JSONSerialization.jsonObject(with: encoder.encode(institution)) as? [String: Any]
        )
        institutionObject["name"] = " \n "
        #expect(throws: InstitutionError.emptyName) {
            try JSONDecoder().decode(
                Institution.self,
                from: JSONSerialization.data(withJSONObject: institutionObject)
            )
        }

        var accountObject = try #require(
            JSONSerialization.jsonObject(with: encoder.encode(account)) as? [String: Any]
        )
        accountObject["baseCurrency"] = Currency.usd.rawValue
        #expect(throws: AccountError.targetCashCeilingCurrencyMismatch) {
            try JSONDecoder().decode(
                Account.self,
                from: JSONSerialization.data(withJSONObject: accountObject)
            )
        }
    }

    @Test("Institution, account, and asset ownership save as one revision")
    @MainActor
    func accountOwnershipPersistence() async throws {
        let original = try makeSnapshot()
        let repository = AccountRepository(original)
        let store = AppStore(
            repository: repository,
            clock: AccountFixedClock(date: mutationDate)
        )
        await store.load()
        let institution = try Institution(name: "招商银行")
        let account = try Account(
            name: "储蓄账户",
            institutionID: institution.id,
            type: .bank,
            baseCurrency: .cny,
            purpose: .emergencyReserve,
            accessibility: .immediatelyAvailable
        )

        #expect(await store.addInstitution(institution))
        #expect(await store.addAccount(account))
        let asset = try Asset(
            name: "活期存款",
            category: .deposit,
            market: .notApplicable,
            currency: .cny,
            liquidity: .high,
            accountID: account.id
        )
        let valuation = try Valuation(
            assetID: asset.id,
            value: Money(10_000, currency: .cny),
            asOf: mutationDate,
            source: "手动录入",
            method: .manual
        )
        await store.addAsset(asset, initialValuation: valuation)

        let saved = try #require(await repository.saved.last)
        #expect(saved.institutions == [institution])
        #expect(saved.accounts == [account])
        #expect(saved.portfolio.assets.first?.accountID == account.id)
        #expect(saved.revision == 3)
    }

    @Test("A failed account save keeps the published snapshot unchanged")
    @MainActor
    func accountSaveRollback() async throws {
        let original = try makeSnapshot()
        let repository = AccountRepository(original, failSaves: true)
        let store = AppStore(repository: repository)
        await store.load()

        let succeeded = await store.addInstitution(try Institution(name: "某证券"))

        #expect(!succeeded)
        #expect(store.snapshot == original)
        #expect(store.lastError == .repository(.saveFailed))
    }

    @Test("Institution and account edits preserve stable identities")
    @MainActor
    func editsPreserveIdentity() async throws {
        let institution = try Institution(name: "某证券")
        let account = try Account(
            name: "证券账户",
            institutionID: institution.id,
            type: .securities,
            baseCurrency: .cny,
            purpose: .investment,
            accessibility: .conditional
        )
        let original = try makeSnapshot(
            institutions: [institution],
            accounts: [account]
        )
        let repository = AccountRepository(original)
        let store = AppStore(repository: repository)
        await store.load()
        let renamedInstitution = try Institution(
            id: institution.id,
            name: "某某证券"
        )
        let renamedAccount = try Account(
            id: account.id,
            name: "长期投资账户",
            institutionID: institution.id,
            type: account.type,
            baseCurrency: account.baseCurrency,
            purpose: account.purpose,
            accessibility: account.accessibility
        )

        #expect(await store.updateInstitution(renamedInstitution))
        #expect(await store.updateAccount(renamedAccount))
        #expect(store.snapshot?.institutions == [renamedInstitution])
        #expect(store.snapshot?.accounts == [renamedAccount])
    }

    @Test("Institution capacity rejects additions without automatic eviction")
    @MainActor
    func institutionCapacity() async throws {
        let institutions = try (0..<100).map { index in
            try Institution(name: "机构 \(index)")
        }
        let original = try makeSnapshot(institutions: institutions)
        let repository = AccountRepository(original)
        let store = AppStore(repository: repository)
        await store.load()

        let succeeded = await store.addInstitution(try Institution(name: "超额机构"))

        #expect(!succeeded)
        #expect(store.lastError == .institutionLimitReached)
        #expect(store.snapshot?.institutions == institutions)
        #expect(await repository.saved.isEmpty)
    }

    @Test("Account capacity rejects additions without automatic eviction")
    @MainActor
    func accountCapacity() async throws {
        let accounts = try (0..<LedgerSnapshot.maximumAccountCount).map { index in
            try Account(
                name: "账户 \(index)",
                type: .bank,
                baseCurrency: .cny,
                purpose: .dailySpending,
                accessibility: .immediatelyAvailable
            )
        }
        let original = try makeSnapshot(accounts: accounts)
        let repository = AccountRepository(original)
        let store = AppStore(repository: repository)
        await store.load()

        let succeeded = await store.addAccount(try Account(
            name: "超额账户",
            type: .cash,
            baseCurrency: .cny,
            purpose: .other,
            accessibility: .immediatelyAvailable
        ))

        #expect(!succeeded)
        #expect(store.lastError == .accountLimitReached)
        #expect(store.snapshot?.accounts == accounts)
        #expect(await repository.saved.isEmpty)
    }

    @Test("Archived institutions keep existing account references")
    func archivedInstitutionReference() throws {
        let institution = try Institution(name: "历史机构", isArchived: true)
        let account = try Account(
            name: "既有账户",
            institutionID: institution.id,
            type: .bank,
            baseCurrency: .cny,
            purpose: .savingsGoal,
            accessibility: .restricted
        )

        let snapshot = try makeSnapshot(
            institutions: [institution],
            accounts: [account]
        )

        #expect(snapshot.accounts.first?.institutionID == institution.id)
    }

    @Test("Archived institutions cannot receive new or reassigned accounts")
    @MainActor
    func archivedInstitutionAssignment() async throws {
        let archived = try Institution(name: "历史机构", isArchived: true)
        let existing = try Account(
            name: "既有账户",
            institutionID: archived.id,
            type: .bank,
            baseCurrency: .cny,
            purpose: .savingsGoal,
            accessibility: .restricted
        )
        let unassigned = try Account(
            name: "未关联账户",
            type: .cash,
            baseCurrency: .cny,
            purpose: .dailySpending,
            accessibility: .immediatelyAvailable
        )
        let original = try makeSnapshot(
            institutions: [archived],
            accounts: [existing, unassigned]
        )
        let repository = AccountRepository(original)
        let store = AppStore(repository: repository)
        await store.load()

        let newAccount = try Account(
            name: "新增账户",
            institutionID: archived.id,
            type: .bank,
            baseCurrency: .cny,
            purpose: .other,
            accessibility: .conditional
        )
        let added = await store.addAccount(newAccount)
        #expect(!added)
        #expect(store.lastError == .inactiveInstitution(archived.id))

        let reassigned = try Account(
            id: unassigned.id,
            name: unassigned.name,
            institutionID: archived.id,
            type: unassigned.type,
            baseCurrency: unassigned.baseCurrency,
            purpose: unassigned.purpose,
            accessibility: unassigned.accessibility
        )
        let reassignmentSaved = await store.updateAccount(reassigned)
        #expect(!reassignmentSaved)
        #expect(store.lastError == .inactiveInstitution(archived.id))

        let renamedExisting = try Account(
            id: existing.id,
            name: "既有账户（重命名）",
            institutionID: archived.id,
            type: existing.type,
            baseCurrency: existing.baseCurrency,
            purpose: existing.purpose,
            accessibility: existing.accessibility
        )
        #expect(await store.updateAccount(renamedExisting))
    }

    @Test("Normalized duplicate names return correctable store errors")
    @MainActor
    func normalizedDuplicateNames() async throws {
        let institution = try Institution(name: "招商 银行")
        let account = try Account(
            name: "日常 账户",
            type: .bank,
            baseCurrency: .cny,
            purpose: .dailySpending,
            accessibility: .immediatelyAvailable
        )
        let original = try makeSnapshot(
            institutions: [institution],
            accounts: [account]
        )
        let repository = AccountRepository(original)
        let store = AppStore(repository: repository)
        await store.load()

        let duplicateInstitutionSaved = await store.addInstitution(
            try Institution(name: "  招商   银行 ")
        )
        #expect(!duplicateInstitutionSaved)
        #expect(store.lastError == .duplicateInstitutionName)
        let duplicateAccountSaved = await store.addAccount(try Account(
            name: " 日常   账户 ",
            type: .cash,
            baseCurrency: .cny,
            purpose: .other,
            accessibility: .immediatelyAvailable
        ))
        #expect(!duplicateAccountSaved)
        #expect(store.lastError == .duplicateAccountName)
    }

    @Test("Account total is partial and reports valuation and FX gaps")
    func partialAccountTotal() throws {
        let account = try Account(
            name: "证券账户",
            type: .securities,
            baseCurrency: .cny,
            purpose: .investment,
            accessibility: .conditional
        )
        let cny = try makeAsset(name: "现金", currency: .cny, accountID: account.id)
        let usd = try makeAsset(name: "美股", currency: .usd, accountID: account.id)
        let hkd = try makeAsset(name: "港股", currency: .hkd, accountID: account.id)
        let missing = try makeAsset(name: "未估值基金", currency: .cny, accountID: account.id)
        let snapshot = try makeSnapshot(
            assets: [cny, usd, hkd, missing],
            valuations: [
                try valuation(cny, amount: 1_000),
                try valuation(usd, amount: 100),
                try valuation(hkd, amount: 500),
            ],
            accounts: [account],
            rates: [
                try ExchangeRate(
                    base: .usd,
                    quote: .cny,
                    rate: 7,
                    asOf: initialDate,
                    source: "测试"
                ),
            ]
        )

        let total = try snapshot.accountTotal(for: account.id)

        let expectedTotal = try Money(1_700, currency: .cny)
        #expect(total.value == expectedTotal)
        #expect(total.includedAssetIDs == Set([cny.id, usd.id]))
        #expect(total.missingValuationAssetIDs == Set([missing.id]))
        #expect(total.missingExchangeRateAssetIDs == Set([hkd.id]))
        #expect(!total.isComplete)
    }

    private func makeAsset(
        name: String,
        currency: Currency,
        accountID: UUID?
    ) throws -> Asset {
        try Asset(
            name: name,
            category: .cash,
            market: .notApplicable,
            currency: currency,
            liquidity: .high,
            accountID: accountID
        )
    }

    private func valuation(_ asset: Asset, amount: Decimal) throws -> Valuation {
        try Valuation(
            assetID: asset.id,
            value: Money(amount, currency: asset.currency),
            asOf: initialDate,
            source: "测试",
            method: .manual
        )
    }

    private func makeSnapshot(
        assets: [Asset] = [],
        valuations: [Valuation] = [],
        institutions: [Institution] = [],
        accounts: [Account] = [],
        rates: [ExchangeRate] = []
    ) throws -> LedgerSnapshot {
        try LedgerSnapshot(
            portfolio: Portfolio(assets: assets, valuations: valuations),
            exchangeRateBook: ExchangeRateBook(
                rates: rates,
                snapshotDate: initialDate
            ),
            reportingCurrency: .cny,
            institutions: institutions,
            accounts: accounts,
            revision: 0,
            updatedAt: initialDate
        )
    }
}
