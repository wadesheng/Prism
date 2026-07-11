import Foundation
import Observation

public enum AppStoreError: Error, Equatable, Sendable {
    case noSnapshot
    case busy
    case duplicateAsset(UUID)
    case missingAsset(UUID)
    case duplicateLiability(UUID)
    case missingLiability(UUID)
    case invalidPortfolio
    case invalidSnapshot
    case valuationAssetMismatch
    case assetCurrencyChangeRequiresMigration
    case duplicatePositionTransaction(UUID)
    case missingPositionTransaction(UUID)
    case voidedPositionTransaction(UUID)
    case missingAssetForPositionTransaction(UUID)
    case duplicateFinancialGoal(UUID)
    case missingFinancialGoal(UUID)
    case duplicateGoalFundingPlan(UUID)
    case missingGoalFundingPlan(UUID)
    case goalFundingPlanMismatch(goalID: UUID, planGoalID: UUID)
    case goalCurrencyChangeRequiresMigration
    case riskProfileVersionIdentityConflict(UUID)
    case invalidAnalysisInput
    case revisionOverflow
    case repository(LedgerRepositoryError)
    case repositoryFailure
}

public enum LoadState: Equatable, Sendable {
    case idle
    case loading
    case loaded
    case failed(AppStoreError)
}

enum AppStoreOperation: Equatable, Sendable {
    case none
    case loading
    case mutating
}

public enum FinancialGoalSaveMode: Sendable {
    case add
    case update
}

@MainActor
@Observable
public final class AppStore {
    public private(set) var snapshot: LedgerSnapshot?
    public private(set) var loadState: LoadState = .idle
    public private(set) var lastError: AppStoreError?

    @ObservationIgnored private let repository: any LedgerRepository
    @ObservationIgnored private let clock: any AppClock
    @ObservationIgnored internal private(set) var operation: AppStoreOperation = .none

    internal var isMutating: Bool { operation == .mutating }

    public init(repository: any LedgerRepository, clock: any AppClock = SystemAppClock()) {
        self.repository = repository
        self.clock = clock
    }

    public func load() async {
        guard operation == .none else {
            recordBusy()
            return
        }
        operation = .loading
        defer { operation = .none }
        loadState = .loading
        do {
            snapshot = try await repository.load()
            loadState = .loaded
            lastError = nil
        } catch {
            fail(mapRepositoryError(error, fallback: .loadFailed))
        }
    }

    public func addAsset(_ asset: Asset) async {
        await mutate { current in
            guard !current.portfolio.assets.contains(where: { $0.id == asset.id }) else {
                throw AppStoreError.duplicateAsset(asset.id)
            }
            return try self.replacingPortfolio(
                in: current,
                assets: current.portfolio.assets + [asset]
            )
        }
    }

    public func addAsset(_ asset: Asset, initialValuation: Valuation) async {
        await mutate { current in
            guard initialValuation.assetID == asset.id,
                  initialValuation.value.currency == asset.currency else {
                throw AppStoreError.valuationAssetMismatch
            }
            guard !current.portfolio.assets.contains(where: { $0.id == asset.id }) else {
                throw AppStoreError.duplicateAsset(asset.id)
            }
            return try self.replacingPortfolio(
                in: current,
                assets: current.portfolio.assets + [asset],
                valuations: current.portfolio.valuations + [initialValuation]
            )
        }
    }

    public func updateAsset(_ asset: Asset) async {
        await mutate { current in
            guard let index = current.portfolio.assets.firstIndex(where: { $0.id == asset.id }) else {
                throw AppStoreError.missingAsset(asset.id)
            }
            let original = current.portfolio.assets[index]
            if original.currency != asset.currency,
               current.portfolio.valuations.contains(where: { $0.assetID == asset.id })
                || current.analysisInputState.transactions.contains(where: {
                    $0.assetID == asset.id
                }) {
                throw AppStoreError.assetCurrencyChangeRequiresMigration
            }
            var assets = current.portfolio.assets
            assets[index] = asset
            return try self.replacingPortfolio(in: current, assets: assets)
        }
    }

    public func updateAsset(_ asset: Asset, valuation: Valuation) async {
        await mutate { current in
            guard valuation.assetID == asset.id,
                  valuation.value.currency == asset.currency else {
                throw AppStoreError.valuationAssetMismatch
            }
            guard let index = current.portfolio.assets.firstIndex(where: { $0.id == asset.id }) else {
                throw AppStoreError.missingAsset(asset.id)
            }
            let original = current.portfolio.assets[index]
            if original.currency != asset.currency,
               current.portfolio.valuations.contains(where: { $0.assetID == asset.id })
                || current.analysisInputState.transactions.contains(where: {
                    $0.assetID == asset.id
                }) {
                throw AppStoreError.assetCurrencyChangeRequiresMigration
            }
            var assets = current.portfolio.assets
            assets[index] = asset
            let valuations = current.portfolio.valuations.filter {
                !($0.assetID == valuation.assetID && $0.asOf == valuation.asOf)
            } + [valuation]
            return try self.replacingPortfolio(
                in: current,
                assets: assets,
                valuations: valuations
            )
        }
    }

    public func archiveAsset(id: UUID) async {
        await mutate { current in
            guard let index = current.portfolio.assets.firstIndex(where: { $0.id == id }) else {
                throw AppStoreError.missingAsset(id)
            }
            let asset = current.portfolio.assets[index]
            var assets = current.portfolio.assets
            assets[index] = try Asset(
                id: asset.id,
                name: asset.name,
                category: asset.category,
                market: asset.market,
                currency: asset.currency,
                liquidity: asset.liquidity,
                instrumentIdentifier: asset.instrumentIdentifier,
                quantity: asset.quantity,
                costBasis: asset.costBasis,
                isArchived: true
            )
            return try self.replacingPortfolio(in: current, assets: assets)
        }
    }

    public func addLiability(_ liability: Liability) async {
        await mutate { current in
            guard !current.portfolio.liabilities.contains(where: { $0.id == liability.id }) else {
                throw AppStoreError.duplicateLiability(liability.id)
            }
            return try self.replacingPortfolio(
                in: current,
                liabilities: current.portfolio.liabilities + [liability]
            )
        }
    }

    public func updateLiability(_ liability: Liability) async {
        await mutate { current in
            guard let index = current.portfolio.liabilities.firstIndex(where: { $0.id == liability.id }) else {
                throw AppStoreError.missingLiability(liability.id)
            }
            var liabilities = current.portfolio.liabilities
            liabilities[index] = liability
            return try self.replacingPortfolio(in: current, liabilities: liabilities)
        }
    }

    public func archiveLiability(id: UUID) async {
        await mutate { current in
            guard let index = current.portfolio.liabilities.firstIndex(where: { $0.id == id }) else {
                throw AppStoreError.missingLiability(id)
            }
            let liability = current.portfolio.liabilities[index]
            var liabilities = current.portfolio.liabilities
            liabilities[index] = try Liability(
                id: liability.id,
                name: liability.name,
                kind: liability.kind,
                balance: liability.balance,
                annualInterestRate: liability.annualInterestRate,
                monthlyPayment: liability.monthlyPayment,
                dueDate: liability.dueDate,
                isArchived: true
            )
            return try self.replacingPortfolio(in: current, liabilities: liabilities)
        }
    }

    @discardableResult
    public func addPositionTransaction(_ transaction: PositionTransaction) async -> Bool {
        await mutate { current in
            guard current.portfolio.assets.contains(where: {
                $0.id == transaction.assetID
            }) else {
                throw AppStoreError.missingAssetForPositionTransaction(
                    transaction.assetID
                )
            }
            guard !current.analysisInputState.transactions.contains(where: {
                $0.id == transaction.id
            }) else {
                throw AppStoreError.duplicatePositionTransaction(transaction.id)
            }
            let state = try current.analysisInputState.replacingTransactions(
                current.analysisInputState.transactions + [transaction]
            )
            return try self.replacingSnapshot(
                in: current,
                analysisInputState: state
            )
        }
    }

    @discardableResult
    public func updatePositionTransaction(_ transaction: PositionTransaction) async -> Bool {
        await mutate { current in
            guard current.portfolio.assets.contains(where: {
                $0.id == transaction.assetID
            }) else {
                throw AppStoreError.missingAssetForPositionTransaction(
                    transaction.assetID
                )
            }
            guard let index = current.analysisInputState.transactions.firstIndex(where: {
                $0.id == transaction.id
            }) else {
                throw AppStoreError.missingPositionTransaction(transaction.id)
            }
            guard !current.analysisInputState.voidedTransactionIDs.contains(
                transaction.id
            ) else {
                throw AppStoreError.voidedPositionTransaction(transaction.id)
            }
            var transactions = current.analysisInputState.transactions
            transactions[index] = transaction
            let state = try current.analysisInputState.replacingTransactions(transactions)
            return try self.replacingSnapshot(
                in: current,
                analysisInputState: state
            )
        }
    }

    @discardableResult
    public func voidPositionTransaction(id: UUID) async -> Bool {
        await mutate { current in
            guard current.analysisInputState.transactions.contains(where: {
                $0.id == id
            }) else {
                throw AppStoreError.missingPositionTransaction(id)
            }
            guard !current.analysisInputState.voidedTransactionIDs.contains(id) else {
                throw AppStoreError.voidedPositionTransaction(id)
            }
            let state = try current.analysisInputState.replacingVoidedTransactionIDs(
                current.analysisInputState.voidedTransactionIDs + [id]
            )
            return try self.replacingSnapshot(
                in: current,
                analysisInputState: state
            )
        }
    }

    @discardableResult
    public func setPositionHistoryCoverage(
        _ coverage: PositionHistoryCoverage,
        for assetID: UUID
    ) async -> Bool {
        await mutate { current in
            guard current.portfolio.assets.contains(where: { $0.id == assetID }) else {
                throw AppStoreError.missingAsset(assetID)
            }
            var completeIDs = current.analysisInputState
                .completeTransactionHistoryAssetIDs
                .filter { $0 != assetID }
            if coverage == .completeFromInception {
                completeIDs.append(assetID)
            }
            let state = try current.analysisInputState
                .replacingCompleteTransactionHistoryAssetIDs(completeIDs)
            return try self.replacingSnapshot(
                in: current,
                analysisInputState: state
            )
        }
    }

    @discardableResult
    public func setCashFlowProfile(_ profile: CashFlowProfile?) async -> Bool {
        await mutate { current in
            let state = try current.analysisInputState.replacingCashFlowProfile(profile)
            return try self.replacingSnapshot(
                in: current,
                analysisInputState: state
            )
        }
    }

    @discardableResult
    public func addFinancialGoal(_ goal: FinancialGoal) async -> Bool {
        await mutate { current in
            guard !current.analysisInputState.goals.contains(where: {
                $0.id == goal.id
            }) else {
                throw AppStoreError.duplicateFinancialGoal(goal.id)
            }
            let state = try current.analysisInputState.replacingGoals(
                current.analysisInputState.goals + [goal]
            )
            return try self.replacingSnapshot(
                in: current,
                analysisInputState: state
            )
        }
    }

    @discardableResult
    public func updateFinancialGoal(_ goal: FinancialGoal) async -> Bool {
        await mutate { current in
            guard let index = current.analysisInputState.goals.firstIndex(where: {
                $0.id == goal.id
            }) else {
                throw AppStoreError.missingFinancialGoal(goal.id)
            }
            let original = current.analysisInputState.goals[index]
            if original.targetAmount.currency != goal.targetAmount.currency,
               current.analysisInputState.goalFundingPlans.contains(where: {
                   $0.goalID == goal.id
               }) {
                throw AppStoreError.goalCurrencyChangeRequiresMigration
            }
            var goals = current.analysisInputState.goals
            goals[index] = goal
            let state = try current.analysisInputState.replacingGoals(goals)
            return try self.replacingSnapshot(
                in: current,
                analysisInputState: state
            )
        }
    }

    @discardableResult
    public func saveFinancialGoal(
        _ goal: FinancialGoal,
        fundingPlan: GoalFundingPlan?,
        mode: FinancialGoalSaveMode
    ) async -> Bool {
        await mutate { current in
            if let fundingPlan, fundingPlan.goalID != goal.id {
                throw AppStoreError.goalFundingPlanMismatch(
                    goalID: goal.id,
                    planGoalID: fundingPlan.goalID
                )
            }
            var goals = current.analysisInputState.goals
            switch mode {
            case .add:
                guard !goals.contains(where: { $0.id == goal.id }) else {
                    throw AppStoreError.duplicateFinancialGoal(goal.id)
                }
                goals.append(goal)
            case .update:
                guard let index = goals.firstIndex(where: { $0.id == goal.id }) else {
                    throw AppStoreError.missingFinancialGoal(goal.id)
                }
                let original = goals[index]
                if original.targetAmount.currency != goal.targetAmount.currency,
                   current.analysisInputState.goalFundingPlans.contains(where: {
                       $0.goalID == goal.id
                   }) {
                    throw AppStoreError.goalCurrencyChangeRequiresMigration
                }
                goals[index] = goal
            }

            var plans = current.analysisInputState.goalFundingPlans.filter {
                $0.goalID != goal.id
            }
            if let fundingPlan {
                plans.append(fundingPlan)
            }
            let stateWithGoal = try current.analysisInputState.replacingGoals(goals)
            let state = try stateWithGoal.replacingGoalFundingPlans(plans)
            return try self.replacingSnapshot(
                in: current,
                analysisInputState: state
            )
        }
    }

    @discardableResult
    public func archiveFinancialGoal(id: UUID) async -> Bool {
        await mutate { current in
            guard let index = current.analysisInputState.goals.firstIndex(where: {
                $0.id == id
            }) else {
                throw AppStoreError.missingFinancialGoal(id)
            }
            let goal = current.analysisInputState.goals[index]
            var goals = current.analysisInputState.goals
            goals[index] = try FinancialGoal(
                id: goal.id,
                name: goal.name,
                kind: goal.kind,
                targetAmount: goal.targetAmount,
                preparedAmount: goal.preparedAmount,
                targetDate: goal.targetDate,
                priority: goal.priority,
                acceptableDelayDays: goal.acceptableDelayDays,
                isArchived: true
            )
            let state = try current.analysisInputState.replacingGoals(goals)
            return try self.replacingSnapshot(
                in: current,
                analysisInputState: state
            )
        }
    }

    @discardableResult
    public func setAllocationPolicy(_ policy: AllocationPolicy?) async -> Bool {
        await mutate { current in
            let state = try current.analysisInputState.replacingAllocationPolicy(policy)
            return try self.replacingSnapshot(
                in: current,
                analysisInputState: state
            )
        }
    }

    @discardableResult
    public func addGoalFundingPlan(_ plan: GoalFundingPlan) async -> Bool {
        await mutate { current in
            guard current.analysisInputState.goals.contains(where: {
                $0.id == plan.goalID
            }) else {
                throw AppStoreError.missingFinancialGoal(plan.goalID)
            }
            guard !current.analysisInputState.goalFundingPlans.contains(where: {
                $0.goalID == plan.goalID
            }) else {
                throw AppStoreError.duplicateGoalFundingPlan(plan.goalID)
            }
            let state = try current.analysisInputState.replacingGoalFundingPlans(
                current.analysisInputState.goalFundingPlans + [plan]
            )
            return try self.replacingSnapshot(
                in: current,
                analysisInputState: state
            )
        }
    }

    @discardableResult
    public func updateGoalFundingPlan(_ plan: GoalFundingPlan) async -> Bool {
        await mutate { current in
            guard let index = current.analysisInputState.goalFundingPlans.firstIndex(where: {
                $0.goalID == plan.goalID
            }) else {
                throw AppStoreError.missingGoalFundingPlan(plan.goalID)
            }
            var plans = current.analysisInputState.goalFundingPlans
            plans[index] = plan
            let state = try current.analysisInputState.replacingGoalFundingPlans(plans)
            return try self.replacingSnapshot(
                in: current,
                analysisInputState: state
            )
        }
    }

    @discardableResult
    public func removeGoalFundingPlan(for goalID: UUID) async -> Bool {
        await mutate { current in
            guard current.analysisInputState.goalFundingPlans.contains(where: {
                $0.goalID == goalID
            }) else {
                throw AppStoreError.missingGoalFundingPlan(goalID)
            }
            let state = try current.analysisInputState.replacingGoalFundingPlans(
                current.analysisInputState.goalFundingPlans.filter {
                    $0.goalID != goalID
                }
            )
            return try self.replacingSnapshot(
                in: current,
                analysisInputState: state
            )
        }
    }

    @discardableResult
    public func setRiskProfileVersion(_ version: RiskProfileVersion?) async -> Bool {
        await mutate { current in
            if let existing = current.analysisInputState.riskProfileVersion,
               let version,
               existing.id == version.id,
               existing != version {
                throw AppStoreError.riskProfileVersionIdentityConflict(version.id)
            }
            let state = try current.analysisInputState.replacingRiskProfileVersion(version)
            return try self.replacingSnapshot(
                in: current,
                analysisInputState: state
            )
        }
    }

    @discardableResult
    public func updateReportingCurrency(_ currency: Currency) async -> Bool {
        guard operation == .none else {
            recordBusy()
            return false
        }
        guard let current = snapshot else {
            fail(.noSnapshot)
            return false
        }
        guard current.reportingCurrency != currency else {
            return true
        }

        return await mutate { current in
            try self.replacingSnapshot(
                in: current,
                reportingCurrency: currency
            )
        }
    }

    @discardableResult
    private func mutate(_ build: (LedgerSnapshot) throws -> LedgerSnapshot) async -> Bool {
        guard operation == .none else {
            recordBusy()
            return false
        }
        guard let current = snapshot else {
            fail(.noSnapshot)
            return false
        }

        operation = .mutating
        defer { operation = .none }
        do {
            let proposed = try build(current)
            try await repository.save(proposed, expectedRevision: current.revision)
            snapshot = proposed
            loadState = .loaded
            lastError = nil
            return true
        } catch let error as AppStoreError {
            fail(error)
        } catch is PortfolioError {
            fail(.invalidPortfolio)
        } catch let error as LedgerSnapshotError {
            switch error {
            case .missingAssetForTransaction,
                 .transactionCurrencyMismatch,
                 .missingAssetForHistoryCoverage:
                fail(.invalidAnalysisInput)
            case .invalidRevision, .invalidUpdatedAt:
                fail(.invalidSnapshot)
            }
        } catch is AnalysisInputStateError {
            fail(.invalidAnalysisInput)
        } catch {
            fail(mapRepositoryError(error, fallback: .saveFailed))
        }
        return false
    }

    private func replacingPortfolio(
        in current: LedgerSnapshot,
        assets: [Asset]? = nil,
        liabilities: [Liability]? = nil,
        valuations: [Valuation]? = nil
    ) throws -> LedgerSnapshot {
        let portfolio = try Portfolio(
            assets: assets ?? current.portfolio.assets,
            liabilities: liabilities ?? current.portfolio.liabilities,
            valuations: valuations ?? current.portfolio.valuations
        )
        return try replacingSnapshot(in: current, portfolio: portfolio)
    }

    private func replacingSnapshot(
        in current: LedgerSnapshot,
        portfolio: Portfolio? = nil,
        reportingCurrency: Currency? = nil,
        analysisInputState: AnalysisInputState? = nil
    ) throws -> LedgerSnapshot {
        let (nextRevision, overflow) = current.revision.addingReportingOverflow(1)
        guard !overflow else {
            throw AppStoreError.revisionOverflow
        }
        return try LedgerSnapshot(
            portfolio: portfolio ?? current.portfolio,
            exchangeRateBook: current.exchangeRateBook,
            reportingCurrency: reportingCurrency ?? current.reportingCurrency,
            analysisInputState: analysisInputState ?? current.analysisInputState,
            revision: nextRevision,
            updatedAt: max(clock.now(), current.updatedAt)
        )
    }

    private func mapRepositoryError(
        _ error: any Error,
        fallback: LedgerRepositoryError
    ) -> AppStoreError {
        if let repositoryError = error as? LedgerRepositoryError {
            return .repository(repositoryError)
        }
        return .repository(fallback)
    }

    private func fail(_ error: AppStoreError) {
        lastError = error
        loadState = .failed(error)
    }

    private func recordBusy() {
        lastError = .busy
    }
}
