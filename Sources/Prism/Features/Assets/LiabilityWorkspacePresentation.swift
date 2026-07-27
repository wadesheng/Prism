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
    let observationsByLiabilityID: [UUID: [LiabilityBalanceObservation]]
    let reconciliationRecordsByLiabilityID:
        [UUID: [LiabilityReconciliationRecord]]
    let reconciliationStatusByRecordID:
        [UUID: ReconciliationStatus]
    let effectiveObservationIDByLiabilityID: [UUID: UUID]
    let reviewCadenceByLiabilityID: [UUID: ReviewCadence]
}

struct LiabilityWorkspacePresenter: Sendable {
    func present(
        _ snapshot: LedgerSnapshot,
        query: String
    ) -> LiabilityWorkspacePresentation {
        let activeLiabilities = snapshot.portfolio.activeLiabilities
        let visibleLiabilities = activeLiabilities.filter { liability in
            let observationFields = snapshot.liabilityBalanceHistory
                .observations(for: liability.id)
                .flatMap {
                    [
                        LiabilityWorkspacePresenter.date($0.asOf),
                        NSDecimalNumber(decimal: $0.balance.amount).stringValue,
                        $0.balance.currency.rawValue,
                        $0.sourceLabel ?? "",
                    ]
                }
            let reconciliationFields = snapshot
                .liabilityBalanceHistory.reconciliationRecords
                .filter { $0.liabilityID == liability.id }
                .flatMap { record in
                    let status = snapshot
                        .reconciliationWorkflowHistory.status(
                            for: record.id
                        ) ?? .reconciled
                    let observationDate = snapshot
                        .liabilityBalanceHistory.observations.first {
                            $0.id == record.observationID
                        }.map {
                            LiabilityWorkspacePresenter.date(
                                $0.asOf
                            )
                        } ?? ""
                    return [
                        status.rawValue,
                        status.displayName,
                        record.id.uuidString,
                        observationDate,
                    ] + WorkspaceSearch.workflowFields(
                        recordID: record.id,
                        in: snapshot
                    )
                }
            return WorkspaceSearch.matches(
                query: query,
                fields: [
                    liability.name,
                    liability.kind.displayName,
                    liability.kind.rawValue,
                    snapshot.reviewCadence(for: liability).rawValue,
                    snapshot.reviewCadence(for: liability).displayName,
                ] + observationFields
                    + reconciliationFields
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
            visibleLiabilities: visibleLiabilities,
            observationsByLiabilityID: Dictionary(
                grouping: snapshot.liabilityBalanceHistory.observations,
                by: \.liabilityID
            ).mapValues {
                Array($0.sorted(by: liabilityObservationPrecedes).reversed())
            },
            reconciliationRecordsByLiabilityID: Dictionary(
                grouping:
                    snapshot.liabilityBalanceHistory
                        .reconciliationRecords,
                by: \.liabilityID
            ).mapValues {
                Array($0.reversed())
            },
            reconciliationStatusByRecordID: Dictionary(
                uniqueKeysWithValues:
                    snapshot.liabilityBalanceHistory
                        .reconciliationRecords.map {
                            (
                                $0.id,
                                snapshot
                                    .reconciliationWorkflowHistory
                                    .status(for: $0.id)
                                    ?? .reconciled
                            )
                        }
            ),
            effectiveObservationIDByLiabilityID: Dictionary(
                uniqueKeysWithValues:
                    activeLiabilities.compactMap {
                        liability in
                        snapshot.liabilityBalanceHistory
                            .effectiveObservation(
                                for: liability.id,
                                workflowHistory:
                                    snapshot
                                        .reconciliationWorkflowHistory
                            ).map {
                                (liability.id, $0.id)
                            }
                    }
            ),
            reviewCadenceByLiabilityID: Dictionary(
                uniqueKeysWithValues: activeLiabilities.map {
                    ($0.id, snapshot.reviewCadence(for: $0))
                }
            )
        )
    }

    private static func date(_ value: FinancialDate) -> String {
        String(
            format: "%04d-%02d-%02d",
            value.year,
            value.month,
            value.day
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
