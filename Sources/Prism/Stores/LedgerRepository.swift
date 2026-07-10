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
}

public struct LedgerSnapshot: Codable, Equatable, Sendable {
    public let portfolio: Portfolio
    public let exchangeRateBook: ExchangeRateBook
    public let reportingCurrency: Currency
    public let analysisInputState: AnalysisInputState
    public let revision: Int
    public let updatedAt: Date
    public let updatedAtMillisecondsSince1970: Int64

    public init(
        portfolio: Portfolio,
        exchangeRateBook: ExchangeRateBook,
        reportingCurrency: Currency,
        analysisInputState: AnalysisInputState = .empty,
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
        let milliseconds = (updatedAt.timeIntervalSince1970 * 1_000).rounded(.towardZero)
        guard milliseconds.isFinite,
              let canonicalMilliseconds = Int64(exactly: milliseconds) else {
            throw LedgerSnapshotError.invalidUpdatedAt
        }
        self.portfolio = portfolio
        self.exchangeRateBook = exchangeRateBook
        self.reportingCurrency = reportingCurrency
        self.analysisInputState = analysisInputState
        self.revision = revision
        self.updatedAt = Date(
            timeIntervalSince1970: Double(canonicalMilliseconds) / 1_000
        )
        updatedAtMillisecondsSince1970 = canonicalMilliseconds
    }

    private enum CodingKeys: String, CodingKey {
        case portfolio
        case exchangeRateBook
        case reportingCurrency
        case analysisInputState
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
        try self.init(
            portfolio: container.decode(Portfolio.self, forKey: .portfolio),
            exchangeRateBook: container.decode(ExchangeRateBook.self, forKey: .exchangeRateBook),
            reportingCurrency: container.decode(Currency.self, forKey: .reportingCurrency),
            analysisInputState: analysisInputState,
            revision: container.decode(Int.self, forKey: .revision),
            updatedAt: container.decode(Date.self, forKey: .updatedAt)
        )
    }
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
