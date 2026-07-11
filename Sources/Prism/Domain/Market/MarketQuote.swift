import Foundation

public enum MarketQuoteError: Error, Equatable, Sendable {
    case invalidPrice
    case currencyMismatch
    case marketTimeMismatch
}

public struct MarketQuote: Codable, Hashable, Sendable {
    public let instrument: InstrumentIdentifier
    public let price: Money
    public let marketTime: Date
    public let provenance: ExternalDataProvenance

    public init(
        instrument: InstrumentIdentifier,
        price: Money,
        marketTime: Date,
        provenance: ExternalDataProvenance
    ) throws {
        guard price.amount > .zero else {
            throw MarketQuoteError.invalidPrice
        }
        guard price.currency == instrument.currency else {
            throw MarketQuoteError.currencyMismatch
        }
        guard marketTime == provenance.marketTime else {
            throw MarketQuoteError.marketTimeMismatch
        }

        self.instrument = instrument
        self.price = price
        self.marketTime = marketTime
        self.provenance = provenance
    }

    private enum CodingKeys: String, CodingKey {
        case instrument
        case price
        case marketTime
        case provenance
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            instrument: container.decode(InstrumentIdentifier.self, forKey: .instrument),
            price: container.decode(Money.self, forKey: .price),
            marketTime: container.decode(Date.self, forKey: .marketTime),
            provenance: container.decode(ExternalDataProvenance.self, forKey: .provenance)
        )
    }
}
