import Foundation

public enum MarketCacheSnapshotError: Error, Equatable, Sendable {
    case tooManyQuotes
    case tooManyFXRates
    case duplicateQuote(InstrumentIdentifier)
    case duplicateFXRate(CurrencyPair)
    case invalidRevision
    case invalidUpdatedAt
    case evidenceAfterUpdate
}

public struct MarketCacheSnapshot: Codable, Equatable, Sendable {
    public static let maximumQuoteCount = 10_000
    public static let maximumRateCount = 1_000

    public let quotes: [MarketQuote]
    public let fxRates: [ExternalFXRate]
    public let revision: Int
    public let updatedAt: Date

    public init(
        quotes: [MarketQuote],
        fxRates: [ExternalFXRate],
        revision: Int,
        updatedAt: Date
    ) throws {
        guard quotes.count <= Self.maximumQuoteCount else {
            throw MarketCacheSnapshotError.tooManyQuotes
        }
        guard fxRates.count <= Self.maximumRateCount else {
            throw MarketCacheSnapshotError.tooManyFXRates
        }
        guard revision >= 0 else {
            throw MarketCacheSnapshotError.invalidRevision
        }
        guard BusinessDateValidator.isSupportedUTCInstant(updatedAt) else {
            throw MarketCacheSnapshotError.invalidUpdatedAt
        }

        var quoteIDs = Set<InstrumentIdentifier>()
        for quote in quotes {
            guard quoteIDs.insert(quote.instrument).inserted else {
                throw MarketCacheSnapshotError.duplicateQuote(quote.instrument)
            }
            guard quote.provenance.retrievedAt <= updatedAt else {
                throw MarketCacheSnapshotError.evidenceAfterUpdate
            }
        }
        var ratePairs = Set<CurrencyPair>()
        for rate in fxRates {
            let pair = try CurrencyPair(base: rate.base, quote: rate.quote)
            guard ratePairs.insert(pair).inserted else {
                throw MarketCacheSnapshotError.duplicateFXRate(pair)
            }
            guard rate.provenance.retrievedAt <= updatedAt else {
                throw MarketCacheSnapshotError.evidenceAfterUpdate
            }
        }

        self.quotes = quotes.sorted { $0.instrument.canonical < $1.instrument.canonical }
        self.fxRates = fxRates.sorted {
            "\($0.base.isoCode)/\($0.quote.isoCode)"
                < "\($1.base.isoCode)/\($1.quote.isoCode)"
        }
        self.revision = revision
        self.updatedAt = updatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case quotes, fxRates, revision, updatedAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            quotes: container.decode([MarketQuote].self, forKey: .quotes),
            fxRates: container.decode([ExternalFXRate].self, forKey: .fxRates),
            revision: container.decode(Int.self, forKey: .revision),
            updatedAt: container.decode(Date.self, forKey: .updatedAt)
        )
    }
}

public enum MarketCacheRepositoryError: Error, Equatable, Sendable {
    case staleRevision(current: Int?, attempted: Int?)
    case invalidRevisionTransition(expected: Int?, proposed: Int)
}

public protocol MarketCacheRepository: Sendable {
    func load() async throws -> MarketCacheSnapshot?
    func save(_ snapshot: MarketCacheSnapshot, expectedRevision: Int?) async throws
}
