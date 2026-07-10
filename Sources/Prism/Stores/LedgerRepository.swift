import Foundation

public enum LedgerSnapshotError: Error, Equatable, Sendable {
    case invalidRevision
    case invalidUpdatedAt
}

public struct LedgerSnapshot: Codable, Equatable, Sendable {
    public let portfolio: Portfolio
    public let exchangeRateBook: ExchangeRateBook
    public let reportingCurrency: Currency
    public let revision: Int
    public let updatedAt: Date
    public let updatedAtMillisecondsSince1970: Int64

    public init(
        portfolio: Portfolio,
        exchangeRateBook: ExchangeRateBook,
        reportingCurrency: Currency,
        revision: Int,
        updatedAt: Date
    ) throws {
        guard revision >= 0 else {
            throw LedgerSnapshotError.invalidRevision
        }
        guard updatedAt.timeIntervalSinceReferenceDate.isFinite else {
            throw LedgerSnapshotError.invalidUpdatedAt
        }
        let milliseconds = (updatedAt.timeIntervalSince1970 * 1_000).rounded(.towardZero)
        guard milliseconds.isFinite,
              let canonicalMilliseconds = Int64(exactly: milliseconds) else {
            throw LedgerSnapshotError.invalidUpdatedAt
        }
        self.portfolio = portfolio
        self.exchangeRateBook = exchangeRateBook
        self.reportingCurrency = reportingCurrency
        self.revision = revision
        self.updatedAt = Date(
            timeIntervalSince1970: Double(canonicalMilliseconds) / 1_000
        )
        updatedAtMillisecondsSince1970 = canonicalMilliseconds
    }

    private enum CodingKeys: String, CodingKey {
        case portfolio, exchangeRateBook, reportingCurrency, revision, updatedAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            portfolio: container.decode(Portfolio.self, forKey: .portfolio),
            exchangeRateBook: container.decode(ExchangeRateBook.self, forKey: .exchangeRateBook),
            reportingCurrency: container.decode(Currency.self, forKey: .reportingCurrency),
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
