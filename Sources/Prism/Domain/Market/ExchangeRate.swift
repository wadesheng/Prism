import Foundation

public enum ExchangeRateError: Error, Equatable, Sendable {
    case identicalCurrencies
    case invalidRate
    case invalidDate
    case invalidSource
}

public struct ExchangeRate: Codable, Hashable, Sendable {
    public let base: Currency
    public let quote: Currency
    public let rate: Decimal
    public let asOf: Date
    public let source: String

    public init(
        base: Currency,
        quote: Currency,
        rate: Decimal,
        asOf: Date,
        source: String
    ) throws {
        guard base != quote else {
            throw ExchangeRateError.identicalCurrencies
        }
        guard !rate.isNaN, rate > .zero else {
            throw ExchangeRateError.invalidRate
        }
        guard asOf.timeIntervalSinceReferenceDate.isFinite else {
            throw ExchangeRateError.invalidDate
        }
        guard !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ExchangeRateError.invalidSource
        }

        self.base = base
        self.quote = quote
        self.rate = rate
        self.asOf = asOf
        self.source = source
    }

    private enum CodingKeys: String, CodingKey {
        case base, quote, rate, asOf, source
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            base: container.decode(Currency.self, forKey: .base),
            quote: container.decode(Currency.self, forKey: .quote),
            rate: container.decode(Decimal.self, forKey: .rate),
            asOf: container.decode(Date.self, forKey: .asOf),
            source: container.decode(String.self, forKey: .source)
        )
    }
}
