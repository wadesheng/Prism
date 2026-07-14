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

@Suite("AccountStoreTests")
struct AccountStoreTests {
    private let initialDate = Date(timeIntervalSinceReferenceDate: 100)
    private let mutationDate = Date(timeIntervalSinceReferenceDate: 200)

    @Test("Legacy snapshots decode with no institutions, accounts, or ownership")
    func legacySnapshotDecoding() throws {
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

        let decoded = try JSONDecoder().decode(
            LedgerSnapshot.self,
            from: JSONSerialization.data(withJSONObject: root)
        )

        #expect(decoded.institutions.isEmpty)
        #expect(decoded.accounts.isEmpty)
        #expect(decoded.portfolio.assets.first?.accountID == nil)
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
