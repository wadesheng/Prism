import Foundation
import Testing
@testable import Prism

@Suite("Backup restore preview")
struct BackupRestorePreviewTests {
    @Test("Summarizes active, archived, valuation and analysis input counts")
    func summary() throws {
        let activeAsset = try asset(name: "Active")
        let archivedAsset = try asset(name: "Archived", archived: true)
        let activeLiability = try liability(name: "Active debt")
        let archivedLiability = try liability(name: "Archived debt", archived: true)
        let valuation = try Valuation(
            assetID: activeAsset.id,
            value: Money(100, currency: .cny),
            asOf: Date(timeIntervalSince1970: 1_700_000_000),
            source: "manual",
            method: .manual
        )
        let transaction = try PositionTransaction(
            assetID: activeAsset.id,
            tradeDate: FinancialDate(year: 2024, month: 1, day: 1),
            sameDayOrder: 0,
            kind: .fee(amount: Money(1, currency: .cny))
        )
        let goal = try FinancialGoal(
            name: "Reserve",
            kind: .emergencyFund,
            targetAmount: Money(1_000, currency: .cny),
            preparedAmount: Money(100, currency: .cny),
            targetDate: FinancialDate(year: 2027, month: 1, day: 1),
            priority: .high,
            acceptableDelayDays: 0
        )
        let snapshot = try LedgerSnapshot(
            portfolio: Portfolio(
                assets: [activeAsset, archivedAsset],
                liabilities: [activeLiability, archivedLiability],
                valuations: [valuation]
            ),
            exchangeRateBook: ExchangeRateBook(
                rates: [],
                snapshotDate: Date(timeIntervalSince1970: 1_700_000_000)
            ),
            reportingCurrency: .cny,
            analysisInputState: AnalysisInputState(
                transactions: [transaction],
                goals: [goal]
            ),
            revision: 12,
            updatedAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let exportedAt = Date(timeIntervalSince1970: 1_800_000_000)

        let preview = BackupRestorePreview(
            payload: PrismBackupPayload(
                version: 1,
                exportedAt: exportedAt,
                snapshot: snapshot
            )
        )

        #expect(preview.exportedAt == exportedAt)
        #expect(preview.sourceRevision == 12)
        #expect(preview.reportingCurrency == .cny)
        #expect(preview.activeAssetCount == 1)
        #expect(preview.archivedAssetCount == 1)
        #expect(preview.activeLiabilityCount == 1)
        #expect(preview.archivedLiabilityCount == 1)
        #expect(preview.valuationCount == 1)
        #expect(preview.transactionCount == 1)
        #expect(preview.goalCount == 1)
        #expect(preview.rows.map(\.label) == [
            "报告币种", "使用中资产", "已归档资产", "使用中负债",
            "已归档负债", "估值记录", "交易记录", "财务目标",
        ])
    }

    private func asset(name: String, archived: Bool = false) throws -> Asset {
        try Asset(
            name: name,
            category: .cash,
            market: .notApplicable,
            currency: .cny,
            liquidity: .high,
            isArchived: archived
        )
    }

    private func liability(name: String, archived: Bool = false) throws -> Liability {
        try Liability(
            name: name,
            kind: .other,
            balance: Money(100, currency: .cny),
            annualInterestRate: 0,
            isArchived: archived
        )
    }
}
