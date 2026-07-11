import Foundation
import Testing
@testable import Prism

private struct ActionPlanFixedClock: AppClock {
    let date: Date
    func now() -> Date { date }
}

private actor ActionPlanRepository: LedgerRepository {
    private var current: LedgerSnapshot
    private var saved: [LedgerSnapshot] = []
    private var shouldFail = false

    init(_ snapshot: LedgerSnapshot) { current = snapshot }

    func load() async throws -> LedgerSnapshot { current }

    func save(_ snapshot: LedgerSnapshot, expectedRevision: Int) async throws {
        guard !shouldFail else { throw LedgerRepositoryError.saveFailed }
        guard expectedRevision == current.revision else {
            throw LedgerRepositoryError.staleRevision(
                current: current.revision,
                attempted: expectedRevision
            )
        }
        current = snapshot
        saved.append(snapshot)
    }

    func saveCount() -> Int { saved.count }
    func failSaves() { shouldFail = true }
}

@Suite("Atomic action plan store")
struct ActionPlanStoreTests {
    private let referenceDate = Date(timeIntervalSince1970: 1_783_843_200)
    private let utc = TimeZone(secondsFromGMT: 0)!

    @Test("Legacy ledgers decode with empty plan history")
    func legacyLedgerFallback() throws {
        let ledger = try makeLedger()
        let data = try JSONEncoder().encode(ledger)
        var object = try #require(
            JSONSerialization.jsonObject(with: data) as? [String: Any]
        )
        object.removeValue(forKey: "actionPlanHistory")
        let legacy = try JSONDecoder().decode(
            LedgerSnapshot.self,
            from: JSONSerialization.data(withJSONObject: object)
        )
        #expect(legacy.actionPlanHistory == .empty)
    }

    @Test("Confirming a live proposal saves once and ordinary mutations preserve history")
    @MainActor
    func confirmAndPreserve() async throws {
        let ledger = try makeLedger()
        let proposal = try ActionPlanProposalBuilder(timeZone: utc).build(
            ledger: ledger,
            referenceDate: referenceDate
        )
        let repository = ActionPlanRepository(ledger)
        let store = AppStore(
            repository: repository,
            clock: ActionPlanFixedClock(date: referenceDate.addingTimeInterval(120))
        )
        await store.load()
        let targetDate = try FinancialDate(year: 2026, month: 8, day: 10)
        let reviewDate = try FinancialDate(year: 2026, month: 7, day: 25)

        #expect(await store.confirmActionPlan(
            proposalFingerprint: proposal.fingerprint,
            title: "复核资产配置",
            targetDate: targetDate,
            reviewDate: reviewDate,
            at: referenceDate,
            timeZone: utc
        ))
        #expect(store.snapshot?.actionPlanHistory.plans.count == 1)
        #expect(await repository.saveCount() == 1)
        #expect(await store.confirmActionPlan(
            proposalFingerprint: proposal.fingerprint,
            title: "不会重复保存",
            targetDate: targetDate,
            reviewDate: reviewDate,
            at: referenceDate,
            timeZone: utc
        ))
        #expect(await repository.saveCount() == 1)

        let extra = try Asset(
            name: "备用现金",
            category: .cash,
            market: .notApplicable,
            currency: .cny,
            liquidity: .high
        )
        await store.addAsset(extra)
        #expect(store.snapshot?.actionPlanHistory.plans.count == 1)
        #expect(await repository.saveCount() == 2)
    }

    @Test("Status, review, and archive are atomic; stale proposals do not save")
    @MainActor
    func lifecycleOperations() async throws {
        let ledger = try makeLedger()
        let proposal = try ActionPlanProposalBuilder(timeZone: utc).build(
            ledger: ledger,
            referenceDate: referenceDate
        )
        let repository = ActionPlanRepository(ledger)
        let store = AppStore(
            repository: repository,
            clock: ActionPlanFixedClock(date: referenceDate.addingTimeInterval(300))
        )
        await store.load()
        let targetDate = try FinancialDate(year: 2026, month: 8, day: 10)
        let reviewDate = try FinancialDate(year: 2026, month: 7, day: 25)
        #expect(await store.confirmActionPlan(
            proposalFingerprint: proposal.fingerprint,
            title: "复核资产配置",
            targetDate: targetDate,
            reviewDate: reviewDate,
            at: referenceDate,
            timeZone: utc
        ))
        let plan = try #require(store.snapshot?.actionPlanHistory.plans.first)
        let task = try #require(plan.tasks.first)

        #expect(await store.updateActionPlanTaskStatus(
            planID: plan.id,
            taskID: task.id,
            status: .inProgress,
            at: referenceDate.addingTimeInterval(60)
        ))
        #expect(await store.recordActionPlanReview(
            planID: plan.id,
            at: referenceDate.addingTimeInterval(180),
            timeZone: utc
        ))
        #expect(await store.archiveActionPlan(
            id: plan.id,
            at: referenceDate.addingTimeInterval(240)
        ))
        #expect(await repository.saveCount() == 4)
        #expect(store.snapshot?.actionPlanHistory.plans.first?.reviews.count == 1)
        #expect(store.snapshot?.actionPlanHistory.plans.first?.archivedAt != nil)

        #expect(await store.confirmActionPlan(
            proposalFingerprint: "stale-fingerprint",
            title: "过期提案",
            targetDate: targetDate,
            reviewDate: reviewDate,
            at: referenceDate.addingTimeInterval(250),
            timeZone: utc
        ) == false)
        #expect(await repository.saveCount() == 4)
    }

    private func makeLedger() throws -> LedgerSnapshot {
        let cash = try Asset(
            id: UUID(uuidString: "81000000-0000-0000-0000-000000000001")!,
            name: "现金",
            category: .cash,
            market: .notApplicable,
            currency: .cny,
            liquidity: .high
        )
        let stock = try Asset(
            id: UUID(uuidString: "81000000-0000-0000-0000-000000000002")!,
            name: "权益",
            category: .stock,
            market: .mainlandChina,
            currency: .cny,
            liquidity: .low
        )
        let policy = try AllocationPolicy(
            id: UUID(uuidString: "82000000-0000-0000-0000-000000000001")!,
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
                ),
            ]
        )
        return try LedgerSnapshot(
            portfolio: Portfolio(
                assets: [cash, stock],
                valuations: [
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
            ),
            exchangeRateBook: ExchangeRateBook(rates: [], snapshotDate: referenceDate),
            reportingCurrency: .cny,
            analysisInputState: AnalysisInputState(allocationPolicy: policy),
            revision: 12,
            updatedAt: referenceDate
        )
    }
}
