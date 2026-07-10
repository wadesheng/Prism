import Foundation

public enum PositionTransactionError: Error, Equatable, Sendable {
    case invalidQuantity
    case invalidGrossAmount
    case invalidFee
    case currencyMismatch(expected: Currency, actual: Currency)
}

public enum PositionTransactionKind: Codable, Equatable, Hashable, Sendable {
    case buy(quantity: Decimal, grossAmount: Money, fee: Money)
    case sell(quantity: Decimal, grossAmount: Money, fee: Money)
    case fee(amount: Money)

    public var currency: Currency {
        switch self {
        case let .buy(_, grossAmount, _), let .sell(_, grossAmount, _):
            grossAmount.currency
        case let .fee(amount):
            amount.currency
        }
    }

    fileprivate func validated() throws -> Self {
        switch self {
        case let .buy(quantity, grossAmount, fee):
            guard !quantity.isNaN, quantity > .zero else {
                throw PositionTransactionError.invalidQuantity
            }
            guard grossAmount.amount > .zero else {
                throw PositionTransactionError.invalidGrossAmount
            }
            try Self.validateFee(fee, expectedCurrency: grossAmount.currency)
        case let .sell(quantity, grossAmount, fee):
            guard !quantity.isNaN, quantity > .zero else {
                throw PositionTransactionError.invalidQuantity
            }
            guard grossAmount.amount >= .zero else {
                throw PositionTransactionError.invalidGrossAmount
            }
            try Self.validateFee(fee, expectedCurrency: grossAmount.currency)
        case let .fee(amount):
            guard amount.amount > .zero else {
                throw PositionTransactionError.invalidFee
            }
        }
        return self
    }

    private static func validateFee(
        _ fee: Money,
        expectedCurrency: Currency
    ) throws {
        guard fee.amount >= .zero else {
            throw PositionTransactionError.invalidFee
        }
        guard fee.currency == expectedCurrency else {
            throw PositionTransactionError.currencyMismatch(
                expected: expectedCurrency,
                actual: fee.currency
            )
        }
    }

    private enum Kind: String, Codable {
        case buy
        case sell
        case fee
    }

    private enum CodingKeys: String, CodingKey {
        case kind
        case quantity
        case grossAmount
        case fee
        case amount
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decoded: Self
        switch try container.decode(Kind.self, forKey: .kind) {
        case .buy:
            decoded = .buy(
                quantity: try container.decode(Decimal.self, forKey: .quantity),
                grossAmount: try container.decode(Money.self, forKey: .grossAmount),
                fee: try container.decode(Money.self, forKey: .fee)
            )
        case .sell:
            decoded = .sell(
                quantity: try container.decode(Decimal.self, forKey: .quantity),
                grossAmount: try container.decode(Money.self, forKey: .grossAmount),
                fee: try container.decode(Money.self, forKey: .fee)
            )
        case .fee:
            decoded = .fee(amount: try container.decode(Money.self, forKey: .amount))
        }
        self = try decoded.validated()
    }

    public func encode(to encoder: Encoder) throws {
        _ = try validated()
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case let .buy(quantity, grossAmount, fee):
            try container.encode(Kind.buy, forKey: .kind)
            try container.encode(quantity, forKey: .quantity)
            try container.encode(grossAmount, forKey: .grossAmount)
            try container.encode(fee, forKey: .fee)
        case let .sell(quantity, grossAmount, fee):
            try container.encode(Kind.sell, forKey: .kind)
            try container.encode(quantity, forKey: .quantity)
            try container.encode(grossAmount, forKey: .grossAmount)
            try container.encode(fee, forKey: .fee)
        case let .fee(amount):
            try container.encode(Kind.fee, forKey: .kind)
            try container.encode(amount, forKey: .amount)
        }
    }
}

public struct PositionTransaction: Codable, Equatable, Hashable, Sendable {
    public let id: UUID
    public let assetID: UUID
    public let tradeDate: FinancialDate
    public let sameDayOrder: UInt32
    public let kind: PositionTransactionKind

    public init(
        id: UUID = UUID(),
        assetID: UUID,
        tradeDate: FinancialDate,
        sameDayOrder: UInt32,
        kind: PositionTransactionKind
    ) throws {
        self.id = id
        self.assetID = assetID
        self.tradeDate = tradeDate
        self.sameDayOrder = sameDayOrder
        self.kind = try kind.validated()
    }

    public var currency: Currency {
        kind.currency
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case assetID
        case tradeDate
        case sameDayOrder
        case kind
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            id: container.decode(UUID.self, forKey: .id),
            assetID: container.decode(UUID.self, forKey: .assetID),
            tradeDate: container.decode(FinancialDate.self, forKey: .tradeDate),
            sameDayOrder: container.decode(UInt32.self, forKey: .sameDayOrder),
            kind: container.decode(PositionTransactionKind.self, forKey: .kind)
        )
    }
}
