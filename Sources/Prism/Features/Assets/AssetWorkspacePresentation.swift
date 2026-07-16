import Foundation

enum AssetValueCoverage: Equatable, Sendable {
    case unavailable
    case complete(Money)
    case partial(Money)
}

struct AssetWorkspaceSummary: Equatable, Sendable {
    let valueCoverage: AssetValueCoverage
    let activeAssetCount: Int
    let excludedAssetCount: Int
    let unassignedAssetCount: Int
    let staleAssetCount: Int
}

struct AssetWorkspacePresentation: Equatable, Sendable {
    let summary: AssetWorkspaceSummary
    let visibleAssets: [Asset]
}

enum AssetTargetUnavailableReason: Equatable, Sendable {
    case archived(name: String)
    case missing
}

enum AssetTargetOutcome: Equatable, Sendable {
    case selected(UUID)
    case unavailable(AssetTargetUnavailableReason)
}

struct AssetTargetResolution: Equatable, Sendable {
    let query: String
    let selectedAssetID: UUID?
    let outcome: AssetTargetOutcome
}

struct AssetWorkspacePresenter: Sendable {
    let staleAfterDays: Int

    init(staleAfterDays: Int = 30) {
        self.staleAfterDays = max(0, staleAfterDays)
    }

    func present(
        _ snapshot: LedgerSnapshot,
        query: String,
        referenceDate: Date
    ) -> AssetWorkspacePresentation {
        let activeAssets = snapshot.portfolio.activeAssets
        let latestValuations = latestValuations(
            snapshot.portfolio.valuations,
            through: referenceDate
        )
        var coveredValue = Money.zero(currency: snapshot.reportingCurrency)
        var coveredAssetCount = 0
        var staleAssetCount = 0

        for asset in activeAssets {
            guard let valuation = latestValuations[asset.id] else { continue }
            if referenceDate.timeIntervalSince(valuation.asOf)
                > TimeInterval(staleAfterDays) * 86_400 {
                staleAssetCount += 1
            }
            guard let converted = try? snapshot.exchangeRateBook.convert(
                valuation.value,
                to: snapshot.reportingCurrency
            ), let nextValue = try? coveredValue.adding(converted) else { continue }
            coveredValue = nextValue
            coveredAssetCount += 1
        }

        let valueCoverage: AssetValueCoverage
        if coveredAssetCount == 0 {
            valueCoverage = .unavailable
        } else if coveredAssetCount == activeAssets.count {
            valueCoverage = .complete(coveredValue)
        } else {
            valueCoverage = .partial(coveredValue)
        }

        return AssetWorkspacePresentation(
            summary: AssetWorkspaceSummary(
                valueCoverage: valueCoverage,
                activeAssetCount: activeAssets.count,
                excludedAssetCount: activeAssets.count - coveredAssetCount,
                unassignedAssetCount: activeAssets.count { $0.accountID == nil },
                staleAssetCount: staleAssetCount
            ),
            visibleAssets: activeAssets.filter {
                WorkspaceSearch.matches(query: query, asset: $0, in: snapshot)
            }
        )
    }

    func reconciledSelection(
        current: UUID?,
        visibleAssets: [Asset]
    ) -> UUID? {
        guard !visibleAssets.isEmpty else { return nil }
        if let current, visibleAssets.contains(where: { $0.id == current }) {
            return current
        }
        return visibleAssets[0].id
    }

    func resolveTarget(
        id: UUID,
        in snapshot: LedgerSnapshot,
        currentQuery: String
    ) -> AssetTargetResolution {
        if let asset = snapshot.portfolio.activeAssets.first(where: { $0.id == id }) {
            let query = WorkspaceSearch.matches(
                query: currentQuery,
                asset: asset,
                in: snapshot
            ) ? currentQuery : asset.name
            return AssetTargetResolution(
                query: query,
                selectedAssetID: asset.id,
                outcome: .selected(asset.id)
            )
        }

        let fallback = snapshot.portfolio.activeAssets.first {
            WorkspaceSearch.matches(
                query: currentQuery,
                asset: $0,
                in: snapshot
            )
        }?.id
        let reason = snapshot.portfolio.assets
            .first(where: { $0.id == id })
            .map { AssetTargetUnavailableReason.archived(name: $0.name) }
            ?? .missing
        return AssetTargetResolution(
            query: currentQuery,
            selectedAssetID: fallback,
            outcome: .unavailable(reason)
        )
    }

    func latestValuation(
        for assetID: UUID,
        in snapshot: LedgerSnapshot,
        referenceDate: Date
    ) -> Valuation? {
        latestValuations(
            snapshot.portfolio.valuations,
            through: referenceDate
        )[assetID]
    }

    func reconciledTargetOutcome(
        _ outcome: AssetTargetOutcome?,
        selectedAssetID: UUID?,
        in snapshot: LedgerSnapshot
    ) -> AssetTargetOutcome? {
        guard case .selected(let targetID) = outcome else { return outcome }
        if snapshot.portfolio.activeAssets.contains(where: { $0.id == targetID }) {
            return selectedAssetID == targetID ? outcome : nil
        }
        if let archived = snapshot.portfolio.assets.first(where: { $0.id == targetID }) {
            return .unavailable(.archived(name: archived.name))
        }
        return .unavailable(.missing)
    }

    private func latestValuations(
        _ valuations: [Valuation],
        through referenceDate: Date
    ) -> [UUID: Valuation] {
        valuations
            .filter { $0.asOf <= referenceDate }
            .reduce(into: [:]) { latest, valuation in
                if let existing = latest[valuation.assetID],
                   existing.asOf >= valuation.asOf {
                    return
                }
                latest[valuation.assetID] = valuation
            }
    }
}
