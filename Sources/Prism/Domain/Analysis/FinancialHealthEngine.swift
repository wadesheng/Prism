import Foundation

public enum FinancialHealthMetricID: String, CaseIterable, Codable, Hashable, Sendable {
    case emergencyFundMonths
    case debtRatio
    case debtServicePressure
    case savingsRate

    public var unit: FinancialMetricUnit {
        switch self {
        case .emergencyFundMonths:
            .months
        case .debtRatio, .debtServicePressure, .savingsRate:
            .ratio
        }
    }

    public var zeroDenominatorReason: MetricUnavailableReason {
        switch self {
        case .emergencyFundMonths:
            .zeroNecessaryExpenses
        case .debtRatio:
            .zeroTotalAssets
        case .debtServicePressure, .savingsRate:
            .zeroIncome
        }
    }
}

public enum FinancialMetricUnit: String, CaseIterable, Codable, Hashable, Sendable {
    case months
    case ratio
}

private enum MetricMoneyErrorCode: String, Codable {
    case currencyMismatch
    case invalidAmount
    case lossOfPrecision
    case underflow
    case overflow
    case divideByZero

    init(_ error: MoneyError) {
        switch error {
        case .currencyMismatch:
            self = .currencyMismatch
        case .invalidAmount:
            self = .invalidAmount
        case .lossOfPrecision:
            self = .lossOfPrecision
        case .underflow:
            self = .underflow
        case .overflow:
            self = .overflow
        case .divideByZero:
            self = .divideByZero
        }
    }

    var moneyError: MoneyError {
        switch self {
        case .currencyMismatch:
            .currencyMismatch
        case .invalidAmount:
            .invalidAmount
        case .lossOfPrecision:
            .lossOfPrecision
        case .underflow:
            .underflow
        case .overflow:
            .overflow
        case .divideByZero:
            .divideByZero
        }
    }
}

public enum MetricUnavailableReason: Equatable, Codable, Sendable {
    case zeroNecessaryExpenses
    case zeroTotalAssets
    case zeroIncome
    case calculation(MoneyError)

    private enum Kind: String, Codable {
        case zeroNecessaryExpenses
        case zeroTotalAssets
        case zeroIncome
        case calculation
    }

    private enum CodingKeys: String, CodingKey {
        case kind
        case error
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(Kind.self, forKey: .kind) {
        case .zeroNecessaryExpenses:
            self = .zeroNecessaryExpenses
        case .zeroTotalAssets:
            self = .zeroTotalAssets
        case .zeroIncome:
            self = .zeroIncome
        case .calculation:
            self = .calculation(
                try container.decode(MetricMoneyErrorCode.self, forKey: .error).moneyError
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .zeroNecessaryExpenses:
            try container.encode(Kind.zeroNecessaryExpenses, forKey: .kind)
        case .zeroTotalAssets:
            try container.encode(Kind.zeroTotalAssets, forKey: .kind)
        case .zeroIncome:
            try container.encode(Kind.zeroIncome, forKey: .kind)
        case let .calculation(error):
            try container.encode(Kind.calculation, forKey: .kind)
            try container.encode(MetricMoneyErrorCode(error), forKey: .error)
        }
    }
}

public enum MetricOperand: Codable, Equatable, Sendable {
    case available(Money)
    case unavailable(MoneyError)

    private enum Kind: String, Codable {
        case available
        case unavailable
    }

    private enum CodingKeys: String, CodingKey {
        case kind
        case money
        case error
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(Kind.self, forKey: .kind) {
        case .available:
            self = .available(try container.decode(Money.self, forKey: .money))
        case .unavailable:
            self = .unavailable(
                try container.decode(MetricMoneyErrorCode.self, forKey: .error).moneyError
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case let .available(money):
            try container.encode(Kind.available, forKey: .kind)
            try container.encode(money, forKey: .money)
        case let .unavailable(error):
            try container.encode(Kind.unavailable, forKey: .kind)
            try container.encode(MetricMoneyErrorCode(error), forKey: .error)
        }
    }
}

public enum MetricValue: Equatable, Codable, Sendable {
    case available(Decimal)
    case unavailable(reason: MetricUnavailableReason)

    private enum Kind: String, Codable {
        case available
        case unavailable
    }

    private enum CodingKeys: String, CodingKey {
        case kind
        case value
        case reason
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(Kind.self, forKey: .kind) {
        case .available:
            let value = try container.decode(Decimal.self, forKey: .value)
            guard !value.isNaN else {
                throw DecodingError.dataCorruptedError(
                    forKey: .value,
                    in: container,
                    debugDescription: "An available metric must contain a finite Decimal value."
                )
            }
            self = .available(value)
        case .unavailable:
            self = .unavailable(
                reason: try container.decode(MetricUnavailableReason.self, forKey: .reason)
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case let .available(value):
            guard !value.isNaN else {
                throw EncodingError.invalidValue(
                    value,
                    EncodingError.Context(
                        codingPath: encoder.codingPath,
                        debugDescription: "An available metric must contain a finite Decimal value."
                    )
                )
            }
            try container.encode(Kind.available, forKey: .kind)
            try container.encode(value, forKey: .value)
        case let .unavailable(reason):
            try container.encode(Kind.unavailable, forKey: .kind)
            try container.encode(reason, forKey: .reason)
        }
    }
}

public enum FinancialMetricResultError: Error, Equatable, Sendable {
    case unsupportedFormulaVersion(String)
    case numeratorCurrencyMismatch(expected: Currency, actual: Currency)
    case denominatorCurrencyMismatch(expected: Currency, actual: Currency)
    case invalidNumerator(id: FinancialHealthMetricID)
    case invalidDenominator(id: FinancialHealthMetricID)
}

public struct FinancialMetricResult: Codable, Equatable, Sendable {
    public let id: FinancialHealthMetricID
    public let unit: FinancialMetricUnit
    public let formulaVersion: String
    public let value: MetricValue
    public let numerator: MetricOperand
    public let denominator: MetricOperand
    public let currency: Currency

    public var formulaID: String {
        formulaVersion
    }

    public var inputCurrency: Currency {
        currency
    }

    public init(
        id: FinancialHealthMetricID,
        numerator: MetricOperand,
        denominator: MetricOperand,
        formulaVersion: String,
        currency: Currency
    ) throws {
        guard formulaVersion == FinancialHealthEngine.formulaVersion else {
            throw FinancialMetricResultError.unsupportedFormulaVersion(formulaVersion)
        }
        if case let .available(money) = numerator, money.currency != currency {
            throw FinancialMetricResultError.numeratorCurrencyMismatch(
                expected: currency,
                actual: money.currency
            )
        }
        if case let .available(money) = denominator, money.currency != currency {
            throw FinancialMetricResultError.denominatorCurrencyMismatch(
                expected: currency,
                actual: money.currency
            )
        }
        if id != .savingsRate,
           case let .available(money) = numerator,
           money.amount < .zero {
            throw FinancialMetricResultError.invalidNumerator(id: id)
        }
        if case let .available(money) = denominator, money.amount < .zero {
            throw FinancialMetricResultError.invalidDenominator(id: id)
        }

        self.id = id
        unit = id.unit
        self.formulaVersion = formulaVersion
        value = Self.deriveValue(id: id, numerator: numerator, denominator: denominator)
        self.numerator = numerator
        self.denominator = denominator
        self.currency = currency
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case unit
        case formulaVersion
        case value
        case numerator
        case denominator
        case currency
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let encodedUnit = try container.decode(FinancialMetricUnit.self, forKey: .unit)
        let encodedValue = try container.decode(MetricValue.self, forKey: .value)
        let result = try Self(
            id: container.decode(FinancialHealthMetricID.self, forKey: .id),
            numerator: container.decode(MetricOperand.self, forKey: .numerator),
            denominator: container.decode(MetricOperand.self, forKey: .denominator),
            formulaVersion: container.decode(String.self, forKey: .formulaVersion),
            currency: container.decode(Currency.self, forKey: .currency)
        )
        guard encodedUnit == result.unit else {
            throw DecodingError.dataCorruptedError(
                forKey: .unit,
                in: container,
                debugDescription: "Encoded metric unit does not match the unit derived from its identifier."
            )
        }
        guard encodedValue == result.value else {
            throw DecodingError.dataCorruptedError(
                forKey: .value,
                in: container,
                debugDescription: "Encoded metric value does not match the value derived from its operands."
            )
        }
        self = result
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(unit, forKey: .unit)
        try container.encode(formulaVersion, forKey: .formulaVersion)
        try container.encode(value, forKey: .value)
        try container.encode(numerator, forKey: .numerator)
        try container.encode(denominator, forKey: .denominator)
        try container.encode(currency, forKey: .currency)
    }

    private static func deriveValue(
        id: FinancialHealthMetricID,
        numerator: MetricOperand,
        denominator: MetricOperand
    ) -> MetricValue {
        switch numerator {
        case let .unavailable(error):
            return .unavailable(reason: .calculation(error))
        case let .available(numeratorMoney):
            switch denominator {
            case let .unavailable(error):
                return .unavailable(reason: .calculation(error))
            case let .available(denominatorMoney):
                guard denominatorMoney.amount != .zero else {
                    return .unavailable(reason: id.zeroDenominatorReason)
                }
                return divide(numeratorMoney.amount, by: denominatorMoney.amount)
            }
        }
    }

    private static func divide(_ numerator: Decimal, by denominator: Decimal) -> MetricValue {
        var numerator = numerator
        var denominator = denominator
        var result = Decimal()
        let error = NSDecimalDivide(&result, &numerator, &denominator, .bankers)

        switch error {
        case .noError, .lossOfPrecision:
            guard !result.isNaN else {
                return .unavailable(reason: .calculation(.invalidAmount))
            }
            return .available(result)
        case .underflow:
            return .unavailable(reason: .calculation(.underflow))
        case .overflow:
            return .unavailable(reason: .calculation(.overflow))
        case .divideByZero:
            return .unavailable(reason: .calculation(.divideByZero))
        @unknown default:
            return .unavailable(reason: .calculation(.invalidAmount))
        }
    }
}

public enum FinancialHealthReportError: Error, Equatable, Sendable {
    case invalidReferenceDate
    case unsupportedFormulaVersion(String)
    case unexpectedMetricOrder(
        expected: [FinancialHealthMetricID],
        actual: [FinancialHealthMetricID]
    )
    case metricUnitMismatch(
        id: FinancialHealthMetricID,
        expected: FinancialMetricUnit,
        actual: FinancialMetricUnit
    )
    case metricFormulaMismatch(
        id: FinancialHealthMetricID,
        expected: String,
        actual: String
    )
    case metricCurrencyMismatch(
        id: FinancialHealthMetricID,
        expected: Currency,
        actual: Currency
    )
}

public struct FinancialHealthReport: Codable, Equatable, Sendable {
    public let referenceDate: Date
    public let currency: Currency
    public let formulaVersion: String
    public let metrics: [FinancialMetricResult]

    public var results: [FinancialMetricResult] {
        metrics
    }

    public init(
        referenceDate: Date,
        currency: Currency,
        formulaVersion: String,
        metrics: [FinancialMetricResult]
    ) throws {
        guard BusinessDateValidator.isSupportedUTCInstant(referenceDate) else {
            throw FinancialHealthReportError.invalidReferenceDate
        }
        guard formulaVersion == FinancialHealthEngine.formulaVersion else {
            throw FinancialHealthReportError.unsupportedFormulaVersion(formulaVersion)
        }

        let expectedOrder = FinancialHealthMetricID.allCases
        let actualOrder = metrics.map(\.id)
        guard actualOrder == expectedOrder else {
            throw FinancialHealthReportError.unexpectedMetricOrder(
                expected: expectedOrder,
                actual: actualOrder
            )
        }

        for metric in metrics {
            guard metric.unit == metric.id.unit else {
                throw FinancialHealthReportError.metricUnitMismatch(
                    id: metric.id,
                    expected: metric.id.unit,
                    actual: metric.unit
                )
            }
            guard metric.formulaID == formulaVersion else {
                throw FinancialHealthReportError.metricFormulaMismatch(
                    id: metric.id,
                    expected: formulaVersion,
                    actual: metric.formulaID
                )
            }
            guard metric.currency == currency else {
                throw FinancialHealthReportError.metricCurrencyMismatch(
                    id: metric.id,
                    expected: currency,
                    actual: metric.currency
                )
            }
        }

        self.referenceDate = referenceDate
        self.currency = currency
        self.formulaVersion = formulaVersion
        self.metrics = metrics
    }

    private enum CodingKeys: String, CodingKey {
        case referenceDate
        case currency
        case formulaVersion
        case metrics
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            referenceDate: container.decode(Date.self, forKey: .referenceDate),
            currency: container.decode(Currency.self, forKey: .currency),
            formulaVersion: container.decode(String.self, forKey: .formulaVersion),
            metrics: prismDecodeBoundedArray(
                FinancialMetricResult.self,
                from: container,
                forKey: .metrics,
                maximumCount: FinancialHealthMetricID.allCases.count,
                description: "The financial-health metric collection exceeds its limit."
            )
        )
    }
}

public struct FinancialHealthEngine: Sendable {
    public static let formulaVersion = "financial-health-v1"
    public static let formulaID = formulaVersion

    public init() {}

    public func analyze(_ input: FinancialHealthInput) throws -> FinancialHealthReport {
        let currency = input.cashFlow.currency

        let metrics = try [
            metric(
                id: .emergencyFundMonths,
                numerator: .available(input.liquidAssets),
                denominator: operand { try input.cashFlow.necessaryExpenses },
                currency: currency
            ),
            metric(
                id: .debtRatio,
                numerator: .available(input.totalLiabilities),
                denominator: .available(input.totalAssets),
                currency: currency
            ),
            metric(
                id: .debtServicePressure,
                numerator: .available(input.cashFlow.monthlyDebtPayments),
                denominator: .available(input.cashFlow.stableMonthlyIncome),
                currency: currency
            ),
            metric(
                id: .savingsRate,
                numerator: operand { try input.cashFlow.netCashFlow },
                denominator: operand { try input.cashFlow.totalIncome },
                currency: currency
            )
        ]

        return try FinancialHealthReport(
            referenceDate: input.referenceDate,
            currency: currency,
            formulaVersion: Self.formulaVersion,
            metrics: metrics
        )
    }

    private func operand(_ calculation: () throws -> Money) throws -> MetricOperand {
        do {
            return .available(try calculation())
        } catch let error as MoneyError {
            return .unavailable(error)
        }
    }

    private func metric(
        id: FinancialHealthMetricID,
        numerator: MetricOperand,
        denominator: MetricOperand,
        currency: Currency
    ) throws -> FinancialMetricResult {
        return try FinancialMetricResult(
            id: id,
            numerator: numerator,
            denominator: denominator,
            formulaVersion: Self.formulaVersion,
            currency: currency
        )
    }
}
