import Foundation

struct AccountWorkspaceSummary: Equatable, Sendable {
    let activeAccountCount: Int
    let activeInstitutionCount: Int
    let emptyAccountCount: Int
    let unassignedAssetCount: Int
    let coverage: AccountInsightCoverage?
}

struct AccountWorkspacePresentation: Sendable {
    let summary: AccountWorkspaceSummary
    let visibleAccounts: [Account]
    let matchingInstitutions: [Institution]
    let totalsByAccountID: [UUID: AccountTotal]
    let cashPositionsByAccountID: [UUID: AccountCashPosition]
    let reconciliationRecordsByAccountID: [UUID: [ReconciliationRecord]]
    let securitiesReconciliationRecordsByAccountID:
        [UUID: [SecuritiesReconciliationRecord]]

    static func unassignedAssetSummary(count: Int) -> String {
        "未归属资产 \(count) 项"
    }

    static func partialTotalSummary(_ total: AccountTotal) -> String {
        "部分结果：缺估值 \(total.missingValuationAssetIDs.count) 项，缺汇率 \(total.missingExchangeRateAssetIDs.count) 项。"
    }

    static func activeAssetArchiveBlockReason(count: Int) -> String {
        "该账户仍有 \(count) 项活跃资产，请先将这些资产移出或归档。"
    }
}

enum AccountSearchTarget: Equatable, Sendable {
    case account(UUID)
    case institution(UUID)
}

struct AccountWorkspacePresenter: Sendable {
    func present(
        _ snapshot: LedgerSnapshot,
        query: String,
        focusedInstitutionID: UUID? = nil
    ) -> AccountWorkspacePresentation {
        let activeAccounts = snapshot.accounts.filter { !$0.isArchived }
        let visibleAccounts: [Account]
        let matchingInstitutions: [Institution]
        if let focusedInstitutionID {
            visibleAccounts = activeAccounts.filter {
                $0.institutionID == focusedInstitutionID
            }
            matchingInstitutions = snapshot.institutions.filter {
                $0.id == focusedInstitutionID
            }
        } else {
            visibleAccounts = activeAccounts.filter {
                WorkspaceSearch.matches(query: query, account: $0, in: snapshot)
            }
            if normalizedLedgerName(query).isEmpty {
                matchingInstitutions = []
            } else {
                matchingInstitutions = snapshot.institutions.filter {
                    WorkspaceSearch.matches(query: query, institution: $0)
                }
            }
        }
        let insightsEngine = AccountInsightsEngine()
        let cashPositions = (try? insightsEngine.cashPositions(in: snapshot)) ?? []
        let totalsByAccountID = Dictionary(
            uniqueKeysWithValues: cashPositions.map {
                ($0.accountID, $0.accountTotal)
            }
        )
        let distribution = try? insightsEngine.distribution(in: snapshot)
        let activeAssetCounts = Dictionary(grouping: snapshot.portfolio.activeAssets) {
            $0.accountID
        }

        return AccountWorkspacePresentation(
            summary: AccountWorkspaceSummary(
                activeAccountCount: activeAccounts.count,
                activeInstitutionCount: snapshot.institutions.count { !$0.isArchived },
                emptyAccountCount: activeAccounts.count {
                    activeAssetCounts[$0.id, default: []].isEmpty
                },
                unassignedAssetCount: snapshot.portfolio.activeAssets.count {
                    $0.accountID == nil
                },
                coverage: distribution?.coverage
            ),
            visibleAccounts: visibleAccounts,
            matchingInstitutions: matchingInstitutions,
            totalsByAccountID: totalsByAccountID,
            cashPositionsByAccountID: Dictionary(
                uniqueKeysWithValues: cashPositions.map { ($0.accountID, $0) }
            ),
            reconciliationRecordsByAccountID: Dictionary(
                grouping: snapshot.reconciliationHistory.records,
                by: \.accountID
            ).mapValues {
                $0.sorted {
                    if $0.createdAt != $1.createdAt {
                        return $0.createdAt > $1.createdAt
                    }
                    return $0.id.uuidString < $1.id.uuidString
                }
            },
            securitiesReconciliationRecordsByAccountID: Dictionary(
                grouping:
                    snapshot.securitiesReconciliationHistory.records,
                by: \.accountID
            ).mapValues {
                $0.sorted {
                    if $0.createdAt != $1.createdAt {
                        return $0.createdAt > $1.createdAt
                    }
                    return $0.id.uuidString < $1.id.uuidString
                }
            }
        )
    }

    func reconciledSelection(
        current: UUID?,
        visibleAccounts: [Account]
    ) -> UUID? {
        if let current, visibleAccounts.contains(where: { $0.id == current }) {
            return current
        }
        return visibleAccounts.first?.id
    }

    func selection(
        for target: AccountSearchTarget,
        in presentation: AccountWorkspacePresentation
    ) -> UUID? {
        switch target {
        case .account(let accountID):
            return presentation.visibleAccounts.first {
                $0.id == accountID
            }?.id
        case .institution(let institutionID):
            return presentation.visibleAccounts.first {
                $0.institutionID == institutionID
            }?.id
        }
    }

    func resolveTarget(
        id: UUID,
        in snapshot: LedgerSnapshot,
        currentQuery: String
    ) -> LedgerTargetResolution {
        let presentation = present(snapshot, query: currentQuery)
        return LedgerWorkspaceNavigator().resolveTarget(
            id: id,
            mode: .accounts,
            entries: snapshot.accounts.map {
                LedgerWorkspaceEntry(
                    id: $0.id,
                    name: $0.name,
                    isArchived: $0.isArchived
                )
            },
            visibleIDs: presentation.visibleAccounts.map(\.id),
            currentQuery: currentQuery
        )
    }

    func reconciledTargetOutcome(
        _ outcome: LedgerTargetOutcome?,
        selectedID: UUID?,
        in snapshot: LedgerSnapshot
    ) -> LedgerTargetOutcome? {
        LedgerWorkspaceNavigator().reconciledTargetOutcome(
            outcome,
            currentMode: .accounts,
            selectedID: selectedID,
            entries: snapshot.accounts.map {
                LedgerWorkspaceEntry(
                    id: $0.id,
                    name: $0.name,
                    isArchived: $0.isArchived
                )
            }
        )
    }
}
