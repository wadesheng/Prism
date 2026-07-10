import Foundation

public enum ExchangeRateBookError: Error, Equatable, Sendable {
    case invalidSnapshotDate
    case duplicateRate(base: Currency, quote: Currency, asOf: Date)
    case missingRate(base: Currency, quote: Currency)
    case lossOfPrecision
    case underflow
    case overflow
    case divideByZero
    case invalidResult
}

public struct ExchangeRateBook: Codable, Hashable, Sendable, MoneyConverting {
    public let rates: [ExchangeRate]
    public let snapshotDate: Date

    public init(rates: [ExchangeRate], snapshotDate: Date) throws {
        guard snapshotDate.timeIntervalSinceReferenceDate.isFinite else {
            throw ExchangeRateBookError.invalidSnapshotDate
        }

        var keys: Set<RateKey> = []
        for rate in rates {
            let key = RateKey(base: rate.base, quote: rate.quote, asOf: rate.asOf)
            guard keys.insert(key).inserted else {
                throw ExchangeRateBookError.duplicateRate(base: rate.base, quote: rate.quote, asOf: rate.asOf)
            }
        }

        self.rates = rates
        self.snapshotDate = snapshotDate
    }

    public func convert(_ money: Money, to currency: Currency) throws -> Money {
        guard money.currency != currency else {
            return money
        }

        if let direct = latestRate(base: money.currency, quote: currency) {
            return try converted(money, using: direct.rate, to: currency)
        }

        guard let inverse = latestRate(base: currency, quote: money.currency) else {
            throw ExchangeRateBookError.missingRate(base: money.currency, quote: currency)
        }
        let reciprocal = try calculate(1, inverse.rate, using: NSDecimalDivide)
        return try converted(money, using: reciprocal, to: currency)
    }

    private func latestRate(base: Currency, quote: Currency) -> ExchangeRate? {
        rates
            .filter { $0.base == base && $0.quote == quote && $0.asOf <= snapshotDate }
            .max { $0.asOf < $1.asOf }
    }

    private func converted(_ money: Money, using rate: Decimal, to currency: Currency) throws -> Money {
        let amount = try calculate(money.amount, rate, using: NSDecimalMultiply)
        do {
            return try Money(amount, currency: currency)
        } catch {
            throw ExchangeRateBookError.invalidResult
        }
    }

    private func calculate(
        _ lhs: Decimal,
        _ rhs: Decimal,
        using operation: (UnsafeMutablePointer<Decimal>, UnsafePointer<Decimal>, UnsafePointer<Decimal>, Decimal.RoundingMode) -> Decimal.CalculationError
    ) throws -> Decimal {
        var lhs = lhs
        var rhs = rhs
        var result = Decimal()
        switch operation(&result, &lhs, &rhs, .bankers) {
        case .noError:
            guard !result.isNaN else {
                throw ExchangeRateBookError.invalidResult
            }
            return result
        case .lossOfPrecision:
            throw ExchangeRateBookError.lossOfPrecision
        case .underflow:
            throw ExchangeRateBookError.underflow
        case .overflow:
            throw ExchangeRateBookError.overflow
        case .divideByZero:
            throw ExchangeRateBookError.divideByZero
        @unknown default:
            throw ExchangeRateBookError.invalidResult
        }
    }

    private struct RateKey: Hashable {
        let base: Currency
        let quote: Currency
        let asOf: Date
    }

    private enum CodingKeys: String, CodingKey {
        case rates, snapshotDate
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            rates: container.decode([ExchangeRate].self, forKey: .rates),
            snapshotDate: container.decode(Date.self, forKey: .snapshotDate)
        )
    }
}
