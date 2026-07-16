import Foundation
import Testing
@testable import Prism

@Suite("Asset workspace presentation")
struct AssetWorkspacePresentationTests {
    private let referenceDate = Date(timeIntervalSince1970: 1_720_000_000)

    @Test("Summary reports a fully covered active asset value")
    func fullyCoveredSummary() throws {
        let account = try Account(
            name: "现金账户",
            type: .bank,
            baseCurrency: .cny,
            purpose: .dailySpending,
            accessibility: .immediatelyAvailable
        )
        let assigned = try makeAsset(name: "活期存款", accountID: account.id)
        let unassigned = try makeAsset(name: "备用金")
        let archived = try makeAsset(name: "历史资产", isArchived: true)
        let snapshot = try makeSnapshot(
            assets: [assigned, unassigned, archived],
            valuations: [
                try makeValuation(assigned, amount: 100, daysAgo: 31),
                try makeValuation(unassigned, amount: 50),
                try makeValuation(archived, amount: 9_999),
            ],
            accounts: [account]
        )

        let presentation = AssetWorkspacePresenter().present(
            snapshot,
            query: "",
            referenceDate: referenceDate
        )

        #expect(presentation.summary.valueCoverage == .complete(
            try Money(150, currency: .cny)
        ))
        #expect(presentation.summary.activeAssetCount == 2)
        #expect(presentation.summary.excludedAssetCount == 0)
        #expect(presentation.summary.unassignedAssetCount == 1)
        #expect(presentation.summary.staleAssetCount == 1)
        #expect(presentation.visibleAssets.map(\.id) == [assigned.id, unassigned.id])
    }

    @Test("Selection stays visible and otherwise falls back deterministically")
    func selectionReconciliation() throws {
        let first = try makeAsset(name: "第一项")
        let second = try makeAsset(name: "第二项")
        let presenter = AssetWorkspacePresenter()

        #expect(presenter.reconciledSelection(
            current: second.id,
            visibleAssets: [first, second]
        ) == second.id)
        #expect(presenter.reconciledSelection(
            current: UUID(),
            visibleAssets: [first, second]
        ) == first.id)
        #expect(presenter.reconciledSelection(
            current: first.id,
            visibleAssets: []
        ) == nil)
    }

    @Test("Typed targets reveal active assets and never create ghost selections")
    func targetResolution() throws {
        let active = try makeAsset(name: "稳健现金")
        let archived = try makeAsset(name: "旧基金", isArchived: true)
        let snapshot = try makeSnapshot(assets: [active, archived], valuations: [])
        let presenter = AssetWorkspacePresenter()

        let revealed = presenter.resolveTarget(
            id: active.id,
            in: snapshot,
            currentQuery: "股票"
        )
        #expect(revealed.query == active.name)
        #expect(revealed.selectedAssetID == active.id)
        #expect(revealed.outcome == .selected(active.id))

        let archivedFallback = presenter.resolveTarget(
            id: archived.id,
            in: snapshot,
            currentQuery: "现金"
        )
        #expect(archivedFallback.query == "现金")
        #expect(archivedFallback.selectedAssetID == active.id)
        #expect(archivedFallback.outcome == .unavailable(.archived(name: "旧基金")))

        let missingFallback = presenter.resolveTarget(
            id: UUID(),
            in: snapshot,
            currentQuery: "没有结果"
        )
        #expect(missingFallback.query == "没有结果")
        #expect(missingFallback.selectedAssetID == nil)
        #expect(missingFallback.outcome == .unavailable(.missing))
    }

    @Test("Summary labels partial coverage and ignores future valuations")
    func partialCoverage() throws {
        let covered = try makeAsset(name: "已覆盖现金")
        let missingRate = try makeAsset(name: "美元资产", currency: .usd)
        let futureOnly = try makeAsset(name: "未来估值")
        let missingValue = try makeAsset(name: "缺少估值")
        let snapshot = try makeSnapshot(
            assets: [covered, missingRate, futureOnly, missingValue],
            valuations: [
                try makeValuation(covered, amount: 100),
                try makeValuation(missingRate, amount: 50),
                try makeValuation(futureOnly, amount: 1_000, daysAgo: -1),
            ]
        )

        let summary = AssetWorkspacePresenter().present(
            snapshot,
            query: "",
            referenceDate: referenceDate
        ).summary

        #expect(summary.valueCoverage == .partial(try Money(100, currency: .cny)))
        #expect(summary.activeAssetCount == 4)
        #expect(summary.excludedAssetCount == 3)
        #expect(summary.staleAssetCount == 0)
    }

    @Test("A located target becomes a clear fallback when selection or data changes")
    func reconcilesLocatedTargetOutcome() throws {
        let targetID = UUID()
        let target = try makeAsset(id: targetID, name: "待跟踪资产")
        let fallback = try makeAsset(name: "备用资产")
        let archivedTarget = try makeAsset(
            id: targetID,
            name: target.name,
            isArchived: true
        )
        let presenter = AssetWorkspacePresenter()

        let activeSnapshot = try makeSnapshot(
            assets: [target, fallback],
            valuations: []
        )
        #expect(presenter.reconciledTargetOutcome(
            .selected(targetID),
            selectedAssetID: fallback.id,
            in: activeSnapshot
        ) == nil)

        let archivedSnapshot = try makeSnapshot(
            assets: [archivedTarget, fallback],
            valuations: []
        )
        #expect(presenter.reconciledTargetOutcome(
            .selected(targetID),
            selectedAssetID: fallback.id,
            in: archivedSnapshot
        ) == .unavailable(.archived(name: target.name)))

        let missingSnapshot = try makeSnapshot(assets: [fallback], valuations: [])
        #expect(presenter.reconciledTargetOutcome(
            .selected(targetID),
            selectedAssetID: fallback.id,
            in: missingSnapshot
        ) == .unavailable(.missing))
    }

    private func makeAsset(
        id: UUID = UUID(),
        name: String,
        currency: Currency = .cny,
        accountID: UUID? = nil,
        isArchived: Bool = false
    ) throws -> Asset {
        try Asset(
            id: id,
            name: name,
            category: .cash,
            market: .notApplicable,
            currency: currency,
            liquidity: .high,
            accountID: accountID,
            isArchived: isArchived
        )
    }

    private func makeValuation(
        _ asset: Asset,
        amount: Decimal,
        daysAgo: Int = 0
    ) throws -> Valuation {
        try Valuation(
            assetID: asset.id,
            value: Money(amount, currency: asset.currency),
            asOf: referenceDate.addingTimeInterval(TimeInterval(-daysAgo * 86_400)),
            source: "fixture",
            method: .manual
        )
    }

    private func makeSnapshot(
        assets: [Asset],
        valuations: [Valuation],
        accounts: [Account] = []
    ) throws -> LedgerSnapshot {
        try LedgerSnapshot(
            portfolio: Portfolio(assets: assets, valuations: valuations),
            exchangeRateBook: ExchangeRateBook(rates: [], snapshotDate: referenceDate),
            reportingCurrency: .cny,
            accounts: accounts,
            revision: 1,
            updatedAt: referenceDate
        )
    }
}
