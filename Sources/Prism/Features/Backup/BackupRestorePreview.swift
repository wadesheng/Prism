import Foundation

struct BackupRestoreSummaryRow: Equatable, Identifiable, Sendable {
    let id: String
    let label: String
    let value: String
}

struct BackupRestorePreview: Equatable, Sendable {
    let exportedAt: Date
    let sourceRevision: Int
    let sourceUpdatedAt: Date
    let reportingCurrency: Currency
    let activeAssetCount: Int
    let archivedAssetCount: Int
    let activeLiabilityCount: Int
    let archivedLiabilityCount: Int
    let activeInstitutionCount: Int
    let archivedInstitutionCount: Int
    let activeAccountCount: Int
    let archivedAccountCount: Int
    let assignedAssetCount: Int
    let unassignedAssetCount: Int
    let effectiveTransferCount: Int
    let voidedTransferCount: Int
    let valuationCount: Int
    let transactionCount: Int
    let goalCount: Int

    init(payload: PrismBackupPayload) {
        let snapshot = payload.snapshot
        exportedAt = payload.exportedAt
        sourceRevision = snapshot.revision
        sourceUpdatedAt = snapshot.updatedAt
        reportingCurrency = snapshot.reportingCurrency
        activeAssetCount = snapshot.portfolio.assets.count { !$0.isArchived }
        archivedAssetCount = snapshot.portfolio.assets.count { $0.isArchived }
        activeLiabilityCount = snapshot.portfolio.liabilities.count { !$0.isArchived }
        archivedLiabilityCount = snapshot.portfolio.liabilities.count { $0.isArchived }
        activeInstitutionCount = snapshot.institutions.count { !$0.isArchived }
        archivedInstitutionCount = snapshot.institutions.count { $0.isArchived }
        activeAccountCount = snapshot.accounts.count { !$0.isArchived }
        archivedAccountCount = snapshot.accounts.count { $0.isArchived }
        assignedAssetCount = snapshot.portfolio.assets.count { $0.accountID != nil }
        unassignedAssetCount = snapshot.portfolio.assets.count { $0.accountID == nil }
        effectiveTransferCount = snapshot.transfers.count { !$0.isVoided }
        voidedTransferCount = snapshot.transfers.count { $0.isVoided }
        valuationCount = snapshot.portfolio.valuations.count
        transactionCount = snapshot.analysisInputState.transactions.count
        goalCount = snapshot.analysisInputState.goals.count
    }

    var rows: [BackupRestoreSummaryRow] {
        [
            BackupRestoreSummaryRow(
                id: "currency",
                label: "报告币种",
                value: reportingCurrency.isoCode
            ),
            countRow(id: "active-assets", label: "使用中资产", value: activeAssetCount),
            countRow(id: "archived-assets", label: "已归档资产", value: archivedAssetCount),
            countRow(
                id: "active-liabilities",
                label: "使用中负债",
                value: activeLiabilityCount
            ),
            countRow(
                id: "archived-liabilities",
                label: "已归档负债",
                value: archivedLiabilityCount
            ),
            countRow(
                id: "active-institutions",
                label: "使用中机构",
                value: activeInstitutionCount
            ),
            countRow(
                id: "archived-institutions",
                label: "已归档机构",
                value: archivedInstitutionCount
            ),
            countRow(id: "active-accounts", label: "使用中账户", value: activeAccountCount),
            countRow(
                id: "archived-accounts",
                label: "已归档账户",
                value: archivedAccountCount
            ),
            countRow(id: "assigned-assets", label: "已归属资产", value: assignedAssetCount),
            countRow(
                id: "unassigned-assets",
                label: "未归属资产",
                value: unassignedAssetCount
            ),
            countRow(
                id: "effective-transfers",
                label: "有效转账",
                value: effectiveTransferCount
            ),
            countRow(
                id: "voided-transfers",
                label: "已作废转账",
                value: voidedTransferCount
            ),
            countRow(id: "valuations", label: "估值记录", value: valuationCount),
            countRow(id: "transactions", label: "交易记录", value: transactionCount),
            countRow(id: "goals", label: "财务目标", value: goalCount),
        ]
    }

    private func countRow(
        id: String,
        label: String,
        value: Int
    ) -> BackupRestoreSummaryRow {
        BackupRestoreSummaryRow(
            id: id,
            label: label,
            value: value.formatted(.number.grouping(.automatic))
        )
    }
}
