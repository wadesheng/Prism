import Foundation
import Observation

public enum AppStoreError: Error, Equatable, Sendable {
    case noSnapshot
    case busy
    case duplicateAsset(UUID)
    case missingAsset(UUID)
    case duplicateInstitution(UUID)
    case duplicateInstitutionName
    case missingInstitution(UUID)
    case inactiveInstitution(UUID)
    case institutionLifecycleRequiresDedicatedAction(UUID)
    case archivedInstitutionImmutable(UUID)
    case institutionHasAccountHistory(UUID)
    case duplicateAccount(UUID)
    case duplicateAccountName
    case missingAccount(UUID)
    case inactiveAccount(UUID)
    case accountLifecycleRequiresDedicatedAction(UUID)
    case archivedAccountImmutable(UUID)
    case accountHasAssetHistory(UUID)
    case accountHasTransferHistory(UUID)
    case accountHasActiveAssets(accountID: UUID, count: Int)
    case institutionLimitReached
    case accountLimitReached
    case duplicateTransfer(UUID)
    case missingTransfer(UUID)
    case voidedTransfer(UUID)
    case futureTransferDate
    case transferLimitReached
    case duplicateLiability(UUID)
    case missingLiability(UUID)
    case invalidPortfolio
    case invalidSnapshot
    case valuationAssetMismatch
    case valuationDateConflict(assetID: UUID, asOf: Date)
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
    case marketDataRevisionMismatch(expected: Int, actual: Int)
    case invalidMarketDataProposal
    case duplicateImportBatch(UUID)
    case duplicateImportFile(String)
    case missingImportBatch(UUID)
    case importBatchAlreadyReverted(UUID)
    case importBatchChanged(UUID)
    case importBatchHasDependencies(UUID)
    case invalidImportProposal
    case invalidPeriodicReport
    case invalidActionPlan
    case staleActionPlanProposal
    case missingActionPlan(UUID)
    case missingActionPlanTask(UUID)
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
    case backingUp
    case closed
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

    func withBackupSnapshot<T: Sendable>(
        _ capture: @MainActor (LedgerSnapshot) async throws -> T
    ) async throws -> T {
        guard operation == .none else {
            recordBusy()
            throw AppStoreError.busy
        }
        guard let snapshot else {
            fail(.noSnapshot)
            throw AppStoreError.noSnapshot
        }
        operation = .backingUp
        defer { operation = .none }
        return try await capture(snapshot)
    }

    func close() async {
        guard operation != .closed else { return }
        while operation != .none {
            await Task.yield()
        }
        operation = .closed
        await repository.close()
        snapshot = nil
        loadState = .idle
    }

    @discardableResult
    public func generatePeriodicReport(
        kind: PeriodicReportKind,
        at generatedAt: Date = Date(),
        timeZone: TimeZone = .current
    ) async -> Bool {
        await mutate { current in
            let latest = current.reportHistory.reports.reversed().first {
                $0.kind == kind
                    && $0.reportingCurrency == current.reportingCurrency
            }
            let baseline = current.reportHistory.reports.reversed().first {
                $0.kind == kind
                    && $0.reportingCurrency == current.reportingCurrency
                    && $0.generatedAt < generatedAt
            }
            let report = try PeriodicReportGenerator(timeZone: timeZone).generate(
                kind: kind,
                ledger: current,
                generatedAt: generatedAt,
                baseline: baseline
            )
            if let latest,
               latest.period == report.period,
               latest.snapshot == report.snapshot,
               latest.intrinsicDataGaps == report.intrinsicDataGaps {
                return current
            }
            return try self.replacingSnapshot(
                in: current,
                reportHistory: current.reportHistory.appending(report)
            )
        }
    }

    @discardableResult
    public func restoreLedger(from imported: LedgerSnapshot) async -> Bool {
        await mutate { current in
            let (restoredRevision, overflow) = current.revision.addingReportingOverflow(1)
            guard !overflow else { throw AppStoreError.revisionOverflow }
            return try self.replacingSnapshot(
                in: current,
                portfolio: imported.portfolio,
                exchangeRateBook: imported.exchangeRateBook,
                reportingCurrency: imported.reportingCurrency,
                analysisInputState: imported.analysisInputState,
                importHistory: imported.importHistory,
                reportHistory: imported.reportHistory,
                actionPlanHistory: imported.actionPlanHistory.markingRestored(
                    at: restoredRevision
                ),
                institutions: imported.institutions,
                accounts: imported.accounts,
                transfers: imported.transfers,
                referencedInstitutionIDs: imported.referencedInstitutionIDs,
                referencedAccountIDs: imported.referencedAccountIDs
            )
        }
    }

    @discardableResult
    public func confirmActionPlan(
        proposalFingerprint: String,
        title: String,
        targetDate: FinancialDate,
        reviewDate: FinancialDate,
        at confirmedAt: Date,
        timeZone: TimeZone
    ) async -> Bool {
        await mutate { current in
            if current.actionPlanHistory.plans.contains(where: {
                $0.proposalFingerprint == proposalFingerprint
            }) {
                return current
            }
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = timeZone
            guard let confirmed = BusinessDateValidator.supportedComponents(
                for: confirmedAt,
                calendar: calendar
            ) else {
                throw AppStoreError.invalidActionPlan
            }
            let confirmedKey = confirmed.year * 10_000 + confirmed.month * 100 + confirmed.day
            let reviewKey = reviewDate.year * 10_000 + reviewDate.month * 100 + reviewDate.day
            let targetKey = targetDate.year * 10_000 + targetDate.month * 100 + targetDate.day
            guard confirmedKey <= reviewKey,
                  reviewKey <= targetKey else {
                throw AppStoreError.invalidActionPlan
            }
            let proposal = try ActionPlanProposalBuilder(timeZone: timeZone).build(
                ledger: current,
                referenceDate: confirmedAt
            )
            if current.actionPlanHistory.plans.contains(where: { plan in
                plan.reportingCurrency == proposal.reportingCurrency &&
                    plan.formulaVersion == proposal.formulaVersion &&
                    plan.allocationPolicyID == proposal.allocationPolicyID &&
                    plan.tasks.map { ($0.categorySnapshot, $0.priority) }
                        .elementsEqual(
                            proposal.tasks.map { ($0.categorySnapshot, $0.priority) },
                            by: { lhs, rhs in lhs.0 == rhs.0 && lhs.1 == rhs.1 }
                        )
            }) {
                return current
            }
            guard proposal.fingerprint == proposalFingerprint else {
                throw AppStoreError.staleActionPlanProposal
            }
            let tasks = try proposal.tasks.map { proposed in
                try ActionPlanTask(
                    id: UUID(),
                    categorySnapshot: proposed.categorySnapshot,
                    priority: proposed.priority,
                    status: .pending,
                    statusUpdatedAt: confirmedAt,
                    targetDate: targetDate,
                    reviewDate: reviewDate
                )
            }
            let plan = try ActionPlan(
                id: UUID(),
                title: title,
                createdAt: confirmedAt,
                targetDate: targetDate,
                reviewDate: reviewDate,
                sourceLedgerRevision: proposal.sourceLedgerRevision,
                reportingCurrency: proposal.reportingCurrency,
                formulaVersion: proposal.formulaVersion,
                allocationPolicyID: proposal.allocationPolicyID,
                proposalFingerprint: proposal.fingerprint,
                dataQuality: proposal.dataQuality,
                dataGaps: proposal.dataGaps,
                tasks: tasks,
                reviews: [],
                archivedAt: nil
            )
            return try self.replacingSnapshot(
                in: current,
                actionPlanHistory: current.actionPlanHistory.appending(plan)
            )
        }
    }

    @discardableResult
    public func updateActionPlanTaskStatus(
        planID: UUID,
        taskID: UUID,
        status: ActionPlanTaskStatus,
        at changedAt: Date
    ) async -> Bool {
        await mutate { current in
            guard let plan = current.actionPlanHistory.plans.first(where: { $0.id == planID }) else {
                throw AppStoreError.missingActionPlan(planID)
            }
            guard plan.tasks.contains(where: { $0.id == taskID }) else {
                throw AppStoreError.missingActionPlanTask(taskID)
            }
            let updated = try plan.updatingTaskStatus(
                taskID: taskID,
                status: status,
                at: changedAt
            )
            return try self.replacingSnapshot(
                in: current,
                actionPlanHistory: current.actionPlanHistory.replacing(updated)
            )
        }
    }

    @discardableResult
    public func recordActionPlanReview(
        planID: UUID,
        at reviewedAt: Date,
        timeZone: TimeZone
    ) async -> Bool {
        await mutate { current in
            guard let plan = current.actionPlanHistory.plans.first(where: { $0.id == planID }) else {
                throw AppStoreError.missingActionPlan(planID)
            }
            let review = try ActionPlanReviewBuilder(timeZone: timeZone).build(
                plan: plan,
                ledger: current,
                reviewedAt: reviewedAt
            )
            let updated = try plan.appendingReview(review)
            return try self.replacingSnapshot(
                in: current,
                actionPlanHistory: current.actionPlanHistory.replacing(updated)
            )
        }
    }

    @discardableResult
    public func archiveActionPlan(id: UUID, at archivedAt: Date) async -> Bool {
        await mutate { current in
            guard let plan = current.actionPlanHistory.plans.first(where: { $0.id == id }) else {
                throw AppStoreError.missingActionPlan(id)
            }
            guard plan.archivedAt == nil else { return current }
            let updated = try plan.archiving(at: archivedAt)
            return try self.replacingSnapshot(
                in: current,
                actionPlanHistory: current.actionPlanHistory.replacing(updated)
            )
        }
    }

    public func addAsset(_ asset: Asset) async {
        await mutate { current in
            try self.requireAssignableAccount(for: asset, in: current)
            guard !current.portfolio.assets.contains(where: { $0.id == asset.id }) else {
                throw AppStoreError.duplicateAsset(asset.id)
            }
            return try self.replacingPortfolio(
                in: current,
                assets: current.portfolio.assets + [asset]
            )
        }
    }

    @discardableResult
    public func addInstitution(_ institution: Institution) async -> Bool {
        await mutate { current in
            guard !institution.isArchived else {
                throw AppStoreError.institutionLifecycleRequiresDedicatedAction(institution.id)
            }
            guard current.institutions.count < LedgerSnapshot.maximumInstitutionCount else {
                throw AppStoreError.institutionLimitReached
            }
            guard !current.institutions.contains(where: { $0.id == institution.id }) else {
                throw AppStoreError.duplicateInstitution(institution.id)
            }
            guard institution.isArchived || !current.institutions.contains(where: {
                !$0.isArchived
                    && ledgerNameComparisonKey($0.name)
                        == ledgerNameComparisonKey(institution.name)
            }) else {
                throw AppStoreError.duplicateInstitutionName
            }
            return try self.replacingSnapshot(
                in: current,
                institutions: current.institutions + [institution]
            )
        }
    }

    @discardableResult
    public func updateInstitution(_ institution: Institution) async -> Bool {
        await mutate { current in
            guard let index = current.institutions.firstIndex(where: {
                $0.id == institution.id
            }) else {
                throw AppStoreError.missingInstitution(institution.id)
            }
            let original = current.institutions[index]
            guard !original.isArchived else {
                throw AppStoreError.archivedInstitutionImmutable(institution.id)
            }
            guard institution.isArchived == original.isArchived else {
                throw AppStoreError.institutionLifecycleRequiresDedicatedAction(institution.id)
            }
            var institutions = current.institutions
            guard institution.isArchived || !institutions.contains(where: {
                $0.id != institution.id
                    && !$0.isArchived
                    && ledgerNameComparisonKey($0.name)
                        == ledgerNameComparisonKey(institution.name)
            }) else {
                throw AppStoreError.duplicateInstitutionName
            }
            institutions[index] = institution
            return try self.replacingSnapshot(in: current, institutions: institutions)
        }
    }

    @discardableResult
    public func archiveInstitution(id: UUID) async -> Bool {
        await mutate { current in
            guard let index = current.institutions.firstIndex(where: { $0.id == id }) else {
                throw AppStoreError.missingInstitution(id)
            }
            guard !current.institutions[index].isArchived else { return current }
            var institutions = current.institutions
            institutions[index] = try institutions[index].archiving()
            return try self.replacingSnapshot(in: current, institutions: institutions)
        }
    }

    @discardableResult
    public func deleteInstitution(id: UUID) async -> Bool {
        await mutate { current in
            guard current.institutions.contains(where: { $0.id == id }) else {
                throw AppStoreError.missingInstitution(id)
            }
            guard !current.referencedInstitutionIDs.contains(id) else {
                throw AppStoreError.institutionHasAccountHistory(id)
            }
            return try self.replacingSnapshot(
                in: current,
                institutions: current.institutions.filter { $0.id != id }
            )
        }
    }

    @discardableResult
    public func addAccount(_ account: Account) async -> Bool {
        await mutate { current in
            guard !account.isArchived else {
                throw AppStoreError.accountLifecycleRequiresDedicatedAction(account.id)
            }
            guard current.accounts.count < LedgerSnapshot.maximumAccountCount else {
                throw AppStoreError.accountLimitReached
            }
            guard !current.accounts.contains(where: { $0.id == account.id }) else {
                throw AppStoreError.duplicateAccount(account.id)
            }
            if let institutionID = account.institutionID {
                guard let institution = current.institutions.first(where: {
                    $0.id == institutionID
                }) else {
                    throw AppStoreError.missingInstitution(institutionID)
                }
                guard !institution.isArchived else {
                    throw AppStoreError.inactiveInstitution(institutionID)
                }
            }
            guard account.isArchived || !current.accounts.contains(where: {
                !$0.isArchived
                    && ledgerNameComparisonKey($0.name)
                        == ledgerNameComparisonKey(account.name)
            }) else {
                throw AppStoreError.duplicateAccountName
            }
            return try self.replacingSnapshot(
                in: current,
                accounts: current.accounts + [account]
            )
        }
    }

    @discardableResult
    public func updateAccount(_ account: Account) async -> Bool {
        await mutate { current in
            guard let index = current.accounts.firstIndex(where: {
                $0.id == account.id
            }) else {
                throw AppStoreError.missingAccount(account.id)
            }
            let original = current.accounts[index]
            guard !original.isArchived else {
                throw AppStoreError.archivedAccountImmutable(account.id)
            }
            guard account.isArchived == original.isArchived else {
                throw AppStoreError.accountLifecycleRequiresDedicatedAction(account.id)
            }
            if account.institutionID != original.institutionID,
               let institutionID = account.institutionID {
                guard let institution = current.institutions.first(where: {
                    $0.id == institutionID
                }) else {
                    throw AppStoreError.missingInstitution(institutionID)
                }
                guard !institution.isArchived else {
                    throw AppStoreError.inactiveInstitution(institutionID)
                }
            }
            var accounts = current.accounts
            guard account.isArchived || !accounts.contains(where: {
                $0.id != account.id
                    && !$0.isArchived
                    && ledgerNameComparisonKey($0.name)
                        == ledgerNameComparisonKey(account.name)
            }) else {
                throw AppStoreError.duplicateAccountName
            }
            accounts[index] = account
            return try self.replacingSnapshot(in: current, accounts: accounts)
        }
    }

    @discardableResult
    public func archiveAccount(id: UUID) async -> Bool {
        await mutate { current in
            guard let index = current.accounts.firstIndex(where: { $0.id == id }) else {
                throw AppStoreError.missingAccount(id)
            }
            guard !current.accounts[index].isArchived else { return current }
            let activeAssetCount = current.portfolio.activeAssets.count {
                $0.accountID == id
            }
            guard activeAssetCount == 0 else {
                throw AppStoreError.accountHasActiveAssets(
                    accountID: id,
                    count: activeAssetCount
                )
            }
            var accounts = current.accounts
            accounts[index] = try accounts[index].archiving()
            return try self.replacingSnapshot(in: current, accounts: accounts)
        }
    }

    @discardableResult
    public func deleteAccount(id: UUID) async -> Bool {
        await mutate { current in
            guard current.accounts.contains(where: { $0.id == id }) else {
                throw AppStoreError.missingAccount(id)
            }
            guard !current.transfers.contains(where: {
                $0.sourceAccountID == id || $0.destinationAccountID == id
            }) else {
                throw AppStoreError.accountHasTransferHistory(id)
            }
            guard !current.referencedAccountIDs.contains(id) else {
                throw AppStoreError.accountHasAssetHistory(id)
            }
            return try self.replacingSnapshot(
                in: current,
                accounts: current.accounts.filter { $0.id != id }
            )
        }
    }

    @discardableResult
    public func addTransfer(_ transfer: Transfer) async -> Bool {
        await mutate { current in
            guard !transfer.isVoided else {
                throw AppStoreError.voidedTransfer(transfer.id)
            }
            guard current.transfers.count < LedgerSnapshot.maximumTransferCount else {
                throw AppStoreError.transferLimitReached
            }
            guard !current.transfers.contains(where: { $0.id == transfer.id }) else {
                throw AppStoreError.duplicateTransfer(transfer.id)
            }
            for accountID in [
                transfer.sourceAccountID,
                transfer.destinationAccountID
            ] {
                guard let account = current.accounts.first(where: {
                    $0.id == accountID
                }) else {
                    throw AppStoreError.missingAccount(accountID)
                }
                guard !account.isArchived else {
                    throw AppStoreError.inactiveAccount(accountID)
                }
            }
            guard try self.isTransferDateAllowed(transfer.date) else {
                throw AppStoreError.futureTransferDate
            }
            return try self.replacingSnapshot(
                in: current,
                transfers: current.transfers + [transfer]
            )
        }
    }

    @discardableResult
    public func voidTransfer(id: UUID) async -> Bool {
        await mutate { current in
            guard let index = current.transfers.firstIndex(where: { $0.id == id }) else {
                throw AppStoreError.missingTransfer(id)
            }
            guard !current.transfers[index].isVoided else {
                throw AppStoreError.voidedTransfer(id)
            }
            var transfers = current.transfers
            transfers[index] = try transfers[index].voiding()
            return try self.replacingSnapshot(in: current, transfers: transfers)
        }
    }

    public func addAsset(_ asset: Asset, initialValuation: Valuation) async {
        await mutate { current in
            try self.requireAssignableAccount(for: asset, in: current)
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

    @discardableResult
    public func applyAssetImport(_ proposal: AssetImportProposal) async -> Bool {
        await mutate { current in
            let batch = proposal.batch
            guard !current.importHistory.batches.contains(where: {
                !$0.isReverted && $0.fileFingerprint == batch.fileFingerprint
            }) else {
                throw AppStoreError.duplicateImportFile(batch.fileFingerprint)
            }
            guard !current.importHistory.batches.contains(where: { $0.id == batch.id }) else {
                throw AppStoreError.duplicateImportBatch(batch.id)
            }

            let activeIdentities = Set(current.importHistory.batches.lazy
                .filter { !$0.isReverted }
                .flatMap(\.acceptedRows)
                .compactMap(\.identityFingerprint))
            for row in batch.acceptedRows {
                try self.requireAssignableAccount(for: row.asset, in: current)
                guard !current.portfolio.assets.contains(where: { $0.id == row.asset.id }),
                      !current.portfolio.valuations.contains(where: {
                          $0.id == row.valuation.id
                            || ($0.assetID == row.valuation.assetID
                                && $0.asOf == row.valuation.asOf)
                      }),
                      row.identityFingerprint.map({ !activeIdentities.contains($0) }) ?? true
                else {
                    throw AppStoreError.invalidImportProposal
                }
            }

            do {
                let portfolio = try Portfolio(
                    assets: current.portfolio.assets + batch.acceptedRows.map(\.asset),
                    liabilities: current.portfolio.liabilities,
                    valuations: current.portfolio.valuations
                        + batch.acceptedRows.map(\.valuation)
                )
                let history = try ImportHistory(
                    batches: current.importHistory.batches + [batch]
                )
                return try self.replacingSnapshot(
                    in: current,
                    portfolio: portfolio,
                    importHistory: history
                )
            } catch is ImportHistoryError {
                throw AppStoreError.invalidImportProposal
            }
        }
    }

    @discardableResult
    public func revertAssetImport(batchID: UUID) async -> Bool {
        await mutate { current in
            guard let batchIndex = current.importHistory.batches.firstIndex(where: {
                $0.id == batchID
            }) else {
                throw AppStoreError.missingImportBatch(batchID)
            }
            let batch = current.importHistory.batches[batchIndex]
            guard !batch.isReverted else {
                throw AppStoreError.importBatchAlreadyReverted(batchID)
            }

            let importedAssetIDs = Set(batch.acceptedRows.map(\.asset.id))
            let importedValuationIDs = Set(batch.acceptedRows.map(\.valuation.id))
            for row in batch.acceptedRows {
                guard current.portfolio.assets.contains(row.asset),
                      current.portfolio.valuations.contains(row.valuation) else {
                    throw AppStoreError.importBatchChanged(batchID)
                }
            }
            let hasAdditionalValuations = current.portfolio.valuations.contains {
                importedAssetIDs.contains($0.assetID) && !importedValuationIDs.contains($0.id)
            }
            let hasTransactions = current.analysisInputState.transactions.contains {
                importedAssetIDs.contains($0.assetID)
            }
            let hasHistoryCoverage = !importedAssetIDs.isDisjoint(
                with: current.analysisInputState.completeTransactionHistoryAssetIDs
            )
            guard !hasAdditionalValuations, !hasTransactions, !hasHistoryCoverage else {
                throw AppStoreError.importBatchHasDependencies(batchID)
            }

            var batches = current.importHistory.batches
            batches[batchIndex] = try batch.reverting(at: self.clock.now())
            do {
                let portfolio = try Portfolio(
                    assets: current.portfolio.assets.filter {
                        !importedAssetIDs.contains($0.id)
                    },
                    liabilities: current.portfolio.liabilities,
                    valuations: current.portfolio.valuations.filter {
                        !importedValuationIDs.contains($0.id)
                    }
                )
                return try self.replacingSnapshot(
                    in: current,
                    portfolio: portfolio,
                    importHistory: ImportHistory(batches: batches)
                )
            } catch is ImportHistoryError {
                throw AppStoreError.invalidImportProposal
            }
        }
    }

    public func updateAsset(_ asset: Asset) async {
        await mutate { current in
            guard let index = current.portfolio.assets.firstIndex(where: { $0.id == asset.id }) else {
                throw AppStoreError.missingAsset(asset.id)
            }
            let original = current.portfolio.assets[index]
            try self.requireAssignableAccount(
                for: asset,
                preserving: original.accountID,
                in: current
            )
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
            if let existingValuation = current.portfolio.valuations.first(where: {
                $0.id == valuation.id
            }), existingValuation.assetID != asset.id {
                throw AppStoreError.valuationAssetMismatch
            }
            let original = current.portfolio.assets[index]
            try self.requireAssignableAccount(
                for: asset,
                preserving: original.accountID,
                in: current
            )
            if original.currency != asset.currency,
               current.portfolio.valuations.contains(where: { $0.assetID == asset.id })
                || current.analysisInputState.transactions.contains(where: {
                    $0.assetID == asset.id
                }) {
                throw AppStoreError.assetCurrencyChangeRequiresMigration
            }
            var assets = current.portfolio.assets
            assets[index] = asset
            if current.portfolio.valuations.contains(where: {
                $0.id != valuation.id
                    && $0.assetID == valuation.assetID
                    && $0.asOf == valuation.asOf
            }) {
                throw AppStoreError.valuationDateConflict(
                    assetID: valuation.assetID,
                    asOf: valuation.asOf
                )
            }
            let valuations = current.portfolio.valuations.filter {
                $0.id != valuation.id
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
                maturityDate: asset.maturityDate,
                renewalDate: asset.renewalDate,
                accountID: asset.accountID,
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
    public func applyOnboardingConfiguration(
        reportingCurrency: Currency,
        riskProfile: RiskProfileVersion
    ) async -> Bool {
        await mutate { current in
            if let existing = current.analysisInputState.riskProfileVersion,
               existing != riskProfile {
                throw AppStoreError.riskProfileVersionIdentityConflict(existing.id)
            }
            let state = try current.analysisInputState.replacingRiskProfileVersion(
                riskProfile
            )
            guard current.reportingCurrency != reportingCurrency
                    || state != current.analysisInputState else {
                return current
            }
            return try self.replacingSnapshot(
                in: current,
                reportingCurrency: reportingCurrency,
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
    public func applyMarketData(_ proposal: MarketRefreshProposal) async -> Bool {
        await mutate { current in
            let applicationTime = self.clock.now()
            guard proposal.ledgerRevision == current.revision else {
                throw AppStoreError.marketDataRevisionMismatch(
                    expected: current.revision,
                    actual: proposal.ledgerRevision
                )
            }
            guard BusinessDateValidator.isSupportedUTCInstant(applicationTime),
                  proposal.generatedAt.timeIntervalSinceReferenceDate.isFinite,
                  proposal.generatedAt <= applicationTime else {
                throw AppStoreError.invalidMarketDataProposal
            }

            let assetsByID = Dictionary(
                uniqueKeysWithValues: current.portfolio.assets.map { ($0.id, $0) }
            )
            let latestValuationDates = current.portfolio.valuations.reduce(
                into: [UUID: Date]()
            ) { result, valuation in
                result[valuation.assetID] = max(
                    result[valuation.assetID] ?? .distantPast,
                    valuation.asOf
                )
            }
            var seenAssetIDs = Set<UUID>()
            var valuationReplacementKeys = Set<MarketValuationTimestampKey>()
            for update in proposal.valuationUpdates {
                let licenseIsValid = update.licenseValidThrough.map {
                    BusinessDateValidator.isSupportedUTCInstant($0)
                        && update.freshThrough <= $0
                        && applicationTime <= $0
                } ?? true
                guard let expectedValue = try? update.quote.price.multiplied(
                    by: update.quantity
                ) else {
                    throw AppStoreError.invalidMarketDataProposal
                }
                guard seenAssetIDs.insert(update.assetID).inserted,
                      let asset = assetsByID[update.assetID],
                      !asset.isArchived,
                      asset.instrumentIdentifier == update.instrument,
                      asset.quantity == update.quantity,
                      update.quantity > .zero,
                      update.quote.instrument == update.instrument,
                      update.quote.price.currency == asset.currency,
                      update.quote.marketTime <= proposal.generatedAt,
                      update.quote.provenance.retrievedAt <= proposal.generatedAt,
                      update.freshThrough.timeIntervalSinceReferenceDate.isFinite,
                      update.freshThrough > update.quote.provenance.retrievedAt,
                      update.freshThrough.timeIntervalSince(
                        update.quote.provenance.retrievedAt
                      ) <= TimeInterval(ProviderDescriptor.maximumTTLSeconds),
                      applicationTime <= update.freshThrough,
                      licenseIsValid,
                      update.quote.provenance.permittedUse == .commercialDisplay,
                      update.valuation.assetID == asset.id,
                      update.valuation.value == expectedValue,
                      update.valuation.asOf == update.quote.marketTime,
                      update.valuation.method == .marketPrice,
                      update.valuation.source == MarketRefreshService.sourceDescription(
                          update.quote.provenance,
                          usage: nil
                      ),
                      (latestValuationDates[asset.id] ?? .distantPast)
                        <= update.quote.marketTime else {
                    throw AppStoreError.invalidMarketDataProposal
                }
                valuationReplacementKeys.insert(
                    MarketValuationTimestampKey(
                        assetID: update.assetID,
                        asOf: update.valuation.asOf
                    )
                )
            }
            let valuations = current.portfolio.valuations.filter {
                !valuationReplacementKeys.contains(
                    MarketValuationTimestampKey(assetID: $0.assetID, asOf: $0.asOf)
                )
            } + proposal.valuationUpdates.map(\.valuation)

            let requiredPairs = Set(MarketRefreshService.requiredCurrencyPairs(in: current))
            let latestFXDates = current.exchangeRateBook.rates.reduce(
                into: [ReciprocalCurrencyPairKey: Date]()
            ) { result, rate in
                let key = ReciprocalCurrencyPairKey(base: rate.base, quote: rate.quote)
                result[key] = max(result[key] ?? .distantPast, rate.asOf)
            }
            var seenPairs = Set<CurrencyPair>()
            var rateReplacementKeys = Set<MarketRateTimestampKey>()
            for update in proposal.fxRateUpdates {
                let licenseIsValid = update.licenseValidThrough.map {
                    BusinessDateValidator.isSupportedUTCInstant($0)
                        && update.freshThrough <= $0
                        && applicationTime <= $0
                } ?? true
                guard let pair = try? CurrencyPair(
                    base: update.externalRate.base,
                    quote: update.externalRate.quote
                ),
                      requiredPairs.contains(pair),
                      seenPairs.insert(pair).inserted,
                      update.externalRate.provenance.permittedUse == .commercialDisplay,
                      update.externalRate.marketTime <= proposal.generatedAt,
                      update.externalRate.provenance.retrievedAt <= proposal.generatedAt,
                      update.freshThrough.timeIntervalSinceReferenceDate.isFinite,
                      update.freshThrough > update.externalRate.provenance.retrievedAt,
                      update.freshThrough.timeIntervalSince(
                        update.externalRate.provenance.retrievedAt
                      ) <= TimeInterval(ProviderDescriptor.maximumTTLSeconds),
                      applicationTime <= update.freshThrough,
                      licenseIsValid,
                      update.rate.base == update.externalRate.base,
                      update.rate.quote == update.externalRate.quote,
                      update.rate.rate == update.externalRate.rate,
                      update.rate.asOf == update.externalRate.marketTime,
                      update.rate.source == MarketRefreshService.sourceDescription(
                          update.externalRate.provenance,
                          usage: update.externalRate.usage
                      ),
                      (latestFXDates[
                        ReciprocalCurrencyPairKey(base: pair.base, quote: pair.quote)
                      ] ?? .distantPast) <= update.rate.asOf else {
                    throw AppStoreError.invalidMarketDataProposal
                }
                rateReplacementKeys.insert(
                    MarketRateTimestampKey(
                        pair: ReciprocalCurrencyPairKey(
                            base: pair.base,
                            quote: pair.quote
                        ),
                        asOf: update.rate.asOf
                    )
                )
            }
            let rates = current.exchangeRateBook.rates.filter {
                !rateReplacementKeys.contains(
                    MarketRateTimestampKey(
                        pair: ReciprocalCurrencyPairKey(base: $0.base, quote: $0.quote),
                        asOf: $0.asOf
                    )
                )
            } + proposal.fxRateUpdates.map(\.rate)

            guard !proposal.valuationUpdates.isEmpty || !proposal.fxRateUpdates.isEmpty else {
                return current
            }
            let portfolio = try Portfolio(
                assets: current.portfolio.assets,
                liabilities: current.portfolio.liabilities,
                valuations: valuations
            )
            let book = try ExchangeRateBook(
                rates: rates,
                snapshotDate: max(current.exchangeRateBook.snapshotDate, proposal.generatedAt)
            )
            return try self.replacingSnapshot(
                in: current,
                portfolio: portfolio,
                exchangeRateBook: book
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
            guard proposed != current else {
                loadState = .loaded
                lastError = nil
                return true
            }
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
                 .missingAssetForHistoryCoverage,
                 .missingAssetForImportBatch,
                 .missingValuationForImportBatch:
                fail(.invalidAnalysisInput)
            case .invalidRevision, .invalidUpdatedAt, .invalidActionPlanHistory,
                 .duplicateInstitution, .duplicateAccount, .duplicateTransfer,
                 .duplicateActiveInstitutionName, .duplicateActiveAccountName,
                 .institutionLimitExceeded, .accountLimitExceeded,
                 .transferLimitExceeded,
                 .missingInstitutionForAccount,
                 .missingAccountForAsset, .inactiveAccountForActiveAsset,
                 .missingInstitutionForReferenceHistory,
                 .missingAccountForReferenceHistory,
                 .missingAccountForTransfer:
                fail(.invalidSnapshot)
            }
        } catch is AnalysisInputStateError {
            fail(.invalidAnalysisInput)
        } catch is PeriodicReportError, is PeriodicReportHistoryError {
            fail(.invalidPeriodicReport)
        } catch is ActionPlanError, is ActionPlanProposalError {
            fail(.invalidActionPlan)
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

    private func requireAssignableAccount(
        for asset: Asset,
        preserving originalAccountID: UUID? = nil,
        in current: LedgerSnapshot
    ) throws {
        guard let accountID = asset.accountID,
              accountID != originalAccountID else { return }
        guard let account = current.accounts.first(where: { $0.id == accountID }) else {
            throw AppStoreError.missingAccount(accountID)
        }
        guard !account.isArchived else {
            throw AppStoreError.inactiveAccount(accountID)
        }
    }

    private func isTransferDateAllowed(_ date: FinancialDate) throws -> Bool {
        guard let timeZone = TimeZone(identifier: "Asia/Shanghai") else {
            throw AppStoreError.invalidSnapshot
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        guard let today = BusinessDateValidator.supportedComponents(
            for: clock.now(),
            calendar: calendar
        ) else {
            throw AppStoreError.invalidSnapshot
        }
        let transferKey = date.year * 10_000 + date.month * 100 + date.day
        let todayKey = today.year * 10_000 + today.month * 100 + today.day
        return transferKey <= todayKey
    }

    private func replacingSnapshot(
        in current: LedgerSnapshot,
        portfolio: Portfolio? = nil,
        exchangeRateBook: ExchangeRateBook? = nil,
        reportingCurrency: Currency? = nil,
        analysisInputState: AnalysisInputState? = nil,
        importHistory: ImportHistory? = nil,
        reportHistory: PeriodicReportHistory? = nil,
        actionPlanHistory: ActionPlanHistory? = nil,
        institutions: [Institution]? = nil,
        accounts: [Account]? = nil,
        transfers: [Transfer]? = nil,
        referencedInstitutionIDs: [UUID]? = nil,
        referencedAccountIDs: [UUID]? = nil
    ) throws -> LedgerSnapshot {
        let (nextRevision, overflow) = current.revision.addingReportingOverflow(1)
        guard !overflow else {
            throw AppStoreError.revisionOverflow
        }
        return try LedgerSnapshot(
            portfolio: portfolio ?? current.portfolio,
            exchangeRateBook: exchangeRateBook ?? current.exchangeRateBook,
            reportingCurrency: reportingCurrency ?? current.reportingCurrency,
            analysisInputState: analysisInputState ?? current.analysisInputState,
            importHistory: importHistory ?? current.importHistory,
            reportHistory: reportHistory ?? current.reportHistory,
            actionPlanHistory: actionPlanHistory ?? current.actionPlanHistory,
            institutions: institutions ?? current.institutions,
            accounts: accounts ?? current.accounts,
            transfers: transfers ?? current.transfers,
            referencedInstitutionIDs:
                referencedInstitutionIDs ?? current.referencedInstitutionIDs,
            referencedAccountIDs: referencedAccountIDs ?? current.referencedAccountIDs,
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

private struct MarketValuationTimestampKey: Hashable {
    let assetID: UUID
    let asOf: Date
}

private struct MarketRateTimestampKey: Hashable {
    let pair: ReciprocalCurrencyPairKey
    let asOf: Date
}
