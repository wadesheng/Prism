import Foundation
import Testing
@testable import Prism

@Suite("Deterministic financial reminder engine")
struct FinancialReminderEngineTests {
    private let referenceDate = Date(timeIntervalSince1970: 1_783_756_800) // 2026-07-11 UTC
    private let utc = TimeZone(secondsFromGMT: 0)!

    @Test("Asset attention dates round-trip and older ledgers decode without them")
    func assetDateCompatibility() throws {
        let maturity = try FinancialDate(year: 2026, month: 7, day: 20)
        let renewal = try FinancialDate(year: 2026, month: 8, day: 1)
        let asset = try Asset(
            name: "稳健理财",
            category: .wealthManagement,
            market: .notApplicable,
            currency: .cny,
            liquidity: .medium,
            maturityDate: maturity,
            renewalDate: renewal
        )
        let encoded = try JSONEncoder().encode(asset)
        let decoded = try JSONDecoder().decode(Asset.self, from: encoded)
        #expect(decoded.maturityDate == maturity)
        #expect(decoded.renewalDate == renewal)

        var object = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        object.removeValue(forKey: "maturityDate")
        object.removeValue(forKey: "renewalDate")
        let legacy = try JSONSerialization.data(withJSONObject: object)
        let legacyDecoded = try JSONDecoder().decode(Asset.self, from: legacy)
        #expect(legacyDecoded.maturityDate == nil)
        #expect(legacyDecoded.renewalDate == nil)
    }

    @Test("Maturity and renewal reminders honor day boundaries and archive state")
    func attentionDateBoundaries() throws {
        let dueSoon = try Asset(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
            name: "30 天理财",
            category: .wealthManagement,
            market: .notApplicable,
            currency: .cny,
            liquidity: .medium,
            maturityDate: try FinancialDate(year: 2026, month: 8, day: 10)
        )
        let insurance = try Asset(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!,
            name: "长期保障",
            category: .insuranceCashValue,
            market: .notApplicable,
            currency: .cny,
            liquidity: .low,
            renewalDate: try FinancialDate(year: 2026, month: 7, day: 11)
        )
        let outsideWindow = try Asset(
            name: "远期存款",
            category: .deposit,
            market: .notApplicable,
            currency: .cny,
            liquidity: .medium,
            maturityDate: try FinancialDate(year: 2026, month: 8, day: 11)
        )
        let archived = try Asset(
            name: "已归档保单",
            category: .insuranceCashValue,
            market: .notApplicable,
            currency: .cny,
            liquidity: .low,
            renewalDate: try FinancialDate(year: 2026, month: 7, day: 12),
            isArchived: true
        )
        let ledger = try makeLedger(assets: [outsideWindow, archived, dueSoon, insurance])

        let reminders = FinancialReminderEngine().evaluate(
            ledger: ledger,
            referenceDate: referenceDate,
            timeZone: utc
        )

        let attentionReminders = reminders.filter {
            $0.kind == .insuranceRenewal || $0.kind == .assetMaturity
        }
        #expect(attentionReminders.map(\.kind) == [.insuranceRenewal, .assetMaturity])
        #expect(attentionReminders.map(\.entityID) == [insurance.id, dueSoon.id])
        #expect(reminders.map(\.id).count == Set(reminders.map(\.id)).count)
    }

    @Test("Underfunded goals and stale evidence create review reminders without price prompts")
    func goalAndStaleEvidence() throws {
        let asset = try Asset(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000010")!,
            name: "指数基金",
            category: .fund,
            market: .mainlandChina,
            currency: .cny,
            liquidity: .low
        )
        let stale = try Valuation(
            assetID: asset.id,
            value: try Money(120_000, currency: .cny),
            asOf: referenceDate.addingTimeInterval(-31 * 86_400),
            source: "手动",
            method: .manual
        )
        let goal = try FinancialGoal(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000011")!,
            name: "装修准备",
            kind: .majorPurchase,
            targetAmount: try Money(100_000, currency: .cny),
            preparedAmount: try Money(40_000, currency: .cny),
            targetDate: try FinancialDate(year: 2026, month: 7, day: 25),
            priority: .high,
            acceptableDelayDays: 0
        )
        let emergencyGoal = try FinancialGoal(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000012")!,
            name: "应急金",
            kind: .emergencyFund,
            targetAmount: Money(60_000, currency: .cny),
            preparedAmount: Money(10_000, currency: .cny),
            targetDate: FinancialDate(year: 2027, month: 1, day: 1),
            priority: .critical,
            acceptableDelayDays: 0
        )
        let state = try AnalysisInputState(goals: [goal, emergencyGoal])
        let ledger = try makeLedger(
            assets: [asset],
            valuations: [stale],
            analysisInputState: state
        )

        let reminders = FinancialReminderEngine().evaluate(
            ledger: ledger,
            referenceDate: referenceDate,
            timeZone: utc
        )

        #expect(reminders.contains { $0.kind == .goalReview && $0.entityID == goal.id })
        #expect(reminders.contains {
            $0.kind == .emergencyFund && $0.entityID == emergencyGoal.id
        })
        #expect(reminders.contains { $0.kind == .staleData && $0.entityID == asset.id })
        #expect(!reminders.contains { $0.title.contains("涨") || $0.title.contains("跌") })

        let completionItems =
            DataCompletionPresenter().items(
                for: ledger,
                referenceDate:
                    referenceDate
            )
        let deduplicated =
            AttentionItemDeduplicator
                .reminders(
                    reminders,
                    dataCompletionItems:
                        completionItems
                )
        #expect(
            !deduplicated.contains {
                $0.kind == .staleData
                    && $0.entityID
                        == asset.id
            }
        )
        #expect(
            deduplicated.contains {
                $0.kind == .goalReview
                    && $0.entityID
                        == goal.id
            }
        )
    }

    @Test("Existing health and allocation engines provide evidence-backed reminders")
    func analysisSignals() throws {
        let cash = try Asset(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000020")!,
            name: "活期",
            category: .cash,
            market: .notApplicable,
            currency: .cny,
            liquidity: .high
        )
        let stock = try Asset(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000021")!,
            name: "长期权益",
            category: .stock,
            market: .mainlandChina,
            currency: .cny,
            liquidity: .low
        )
        let valuations = try [
            Valuation(
                assetID: cash.id,
                value: Money(10_000, currency: .cny),
                asOf: referenceDate,
                source: "手动",
                method: .manual
            ),
            Valuation(
                assetID: stock.id,
                value: Money(90_000, currency: .cny),
                asOf: referenceDate,
                source: "手动",
                method: .manual
            )
        ]
        let zero = try Money(0, currency: .cny)
        let cashFlow = try CashFlowProfile(
            currency: .cny,
            stableMonthlyIncome: Money(20_000, currency: .cny),
            variableMonthlyIncome: zero,
            necessaryFixedMonthlyExpenses: Money(10_000, currency: .cny),
            discretionaryFixedMonthlyExpenses: zero,
            necessaryVariableMonthlyExpenses: zero,
            discretionaryVariableMonthlyExpenses: zero,
            monthlyDebtPayments: zero,
            asOf: referenceDate
        )
        let policy = try AllocationPolicy(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000022")!,
            effectiveAt: referenceDate,
            ranges: [
                CategoryAllocationRange(
                    category: .cash,
                    minimumWeight: Decimal(string: "0.3")!,
                    targetWeight: Decimal(string: "0.4")!,
                    maximumWeight: Decimal(string: "0.5")!
                ),
                CategoryAllocationRange(
                    category: .stock,
                    minimumWeight: Decimal(string: "0.5")!,
                    targetWeight: Decimal(string: "0.6")!,
                    maximumWeight: Decimal(string: "0.7")!
                )
            ]
        )
        let state = try AnalysisInputState(
            cashFlowProfile: cashFlow,
            allocationPolicy: policy
        )
        let ledger = try makeLedger(
            assets: [cash, stock],
            valuations: valuations,
            analysisInputState: state
        )

        let reminders = FinancialReminderEngine().evaluate(
            ledger: ledger,
            referenceDate: referenceDate,
            timeZone: utc
        )

        #expect(reminders.contains { $0.kind == .emergencyFund })
        #expect(reminders.filter { $0.kind == .allocationBoundary }.count == 2)
        #expect(reminders.filter { $0.kind == .allocationBoundary }.allSatisfy {
            $0.entityID == policy.id && $0.detail.contains("复核")
        })
    }

    @Test("Reminder output is bounded and deterministically ordered")
    func boundedOutput() throws {
        let due = try FinancialDate(year: 2026, month: 7, day: 12)
        let assets = try (0..<600).map { index in
            try Asset(
                id: UUID(uuidString: String(
                    format: "00000000-0000-0000-0001-%012d",
                    index
                ))!,
                name: "理财 \(index)",
                category: .wealthManagement,
                market: .notApplicable,
                currency: .cny,
                liquidity: .medium,
                maturityDate: due
            )
        }
        let ledger = try makeLedger(assets: assets)
        let engine = FinancialReminderEngine()

        let first = engine.evaluate(
            ledger: ledger,
            referenceDate: referenceDate,
            timeZone: utc
        )
        let second = engine.evaluate(
            ledger: ledger,
            referenceDate: referenceDate,
            timeZone: utc
        )

        #expect(first.count == FinancialReminderEngine.maximumReminderCount)
        #expect(first == second)
        #expect(first.map(\.id) == first.map(\.id).sorted())
    }

    @Test("Action plans remind at review boundaries and require reconfirmation after policy changes")
    func actionPlanReminders() throws {
        let dueAtBoundary = try makeActionPlanLedger(
            reviewDate: FinancialDate(year: 2026, month: 8, day: 10)
        )
        let boundary = FinancialReminderEngine().evaluate(
            ledger: dueAtBoundary,
            referenceDate: referenceDate,
            timeZone: utc
        )
        #expect(boundary.contains { $0.kind == .actionPlanReview })

        let outside = try makeActionPlanLedger(
            reviewDate: FinancialDate(year: 2026, month: 8, day: 11)
        )
        #expect(!FinancialReminderEngine().evaluate(
            ledger: outside,
            referenceDate: referenceDate,
            timeZone: utc
        ).contains { $0.kind == .actionPlanReview })

        let incompatible = try makeActionPlanLedger(
            reviewDate: FinancialDate(year: 2026, month: 8, day: 11),
            replacePolicyAfterCreation: true
        )
        #expect(FinancialReminderEngine().evaluate(
            ledger: incompatible,
            referenceDate: referenceDate,
            timeZone: utc
        ).contains { $0.kind == .actionPlanReconfirmation })

        let archived = try makeActionPlanLedger(
            reviewDate: FinancialDate(year: 2026, month: 7, day: 11),
            archivedAt: referenceDate
        )
        #expect(!FinancialReminderEngine().evaluate(
            ledger: archived,
            referenceDate: referenceDate,
            timeZone: utc
        ).contains { reminder in
            reminder.kind == .actionPlanReview || reminder.kind == .actionPlanReconfirmation
        })
    }

    private func makeLedger(
        assets: [Asset],
        valuations: [Valuation] = [],
        analysisInputState: AnalysisInputState = .empty,
        actionPlanHistory: ActionPlanHistory = .empty
    ) throws -> LedgerSnapshot {
        try LedgerSnapshot(
            portfolio: Portfolio(assets: assets, valuations: valuations),
            exchangeRateBook: ExchangeRateBook(rates: [], snapshotDate: referenceDate),
            reportingCurrency: .cny,
            analysisInputState: analysisInputState,
            actionPlanHistory: actionPlanHistory,
            revision: 1,
            updatedAt: referenceDate
        )
    }

    private func makeActionPlanLedger(
        reviewDate: FinancialDate,
        replacePolicyAfterCreation: Bool = false,
        archivedAt: Date? = nil
    ) throws -> LedgerSnapshot {
        let cash = try Asset(
            name: "现金",
            category: .cash,
            market: .notApplicable,
            currency: .cny,
            liquidity: .high
        )
        let stock = try Asset(
            name: "权益",
            category: .stock,
            market: .mainlandChina,
            currency: .cny,
            liquidity: .low
        )
        let valuations = try [
            Valuation(
                assetID: cash.id,
                value: Money(20_000, currency: .cny),
                asOf: referenceDate,
                source: "手动",
                method: .manual
            ),
            Valuation(
                assetID: stock.id,
                value: Money(80_000, currency: .cny),
                asOf: referenceDate,
                source: "手动",
                method: .manual
            ),
        ]
        let ranges = try [
            CategoryAllocationRange(
                category: .cash,
                minimumWeight: Decimal(string: "0.3")!,
                targetWeight: Decimal(string: "0.4")!,
                maximumWeight: Decimal(string: "0.5")!
            ),
            CategoryAllocationRange(
                category: .stock,
                minimumWeight: Decimal(string: "0.5")!,
                targetWeight: Decimal(string: "0.6")!,
                maximumWeight: Decimal(string: "0.7")!
            ),
        ]
        let policy = try AllocationPolicy(effectiveAt: referenceDate, ranges: ranges)
        let base = try makeLedger(
            assets: [cash, stock],
            valuations: valuations,
            analysisInputState: AnalysisInputState(allocationPolicy: policy)
        )
        let proposal = try ActionPlanProposalBuilder(timeZone: utc).build(
            ledger: base,
            referenceDate: referenceDate
        )
        let targetDate = try FinancialDate(year: 2026, month: 9, day: 1)
        let tasks = try proposal.tasks.map { proposed in
            try ActionPlanTask(
                id: UUID(),
                categorySnapshot: proposed.categorySnapshot,
                priority: proposed.priority,
                status: .pending,
                statusUpdatedAt: referenceDate,
                targetDate: targetDate,
                reviewDate: reviewDate
            )
        }
        let plan = try ActionPlan(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000009001")!,
            title: "季度配置复核",
            createdAt: referenceDate,
            targetDate: targetDate,
            reviewDate: reviewDate,
            sourceLedgerRevision: base.revision,
            reportingCurrency: .cny,
            formulaVersion: proposal.formulaVersion,
            allocationPolicyID: policy.id,
            proposalFingerprint: proposal.fingerprint,
            dataQuality: proposal.dataQuality,
            dataGaps: proposal.dataGaps,
            tasks: tasks,
            reviews: [],
            archivedAt: archivedAt
        )
        let activePolicy = replacePolicyAfterCreation
            ? try AllocationPolicy(effectiveAt: referenceDate, ranges: ranges)
            : policy
        return try makeLedger(
            assets: [cash, stock],
            valuations: valuations,
            analysisInputState: AnalysisInputState(allocationPolicy: activePolicy),
            actionPlanHistory: ActionPlanHistory(plans: [plan])
        )
    }
}
