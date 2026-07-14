import Foundation
import Testing
@testable import Prism

@Suite("Account import and search")
struct AccountImportSearchTests {
    private let source = ImportSource(id: "manual", displayName: "Manual")

    @Test("Optional accountName resolves one normalized active Account")
    func accountNameResolvesActiveAccount() throws {
        let account = try makeAccount(name: "Broker Account")
        let csv = """
        name,category,market,currency,liquidity,currentValue,valuationDate,accountName
        Cash,cash,notApplicable,CNY,high,18,2026-07-09T00:00:00Z,"  broker   account  "
        """

        let preview = AssetImportService().preview(
            csv: csv,
            source: source,
            accounts: [account]
        )

        #expect(preview.globalErrors.isEmpty)
        #expect(preview.invalidRows.isEmpty)
        #expect(preview.validRows.first?.asset.accountID == account.id)
        #expect(preview.mapping.assignments[.accountName] == 7)
    }

    @Test("Unknown, ambiguous, and archived accountName values are row errors")
    func accountNameErrorsStayRowScoped() throws {
        let firstDuplicate = try makeAccount(name: "Duplicate")
        let secondDuplicate = try makeAccount(name: " duplicate ")
        let archived = try makeAccount(name: "Old Account", isArchived: true)
        let csv = """
        name,category,market,currency,liquidity,currentValue,valuationDate,accountName
        Missing Cash,cash,notApplicable,CNY,high,1,2026-07-09T00:00:00Z,Missing
        Duplicate Cash,cash,notApplicable,CNY,high,2,2026-07-09T00:00:00Z,Duplicate
        Old Cash,cash,notApplicable,CNY,high,3,2026-07-09T00:00:00Z,Old Account
        Unassigned Cash,cash,notApplicable,CNY,high,4,2026-07-09T00:00:00Z,
        """

        let preview = AssetImportService().preview(
            csv: csv,
            source: source,
            accounts: [firstDuplicate, secondDuplicate, archived]
        )

        #expect(preview.globalErrors.isEmpty)
        #expect(preview.validRows.count == 1)
        #expect(preview.validRows.first?.asset.accountID == nil)
        #expect(preview.invalidRows.map(\.errors) == [
            [.unknownAccountName("Missing")],
            [.ambiguousAccountName("Duplicate")],
            [.unknownAccountName("Old Account")]
        ])
    }

    @Test("Missing or blank accountName keeps the existing Unassigned Asset contract")
    func blankAccountNameIsBackwardCompatible() throws {
        let legacyCSV = """
        name,category,market,currency,liquidity,currentValue,valuationDate
        Cash,cash,notApplicable,CNY,high,18,2026-07-09T00:00:00Z
        """
        let extendedCSV = """
        name,category,market,currency,liquidity,currentValue,valuationDate,accountName
        Cash,cash,notApplicable,CNY,high,18,2026-07-09T00:00:00Z,
        """

        let legacy = AssetImportService().preview(csv: legacyCSV, source: source)
        let extended = AssetImportService().preview(csv: extendedCSV, source: source)

        #expect(legacy.validRows.first?.asset.accountID == nil)
        #expect(extended.validRows.first?.asset.accountID == nil)
        #expect(extended.warnings.isEmpty)
        #expect(
            legacy.validRows.first?.candidateFingerprint
                == extended.validRows.first?.candidateFingerprint
        )
    }

    @Test("Legacy standard mapping does not require an accountName column")
    func legacyStandardMappingRemainsCompatible() {
        let legacyCSV = """
        name,category,market,currency,liquidity,currentValue,valuationDate,costBasis,quantity,externalId
        Cash,cash,notApplicable,CNY,high,18,2026-07-09T00:00:00Z,,,cash-1
        """

        let preview = AssetImportService().preview(
            csv: legacyCSV,
            source: source,
            mapping: .standard
        )

        #expect(preview.globalErrors.isEmpty)
        #expect(preview.validRows.count == 1)
        #expect(preview.validRows.first?.asset.accountID == nil)
        #expect(preview.mapping.assignments[.accountName] == nil)
    }

    @Test("Search finds active Accounts, Institutions, and related Assets")
    func searchesAccountRelationships() throws {
        let institution = try Institution(name: "某证券")
        let account = try makeAccount(
            name: "长期 投资账户",
            institutionID: institution.id,
            type: .securities,
            purpose: .investment
        )
        let asset = try Asset(
            name: "债券基金",
            category: .fund,
            market: .mainlandChina,
            currency: .cny,
            liquidity: .medium,
            accountID: account.id
        )
        let snapshot = try LedgerSnapshot(
            portfolio: Portfolio(assets: [asset]),
            exchangeRateBook: ExchangeRateBook(rates: [], snapshotDate: Date()),
            reportingCurrency: .cny,
            institutions: [institution],
            accounts: [account],
            revision: 0,
            updatedAt: Date()
        )

        #expect(WorkspaceSearch.matches(query: "长期", account: account, in: snapshot))
        #expect(WorkspaceSearch.matches(
            query: "  长期   投资账户  ",
            account: account,
            in: snapshot
        ))
        #expect(WorkspaceSearch.matches(query: "证券账户", account: account, in: snapshot))
        #expect(WorkspaceSearch.matches(query: "投资", account: account, in: snapshot))
        #expect(WorkspaceSearch.matches(query: "某证券", account: account, in: snapshot))
        #expect(WorkspaceSearch.matches(query: "某证券", institution: institution))
        #expect(WorkspaceSearch.matches(query: "长期 投资账户", asset: asset, in: snapshot))
        #expect(WorkspaceSearch.matches(query: "某证券", asset: asset, in: snapshot))

        let results = WorkspaceSearch.results(query: "某证券", in: snapshot)
        #expect(results.assets.map(\.id) == [asset.id])
        #expect(results.accounts.map(\.id) == [account.id])
        #expect(results.institutions.map(\.id) == [institution.id])
    }

    @Test("Global results include empty Accounts and standalone Institutions")
    func globalResultsIncludeEveryContainerKind() throws {
        let institution = try Institution(name: "Only Institution")
        let account = try makeAccount(name: "Only Account")
        let snapshot = try LedgerSnapshot(
            portfolio: Portfolio(),
            exchangeRateBook: ExchangeRateBook(rates: [], snapshotDate: Date()),
            reportingCurrency: .cny,
            institutions: [institution],
            accounts: [account],
            revision: 0,
            updatedAt: Date()
        )

        let accountResults = WorkspaceSearch.results(query: "Only Account", in: snapshot)
        #expect(accountResults.assets.isEmpty)
        #expect(accountResults.accounts.map(\.id) == [account.id])

        let institutionResults = WorkspaceSearch.results(
            query: "Only Institution",
            in: snapshot
        )
        #expect(institutionResults.assets.isEmpty)
        #expect(institutionResults.institutions.map(\.id) == [institution.id])
    }

    @Test("Archived Accounts and Institutions are excluded from active search results")
    func searchExcludesArchivedContainers() throws {
        let institution = try Institution(name: "归档机构", isArchived: true)
        let account = try makeAccount(
            name: "活跃账户",
            institutionID: institution.id
        )
        let archivedAccount = try makeAccount(name: "归档账户", isArchived: true)
        let asset = try Asset(
            name: "活跃资产",
            category: .cash,
            market: .notApplicable,
            currency: .cny,
            liquidity: .high,
            accountID: account.id
        )
        let snapshot = try LedgerSnapshot(
            portfolio: Portfolio(assets: [asset]),
            exchangeRateBook: ExchangeRateBook(rates: [], snapshotDate: Date()),
            reportingCurrency: .cny,
            institutions: [institution],
            accounts: [account, archivedAccount],
            revision: 0,
            updatedAt: Date()
        )

        #expect(!WorkspaceSearch.matches(
            query: "归档账户",
            account: archivedAccount,
            in: snapshot
        ))
        #expect(!WorkspaceSearch.matches(query: "归档机构", institution: institution))
        #expect(!WorkspaceSearch.matches(query: "归档机构", account: account, in: snapshot))
        #expect(!WorkspaceSearch.matches(query: "归档机构", asset: asset, in: snapshot))
        #expect(WorkspaceSearch.results(query: "归档机构", in: snapshot).isEmpty)
    }

    private func makeAccount(
        name: String,
        institutionID: UUID? = nil,
        type: AccountType = .bank,
        purpose: AccountPurpose = .dailySpending,
        isArchived: Bool = false
    ) throws -> Account {
        try Account(
            name: name,
            institutionID: institutionID,
            type: type,
            baseCurrency: .cny,
            purpose: purpose,
            accessibility: .immediatelyAvailable,
            isArchived: isArchived
        )
    }
}
