import Foundation

public enum LedgerSnapshotError: Error, Equatable, Sendable {
    case invalidRevision
    case invalidUpdatedAt
    case missingAssetForTransaction(transactionID: UUID, assetID: UUID)
    case transactionCurrencyMismatch(
        transactionID: UUID,
        expected: Currency,
        actual: Currency
    )
    case missingAssetForHistoryCoverage(UUID)
    case missingAssetForImportBatch(batchID: UUID, assetID: UUID)
    case missingValuationForImportBatch(batchID: UUID, valuationID: UUID)
    case invalidActionPlanHistory
    case duplicateInstitution(UUID)
    case duplicateAccount(UUID)
    case duplicateTransfer(UUID)
    case duplicateActiveInstitutionName(String)
    case duplicateActiveAccountName(String)
    case institutionLimitExceeded
    case accountLimitExceeded
    case transferLimitExceeded
    case missingInstitutionForAccount(accountID: UUID, institutionID: UUID)
    case missingAccountForAsset(assetID: UUID, accountID: UUID)
    case inactiveAccountForActiveAsset(assetID: UUID, accountID: UUID)
    case missingInstitutionForReferenceHistory(UUID)
    case missingAccountForReferenceHistory(UUID)
    case missingAccountForTransfer(transferID: UUID, accountID: UUID)
}

public struct LedgerSnapshot: Codable, Equatable, Sendable {
    public static let maximumInstitutionCount = 100
    public static let maximumAccountCount = 500
    public static let maximumTransferCount = 10_000

    public let portfolio: Portfolio
    public let exchangeRateBook: ExchangeRateBook
    public let reportingCurrency: Currency
    public let analysisInputState: AnalysisInputState
    public let importHistory: ImportHistory
    public let reportHistory: PeriodicReportHistory
    public let actionPlanHistory: ActionPlanHistory
    public let institutions: [Institution]
    public let accounts: [Account]
    public let transfers: [Transfer]
    public let referencedInstitutionIDs: [UUID]
    public let referencedAccountIDs: [UUID]
    public let revision: Int
    public let updatedAt: Date
    public let updatedAtMillisecondsSince1970: Int64

    public init(
        portfolio: Portfolio,
        exchangeRateBook: ExchangeRateBook,
        reportingCurrency: Currency,
        analysisInputState: AnalysisInputState = .empty,
        importHistory: ImportHistory = .empty,
        reportHistory: PeriodicReportHistory = .empty,
        actionPlanHistory: ActionPlanHistory = .empty,
        institutions: [Institution] = [],
        accounts: [Account] = [],
        transfers: [Transfer] = [],
        referencedInstitutionIDs: [UUID] = [],
        referencedAccountIDs: [UUID] = [],
        revision: Int,
        updatedAt: Date
    ) throws {
        guard revision >= 0 else {
            throw LedgerSnapshotError.invalidRevision
        }
        guard updatedAt.timeIntervalSinceReferenceDate.isFinite else {
            throw LedgerSnapshotError.invalidUpdatedAt
        }
        guard institutions.count <= Self.maximumInstitutionCount else {
            throw LedgerSnapshotError.institutionLimitExceeded
        }
        guard accounts.count <= Self.maximumAccountCount else {
            throw LedgerSnapshotError.accountLimitExceeded
        }
        guard transfers.count <= Self.maximumTransferCount else {
            throw LedgerSnapshotError.transferLimitExceeded
        }
        var institutionsByID: [UUID: Institution] = [:]
        var institutionNames: Set<String> = []
        for institution in institutions {
            guard institutionsByID.updateValue(institution, forKey: institution.id) == nil else {
                throw LedgerSnapshotError.duplicateInstitution(institution.id)
            }
            if !institution.isArchived {
                let key = ledgerNameComparisonKey(institution.name)
                guard institutionNames.insert(key).inserted else {
                    throw LedgerSnapshotError.duplicateActiveInstitutionName(institution.name)
                }
            }
        }
        var accountsByID: [UUID: Account] = [:]
        var accountNames: Set<String> = []
        for account in accounts {
            guard accountsByID.updateValue(account, forKey: account.id) == nil else {
                throw LedgerSnapshotError.duplicateAccount(account.id)
            }
            if let institutionID = account.institutionID {
                guard institutionsByID[institutionID] != nil else {
                    throw LedgerSnapshotError.missingInstitutionForAccount(
                        accountID: account.id,
                        institutionID: institutionID
                    )
                }
            }
            if !account.isArchived {
                let key = ledgerNameComparisonKey(account.name)
                guard accountNames.insert(key).inserted else {
                    throw LedgerSnapshotError.duplicateActiveAccountName(account.name)
                }
            }
        }
        let referencedInstitutions = Set(referencedInstitutionIDs).union(
            accounts.compactMap(\.institutionID)
        )
        for institutionID in referencedInstitutions where institutionsByID[institutionID] == nil {
            throw LedgerSnapshotError.missingInstitutionForReferenceHistory(institutionID)
        }
        let assetsByID = Dictionary(
            uniqueKeysWithValues: portfolio.assets.map { ($0.id, $0) }
        )
        for asset in portfolio.assets {
            guard let accountID = asset.accountID else { continue }
            guard let account = accountsByID[accountID] else {
                throw LedgerSnapshotError.missingAccountForAsset(
                    assetID: asset.id,
                    accountID: accountID
                )
            }
            guard asset.isArchived || !account.isArchived else {
                throw LedgerSnapshotError.inactiveAccountForActiveAsset(
                    assetID: asset.id,
                    accountID: accountID
                )
            }
        }
        var transferIDs: Set<UUID> = []
        for transfer in transfers {
            guard transferIDs.insert(transfer.id).inserted else {
                throw LedgerSnapshotError.duplicateTransfer(transfer.id)
            }
            for accountID in [
                transfer.sourceAccountID,
                transfer.destinationAccountID
            ] where accountsByID[accountID] == nil {
                throw LedgerSnapshotError.missingAccountForTransfer(
                    transferID: transfer.id,
                    accountID: accountID
                )
            }
        }
        let referencedAccounts = Set(referencedAccountIDs).union(
            portfolio.assets.compactMap(\.accountID)
        ).union(transfers.flatMap {
            [$0.sourceAccountID, $0.destinationAccountID]
        })
        for accountID in referencedAccounts where accountsByID[accountID] == nil {
            throw LedgerSnapshotError.missingAccountForReferenceHistory(accountID)
        }
        for transaction in analysisInputState.transactions {
            guard let asset = assetsByID[transaction.assetID] else {
                throw LedgerSnapshotError.missingAssetForTransaction(
                    transactionID: transaction.id,
                    assetID: transaction.assetID
                )
            }
            guard transaction.currency == asset.currency else {
                throw LedgerSnapshotError.transactionCurrencyMismatch(
                    transactionID: transaction.id,
                    expected: asset.currency,
                    actual: transaction.currency
                )
            }
        }
        for assetID in analysisInputState.completeTransactionHistoryAssetIDs
        where assetsByID[assetID] == nil {
            throw LedgerSnapshotError.missingAssetForHistoryCoverage(assetID)
        }
        let valuationIDs = Set(portfolio.valuations.map(\.id))
        for batch in importHistory.batches where !batch.isReverted {
            for row in batch.acceptedRows {
                guard assetsByID[row.asset.id] != nil else {
                    throw LedgerSnapshotError.missingAssetForImportBatch(
                        batchID: batch.id,
                        assetID: row.asset.id
                    )
                }
                guard valuationIDs.contains(row.valuation.id) else {
                    throw LedgerSnapshotError.missingValuationForImportBatch(
                        batchID: batch.id,
                        valuationID: row.valuation.id
                    )
                }
            }
        }
        let milliseconds = (updatedAt.timeIntervalSince1970 * 1_000).rounded(.towardZero)
        guard milliseconds.isFinite,
              let canonicalMilliseconds = Int64(exactly: milliseconds) else {
            throw LedgerSnapshotError.invalidUpdatedAt
        }
        let canonicalUpdatedAt = Date(
            timeIntervalSince1970: Double(canonicalMilliseconds) / 1_000
        )
        for plan in actionPlanHistory.plans {
            let sourceBelongsToSnapshot = plan.restoredAtLedgerRevision.map {
                $0 <= revision
            } ?? (plan.sourceLedgerRevision <= revision)
            guard sourceBelongsToSnapshot,
                  ledgerInstant(plan.createdAt, isNotAfter: canonicalMilliseconds),
                  plan.tasks.allSatisfy({
                      ledgerInstant($0.statusUpdatedAt, isNotAfter: canonicalMilliseconds)
                  }),
                  plan.reviews.allSatisfy({
                      (plan.restoredAtLedgerRevision != nil ||
                          $0.sourceLedgerRevision <= revision) &&
                          ledgerInstant($0.reviewedAt, isNotAfter: canonicalMilliseconds)
                  }),
                  plan.archivedAt.map({
                      ledgerInstant($0, isNotAfter: canonicalMilliseconds)
                  }) ?? true else {
                throw LedgerSnapshotError.invalidActionPlanHistory
            }
        }
        self.portfolio = portfolio
        self.exchangeRateBook = exchangeRateBook
        self.reportingCurrency = reportingCurrency
        self.analysisInputState = analysisInputState
        self.importHistory = importHistory
        self.reportHistory = reportHistory
        self.actionPlanHistory = actionPlanHistory
        self.institutions = institutions
        self.accounts = accounts
        self.transfers = transfers
        self.referencedInstitutionIDs = referencedInstitutions.sorted {
            $0.uuidString < $1.uuidString
        }
        self.referencedAccountIDs = referencedAccounts.sorted {
            $0.uuidString < $1.uuidString
        }
        self.revision = revision
        self.updatedAt = canonicalUpdatedAt
        updatedAtMillisecondsSince1970 = canonicalMilliseconds
    }

    private enum CodingKeys: String, CodingKey {
        case portfolio
        case exchangeRateBook
        case reportingCurrency
        case analysisInputState
        case importHistory
        case reportHistory
        case actionPlanHistory
        case institutions
        case accounts
        case transfers
        case referencedInstitutionIDs
        case referencedAccountIDs
        case revision
        case updatedAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let analysisInputState: AnalysisInputState
        if container.contains(.analysisInputState) {
            analysisInputState = try container.decode(
                AnalysisInputState.self,
                forKey: .analysisInputState
            )
        } else {
            analysisInputState = .empty
        }
        let importHistory: ImportHistory
        if container.contains(.importHistory) {
            importHistory = try container.decode(ImportHistory.self, forKey: .importHistory)
        } else {
            importHistory = .empty
        }
        let reportHistory: PeriodicReportHistory
        if container.contains(.reportHistory) {
            reportHistory = try container.decode(
                PeriodicReportHistory.self,
                forKey: .reportHistory
            )
        } else {
            reportHistory = .empty
        }
        let actionPlanHistory: ActionPlanHistory
        if container.contains(.actionPlanHistory) {
            actionPlanHistory = try container.decode(
                ActionPlanHistory.self,
                forKey: .actionPlanHistory
            )
        } else {
            actionPlanHistory = .empty
        }
        let institutions = try container.contains(.institutions)
            ? prismDecodeBoundedArray(
                Institution.self,
                from: container,
                forKey: .institutions,
                maximumCount: Self.maximumInstitutionCount,
                description: "Institution collection exceeds its limit."
            )
            : []
        let accounts = try container.contains(.accounts)
            ? prismDecodeBoundedArray(
                Account.self,
                from: container,
                forKey: .accounts,
                maximumCount: Self.maximumAccountCount,
                description: "Account collection exceeds its limit."
            )
            : []
        let transfers = try container.contains(.transfers)
            ? prismDecodeBoundedArray(
                Transfer.self,
                from: container,
                forKey: .transfers,
                maximumCount: Self.maximumTransferCount,
                description: "Transfer collection exceeds its limit."
            )
            : []
        let referencedInstitutionIDs = try container.contains(.referencedInstitutionIDs)
            ? prismDecodeBoundedArray(
                UUID.self,
                from: container,
                forKey: .referencedInstitutionIDs,
                maximumCount: Self.maximumInstitutionCount,
                description: "Institution reference history exceeds its limit."
            )
            : []
        let referencedAccountIDs = try container.contains(.referencedAccountIDs)
            ? prismDecodeBoundedArray(
                UUID.self,
                from: container,
                forKey: .referencedAccountIDs,
                maximumCount: Self.maximumAccountCount,
                description: "Account reference history exceeds its limit."
            )
            : []
        try self.init(
            portfolio: container.decode(Portfolio.self, forKey: .portfolio),
            exchangeRateBook: container.decode(ExchangeRateBook.self, forKey: .exchangeRateBook),
            reportingCurrency: container.decode(Currency.self, forKey: .reportingCurrency),
            analysisInputState: analysisInputState,
            importHistory: importHistory,
            reportHistory: reportHistory,
            actionPlanHistory: actionPlanHistory,
            institutions: institutions,
            accounts: accounts,
            transfers: transfers,
            referencedInstitutionIDs: referencedInstitutionIDs,
            referencedAccountIDs: referencedAccountIDs,
            revision: container.decode(Int.self, forKey: .revision),
            updatedAt: container.decode(Date.self, forKey: .updatedAt)
        )
    }

}

private func ledgerInstant(_ date: Date, isNotAfter limit: Int64) -> Bool {
    let milliseconds = (date.timeIntervalSince1970 * 1_000).rounded(.towardZero)
    guard milliseconds.isFinite,
          let value = Int64(exactly: milliseconds) else { return false }
    return value <= limit
}

public enum LedgerRepositoryError: Error, Equatable, Sendable {
    case loadFailed
    case saveFailed
    case staleRevision(current: Int, attempted: Int)
    case invalidRevisionTransition(expected: Int, proposed: Int)
}

public protocol LedgerRepository: Sendable {
    func load() async throws -> LedgerSnapshot
    func save(_ snapshot: LedgerSnapshot, expectedRevision: Int) async throws
    func close() async
}

public extension LedgerRepository {
    func close() async {}
}

public protocol AppClock: Sendable {
    func now() -> Date
}

public struct SystemAppClock: AppClock {
    public init() {}

    public func now() -> Date { Date() }
}
