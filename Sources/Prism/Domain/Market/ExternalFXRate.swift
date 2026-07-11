import Foundation

public enum ExternalFXRateError: Error, Equatable, Sendable {
    case identicalCurrencies
    case invalidRate
    case marketTimeMismatch
}

public struct ExternalFXRate: Codable, Hashable, Sendable {
    public let base: Currency
    public let quote: Currency
    public let rate: Decimal
    public let marketTime: Date
    public let provenance: ExternalDataProvenance

    public init(
        base: Currency,
        quote: Currency,
        rate: Decimal,
        marketTime: Date,
        provenance: ExternalDataProvenance
    ) throws {
        guard base != quote else {
            throw ExternalFXRateError.identicalCurrencies
        }
        guard !rate.isNaN, rate > .zero else {
            throw ExternalFXRateError.invalidRate
        }
        guard marketTime == provenance.marketTime else {
            throw ExternalFXRateError.marketTimeMismatch
        }

        self.base = base
        self.quote = quote
        self.rate = rate
        self.marketTime = marketTime
        self.provenance = provenance
    }

    private enum CodingKeys: String, CodingKey {
        case base
        case quote
        case rate
        case marketTime
        case provenance
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            base: container.decode(Currency.self, forKey: .base),
            quote: container.decode(Currency.self, forKey: .quote),
            rate: container.decode(Decimal.self, forKey: .rate),
            marketTime: container.decode(Date.self, forKey: .marketTime),
            provenance: container.decode(ExternalDataProvenance.self, forKey: .provenance)
        )
    }
}
