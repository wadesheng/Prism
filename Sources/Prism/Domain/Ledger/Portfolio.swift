import Foundation

public protocol MoneyConverting: Sendable {
    func convert(_ money: Money, to currency: Currency) throws -> Money
}

public enum PortfolioError: Error, Equatable, Sendable {
    case missingValuation(UUID)
    case duplicateIdentifier(UUID)
    case missingAssetForValuation(UUID)
    case valuationCurrencyMismatch(assetID: UUID, expected: Currency, actual: Currency)
    case duplicateValuation(assetID: UUID, asOf: Date)
    case invalidConvertedCurrency(expected: Currency, actual: Currency)
}

public struct Portfolio: Codable, Hashable, Sendable {
    public let assets: [Asset]
    public let liabilities: [Liability]
    public let valuations: [Valuation]

    public init(
        assets: [Asset] = [],
        liabilities: [Liability] = [],
        valuations: [Valuation] = []
    ) throws {
        try Self.requireUniqueIdentifiers(assets.map(\.id))
        try Self.requireUniqueIdentifiers(liabilities.map(\.id))
        try Self.requireUniqueIdentifiers(valuations.map(\.id))
        let assetsByID = Dictionary(uniqueKeysWithValues: assets.map { ($0.id, $0) })
        var valuationDatesByAsset: [UUID: Set<Date>] = [:]
        for valuation in valuations {
            guard let asset = assetsByID[valuation.assetID] else {
                throw PortfolioError.missingAssetForValuation(valuation.assetID)
            }
            guard valuation.value.currency == asset.currency else {
                throw PortfolioError.valuationCurrencyMismatch(
                    assetID: asset.id,
                    expected: asset.currency,
                    actual: valuation.value.currency
                )
            }
            guard valuationDatesByAsset[asset.id, default: []].insert(valuation.asOf).inserted else {
                throw PortfolioError.duplicateValuation(assetID: asset.id, asOf: valuation.asOf)
            }
        }

        self.assets = assets
        self.liabilities = liabilities
        self.valuations = valuations
    }

    public var activeAssets: [Asset] {
        assets.filter { !$0.isArchived }
    }

    public var activeLiabilities: [Liability] {
        liabilities.filter { !$0.isArchived }
    }

    public func latestValuation(for assetID: UUID) -> Valuation? {
        valuations
            .filter { $0.assetID == assetID }
            .max { $0.asOf < $1.asOf }
    }

    public var latestValuationsByAssetID: [UUID: Valuation] {
        valuations.reduce(into: [:]) { latest, valuation in
            if let existing = latest[valuation.assetID], existing.asOf >= valuation.asOf {
                return
            }
            latest[valuation.assetID] = valuation
        }
    }

    public func assetsTotal(
        in reportingCurrency: Currency,
        using converter: any MoneyConverting
    ) throws -> Money {
        var total = try Money(.zero, currency: reportingCurrency)
        for asset in activeAssets {
            guard let valuation = latestValuation(for: asset.id) else {
                throw PortfolioError.missingValuation(asset.id)
            }
            total = try total.adding(convert(valuation.value, to: reportingCurrency, using: converter))
        }
        return total
    }

    public func liabilitiesTotal(
        in reportingCurrency: Currency,
        using converter: any MoneyConverting
    ) throws -> Money {
        var total = try Money(.zero, currency: reportingCurrency)
        for liability in activeLiabilities {
            total = try total.adding(convert(liability.balance, to: reportingCurrency, using: converter))
        }
        return total
    }

    public func netWorth(
        in reportingCurrency: Currency,
        using converter: any MoneyConverting
    ) throws -> Money {
        let assetValue = try assetsTotal(in: reportingCurrency, using: converter)
        let liabilityValue = try liabilitiesTotal(in: reportingCurrency, using: converter)
        return try assetValue.subtracting(liabilityValue)
    }

    private func convert(
        _ money: Money,
        to reportingCurrency: Currency,
        using converter: any MoneyConverting
    ) throws -> Money {
        guard money.currency != reportingCurrency else {
            return money
        }
        let converted = try converter.convert(money, to: reportingCurrency)
        guard converted.currency == reportingCurrency else {
            throw PortfolioError.invalidConvertedCurrency(
                expected: reportingCurrency,
                actual: converted.currency
            )
        }
        return converted
    }

    private static func requireUniqueIdentifiers(_ identifiers: [UUID]) throws {
        var seen: Set<UUID> = []
        for identifier in identifiers {
            guard seen.insert(identifier).inserted else {
                throw PortfolioError.duplicateIdentifier(identifier)
            }
        }
    }

    private enum CodingKeys: String, CodingKey {
        case assets, liabilities, valuations
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            assets: container.decode([Asset].self, forKey: .assets),
            liabilities: container.decode([Liability].self, forKey: .liabilities),
            valuations: container.decode([Valuation].self, forKey: .valuations)
        )
    }
}
