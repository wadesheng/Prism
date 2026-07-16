import Foundation
import Testing
@testable import Prism

@Suite("Account workspace presentation")
struct AccountWorkspacePresentationTests {
    private let referenceDate = Date(timeIntervalSince1970: 1_720_000_000)

    @Test("Summary uses active Account facts and selects the first visible Account")
    func summaryAndInitialSelection() throws {
        let institution = try Institution(name: "招商银行")
        let funded = try makeAccount(
            name: "储蓄账户",
            institutionID: institution.id
        )
        let empty = try makeAccount(name: "空账户")
        let archived = try makeAccount(name: "历史账户", isArchived: true)
        let assigned = try makeAsset(name: "活期存款", accountID: funded.id)
        let unassigned = try makeAsset(name: "备用金")
        let snapshot = try makeSnapshot(
            institutions: [institution],
            accounts: [funded, empty, archived],
            assets: [assigned, unassigned],
            valuations: [
                try makeValuation(assigned, amount: 100),
                try makeValuation(unassigned, amount: 50),
            ]
        )
        let presenter = AccountWorkspacePresenter()

        let presentation = presenter.present(snapshot, query: "")

        #expect(presentation.visibleAccounts.map(\.id) == [funded.id, empty.id])
        #expect(presentation.summary.activeAccountCount == 2)
        #expect(presentation.summary.activeInstitutionCount == 1)
        #expect(presentation.summary.emptyAccountCount == 1)
        #expect(presentation.summary.unassignedAssetCount == 1)
        #expect(presentation.summary.coverage?.coveredValue == (
            try Money(150, currency: .cny)
        ))
        #expect(presenter.reconciledSelection(
            current: nil,
            visibleAccounts: presentation.visibleAccounts
        ) == funded.id)
    }

    @Test("Search and revisions repair Account selection deterministically")
    func selectionRepair() throws {
        let first = try makeAccount(name: "第一账户")
        let second = try makeAccount(name: "第二账户")
        let snapshot = try makeSnapshot(
            institutions: [],
            accounts: [first, second],
            assets: [],
            valuations: []
        )
        let presenter = AccountWorkspacePresenter()

        let all = presenter.present(snapshot, query: "").visibleAccounts
        #expect(presenter.reconciledSelection(
            current: second.id,
            visibleAccounts: all
        ) == second.id)

        let filtered = presenter.present(snapshot, query: "第一").visibleAccounts
        #expect(presenter.reconciledSelection(
            current: second.id,
            visibleAccounts: filtered
        ) == first.id)

        let empty = presenter.present(snapshot, query: "不存在").visibleAccounts
        #expect(presenter.reconciledSelection(
            current: first.id,
            visibleAccounts: empty
        ) == nil)
    }

    @Test("Cash target facts are exposed only through the deterministic insight result")
    func cashTargetFacts() throws {
        let account = try Account(
            name: "日常账户",
            type: .bank,
            baseCurrency: .cny,
            purpose: .dailySpending,
            accessibility: .immediatelyAvailable,
            targetCashCeiling: Money(100, currency: .cny)
        )
        let cash = try makeAsset(name: "活期现金", accountID: account.id)
        let snapshot = try makeSnapshot(
            institutions: [],
            accounts: [account],
            assets: [cash],
            valuations: [try makeValuation(cash, amount: 140)]
        )

        let presentation = AccountWorkspacePresenter().present(snapshot, query: "")

        let position = try #require(presentation.cashPositionsByAccountID[account.id])
        #expect(position.assessment == .aboveTarget(try Money(40, currency: .cny)))
        #expect(presentation.totalsByAccountID[account.id] == position.accountTotal)
    }

    @Test("Institution search selects a related Account without inventing one")
    func institutionSearchSelection() throws {
        let bank = try Institution(name: "招商银行")
        let standalone = try Institution(name: "独立机构")
        let first = try makeAccount(name: "储蓄账户", institutionID: bank.id)
        let second = try makeAccount(name: "证券账户", institutionID: bank.id)
        let unrelated = try makeAccount(name: "独立机构理财")
        let snapshot = try makeSnapshot(
            institutions: [bank, standalone],
            accounts: [first, second, unrelated],
            assets: [],
            valuations: []
        )
        let presenter = AccountWorkspacePresenter()

        let bankResults = presenter.present(snapshot, query: bank.name)
        #expect(presenter.selection(
            for: .institution(bank.id),
            in: bankResults
        ) == first.id)

        let standaloneResults = presenter.present(snapshot, query: standalone.name)
        #expect(presenter.selection(
            for: .institution(standalone.id),
            in: standaloneResults
        ) == nil)

        let focusedStandalone = presenter.present(
            snapshot,
            query: standalone.name,
            focusedInstitutionID: standalone.id
        )
        #expect(focusedStandalone.visibleAccounts.isEmpty)
        #expect(focusedStandalone.matchingInstitutions.map(\.id) == [standalone.id])
        #expect(presenter.selection(
            for: .institution(standalone.id),
            in: focusedStandalone
        ) == nil)
    }

    @Test("Typed Account targets reveal stable identities without ghost selections")
    func targetResolution() throws {
        let active = try makeAccount(name: "储蓄账户")
        let archived = try makeAccount(name: "历史账户", isArchived: true)
        let snapshot = try makeSnapshot(
            institutions: [],
            accounts: [active, archived],
            assets: [],
            valuations: []
        )
        let presenter = AccountWorkspacePresenter()

        let revealed = presenter.resolveTarget(
            id: active.id,
            in: snapshot,
            currentQuery: "房贷"
        )
        #expect(revealed.query == active.name)
        #expect(revealed.selectedID == active.id)
        #expect(revealed.outcome == .selected(
            mode: .accounts,
            id: active.id,
            name: active.name
        ))

        let archivedFallback = presenter.resolveTarget(
            id: archived.id,
            in: snapshot,
            currentQuery: ""
        )
        #expect(archivedFallback.selectedID == active.id)
        #expect(archivedFallback.outcome == .unavailable(
            mode: .accounts,
            reason: .archived(name: archived.name)
        ))

        let missingFallback = presenter.resolveTarget(
            id: UUID(),
            in: snapshot,
            currentQuery: "没有结果"
        )
        #expect(missingFallback.selectedID == nil)
        #expect(missingFallback.outcome == .unavailable(
            mode: .accounts,
            reason: .missing
        ))
    }

    @Test("A located Account target becomes a clear fallback after a revision")
    func reconcilesLocatedTarget() throws {
        let targetID = UUID()
        let active = try Account(
            id: targetID,
            name: "待跟踪账户",
            type: .bank,
            baseCurrency: .cny,
            purpose: .dailySpending,
            accessibility: .immediatelyAvailable
        )
        let archived = try Account(
            id: targetID,
            name: active.name,
            type: .bank,
            baseCurrency: .cny,
            purpose: .dailySpending,
            accessibility: .immediatelyAvailable,
            isArchived: true
        )
        let archivedSnapshot = try makeSnapshot(
            institutions: [],
            accounts: [archived],
            assets: [],
            valuations: []
        )
        let presenter = AccountWorkspacePresenter()
        let located = LedgerTargetOutcome.selected(
            mode: .accounts,
            id: targetID,
            name: active.name
        )

        #expect(presenter.reconciledTargetOutcome(
            located,
            selectedID: nil,
            in: archivedSnapshot
        ) == .unavailable(
            mode: .accounts,
            reason: .archived(name: active.name)
        ))

        let missingSnapshot = try makeSnapshot(
            institutions: [],
            accounts: [],
            assets: [],
            valuations: []
        )
        #expect(presenter.reconciledTargetOutcome(
            located,
            selectedID: nil,
            in: missingSnapshot
        ) == .unavailable(mode: .accounts, reason: .missing))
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
            purpose: .dailySpending,
            accessibility: .immediatelyAvailable,
            isArchived: isArchived
        )
    }

    private func makeAsset(name: String, accountID: UUID? = nil) throws -> Asset {
        try Asset(
            name: name,
            category: .cash,
            market: .notApplicable,
            currency: .cny,
            liquidity: .high,
            accountID: accountID
        )
    }

    private func makeValuation(_ asset: Asset, amount: Decimal) throws -> Valuation {
        try Valuation(
            assetID: asset.id,
            value: Money(amount, currency: asset.currency),
            asOf: referenceDate,
            source: "fixture",
            method: .manual
        )
    }

    private func makeSnapshot(
        institutions: [Institution],
        accounts: [Account],
        assets: [Asset],
        valuations: [Valuation]
    ) throws -> LedgerSnapshot {
        try LedgerSnapshot(
            portfolio: Portfolio(assets: assets, valuations: valuations),
            exchangeRateBook: ExchangeRateBook(
                rates: [],
                snapshotDate: referenceDate
            ),
            reportingCurrency: .cny,
            institutions: institutions,
            accounts: accounts,
            revision: 1,
            updatedAt: referenceDate
        )
    }
}
