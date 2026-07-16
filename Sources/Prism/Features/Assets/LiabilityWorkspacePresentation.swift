import Foundation

enum LiabilityWorkspaceTotal: Equatable, Sendable {
    case available(Money)
    case unavailable
}

struct LiabilityWorkspaceSummary: Equatable, Sendable {
    let activeLiabilityCount: Int
    let total: LiabilityWorkspaceTotal
    let missingExchangeRateCount: Int
}

struct LiabilityWorkspacePresentation: Equatable, Sendable {
    let summary: LiabilityWorkspaceSummary
    let visibleLiabilities: [Liability]
}

struct LiabilityWorkspacePresenter: Sendable {
    func present(
        _ snapshot: LedgerSnapshot,
        query: String
    ) -> LiabilityWorkspacePresentation {
        let activeLiabilities = snapshot.portfolio.activeLiabilities
        let visibleLiabilities = activeLiabilities.filter {
            WorkspaceSearch.matches(
                query: query,
                fields: [$0.name, $0.kind.displayName, $0.kind.rawValue]
            )
        }
        let total: LiabilityWorkspaceTotal
        if let value = try? snapshot.portfolio.liabilitiesTotal(
            in: snapshot.reportingCurrency,
            using: snapshot.exchangeRateBook
        ) {
            total = .available(value)
        } else {
            total = .unavailable
        }
        var missingExchangeRateCount = 0
        for liability in activeLiabilities {
            do {
                _ = try snapshot.exchangeRateBook.convert(
                    liability.balance,
                    to: snapshot.reportingCurrency
                )
            } catch ExchangeRateBookError.missingRate {
                missingExchangeRateCount += 1
            } catch {
                continue
            }
        }

        return LiabilityWorkspacePresentation(
            summary: LiabilityWorkspaceSummary(
                activeLiabilityCount: activeLiabilities.count,
                total: total,
                missingExchangeRateCount: missingExchangeRateCount
            ),
            visibleLiabilities: visibleLiabilities
        )
    }

    func reconciledSelection(
        current: UUID?,
        visibleLiabilities: [Liability]
    ) -> UUID? {
        if let current, visibleLiabilities.contains(where: { $0.id == current }) {
            return current
        }
        return visibleLiabilities.first?.id
    }

    func resolveTarget(
        id: UUID,
        in snapshot: LedgerSnapshot,
        currentQuery: String
    ) -> LedgerTargetResolution {
        let presentation = present(snapshot, query: currentQuery)
        return LedgerWorkspaceNavigator().resolveTarget(
            id: id,
            mode: .liabilities,
            entries: snapshot.portfolio.liabilities.map {
                LedgerWorkspaceEntry(
                    id: $0.id,
                    name: $0.name,
                    isArchived: $0.isArchived
                )
            },
            visibleIDs: presentation.visibleLiabilities.map(\.id),
            currentQuery: currentQuery
        )
    }
}
