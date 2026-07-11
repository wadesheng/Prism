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
}

public struct LedgerSnapshot: Codable, Equatable, Sendable {
    public let portfolio: Portfolio
    public let exchangeRateBook: ExchangeRateBook
    public let reportingCurrency: Currency
    public let analysisInputState: AnalysisInputState
    public let importHistory: ImportHistory
    public let reportHistory: PeriodicReportHistory
    public let actionPlanHistory: ActionPlanHistory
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
        revision: Int,
        updatedAt: Date
    ) throws {
        guard revision >= 0 else {
            throw LedgerSnapshotError.invalidRevision
        }
        guard updatedAt.timeIntervalSinceReferenceDate.isFinite else {
            throw LedgerSnapshotError.invalidUpdatedAt
        }
        let assetsByID = Dictionary(
            uniqueKeysWithValues: portfolio.assets.map { ($0.id, $0) }
        )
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
        try self.init(
            portfolio: container.decode(Portfolio.self, forKey: .portfolio),
            exchangeRateBook: container.decode(ExchangeRateBook.self, forKey: .exchangeRateBook),
            reportingCurrency: container.decode(Currency.self, forKey: .reportingCurrency),
            analysisInputState: analysisInputState,
            importHistory: importHistory,
            reportHistory: reportHistory,
            actionPlanHistory: actionPlanHistory,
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
}

public protocol AppClock: Sendable {
    func now() -> Date
}

public struct SystemAppClock: AppClock {
    public init() {}

    public func now() -> Date { Date() }
}
