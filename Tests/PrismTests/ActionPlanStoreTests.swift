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
        let withPlan = try #require(store.snapshot)
        #expect(throws: LedgerSnapshotError.invalidActionPlanHistory) {
            try LedgerSnapshot(
                portfolio: withPlan.portfolio,
                exchangeRateBook: withPlan.exchangeRateBook,
                reportingCurrency: withPlan.reportingCurrency,
                analysisInputState: withPlan.analysisInputState,
                importHistory: withPlan.importHistory,
                reportHistory: withPlan.reportHistory,
                actionPlanHistory: withPlan.actionPlanHistory,
                revision: 0,
                updatedAt: withPlan.updatedAt
            )
        }
        #expect(throws: LedgerSnapshotError.invalidActionPlanHistory) {
            try LedgerSnapshot(
                portfolio: withPlan.portfolio,
                exchangeRateBook: withPlan.exchangeRateBook,
                reportingCurrency: withPlan.reportingCurrency,
                analysisInputState: withPlan.analysisInputState,
                importHistory: withPlan.importHistory,
                reportHistory: withPlan.reportHistory,
                actionPlanHistory: withPlan.actionPlanHistory,
                revision: withPlan.revision,
                updatedAt: referenceDate.addingTimeInterval(-1)
            )
        }
        let backup = PrismBackupService(iterations: 100_000)
        let sealed = try backup.seal(
            snapshot: withPlan,
            passphrase: "correct horse battery staple",
            exportedAt: referenceDate
        )
        #expect(try backup.open(
            sealed,
            passphrase: "correct horse battery staple"
        ).snapshot.actionPlanHistory == withPlan.actionPlanHistory)
        let readable = ReadableLedgerExportService()
        #expect(try readable.decodeJSON(readable.json(
            snapshot: withPlan,
            advisorReportHistory: [],
            exportedAt: referenceDate
        )).snapshot.actionPlanHistory == withPlan.actionPlanHistory)
        let csvText = try #require(String(
            data: readable.csv(snapshot: withPlan),
            encoding: .utf8
        ))
        let completeRow = try #require(
            CSVParser().parse(csvText).first { $0.fields.first == "completeSnapshot" }
        )
        let detailsIndex = try #require(
            ReadableLedgerExportService.csvHeaders.firstIndex(of: "detailsJSON")
        )
        #expect(try readable.decodeSnapshotJSON(
            Data(completeRow.fields[detailsIndex].utf8)
        ).actionPlanHistory == withPlan.actionPlanHistory)

        let lowRevision = try LedgerSnapshot(
            portfolio: ledger.portfolio,
            exchangeRateBook: ledger.exchangeRateBook,
            reportingCurrency: ledger.reportingCurrency,
            analysisInputState: ledger.analysisInputState,
            revision: 0,
            updatedAt: referenceDate
        )
        let restoreRepository = ActionPlanRepository(lowRevision)
        let restoreStore = AppStore(
            repository: restoreRepository,
            clock: ActionPlanFixedClock(date: referenceDate.addingTimeInterval(300))
        )
        await restoreStore.load()
        #expect(await restoreStore.restoreLedger(from: withPlan))
        #expect(restoreStore.snapshot?.revision == 1)
        let restoredSnapshot = try #require(restoreStore.snapshot)
        let restoredPlan = try #require(restoredSnapshot.actionPlanHistory.plans.first)
        #expect(restoredPlan.sourceLedgerRevision == 12)
        #expect(restoredPlan.restoredAtLedgerRevision == 1)
        #expect(restoredPlan.proposalFingerprint == proposal.fingerprint)
        let restoredProposal = try ActionPlanProposalBuilder(timeZone: utc).build(
            ledger: restoredSnapshot,
            referenceDate: restoredSnapshot.updatedAt
        )
        #expect(restoredPlan.proposalFingerprint != restoredProposal.fingerprint)
        #expect(await restoreStore.confirmActionPlan(
            proposalFingerprint: restoredProposal.fingerprint,
            title: "不能重复",
            targetDate: targetDate,
            reviewDate: reviewDate,
            at: restoredSnapshot.updatedAt,
            timeZone: utc
        ))
        #expect(await restoreRepository.saveCount() == 1)
        #expect(await restoreStore.recordActionPlanReview(
            planID: restoredPlan.id,
            at: restoredSnapshot.updatedAt,
            timeZone: utc
        ))
        #expect(await restoreRepository.saveCount() == 2)
        #expect(restoreStore.snapshot?.actionPlanHistory.plans.first?.reviews.last?.sourceLedgerRevision == 1)

        let reviewedRestoredSnapshot = try #require(restoreStore.snapshot)
        let highRevision = try LedgerSnapshot(
            portfolio: ledger.portfolio,
            exchangeRateBook: ledger.exchangeRateBook,
            reportingCurrency: ledger.reportingCurrency,
            analysisInputState: ledger.analysisInputState,
            revision: 100,
            updatedAt: referenceDate.addingTimeInterval(600)
        )
        let highRevisionRepository = ActionPlanRepository(highRevision)
        let highRevisionStore = AppStore(
            repository: highRevisionRepository,
            clock: ActionPlanFixedClock(date: referenceDate.addingTimeInterval(900))
        )
        await highRevisionStore.load()
        #expect(await highRevisionStore.restoreLedger(from: reviewedRestoredSnapshot))
        #expect(highRevisionStore.snapshot?.revision == 101)
        let twiceRestoredPlan = try #require(
            highRevisionStore.snapshot?.actionPlanHistory.plans.first
        )
        let twiceRestoredReview = try #require(twiceRestoredPlan.reviews.last)
        #expect(twiceRestoredPlan.sourceLedgerRevision == 12)
        #expect(twiceRestoredPlan.restoredAtLedgerRevision == 101)
        #expect(twiceRestoredReview.sourceLedgerRevision == 1)
        #expect(twiceRestoredReview.restoredAtLedgerRevision == 101)
        #expect(await highRevisionRepository.saveCount() == 1)

        let submillisecond = withPlan.updatedAt.addingTimeInterval(0.000_9)
        let archived = try #require(withPlan.actionPlanHistory.plans.first).archiving(
            at: submillisecond
        )
        #expect(throws: Never.self) {
            try LedgerSnapshot(
                portfolio: withPlan.portfolio,
                exchangeRateBook: withPlan.exchangeRateBook,
                reportingCurrency: withPlan.reportingCurrency,
                analysisInputState: withPlan.analysisInputState,
                importHistory: withPlan.importHistory,
                reportHistory: withPlan.reportHistory,
                actionPlanHistory: withPlan.actionPlanHistory.replacing(archived),
                revision: withPlan.revision,
                updatedAt: submillisecond
            )
        }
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
