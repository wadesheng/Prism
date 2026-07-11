import Foundation
import Testing
@testable import Prism

private let analysisAssetID = UUID(uuidString: "00000000-0000-0000-0000-000000000301")!
private let analysisOtherAssetID = UUID(uuidString: "00000000-0000-0000-0000-000000000302")!
private let analysisGoalID = UUID(uuidString: "00000000-0000-0000-0000-000000000321")!
private let analysisRiskID = UUID(uuidString: "00000000-0000-0000-0000-000000000331")!
private let analysisDate = Date(timeIntervalSince1970: 1_767_225_600)

private func analysisFinancialDate(
    _ year: Int = 2026,
    _ month: Int = 1,
    _ day: Int = 1
) throws -> FinancialDate {
    try FinancialDate(year: year, month: month, day: day)
}

private func analysisAsset(
    id: UUID = analysisAssetID,
    currency: Currency = .cny,
    archived: Bool = false
) throws -> Asset {
    try Asset(
        id: id,
        name: id == analysisAssetID ? "长期持仓" : "备用资产",
        category: .stock,
        market: currency == .cny ? .mainlandChina : .unitedStates,
        currency: currency,
        liquidity: .medium,
        isArchived: archived
    )
}

private func analysisTransaction(
    id: UUID,
    assetID: UUID = analysisAssetID,
    order: UInt32,
    currency: Currency = .cny
) throws -> PositionTransaction {
    try PositionTransaction(
        id: id,
        assetID: assetID,
        tradeDate: analysisFinancialDate(),
        sameDayOrder: order,
        kind: .buy(
            quantity: 1,
            grossAmount: Money(100, currency: currency),
            fee: Money(1, currency: currency)
        )
    )
}

private func analysisRiskProfile() throws -> RiskProfileVersion {
    try RiskProfileVersion(
        id: analysisRiskID,
        questionnaireVersion: " risk-v1 ",
        effectiveAt: analysisDate,
        riskCapacityScore: 70,
        riskWillingnessScore: 55,
        investmentHorizonYears: 20,
        liquidityNeedScore: 30,
        maximumAcceptableDrawdown: Decimal(string: "0.25")!
    )
}

private func analysisGoal(currency: Currency = .cny) throws -> FinancialGoal {
    try FinancialGoal(
        id: analysisGoalID,
        name: "应急储备",
        kind: .emergencyFund,
        targetAmount: Money(100_000, currency: currency),
        preparedAmount: Money(20_000, currency: currency),
        targetDate: analysisFinancialDate(2028, 1, 1),
        priority: .critical,
        acceptableDelayDays: 30
    )
}

private func analysisPolicy(
    riskProfile: RiskProfileVersion? = nil
) throws -> AllocationPolicy {
    try AllocationPolicy(
        id: UUID(uuidString: "00000000-0000-0000-0000-000000000341")!,
        effectiveAt: analysisDate,
        ranges: [
            CategoryAllocationRange(
                category: .cash,
                minimumWeight: Decimal(string: "0.1")!,
                targetWeight: Decimal(string: "0.2")!,
                maximumWeight: Decimal(string: "0.3")!
            ),
            CategoryAllocationRange(
                category: .stock,
                minimumWeight: Decimal(string: "0.4")!,
                targetWeight: Decimal(string: "0.5")!,
                maximumWeight: Decimal(string: "0.6")!
            ),
            CategoryAllocationRange(
                category: .fund,
                minimumWeight: Decimal(string: "0.2")!,
                targetWeight: Decimal(string: "0.3")!,
                maximumWeight: Decimal(string: "0.4")!
            )
        ],
        basedOnRiskProfileVersion: riskProfile
    )
}

private func analysisFundingPlan(
    currency: Currency = .cny,
    riskProfile: RiskProfileVersion? = nil
) throws -> GoalFundingPlan {
    try GoalFundingPlan(
        goalID: analysisGoalID,
        monthlyContribution: Money(2_000, currency: currency),
        startsOn: analysisFinancialDate(2026, 2, 1),
        basedOnRiskProfileVersion: riskProfile
    )
}

private func analysisCashFlow() throws -> CashFlowProfile {
    try CashFlowProfile(
        currency: .cny,
        stableMonthlyIncome: Money(30_000, currency: .cny),
        variableMonthlyIncome: Money(5_000, currency: .cny),
        necessaryFixedMonthlyExpenses: Money(8_000, currency: .cny),
        discretionaryFixedMonthlyExpenses: Money(2_000, currency: .cny),
        necessaryVariableMonthlyExpenses: Money(4_000, currency: .cny),
        discretionaryVariableMonthlyExpenses: Money(2_000, currency: .cny),
        monthlyDebtPayments: Money(3_000, currency: .cny),
        asOf: analysisDate
    )
}

private func analysisSnapshot(
    portfolio: Portfolio? = nil,
    state: AnalysisInputState = .empty,
    revision: Int = 0
) throws -> LedgerSnapshot {
    try LedgerSnapshot(
        portfolio: portfolio ?? Portfolio(assets: [analysisAsset()]),
        exchangeRateBook: ExchangeRateBook(rates: [], snapshotDate: analysisDate),
        reportingCurrency: .cny,
        analysisInputState: state,
        revision: revision,
        updatedAt: analysisDate
    )
}

private actor AnalysisInputRepository: LedgerRepository {
    private var stored: LedgerSnapshot
    private var failSaves: Bool
    private var suspendSaves: Bool
    private var continuation: CheckedContinuation<Void, Never>?
    private var saved: [LedgerSnapshot] = []

    init(snapshot: LedgerSnapshot, failSaves: Bool = false, suspendSaves: Bool = false) {
        stored = snapshot
        self.failSaves = failSaves
        self.suspendSaves = suspendSaves
    }

    func load() async throws -> LedgerSnapshot { stored }

    func save(_ snapshot: LedgerSnapshot, expectedRevision: Int) async throws {
        if suspendSaves {
            await withCheckedContinuation { continuation = $0 }
        }
        guard !failSaves else {
            throw LedgerRepositoryError.saveFailed
        }
        guard stored.revision == expectedRevision else {
            throw LedgerRepositoryError.staleRevision(
                current: stored.revision,
                attempted: expectedRevision
            )
        }
        stored = snapshot
        saved.append(snapshot)
    }

    func waitUntilSuspended() async {
        while continuation == nil { await Task.yield() }
    }

    func resume() {
        suspendSaves = false
        continuation?.resume()
        continuation = nil
    }

    func saves() -> [LedgerSnapshot] { saved }
}

@Suite("Persisted analysis input foundation")
struct AnalysisInputPersistenceTests {
    @Test("Full analysis input is canonical, audited and Codable")
    func fullStateRoundTrip() throws {
        let firstID = UUID(uuidString: "00000000-0000-0000-0000-000000000311")!
        let secondID = UUID(uuidString: "00000000-0000-0000-0000-000000000312")!
        let first = try analysisTransaction(id: firstID, order: 0)
        let second = try analysisTransaction(id: secondID, order: 1)
        let risk = try analysisRiskProfile()
        let state = try AnalysisInputState(
            transactions: [second, first],
            completeTransactionHistoryAssetIDs: [analysisAssetID],
            cashFlowProfile: analysisCashFlow(),
            goals: [analysisGoal()],
            allocationPolicy: analysisPolicy(riskProfile: risk),
            goalFundingPlans: [analysisFundingPlan(riskProfile: risk)],
            riskProfileVersion: risk
        )

        #expect(state.formatVersion == 1)
        #expect(state.transactions == [first, second])
        #expect(state.historyCoverage(for: analysisAssetID) == .completeFromInception)
        #expect(state.historyCoverage(for: analysisOtherAssetID) == .incomplete)
        #expect(state.riskProfileVersion?.questionnaireVersion == "risk-v1")
        #expect(state.allocationPolicy?.ranges.count == AssetCategory.allCases.count)
        #expect(state.allocationPolicy?.range(for: .bond).targetWeight == .zero)

        let encoded = try JSONEncoder().encode(state)
        #expect(try JSONDecoder().decode(AnalysisInputState.self, from: encoded) == state)
    }

    @Test("Allocation targets reject impossible or non-unit category policies")
    func allocationValidation() throws {
        #expect(throws: (any Error).self) {
            try CategoryAllocationRange(
                category: .cash,
                minimumWeight: Decimal(string: "0.4")!,
                targetWeight: Decimal(string: "0.3")!,
                maximumWeight: Decimal(string: "0.5")!
            )
        }
        let cash = try CategoryAllocationRange(
            category: .cash,
            minimumWeight: 0,
            targetWeight: Decimal(string: "0.4")!,
            maximumWeight: Decimal(string: "0.5")!
        )
        #expect(throws: (any Error).self) {
            try AllocationPolicy(
                effectiveAt: analysisDate,
                ranges: [cash],
                basedOnRiskProfileVersion: nil
            )
        }
        let futureRisk = try RiskProfileVersion(
            questionnaireVersion: "future",
            effectiveAt: analysisDate.addingTimeInterval(86_400),
            riskCapacityScore: 50,
            riskWillingnessScore: 50,
            investmentHorizonYears: 10,
            liquidityNeedScore: 50,
            maximumAcceptableDrawdown: Decimal(string: "0.2")!
        )
        #expect(throws: AllocationPolicyError.riskProfileNotEffective) {
            try AllocationPolicy(
                effectiveAt: analysisDate,
                ranges: [
                    CategoryAllocationRange(
                        category: .cash,
                        minimumWeight: 0,
                        targetWeight: 1,
                        maximumWeight: 1
                    )
                ],
                basedOnRiskProfileVersion: futureRisk
            )
        }
        let laterRisk = try RiskProfileVersion(
            questionnaireVersion: "later",
            effectiveAt: analysisDate.addingTimeInterval(90 * 86_400),
            riskCapacityScore: 50,
            riskWillingnessScore: 50,
            investmentHorizonYears: 10,
            liquidityNeedScore: 50,
            maximumAcceptableDrawdown: Decimal(string: "0.2")!
        )
        #expect(throws: GoalFundingPlanError.riskProfileNotEffective) {
            try GoalFundingPlan(
                goalID: analysisGoalID,
                monthlyContribution: Money(1_000, currency: .cny),
                startsOn: analysisFinancialDate(2026, 2, 1),
                basedOnRiskProfileVersion: laterRisk
            )
        }
        #expect(throws: (any Error).self) {
            try AllocationPolicy(
                effectiveAt: analysisDate,
                ranges: [cash, cash],
                basedOnRiskProfileVersion: nil
            )
        }
    }

    @Test("State rejects ambiguous transactions and invalid goal plans")
    func aggregateValidation() throws {
        let transactionID = UUID(uuidString: "00000000-0000-0000-0000-000000000311")!
        let transaction = try analysisTransaction(id: transactionID, order: 0)
        #expect(throws: (any Error).self) {
            try AnalysisInputState(transactions: [transaction, transaction])
        }

        let duplicateOrder = try analysisTransaction(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000312")!,
            order: 0
        )
        #expect(throws: (any Error).self) {
            try AnalysisInputState(transactions: [transaction, duplicateOrder])
        }
        #expect(throws: (any Error).self) {
            try AnalysisInputState(goalFundingPlans: [analysisFundingPlan()])
        }
        #expect(throws: (any Error).self) {
            try AnalysisInputState(
                goals: [analysisGoal()],
                goalFundingPlans: [analysisFundingPlan(currency: .usd)]
            )
        }

        let currentRisk = try analysisRiskProfile()
        let conflictingRisk = try RiskProfileVersion(
            id: currentRisk.id,
            questionnaireVersion: currentRisk.questionnaireVersion,
            effectiveAt: currentRisk.effectiveAt,
            riskCapacityScore: currentRisk.riskCapacityScore,
            riskWillingnessScore: currentRisk.riskWillingnessScore + 1,
            investmentHorizonYears: currentRisk.investmentHorizonYears,
            liquidityNeedScore: currentRisk.liquidityNeedScore,
            maximumAcceptableDrawdown: currentRisk.maximumAcceptableDrawdown
        )
        #expect(
            throws: AnalysisInputStateError.conflictingRiskProfileVersion(
                currentRisk.id
            )
        ) {
            try AnalysisInputState(
                allocationPolicy: analysisPolicy(riskProfile: conflictingRisk),
                riskProfileVersion: currentRisk
            )
        }
    }

    @Test("Allocation decoding rejects collections larger than the category universe")
    func allocationDecodeLimit() throws {
        let policy = try analysisPolicy()
        let encoded = try JSONEncoder().encode(policy)
        var object = try #require(
            JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        )
        let ranges = try #require(object["ranges"] as? [[String: Any]])
        let first = try #require(ranges.first)
        object["ranges"] = Array(
            repeating: first,
            count: AssetCategory.allCases.count + 1
        )

        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(
                AllocationPolicy.self,
                from: JSONSerialization.data(withJSONObject: object)
            )
        }
    }

    @Test("Snapshot validates transaction and coverage asset references")
    func snapshotReferenceValidation() throws {
        let transactionID = UUID(uuidString: "00000000-0000-0000-0000-000000000311")!
        let unknown = try analysisTransaction(
            id: transactionID,
            assetID: analysisOtherAssetID,
            order: 0
        )
        #expect(
            throws: LedgerSnapshotError.missingAssetForTransaction(
                transactionID: transactionID,
                assetID: analysisOtherAssetID
            )
        ) {
            try analysisSnapshot(state: AnalysisInputState(transactions: [unknown]))
        }

        let wrongCurrency = try analysisTransaction(
            id: transactionID,
            order: 0,
            currency: .usd
        )
        #expect(
            throws: LedgerSnapshotError.transactionCurrencyMismatch(
                transactionID: transactionID,
                expected: .cny,
                actual: .usd
            )
        ) {
            try analysisSnapshot(state: AnalysisInputState(transactions: [wrongCurrency]))
        }

        #expect(
            throws: LedgerSnapshotError.missingAssetForHistoryCoverage(analysisOtherAssetID)
        ) {
            try analysisSnapshot(
                state: AnalysisInputState(
                    completeTransactionHistoryAssetIDs: [analysisOtherAssetID]
                )
            )
        }
    }

    @Test("Only a wholly absent legacy field defaults to empty")
    func legacyDecodeBoundary() throws {
        let snapshot = try analysisSnapshot()
        let encoder = JSONEncoder()
        let encoded = try encoder.encode(snapshot)
        var object = try #require(
            JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        )
        object.removeValue(forKey: "analysisInputState")
        let legacy = try JSONSerialization.data(withJSONObject: object)

        let decoded = try JSONDecoder().decode(LedgerSnapshot.self, from: legacy)
        #expect(decoded.analysisInputState == .empty)
        #expect(decoded.revision == snapshot.revision)
        #expect(decoded.updatedAt == snapshot.updatedAt)

        object["analysisInputState"] = NSNull()
        #expect(throws: (any Error).self) {
            try JSONDecoder().decode(
                LedgerSnapshot.self,
                from: JSONSerialization.data(withJSONObject: object)
            )
        }
        object["analysisInputState"] = [:]
        #expect(throws: (any Error).self) {
            try JSONDecoder().decode(
                LedgerSnapshot.self,
                from: JSONSerialization.data(withJSONObject: object)
            )
        }
    }

    @Test("Adding a transaction saves before publishing and keeps coverage incomplete")
    @MainActor
    func transactionSaveBeforePublish() async throws {
        let original = try analysisSnapshot(revision: 3)
        let repository = AnalysisInputRepository(snapshot: original, suspendSaves: true)
        let store = AppStore(repository: repository)
        await store.load()
        let transaction = try analysisTransaction(id: UUID(), order: 0)

        let task = Task { @MainActor in
            await store.addPositionTransaction(transaction)
        }
        await repository.waitUntilSuspended()
        #expect(store.snapshot == original)
        await repository.resume()
        #expect(await task.value)

        #expect(store.snapshot?.analysisInputState.transactions == [transaction])
        #expect(
            store.snapshot?.analysisInputState.historyCoverage(for: analysisAssetID)
                == .incomplete
        )
        #expect(store.snapshot?.revision == 4)
        #expect(await repository.saves().count == 1)
    }

    @Test("Analysis mutation failure rolls back the observable snapshot")
    @MainActor
    func analysisMutationRollback() async throws {
        let original = try analysisSnapshot(revision: 2)
        let repository = AnalysisInputRepository(snapshot: original, failSaves: true)
        let store = AppStore(repository: repository)
        await store.load()

        let saved = await store.setCashFlowProfile(try analysisCashFlow())

        #expect(!saved)
        #expect(store.snapshot == original)
        #expect(store.lastError == .repository(.saveFailed))
    }

    @Test("Existing asset and reporting-currency mutations preserve analysis input")
    @MainActor
    func existingMutationsPreserveState() async throws {
        let state = try AnalysisInputState(
            cashFlowProfile: analysisCashFlow(),
            goals: [analysisGoal()]
        )
        let original = try analysisSnapshot(state: state, revision: 1)
        let repository = AnalysisInputRepository(snapshot: original)
        let store = AppStore(repository: repository)
        await store.load()

        #expect(await store.updateReportingCurrency(.usd))
        #expect(store.snapshot?.analysisInputState == state)

        let liability = try Liability(
            name: "信用卡",
            kind: .creditCard,
            balance: Money(1_000, currency: .cny),
            annualInterestRate: 0
        )
        await store.addLiability(liability)
        #expect(store.snapshot?.analysisInputState == state)
    }

    @Test("History coverage is changed only by an explicit persisted action")
    @MainActor
    func explicitCoverageMutation() async throws {
        let original = try analysisSnapshot(revision: 5)
        let repository = AnalysisInputRepository(snapshot: original)
        let store = AppStore(repository: repository)
        await store.load()

        #expect(
            await store.setPositionHistoryCoverage(
                .completeFromInception,
                for: analysisAssetID
            )
        )
        #expect(
            store.snapshot?.analysisInputState.historyCoverage(for: analysisAssetID)
                == .completeFromInception
        )
        #expect(store.snapshot?.revision == 6)
    }

    @Test("Planning inputs use one CAS-backed revision per explicit mutation")
    @MainActor
    func planningInputLifecycle() async throws {
        let original = try analysisSnapshot(revision: 10)
        let repository = AnalysisInputRepository(snapshot: original)
        let store = AppStore(repository: repository)
        await store.load()
        let risk = try analysisRiskProfile()
        let goal = try analysisGoal()
        let plan = try analysisFundingPlan(riskProfile: risk)
        let policy = try analysisPolicy(riskProfile: risk)
        let cashFlow = try analysisCashFlow()

        #expect(await store.setRiskProfileVersion(risk))
        #expect(await store.addFinancialGoal(goal))
        #expect(await store.addGoalFundingPlan(plan))
        #expect(await store.setAllocationPolicy(policy))
        #expect(await store.setCashFlowProfile(cashFlow))

        #expect(store.snapshot?.revision == 15)
        #expect(store.snapshot?.analysisInputState.riskProfileVersion == risk)
        #expect(store.snapshot?.analysisInputState.goals == [goal])
        #expect(store.snapshot?.analysisInputState.goalFundingPlans.count == 1)
        #expect(store.snapshot?.analysisInputState.allocationPolicy != nil)
        #expect(store.snapshot?.analysisInputState.cashFlowProfile != nil)
        #expect(await repository.saves().count == 5)
    }

    @Test("Goal and funding plan save atomically in one ledger revision")
    @MainActor
    func atomicGoalAndPlanSave() async throws {
        let original = try analysisSnapshot(revision: 20)
        let repository = AnalysisInputRepository(snapshot: original)
        let store = AppStore(repository: repository)
        await store.load()
        let risk = try analysisRiskProfile()
        let goal = try analysisGoal()
        let plan = try analysisFundingPlan(riskProfile: risk)

        #expect(
            await store.saveFinancialGoal(
                goal,
                fundingPlan: plan,
                mode: .add
            )
        )

        #expect(store.snapshot?.revision == 21)
        #expect(store.snapshot?.analysisInputState.goals == [goal])
        #expect(store.snapshot?.analysisInputState.goalFundingPlans == [plan])
        #expect(await repository.saves().count == 1)
    }

    @Test("Atomic goal save failure leaves both goal and plan unchanged")
    @MainActor
    func atomicGoalAndPlanRollback() async throws {
        let original = try analysisSnapshot(revision: 20)
        let repository = AnalysisInputRepository(snapshot: original, failSaves: true)
        let store = AppStore(repository: repository)
        await store.load()

        let saved = await store.saveFinancialGoal(
            try analysisGoal(),
            fundingPlan: try analysisFundingPlan(),
            mode: .add
        )

        #expect(!saved)
        #expect(store.snapshot == original)
        #expect(store.lastError == .repository(.saveFailed))
    }

    @Test("Atomic goal save rejects a funding plan for another goal")
    @MainActor
    func atomicGoalPlanMismatch() async throws {
        let otherGoal = try FinancialGoal(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000322")!,
            name: "住房首付",
            kind: .housing,
            targetAmount: Money(500_000, currency: .cny),
            preparedAmount: Money(50_000, currency: .cny),
            targetDate: analysisFinancialDate(2030, 1, 1),
            priority: .high,
            acceptableDelayDays: 90
        )
        let original = try analysisSnapshot(
            state: AnalysisInputState(goals: [otherGoal]),
            revision: 20
        )
        let repository = AnalysisInputRepository(snapshot: original)
        let store = AppStore(repository: repository)
        await store.load()
        let mismatchedPlan = try GoalFundingPlan(
            goalID: otherGoal.id,
            monthlyContribution: Money(1_000, currency: .cny),
            startsOn: analysisFinancialDate(2026, 2, 1)
        )

        let saved = await store.saveFinancialGoal(
            try analysisGoal(),
            fundingPlan: mismatchedPlan,
            mode: .add
        )

        #expect(!saved)
        #expect(store.snapshot == original)
        #expect(
            store.lastError == .goalFundingPlanMismatch(
                goalID: analysisGoalID,
                planGoalID: otherGoal.id
            )
        )
        #expect(await repository.saves().isEmpty)
    }

    @Test("Assets with transactions cannot silently change currency")
    @MainActor
    func transactionCurrencyMigrationBoundary() async throws {
        let transaction = try analysisTransaction(id: UUID(), order: 0)
        let state = try AnalysisInputState(transactions: [transaction])
        let original = try analysisSnapshot(state: state, revision: 2)
        let repository = AnalysisInputRepository(snapshot: original)
        let store = AppStore(repository: repository)
        await store.load()
        let changed = try analysisAsset(currency: .usd)

        await store.updateAsset(changed)

        #expect(store.snapshot == original)
        #expect(store.lastError == .assetCurrencyChangeRequiresMigration)
        #expect(await repository.saves().isEmpty)
    }

    @Test("A funded goal cannot silently change currency")
    @MainActor
    func goalCurrencyMigrationBoundary() async throws {
        let goal = try analysisGoal()
        let state = try AnalysisInputState(
            goals: [goal],
            goalFundingPlans: [analysisFundingPlan()]
        )
        let original = try analysisSnapshot(state: state, revision: 7)
        let repository = AnalysisInputRepository(snapshot: original)
        let store = AppStore(repository: repository)
        await store.load()
        let changed = try analysisGoal(currency: .usd)

        let saved = await store.updateFinancialGoal(changed)

        #expect(!saved)
        #expect(store.snapshot == original)
        #expect(store.lastError == .goalCurrencyChangeRequiresMigration)
        #expect(await repository.saves().isEmpty)
    }

    @Test("Voiding an erroneous transaction preserves its audit record")
    @MainActor
    func transactionVoidLifecycle() async throws {
        let transaction = try analysisTransaction(id: UUID(), order: 0)
        let state = try AnalysisInputState(transactions: [transaction])
        let original = try analysisSnapshot(state: state, revision: 4)
        let repository = AnalysisInputRepository(snapshot: original)
        let store = AppStore(repository: repository)
        let cashFlow = try analysisCashFlow()
        await store.load()

        #expect(await store.voidPositionTransaction(id: transaction.id))

        #expect(store.snapshot?.analysisInputState.transactions == [transaction])
        #expect(store.snapshot?.analysisInputState.activeTransactions.isEmpty == true)
        #expect(
            store.snapshot?.analysisInputState.voidedTransactionIDs
                == [transaction.id]
        )
        #expect(store.snapshot?.revision == 5)

        #expect(await store.setCashFlowProfile(cashFlow))
        #expect(store.snapshot?.analysisInputState.activeTransactions.isEmpty == true)
        #expect(
            store.snapshot?.analysisInputState.voidedTransactionIDs
                == [transaction.id]
        )
        #expect(store.snapshot?.revision == 6)

        let correction = try analysisTransaction(id: UUID(), order: 0)
        #expect(await store.addPositionTransaction(correction))
        #expect(
            store.snapshot?.analysisInputState.activeTransactions
                == [correction]
        )
        #expect(store.snapshot?.analysisInputState.transactions.count == 2)
        #expect(store.snapshot?.revision == 7)
    }

    @Test("A risk-profile identity cannot be reused for different answers")
    @MainActor
    func riskProfileIdentityIsImmutable() async throws {
        let original = try analysisSnapshot(revision: 1)
        let repository = AnalysisInputRepository(snapshot: original)
        let store = AppStore(repository: repository)
        await store.load()
        let first = try analysisRiskProfile()
        let conflicting = try RiskProfileVersion(
            id: first.id,
            questionnaireVersion: first.questionnaireVersion,
            effectiveAt: first.effectiveAt,
            riskCapacityScore: first.riskCapacityScore,
            riskWillingnessScore: first.riskWillingnessScore + 1,
            investmentHorizonYears: first.investmentHorizonYears,
            liquidityNeedScore: first.liquidityNeedScore,
            maximumAcceptableDrawdown: first.maximumAcceptableDrawdown
        )

        #expect(await store.setRiskProfileVersion(first))
        let conflictingSave = await store.setRiskProfileVersion(conflicting)
        #expect(!conflictingSave)
        #expect(
            store.lastError
                == .riskProfileVersionIdentityConflict(first.id)
        )
        #expect(store.snapshot?.analysisInputState.riskProfileVersion == first)
        #expect(store.snapshot?.revision == 2)
    }
}
