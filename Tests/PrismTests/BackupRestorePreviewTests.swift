import Foundation
import Testing
@testable import Prism

@Suite("Backup restore preview")
struct BackupRestorePreviewTests {
    @Test("Summarizes bounded ledger and Account-domain counts")
    func summary() throws {
        let activeInstitution = try Institution(name: "Active institution")
        let archivedInstitution = try Institution(
            name: "Archived institution",
            isArchived: true
        )
        let activeAccount = try account(
            name: "Active account",
            institutionID: activeInstitution.id
        )
        let archivedAccount = try account(
            name: "Archived account",
            institutionID: archivedInstitution.id,
            archived: true
        )
        let activeAsset = try asset(name: "Active", accountID: activeAccount.id)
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
        let effectiveTransfer = try transfer(
            source: activeAccount.id,
            destination: archivedAccount.id
        )
        let voidedTransfer = try transfer(
            source: archivedAccount.id,
            destination: activeAccount.id,
            voided: true
        )
        let reviewSession =
            try FinancialReviewSession(
                period:
                    FinancialReviewPeriod(
                        start: FinancialDate(
                            year: 2023,
                            month: 11,
                            day: 1
                        ),
                        end: FinancialDate(
                            year: 2023,
                            month: 11,
                            day: 30
                        )
                    ),
                initialAccountIDs:
                    [activeAccount.id],
                sourceLedgerRevision: 12,
                status: .paused,
                startedAt: Date(
                    timeIntervalSince1970:
                        1_700_000_000
                )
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
            financialReviewSessionHistory:
                FinancialReviewSessionHistory(
                    sessions: [reviewSession]
                ),
            institutions: [activeInstitution, archivedInstitution],
            accounts: [activeAccount, archivedAccount],
            transfers: [effectiveTransfer, voidedTransfer],
            revision: 12,
            updatedAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let exportedAt = Date(timeIntervalSince1970: 1_800_000_000)
        let firstReport = try advisorReport(
            generatedAt: Date(timeIntervalSince1970: 1_783_987_200),
            id: UUID(uuidString: "d5000000-0000-0000-0000-000000000001")!
        )
        let secondReport = try advisorReport(
            generatedAt: Date(timeIntervalSince1970: 1_784_073_600),
            id: UUID(uuidString: "d5000000-0000-0000-0000-000000000002")!
        )

        let preview = BackupRestorePreview(
            payload: PrismBackupPayload(
                version: 2,
                exportedAt: exportedAt,
                snapshot: snapshot,
                advisorReportHistory: [secondReport, firstReport]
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
        #expect(
            preview.financialReviewSessionCount
                == 1
        )
        #expect(
            preview
                .openFinancialReviewSessionCount
                == 1
        )
        #expect(
            preview
                .completedFinancialReviewSessionCount
                == 0
        )
        #expect(preview.activeInstitutionCount == 1)
        #expect(preview.archivedInstitutionCount == 1)
        #expect(preview.activeAccountCount == 1)
        #expect(preview.archivedAccountCount == 1)
        #expect(preview.assignedAssetCount == 1)
        #expect(preview.unassignedAssetCount == 1)
        #expect(preview.effectiveTransferCount == 1)
        #expect(preview.voidedTransferCount == 1)
        #expect(preview.advisorReportCount == 2)
        #expect(preview.earliestAdvisorReportAt == firstReport.summary.generatedAt)
        #expect(preview.latestAdvisorReportAt == secondReport.summary.generatedAt)
        #expect(preview.rows.map(\.label) == [
            "报告币种", "使用中资产", "已归档资产", "使用中负债",
            "已归档负债", "使用中机构", "已归档机构", "使用中账户",
            "已归档账户", "已归属资产", "未归属资产", "有效转账",
            "已作废转账", "估值记录", "交易记录", "财务目标",
            "财务复核会话", "未完成复核会话", "已完成复核会话", "顾问报告",
            "顾问报告日期范围",
        ])
        #expect(preview.rows.last?.value == "2026-07-14 08:00 – 2026-07-15 08:00")
    }

    private func asset(
        name: String,
        accountID: UUID? = nil,
        archived: Bool = false
    ) throws -> Asset {
        try Asset(
            name: name,
            category: .cash,
            market: .notApplicable,
            currency: .cny,
            liquidity: .high,
            accountID: accountID,
            isArchived: archived
        )
    }

    private func account(
        name: String,
        institutionID: UUID?,
        archived: Bool = false
    ) throws -> Account {
        try Account(
            name: name,
            institutionID: institutionID,
            type: .bank,
            baseCurrency: .cny,
            purpose: .dailySpending,
            accessibility: .immediatelyAvailable,
            isArchived: archived
        )
    }

    private func transfer(
        source: UUID,
        destination: UUID,
        voided: Bool = false
    ) throws -> Transfer {
        try Transfer(
            date: FinancialDate(year: 2026, month: 7, day: 14),
            sourceAccountID: source,
            destinationAccountID: destination,
            sentAmount: Money(100, currency: .cny),
            receivedAmount: Money(100, currency: .cny),
            isVoided: voided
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

    private func advisorReport(
        generatedAt: Date,
        id: UUID
    ) throws -> AdvisorReportHistoryRecord {
        let fixture = try latestAdvisorFixture(generatedAt: generatedAt)
        return try AdvisorReportHistoryRecord(
            id: id,
            origin: .manual,
            report: fixture.1,
            input: fixture.0
        )
    }
}
