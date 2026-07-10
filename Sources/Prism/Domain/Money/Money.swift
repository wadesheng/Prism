import Foundation

public enum MoneyError: Error, Equatable, Sendable {
    case currencyMismatch
    case invalidAmount
    case lossOfPrecision
    case underflow
    case overflow
    case divideByZero
}

public struct Money: Equatable, Hashable, Codable, Sendable {
    public let amount: Decimal
    public let currency: Currency

    public init(_ amount: Decimal, currency: Currency) throws {
        guard !amount.isNaN else {
            throw MoneyError.invalidAmount
        }

        let normalized = Self.normalize(amount, fractionDigits: currency.fractionDigits)
        guard !normalized.isNaN else {
            throw MoneyError.invalidAmount
        }

        self.amount = normalized
        self.currency = currency
    }

    public static func zero(currency: Currency) -> Money {
        Money(uncheckedZero: currency)
    }

    private init(uncheckedZero currency: Currency) {
        amount = .zero
        self.currency = currency
    }

    public func adding(_ other: Money) throws -> Money {
        try requireMatchingCurrency(other)
        let result = try Self.calculate(amount, other.amount, using: NSDecimalAdd)
        return try Money(result, currency: currency)
    }

    public func subtracting(_ other: Money) throws -> Money {
        try requireMatchingCurrency(other)
        let result = try Self.calculate(amount, other.amount, using: NSDecimalSubtract)
        return try Money(result, currency: currency)
    }

    public func multiplied(by multiplier: Decimal) throws -> Money {
        guard !multiplier.isNaN else {
            throw MoneyError.invalidAmount
        }

        let result = try Self.calculate(amount, multiplier, using: NSDecimalMultiply)
        return try Money(result, currency: currency)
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

    private static func calculate(
        _ lhs: Decimal,
        _ rhs: Decimal,
        using operation: (UnsafeMutablePointer<Decimal>, UnsafePointer<Decimal>, UnsafePointer<Decimal>, Decimal.RoundingMode) -> Decimal.CalculationError
    ) throws -> Decimal {
        var lhs = lhs
        var rhs = rhs
        var result = Decimal()
        let error = operation(&result, &lhs, &rhs, .bankers)

        switch error {
        case .noError:
            return result
        case .lossOfPrecision:
            throw MoneyError.lossOfPrecision
        case .underflow:
            throw MoneyError.underflow
        case .overflow:
            throw MoneyError.overflow
        case .divideByZero:
            throw MoneyError.divideByZero
        @unknown default:
            throw MoneyError.invalidAmount
        }
    }

    private enum CodingKeys: String, CodingKey {
        case amount
        case currency
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let amount = try container.decode(Decimal.self, forKey: .amount)
        let currency = try container.decode(Currency.self, forKey: .currency)
        try self.init(amount, currency: currency)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(amount, forKey: .amount)
        try container.encode(currency, forKey: .currency)
    }
}
