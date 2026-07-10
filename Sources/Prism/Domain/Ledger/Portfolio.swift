import Foundation

public protocol MoneyConverting: Sendable {
    func convert(_ money: Money, to currency: Currency) throws -> Money
}

public enum PortfolioError: Error, Equatable, Sendable {
    case missingValuation(UUID)
    case duplicateIdentifier(UUID)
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
        return try converter.convert(money, to: reportingCurrency)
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
