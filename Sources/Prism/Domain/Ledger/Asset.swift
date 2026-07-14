import Foundation

public enum AssetCategory: String, CaseIterable, Codable, Hashable, Sendable {
    case cash
    case deposit
    case stock
    case fund
    case wealthManagement
    case bond
    case realEstate
    case insuranceCashValue
    case pension
    case other
}

public enum Market: String, CaseIterable, Codable, Hashable, Sendable {
    case mainlandChina
    case hongKong
    case unitedStates
    case notApplicable
}

public enum LiquidityLevel: String, CaseIterable, Codable, Hashable, Sendable {
    case high
    case medium
    case low
    case illiquid
}

public enum AssetError: Error, Equatable, Sendable {
    case emptyName
    case invalidQuantity
    case costBasisCurrencyMismatch
    case instrumentMarketMismatch
    case instrumentCurrencyMismatch
    case instrumentCategoryMismatch
}

public struct Asset: Codable, Hashable, Sendable {
    public let id: UUID
    public let name: String
    public let category: AssetCategory
    public let market: Market
    public let currency: Currency
    public let liquidity: LiquidityLevel
    public let instrumentIdentifier: InstrumentIdentifier?
    public let quantity: Decimal?
    public let costBasis: Money?
    public let maturityDate: FinancialDate?
    public let renewalDate: FinancialDate?
    public let accountID: UUID?
    public let isArchived: Bool

    public init(
        id: UUID = UUID(),
        name: String,
        category: AssetCategory,
        market: Market,
        currency: Currency,
        liquidity: LiquidityLevel,
        instrumentIdentifier: InstrumentIdentifier? = nil,
        quantity: Decimal? = nil,
        costBasis: Money? = nil,
        maturityDate: FinancialDate? = nil,
        renewalDate: FinancialDate? = nil,
        accountID: UUID? = nil,
        isArchived: Bool = false
    ) throws {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw AssetError.emptyName
        }
        guard quantity?.isNaN != true else {
            throw AssetError.invalidQuantity
        }
        if let costBasis, costBasis.currency != currency {
            throw AssetError.costBasisCurrencyMismatch
        }
        if let instrumentIdentifier, instrumentIdentifier.market != market {
            throw AssetError.instrumentMarketMismatch
        }
        if let instrumentIdentifier, instrumentIdentifier.currency != currency {
            throw AssetError.instrumentCurrencyMismatch
        }
        if instrumentIdentifier != nil,
           category != .stock,
           category != .fund,
           category != .bond {
            throw AssetError.instrumentCategoryMismatch
        }

        self.id = id
        self.name = name
        self.category = category
        self.market = market
        self.currency = currency
        self.liquidity = liquidity
        self.instrumentIdentifier = instrumentIdentifier
        self.quantity = quantity
        self.costBasis = costBasis
        self.maturityDate = maturityDate
        self.renewalDate = renewalDate
        self.accountID = accountID
        self.isArchived = isArchived
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, category, market, currency, liquidity, instrumentIdentifier
        case quantity, costBasis, maturityDate, renewalDate, accountID, isArchived
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            id: container.decode(UUID.self, forKey: .id),
            name: container.decode(String.self, forKey: .name),
            category: container.decode(AssetCategory.self, forKey: .category),
            market: container.decode(Market.self, forKey: .market),
            currency: container.decode(Currency.self, forKey: .currency),
            liquidity: container.decode(LiquidityLevel.self, forKey: .liquidity),
            instrumentIdentifier: container.decodeIfPresent(
                InstrumentIdentifier.self,
                forKey: .instrumentIdentifier
            ),
            quantity: container.decodeIfPresent(Decimal.self, forKey: .quantity),
            costBasis: container.decodeIfPresent(Money.self, forKey: .costBasis),
            maturityDate: container.decodeIfPresent(FinancialDate.self, forKey: .maturityDate),
            renewalDate: container.decodeIfPresent(FinancialDate.self, forKey: .renewalDate),
            accountID: container.decodeIfPresent(UUID.self, forKey: .accountID),
            isArchived: container.decode(Bool.self, forKey: .isArchived)
        )
    }
}
