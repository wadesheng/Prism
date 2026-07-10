import Foundation

public enum MoneyError: Error, Equatable, Sendable {
    case currencyMismatch
}

public struct Money: Equatable, Hashable, Codable, Sendable {
    public let amount: Decimal
    public let currency: Currency

    public init(_ amount: Decimal, currency: Currency) {
        self.amount = Self.normalize(amount, fractionDigits: currency.fractionDigits)
        self.currency = currency
    }

    public func adding(_ other: Money) throws -> Money {
        try requireMatchingCurrency(other)
        return Money(amount + other.amount, currency: currency)
    }

    public func subtracting(_ other: Money) throws -> Money {
        try requireMatchingCurrency(other)
        return Money(amount - other.amount, currency: currency)
    }

    public func multiplied(by multiplier: Decimal) -> Money {
        Money(amount * multiplier, currency: currency)
    }

    private func requireMatchingCurrency(_ other: Money) throws {
        guard currency == other.currency else {
            throw MoneyError.currencyMismatch
        }
    }

    private static func normalize(_ amount: Decimal, fractionDigits: Int) -> Decimal {
        var source = amount
        var result = Decimal()
        NSDecimalRound(&result, &source, fractionDigits, .bankers)
        return result
    }
}
