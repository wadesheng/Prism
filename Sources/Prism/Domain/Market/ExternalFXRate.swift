import Foundation

public enum ExternalFXRateError: Error, Equatable, Sendable {
    case identicalCurrencies
    case invalidRate
    case marketTimeMismatch
    case invalidSourceObservations
}

public enum ExternalFXRateUsage: String, Codable, Hashable, Sendable {
    case indicative
    case referenceInformational
}

public enum ExternalFXSourceObservationError: Error, Equatable, Sendable {
    case invalidUnitsPerEUR
}

public struct ExternalFXSourceObservation: Codable, Equatable, Hashable, Sendable {
    public let currency: Currency
    public let unitsPerEUR: Decimal

    public init(currency: Currency, unitsPerEUR: Decimal) throws {
        guard !unitsPerEUR.isNaN, unitsPerEUR > .zero else {
            throw ExternalFXSourceObservationError.invalidUnitsPerEUR
        }
        self.currency = currency
        self.unitsPerEUR = unitsPerEUR
    }

    private enum CodingKeys: String, CodingKey { case currency, unitsPerEUR }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            currency: container.decode(Currency.self, forKey: .currency),
            unitsPerEUR: container.decode(Decimal.self, forKey: .unitsPerEUR)
        )
    }
}

public struct ExternalFXRate: Codable, Hashable, Sendable {
    public let base: Currency
    public let quote: Currency
    public let rate: Decimal
    public let marketTime: Date
    public let provenance: ExternalDataProvenance
    public let usage: ExternalFXRateUsage
    public let sourceObservations: [ExternalFXSourceObservation]

    public init(
        base: Currency,
        quote: Currency,
        rate: Decimal,
        marketTime: Date,
        provenance: ExternalDataProvenance,
        usage: ExternalFXRateUsage = .indicative,
        sourceObservations: [ExternalFXSourceObservation] = []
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
        let observationCurrencies = Set(sourceObservations.map(\.currency))
        guard sourceObservations.isEmpty
                || (sourceObservations.count == 2
                    && observationCurrencies.count == 2
                    && observationCurrencies == [base, quote]),
              usage != .referenceInformational || sourceObservations.count == 2 else {
            throw ExternalFXRateError.invalidSourceObservations
        }

        self.base = base
        self.quote = quote
        self.rate = rate
        self.marketTime = marketTime
        self.provenance = provenance
        self.usage = usage
        self.sourceObservations = sourceObservations
    }

    private enum CodingKeys: String, CodingKey {
        case base
        case quote
        case rate
        case marketTime
        case provenance
        case usage
        case sourceObservations
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            base: container.decode(Currency.self, forKey: .base),
            quote: container.decode(Currency.self, forKey: .quote),
            rate: container.decode(Decimal.self, forKey: .rate),
            marketTime: container.decode(Date.self, forKey: .marketTime),
            provenance: container.decode(ExternalDataProvenance.self, forKey: .provenance),
            usage: container.decodeIfPresent(ExternalFXRateUsage.self, forKey: .usage) ?? .indicative,
            sourceObservations: container.decodeIfPresent(
                [ExternalFXSourceObservation].self,
                forKey: .sourceObservations
            ) ?? []
        )
    }
}
