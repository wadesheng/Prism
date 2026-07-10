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
}

public enum FinancialMetricUnit: String, CaseIterable, Codable, Hashable, Sendable {
    case months
    case ratio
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

    private enum MoneyErrorCode: String, Codable {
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
                try container.decode(MoneyErrorCode.self, forKey: .error).moneyError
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
            try container.encode(MoneyErrorCode(error), forKey: .error)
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
    case unsupportedFormulaID(String)
    case invalidAvailableValue
    case numeratorCurrencyMismatch(expected: Currency, actual: Currency)
    case denominatorCurrencyMismatch(expected: Currency, actual: Currency)
}

public struct FinancialMetricResult: Codable, Equatable, Sendable {
    public let id: FinancialHealthMetricID
    public let unit: FinancialMetricUnit
    public let formulaID: String
    public let value: MetricValue
    public let numerator: Money
    public let denominator: Money
    public let currency: Currency

    public var formulaVersion: String {
        formulaID
    }

    public var inputCurrency: Currency {
        currency
    }

    public init(
        id: FinancialHealthMetricID,
        unit: FinancialMetricUnit,
        formulaID: String,
        value: MetricValue,
        numerator: Money,
        denominator: Money,
        inputCurrency: Currency
    ) throws {
        guard formulaID == FinancialHealthEngine.formulaVersion else {
            throw FinancialMetricResultError.unsupportedFormulaID(formulaID)
        }
        if case let .available(decimal) = value, decimal.isNaN {
            throw FinancialMetricResultError.invalidAvailableValue
        }
        guard numerator.currency == inputCurrency else {
            throw FinancialMetricResultError.numeratorCurrencyMismatch(
                expected: inputCurrency,
                actual: numerator.currency
            )
        }
        guard denominator.currency == inputCurrency else {
            throw FinancialMetricResultError.denominatorCurrencyMismatch(
                expected: inputCurrency,
                actual: denominator.currency
            )
        }

        self.id = id
        self.unit = unit
        self.formulaID = formulaID
        self.value = value
        self.numerator = numerator
        self.denominator = denominator
        currency = inputCurrency
    }

    public init(
        id: FinancialHealthMetricID,
        unit: FinancialMetricUnit,
        value: MetricValue,
        numerator: Money,
        denominator: Money,
        inputCurrency: Currency
    ) throws {
        try self.init(
            id: id,
            unit: unit,
            formulaID: FinancialHealthEngine.formulaVersion,
            value: value,
            numerator: numerator,
            denominator: denominator,
            inputCurrency: inputCurrency
        )
    }

    public init(
        id: FinancialHealthMetricID,
        unit: FinancialMetricUnit,
        formulaID: String,
        value: MetricValue,
        numerator: Money,
        denominator: Money,
        currency: Currency
    ) throws {
        try self.init(
            id: id,
            unit: unit,
            formulaID: formulaID,
            value: value,
            numerator: numerator,
            denominator: denominator,
            inputCurrency: currency
        )
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case unit
        case formulaID
        case value
        case numerator
        case denominator
        case currency
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            id: container.decode(FinancialHealthMetricID.self, forKey: .id),
            unit: container.decode(FinancialMetricUnit.self, forKey: .unit),
            formulaID: container.decode(String.self, forKey: .formulaID),
            value: container.decode(MetricValue.self, forKey: .value),
            numerator: container.decode(Money.self, forKey: .numerator),
            denominator: container.decode(Money.self, forKey: .denominator),
            inputCurrency: container.decode(Currency.self, forKey: .currency)
        )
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
            metrics: container.decode([FinancialMetricResult].self, forKey: .metrics)
        )
    }
}

public struct FinancialHealthEngine: Sendable {
    public static let formulaVersion = "financial-health-v1"
    public static let formulaID = formulaVersion

    public init() {}

    public func analyze(_ input: FinancialHealthInput) throws -> FinancialHealthReport {
        let necessaryExpenses = try input.cashFlow.necessaryExpenses
        let totalIncome = try input.cashFlow.totalIncome
        let netCashFlow = try input.cashFlow.netCashFlow
        let currency = input.cashFlow.currency

        let metrics = try [
            metric(
                id: .emergencyFundMonths,
                numerator: input.liquidAssets,
                denominator: necessaryExpenses,
                zeroReason: .zeroNecessaryExpenses,
                currency: currency
            ),
            metric(
                id: .debtRatio,
                numerator: input.totalLiabilities,
                denominator: input.totalAssets,
                zeroReason: .zeroTotalAssets,
                currency: currency
            ),
            metric(
                id: .debtServicePressure,
                numerator: input.cashFlow.monthlyDebtPayments,
                denominator: totalIncome,
                zeroReason: .zeroIncome,
                currency: currency
            ),
            metric(
                id: .savingsRate,
                numerator: netCashFlow,
                denominator: totalIncome,
                zeroReason: .zeroIncome,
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

    private func metric(
        id: FinancialHealthMetricID,
        numerator: Money,
        denominator: Money,
        zeroReason: MetricUnavailableReason,
        currency: Currency
    ) throws -> FinancialMetricResult {
        let value: MetricValue
        if denominator.amount == .zero {
            value = .unavailable(reason: zeroReason)
        } else {
            value = Self.divide(numerator.amount, by: denominator.amount)
        }

        return try FinancialMetricResult(
            id: id,
            unit: id.unit,
            formulaID: Self.formulaVersion,
            value: value,
            numerator: numerator,
            denominator: denominator,
            inputCurrency: currency
        )
    }

    private static func divide(_ numerator: Decimal, by denominator: Decimal) -> MetricValue {
        var numerator = numerator
        var denominator = denominator
        var result = Decimal()
        let error = NSDecimalDivide(&result, &numerator, &denominator, .bankers)

        switch error {
        case .noError:
            guard !result.isNaN else {
                return .unavailable(reason: .calculation(.invalidAmount))
            }
            return .available(result)
        case .lossOfPrecision:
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
