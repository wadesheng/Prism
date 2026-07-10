import Foundation

public enum ExchangeRateBookError: Error, Equatable, Sendable {
    case invalidSnapshotDate
    case duplicateRate(base: Currency, quote: Currency, asOf: Date)
    case conflictingReciprocalRate(base: Currency, quote: Currency, asOf: Date)
    case missingRate(base: Currency, quote: Currency)
    case lossOfPrecision
    case underflow
    case overflow
    case divideByZero
    case invalidResult
}

public enum ExchangeRateSelection: Equatable, Hashable, Sendable {
    case identity
    case direct(ExchangeRate)
    case inverse(ExchangeRate)
}

public struct ExchangeRateBook: Codable, Hashable, Sendable, MoneyConverting {
    public let rates: [ExchangeRate]
    public let snapshotDate: Date

    public init(rates: [ExchangeRate], snapshotDate: Date) throws {
        guard snapshotDate.timeIntervalSinceReferenceDate.isFinite else {
            throw ExchangeRateBookError.invalidSnapshotDate
        }

        var keys: Set<RateKey> = []
        var directionsByReciprocalKey: [ReciprocalKey: RateKey] = [:]
        for rate in rates {
            let key = RateKey(base: rate.base, quote: rate.quote, asOf: rate.asOf)
            guard keys.insert(key).inserted else {
                throw ExchangeRateBookError.duplicateRate(base: rate.base, quote: rate.quote, asOf: rate.asOf)
            }
            let reciprocalKey = ReciprocalKey(rate)
            if let existing = directionsByReciprocalKey[reciprocalKey],
               existing.base == rate.quote,
               existing.quote == rate.base {
                throw ExchangeRateBookError.conflictingReciprocalRate(
                    base: reciprocalKey.base,
                    quote: reciprocalKey.quote,
                    asOf: rate.asOf
                )
            }
            directionsByReciprocalKey[reciprocalKey] = key
        }

        self.rates = rates
        self.snapshotDate = snapshotDate
    }

    public func convert(_ money: Money, to currency: Currency) throws -> Money {
        switch try rateSelection(from: money.currency, to: currency) {
        case .identity:
            return money
        case .direct(let rate):
            let amount = try calculate(money.amount, rate.rate, using: NSDecimalMultiply)
            return try converted(amount, to: currency)
        case .inverse(let rate):
            let amount = try calculate(
                money.amount,
                rate.rate,
                using: NSDecimalDivide,
                acceptingLossOfPrecision: true
            )
            return try converted(amount, to: currency)
        }
    }

    public func rateSelection(from source: Currency, to destination: Currency) throws -> ExchangeRateSelection {
        guard source != destination else {
            return .identity
        }

        let direct = latestRate(base: source, quote: destination)
        let inverse = latestRate(base: destination, quote: source)
        switch (direct, inverse) {
        case (.some(let direct), .some(let inverse)):
            return direct.asOf > inverse.asOf ? .direct(direct) : .inverse(inverse)
        case (.some(let direct), .none):
            return .direct(direct)
        case (.none, .some(let inverse)):
            return .inverse(inverse)
        case (.none, .none):
            throw ExchangeRateBookError.missingRate(base: source, quote: destination)
        }
    }

    private func latestRate(base: Currency, quote: Currency) -> ExchangeRate? {
        rates
            .filter { $0.base == base && $0.quote == quote && $0.asOf <= snapshotDate }
            .max { $0.asOf < $1.asOf }
    }

    private func converted(_ amount: Decimal, to currency: Currency) throws -> Money {
        do {
            return try Money(amount, currency: currency)
        } catch {
            throw ExchangeRateBookError.invalidResult
        }
    }

    private func calculate(
        _ lhs: Decimal,
        _ rhs: Decimal,
        using operation: (UnsafeMutablePointer<Decimal>, UnsafePointer<Decimal>, UnsafePointer<Decimal>, Decimal.RoundingMode) -> Decimal.CalculationError,
        acceptingLossOfPrecision: Bool = false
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
            guard acceptingLossOfPrecision, !result.isNaN else {
                throw ExchangeRateBookError.lossOfPrecision
            }
            return result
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

    private struct ReciprocalKey: Hashable {
        let base: Currency
        let quote: Currency
        let asOf: Date

        init(_ rate: ExchangeRate) {
            if rate.base.rawValue < rate.quote.rawValue {
                base = rate.base
                quote = rate.quote
            } else {
                base = rate.quote
                quote = rate.base
            }
            asOf = rate.asOf
        }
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
