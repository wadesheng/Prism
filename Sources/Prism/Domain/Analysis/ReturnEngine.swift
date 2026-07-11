import Foundation

public enum ReturnSubperiodError: Error, Equatable, Sendable {
    case invalidStart
    case invalidEnd
    case invalidInterval
    case invalidOpeningValue
    case invalidClosingValue
    case currencyMismatch(expected: Currency, actual: Currency)
}

public struct ReturnSubperiod: Codable, Equatable, Hashable, Sendable {
    public let start: Date
    public let end: Date
    public let openingValue: Money
    public let closingValue: Money
    public let netExternalCashFlow: Money

    public init(
        start: Date,
        end: Date,
        openingValue: Money,
        closingValue: Money,
        netExternalCashFlow: Money
    ) throws {
        guard BusinessDateValidator.isSupportedUTCInstant(start) else {
            throw ReturnSubperiodError.invalidStart
        }
        guard BusinessDateValidator.isSupportedUTCInstant(end) else {
            throw ReturnSubperiodError.invalidEnd
        }
        guard start < end else {
            throw ReturnSubperiodError.invalidInterval
        }
        guard openingValue.amount > .zero else {
            throw ReturnSubperiodError.invalidOpeningValue
        }
        guard closingValue.amount >= .zero else {
            throw ReturnSubperiodError.invalidClosingValue
        }
        guard closingValue.currency == openingValue.currency else {
            throw ReturnSubperiodError.currencyMismatch(
                expected: openingValue.currency,
                actual: closingValue.currency
            )
        }
        guard netExternalCashFlow.currency == openingValue.currency else {
            throw ReturnSubperiodError.currencyMismatch(
                expected: openingValue.currency,
                actual: netExternalCashFlow.currency
            )
        }

        self.start = start
        self.end = end
        self.openingValue = openingValue
        self.closingValue = closingValue
        self.netExternalCashFlow = netExternalCashFlow
    }

    public var currency: Currency {
        openingValue.currency
    }

    private enum CodingKeys: String, CodingKey {
        case start
        case end
        case openingValue
        case closingValue
        case netExternalCashFlow
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            start: container.decode(Date.self, forKey: .start),
            end: container.decode(Date.self, forKey: .end),
            openingValue: container.decode(Money.self, forKey: .openingValue),
            closingValue: container.decode(Money.self, forKey: .closingValue),
            netExternalCashFlow: container.decode(Money.self, forKey: .netExternalCashFlow)
        )
    }
}

public enum DatedCashFlowError: Error, Equatable, Sendable {
    case invalidDate
}

public struct DatedCashFlow: Codable, Equatable, Hashable, Sendable {
    public let date: Date
    public let amount: Money

    public init(date: Date, amount: Money) throws {
        guard BusinessDateValidator.isSupportedUTCInstant(date) else {
            throw DatedCashFlowError.invalidDate
        }
        self.date = date
        self.amount = amount
    }

    public var currency: Currency {
        amount.currency
    }

    private enum CodingKeys: String, CodingKey {
        case date
        case amount
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            date: container.decode(Date.self, forKey: .date),
            amount: container.decode(Money.self, forKey: .amount)
        )
    }
}

public enum ReturnUnavailableReason: Equatable, Codable, Sendable {
    case emptyInput
    case invalidSequence
    case currencyMismatch(expected: Currency, actual: Currency)
    case missingPositiveCashFlow
    case missingNegativeCashFlow
    case invalidTimeline
    case ambiguousSolution
    case noSolution
    case nonConvergent
    case nonFiniteCalculation

    private enum Kind: String, Codable {
        case emptyInput
        case invalidSequence
        case currencyMismatch
        case missingPositiveCashFlow
        case missingNegativeCashFlow
        case invalidTimeline
        case ambiguousSolution
        case noSolution
        case nonConvergent
        case nonFiniteCalculation
    }

    private enum CodingKeys: String, CodingKey {
        case kind
        case expectedCurrency
        case actualCurrency
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(Kind.self, forKey: .kind) {
        case .emptyInput:
            self = .emptyInput
        case .invalidSequence:
            self = .invalidSequence
        case .currencyMismatch:
            self = .currencyMismatch(
                expected: try container.decode(Currency.self, forKey: .expectedCurrency),
                actual: try container.decode(Currency.self, forKey: .actualCurrency)
            )
        case .missingPositiveCashFlow:
            self = .missingPositiveCashFlow
        case .missingNegativeCashFlow:
            self = .missingNegativeCashFlow
        case .invalidTimeline:
            self = .invalidTimeline
        case .ambiguousSolution:
            self = .ambiguousSolution
        case .noSolution:
            self = .noSolution
        case .nonConvergent:
            self = .nonConvergent
        case .nonFiniteCalculation:
            self = .nonFiniteCalculation
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .emptyInput:
            try container.encode(Kind.emptyInput, forKey: .kind)
        case .invalidSequence:
            try container.encode(Kind.invalidSequence, forKey: .kind)
        case let .currencyMismatch(expected, actual):
            try container.encode(Kind.currencyMismatch, forKey: .kind)
            try container.encode(expected, forKey: .expectedCurrency)
            try container.encode(actual, forKey: .actualCurrency)
        case .missingPositiveCashFlow:
            try container.encode(Kind.missingPositiveCashFlow, forKey: .kind)
        case .missingNegativeCashFlow:
            try container.encode(Kind.missingNegativeCashFlow, forKey: .kind)
        case .invalidTimeline:
            try container.encode(Kind.invalidTimeline, forKey: .kind)
        case .ambiguousSolution:
            try container.encode(Kind.ambiguousSolution, forKey: .kind)
        case .noSolution:
            try container.encode(Kind.noSolution, forKey: .kind)
        case .nonConvergent:
            try container.encode(Kind.nonConvergent, forKey: .kind)
        case .nonFiniteCalculation:
            try container.encode(Kind.nonFiniteCalculation, forKey: .kind)
        }
    }
}

public enum ReturnValue: Equatable, Codable, Sendable {
    case available(Decimal)
    case unavailable(reason: ReturnUnavailableReason)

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
                    debugDescription: "An available return must contain a finite Decimal value."
                )
            }
            self = .available(value)
        case .unavailable:
            self = .unavailable(
                reason: try container.decode(ReturnUnavailableReason.self, forKey: .reason)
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
                        debugDescription: "An available return must contain a finite Decimal value."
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

public struct TimeWeightedPeriodResult: Codable, Equatable, Sendable {
    public let period: ReturnSubperiod
    public let returnRate: Decimal

    fileprivate init(period: ReturnSubperiod, returnRate: Decimal) {
        self.period = period
        self.returnRate = returnRate
    }

    private enum CodingKeys: String, CodingKey {
        case period
        case returnRate
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let period = try container.decode(ReturnSubperiod.self, forKey: .period)
        let returnRate = try container.decode(Decimal.self, forKey: .returnRate)
        guard !returnRate.isNaN,
              let derivedRate = ReturnEngine.subperiodReturn(period),
              returnRate == derivedRate else {
            throw DecodingError.dataCorruptedError(
                forKey: .returnRate,
                in: container,
                debugDescription: "A period return must match the value derived from its period."
            )
        }
        self.init(period: period, returnRate: returnRate)
    }

    public func encode(to encoder: Encoder) throws {
        guard !returnRate.isNaN,
              let derivedRate = ReturnEngine.subperiodReturn(period),
              returnRate == derivedRate else {
            throw EncodingError.invalidValue(
                returnRate,
                EncodingError.Context(
                    codingPath: encoder.codingPath,
                    debugDescription: "A period return must match the value derived from its period."
                )
            )
        }
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(period, forKey: .period)
        try container.encode(returnRate, forKey: .returnRate)
    }
}

public struct TimeWeightedReturnResult: Codable, Equatable, Sendable {
    public let orderedPeriods: [ReturnSubperiod]
    public let periodResults: [TimeWeightedPeriodResult]
    public let combinedReturn: ReturnValue
    public let currency: Currency?
    public let formulaVersion: String

    fileprivate init(
        orderedPeriods: [ReturnSubperiod],
        periodResults: [TimeWeightedPeriodResult],
        combinedReturn: ReturnValue,
        currency: Currency?,
        formulaVersion: String
    ) {
        self.orderedPeriods = orderedPeriods
        self.periodResults = periodResults
        self.combinedReturn = combinedReturn
        self.currency = currency
        self.formulaVersion = formulaVersion
    }

    private enum CodingKeys: String, CodingKey {
        case orderedPeriods
        case periodResults
        case combinedReturn
        case currency
        case formulaVersion
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let orderedPeriods = try prismDecodeBoundedArray(
            ReturnSubperiod.self,
            from: container,
            forKey: .orderedPeriods,
            maximumCount: ReturnEngine.maximumTimeWeightedPeriodCount,
            description: "The TWR period collection exceeds its limit."
        )
        let encodedPeriodResults = try prismDecodeBoundedArray(
            TimeWeightedPeriodResult.self,
            from: container,
            forKey: .periodResults,
            maximumCount: orderedPeriods.count,
            description: "The derived TWR period collection exceeds its input limit."
        )
        let encodedCombinedReturn = try container.decode(ReturnValue.self, forKey: .combinedReturn)
        let encodedCurrency = try container.decodeIfPresent(Currency.self, forKey: .currency)
        let encodedFormulaVersion = try container.decode(String.self, forKey: .formulaVersion)
        let derived = ReturnEngine().timeWeightedReturn(for: orderedPeriods)

        guard encodedFormulaVersion == derived.formulaVersion else {
            throw DecodingError.dataCorruptedError(
                forKey: .formulaVersion,
                in: container,
                debugDescription: "The encoded TWR formula version is unsupported."
            )
        }
        guard encodedCurrency == derived.currency else {
            throw DecodingError.dataCorruptedError(
                forKey: .currency,
                in: container,
                debugDescription: "The encoded TWR currency does not match its periods."
            )
        }
        guard encodedPeriodResults == derived.periodResults else {
            throw DecodingError.dataCorruptedError(
                forKey: .periodResults,
                in: container,
                debugDescription: "The encoded period returns do not match their inputs."
            )
        }
        guard encodedCombinedReturn == derived.combinedReturn else {
            throw DecodingError.dataCorruptedError(
                forKey: .combinedReturn,
                in: container,
                debugDescription: "The encoded TWR value does not match its periods."
            )
        }
        self = derived
    }

    public func encode(to encoder: Encoder) throws {
        let derived = ReturnEngine().timeWeightedReturn(for: orderedPeriods)
        guard self == derived else {
            throw EncodingError.invalidValue(
                self,
                EncodingError.Context(
                    codingPath: encoder.codingPath,
                    debugDescription: "A TWR result must match the value derived from its periods."
                )
            )
        }
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(orderedPeriods, forKey: .orderedPeriods)
        try container.encode(periodResults, forKey: .periodResults)
        try container.encode(combinedReturn, forKey: .combinedReturn)
        try container.encodeIfPresent(currency, forKey: .currency)
        try container.encode(formulaVersion, forKey: .formulaVersion)
    }
}

public struct MoneyWeightedReturnResult: Codable, Equatable, Sendable {
    public let orderedCashFlows: [DatedCashFlow]
    public let rate: ReturnValue
    public let currency: Currency?
    public let formulaVersion: String
    public let iterations: Int
    public let residual: Decimal?

    fileprivate init(
        orderedCashFlows: [DatedCashFlow],
        rate: ReturnValue,
        currency: Currency?,
        formulaVersion: String,
        iterations: Int,
        residual: Decimal?
    ) {
        self.orderedCashFlows = orderedCashFlows
        self.rate = rate
        self.currency = currency
        self.formulaVersion = formulaVersion
        self.iterations = iterations
        self.residual = residual
    }

    private enum CodingKeys: String, CodingKey {
        case orderedCashFlows
        case rate
        case currency
        case formulaVersion
        case iterations
        case residual
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let orderedCashFlows = try prismDecodeBoundedArray(
            DatedCashFlow.self,
            from: container,
            forKey: .orderedCashFlows,
            maximumCount: ReturnEngine.maximumMoneyWeightedCashFlowCount,
            description: "The XIRR cash-flow collection exceeds its limit."
        )
        let encodedRate = try container.decode(ReturnValue.self, forKey: .rate)
        let encodedCurrency = try container.decodeIfPresent(Currency.self, forKey: .currency)
        let encodedFormulaVersion = try container.decode(String.self, forKey: .formulaVersion)
        let encodedIterations = try container.decode(Int.self, forKey: .iterations)
        let encodedResidual = try container.decodeIfPresent(Decimal.self, forKey: .residual)
        guard encodedResidual?.isNaN != true else {
            throw DecodingError.dataCorruptedError(
                forKey: .residual,
                in: container,
                debugDescription: "An XIRR residual must be finite when present."
            )
        }
        let derived = ReturnEngine().moneyWeightedReturn(for: orderedCashFlows)

        guard encodedFormulaVersion == derived.formulaVersion else {
            throw DecodingError.dataCorruptedError(
                forKey: .formulaVersion,
                in: container,
                debugDescription: "The encoded XIRR formula version is unsupported."
            )
        }
        guard encodedCurrency == derived.currency else {
            throw DecodingError.dataCorruptedError(
                forKey: .currency,
                in: container,
                debugDescription: "The encoded XIRR currency does not match its cash flows."
            )
        }
        guard encodedRate == derived.rate else {
            throw DecodingError.dataCorruptedError(
                forKey: .rate,
                in: container,
                debugDescription: "The encoded XIRR rate does not match its cash flows."
            )
        }
        guard encodedIterations == derived.iterations else {
            throw DecodingError.dataCorruptedError(
                forKey: .iterations,
                in: container,
                debugDescription: "The encoded XIRR iteration count is not reproducible."
            )
        }
        guard encodedResidual == derived.residual else {
            throw DecodingError.dataCorruptedError(
                forKey: .residual,
                in: container,
                debugDescription: "The encoded XIRR residual is not reproducible."
            )
        }
        self = derived
    }

    public func encode(to encoder: Encoder) throws {
        let derived = ReturnEngine().moneyWeightedReturn(for: orderedCashFlows)
        guard self == derived else {
            throw EncodingError.invalidValue(
                self,
                EncodingError.Context(
                    codingPath: encoder.codingPath,
                    debugDescription: "An XIRR result must match its cash flows."
                )
            )
        }
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(orderedCashFlows, forKey: .orderedCashFlows)
        try container.encode(rate, forKey: .rate)
        try container.encodeIfPresent(currency, forKey: .currency)
        try container.encode(formulaVersion, forKey: .formulaVersion)
        try container.encode(iterations, forKey: .iterations)
        try container.encodeIfPresent(residual, forKey: .residual)
    }
}

public struct ReturnEngine: Sendable {
    public static let maximumTimeWeightedPeriodCount = 10_000
    public static let maximumMoneyWeightedCashFlowCount = 10_000
    public static let timeWeightedFormulaVersion = "time-weighted-return-v1"
    public static let moneyWeightedFormulaVersion = "money-weighted-return-v1"

    private static let xirrLowerBound = -0.9999
    private static let xirrUpperBound = 1_000.0
    private static let xirrTolerance = 1e-10
    private static let xirrMaximumIterations = 256
    private static let xirrScanIntervals = 1_024

    private enum XIRRRootCandidate {
        case exact(rate: Double, residual: Double)
        case bracket(lower: Double, upper: Double, lowerValue: Double)
    }

    public init() {}

    public func timeWeightedReturn<S: Sequence>(
        for periods: S
    ) -> TimeWeightedReturnResult where S.Element == ReturnSubperiod {
        let ordered = periods.enumerated().sorted { lhs, rhs in
            if lhs.element.start == rhs.element.start {
                return lhs.offset < rhs.offset
            }
            return lhs.element.start < rhs.element.start
        }.map(\.element)

        guard let first = ordered.first else {
            return TimeWeightedReturnResult(
                orderedPeriods: [],
                periodResults: [],
                combinedReturn: .unavailable(reason: .emptyInput),
                currency: nil,
                formulaVersion: Self.timeWeightedFormulaVersion
            )
        }

        let currency = first.currency
        for period in ordered where period.currency != currency {
            return TimeWeightedReturnResult(
                orderedPeriods: ordered,
                periodResults: [],
                combinedReturn: .unavailable(
                    reason: .currencyMismatch(expected: currency, actual: period.currency)
                ),
                currency: currency,
                formulaVersion: Self.timeWeightedFormulaVersion
            )
        }

        for (previous, current) in zip(ordered, ordered.dropFirst())
        where previous.end > current.start {
            return TimeWeightedReturnResult(
                orderedPeriods: ordered,
                periodResults: [],
                combinedReturn: .unavailable(reason: .invalidSequence),
                currency: currency,
                formulaVersion: Self.timeWeightedFormulaVersion
            )
        }

        var periodResults: [TimeWeightedPeriodResult] = []
        periodResults.reserveCapacity(ordered.count)
        var linkedGrowth = Decimal(1)

        for period in ordered {
            guard let rate = Self.subperiodReturn(period),
                  let growth = Self.add(rate, Decimal(1)),
                  let nextLinkedGrowth = Self.multiply(linkedGrowth, growth) else {
                return TimeWeightedReturnResult(
                    orderedPeriods: ordered,
                    periodResults: periodResults,
                    combinedReturn: .unavailable(reason: .nonFiniteCalculation),
                    currency: currency,
                    formulaVersion: Self.timeWeightedFormulaVersion
                )
            }
            periodResults.append(TimeWeightedPeriodResult(period: period, returnRate: rate))
            linkedGrowth = nextLinkedGrowth
        }

        guard let combined = Self.subtract(linkedGrowth, Decimal(1)) else {
            return TimeWeightedReturnResult(
                orderedPeriods: ordered,
                periodResults: periodResults,
                combinedReturn: .unavailable(reason: .nonFiniteCalculation),
                currency: currency,
                formulaVersion: Self.timeWeightedFormulaVersion
            )
        }

        return TimeWeightedReturnResult(
            orderedPeriods: ordered,
            periodResults: periodResults,
            combinedReturn: .available(combined),
            currency: currency,
            formulaVersion: Self.timeWeightedFormulaVersion
        )
    }

    public func moneyWeightedReturn<S: Sequence>(
        for cashFlows: S
    ) -> MoneyWeightedReturnResult where S.Element == DatedCashFlow {
        let input = Array(cashFlows)
        let canonicalInput = Self.canonicallySorted(input)
        guard let first = canonicalInput.first else {
            return Self.moneyWeightedUnavailable(
                orderedCashFlows: [],
                currency: nil,
                reason: .emptyInput
            )
        }

        let currency = first.currency
        for cashFlow in canonicalInput where cashFlow.currency != currency {
            return Self.moneyWeightedUnavailable(
                orderedCashFlows: canonicalInput,
                currency: currency,
                reason: .currencyMismatch(expected: currency, actual: cashFlow.currency)
            )
        }

        guard let ordered = Self.aggregateByUTCDay(canonicalInput, currency: currency) else {
            return Self.moneyWeightedUnavailable(
                orderedCashFlows: [],
                currency: currency,
                reason: .nonFiniteCalculation
            )
        }

        guard let start = ordered.first?.date,
              let end = ordered.last?.date,
              start < end else {
            return Self.moneyWeightedUnavailable(
                orderedCashFlows: ordered,
                currency: currency,
                reason: .invalidTimeline
            )
        }

        guard ordered.contains(where: { $0.amount.amount < .zero }) else {
            return Self.moneyWeightedUnavailable(
                orderedCashFlows: ordered,
                currency: currency,
                reason: .missingNegativeCashFlow
            )
        }
        guard ordered.contains(where: { $0.amount.amount > .zero }) else {
            return Self.moneyWeightedUnavailable(
                orderedCashFlows: ordered,
                currency: currency,
                reason: .missingPositiveCashFlow
            )
        }
        guard Self.cashFlowSignChangeCount(ordered) <= 1 else {
            return Self.moneyWeightedUnavailable(
                orderedCashFlows: ordered,
                currency: currency,
                reason: .ambiguousSolution
            )
        }

        guard let scaledAmounts = Self.scaledDoubleAmounts(ordered.map { $0.amount.amount }) else {
            return Self.moneyWeightedUnavailable(
                orderedCashFlows: ordered,
                currency: currency,
                reason: .nonFiniteCalculation
            )
        }
        let dayOffsets = ordered.map { Self.utcDayDistance(from: start, to: $0.date) }
        guard dayOffsets.allSatisfy({ $0 >= 0 }) else {
            return Self.moneyWeightedUnavailable(
                orderedCashFlows: ordered,
                currency: currency,
                reason: .invalidTimeline
            )
        }

        let netPresentValue: (Double) -> Double = { rate in
            Self.normalizedNetPresentValue(
                scaledAmounts: scaledAmounts,
                dayOffsets: dayOffsets,
                rate: rate
            )
        }

        let candidates = Self.xirrRootCandidates(evaluating: netPresentValue)
        guard !candidates.isEmpty else {
            return Self.moneyWeightedUnavailable(
                orderedCashFlows: ordered,
                currency: currency,
                reason: .noSolution
            )
        }
        guard candidates.count == 1, let candidate = candidates.first else {
            return Self.moneyWeightedUnavailable(
                orderedCashFlows: ordered,
                currency: currency,
                reason: .ambiguousSolution
            )
        }

        switch candidate {
        case let .exact(rate, residual):
            return Self.moneyWeightedAvailable(
                orderedCashFlows: ordered,
                currency: currency,
                rate: rate,
                iterations: 1,
                residual: residual
            )
        case let .bracket(initialLower, initialUpper, initialLowerValue):
            var lower = initialLower
            var upper = initialUpper
            var lowerValue = initialLowerValue

            for iteration in 1...Self.xirrMaximumIterations {
                let midpoint = lower + (upper - lower) / 2
                let midpointValue = netPresentValue(midpoint)
                guard midpointValue.isFinite else {
                    return Self.moneyWeightedUnavailable(
                        orderedCashFlows: ordered,
                        currency: currency,
                        reason: .nonFiniteCalculation
                    )
                }

                if abs(midpointValue) <= Self.xirrTolerance
                    || (upper - lower) / 2 <= Self.xirrTolerance {
                    return Self.moneyWeightedAvailable(
                        orderedCashFlows: ordered,
                        currency: currency,
                        rate: midpoint,
                        iterations: iteration,
                        residual: abs(midpointValue)
                    )
                }

                if midpointValue.sign == lowerValue.sign {
                    lower = midpoint
                    lowerValue = midpointValue
                } else {
                    upper = midpoint
                }
            }

            return Self.moneyWeightedUnavailable(
                orderedCashFlows: ordered,
                currency: currency,
                reason: .nonConvergent
            )
        }
    }

    fileprivate static func subperiodReturn(_ period: ReturnSubperiod) -> Decimal? {
        guard let adjustedClosing = subtract(
            period.closingValue.amount,
            period.netExternalCashFlow.amount
        ),
        let ratio = divide(adjustedClosing, period.openingValue.amount) else {
            return nil
        }
        return subtract(ratio, Decimal(1))
    }

    private static func canonicallySorted(_ cashFlows: [DatedCashFlow]) -> [DatedCashFlow] {
        cashFlows.sorted { lhs, rhs in
            if lhs.date != rhs.date {
                return lhs.date < rhs.date
            }
            if lhs.currency != rhs.currency {
                return lhs.currency.rawValue < rhs.currency.rawValue
            }
            return lhs.amount.amount < rhs.amount.amount
        }
    }

    private static func normalizedNetPresentValue(
        scaledAmounts: [Double],
        dayOffsets: [Int],
        rate: Double
    ) -> Double {
        guard rate.isFinite,
              rate > -1,
              scaledAmounts.count == dayOffsets.count else {
            return .nan
        }

        let logGrowth = log1p(rate)
        guard logGrowth.isFinite else {
            return .nan
        }

        var signedLogMagnitudes: [(sign: Double, logMagnitude: Double)] = []
        signedLogMagnitudes.reserveCapacity(scaledAmounts.count)
        for (amount, dayOffset) in zip(scaledAmounts, dayOffsets) where amount != 0 {
            let years = Double(dayOffset) / 365.0
            let logMagnitude = log(abs(amount)) - years * logGrowth
            guard logMagnitude.isFinite else {
                return .nan
            }
            signedLogMagnitudes.append(
                (sign: amount.sign == .minus ? -1 : 1, logMagnitude: logMagnitude)
            )
        }

        guard let maximumLogMagnitude = signedLogMagnitudes.map(\.logMagnitude).max() else {
            return .nan
        }

        var sum = 0.0
        var compensation = 0.0
        for term in signedLogMagnitudes {
            let normalizedTerm = term.sign * exp(term.logMagnitude - maximumLogMagnitude)
            let adjusted = normalizedTerm - compensation
            let next = sum + adjusted
            compensation = (next - sum) - adjusted
            sum = next
        }
        return sum.isFinite ? sum : .nan
    }

    private static func cashFlowSignChangeCount(_ cashFlows: [DatedCashFlow]) -> Int {
        var previousWasPositive: Bool?
        var count = 0
        for cashFlow in cashFlows where cashFlow.amount.amount != .zero {
            let isPositive = cashFlow.amount.amount > .zero
            if let previousWasPositive, previousWasPositive != isPositive {
                count += 1
            }
            previousWasPositive = isPositive
        }
        return count
    }

    private static func xirrRootCandidates(
        evaluating netPresentValue: (Double) -> Double
    ) -> [XIRRRootCandidate] {
        let lowerLogGrowth = log1p(xirrLowerBound)
        let upperLogGrowth = log1p(xirrUpperBound)
        var sampleRates = [
            xirrLowerBound,
            -0.99,
            -0.9,
            -0.75,
            -0.5,
            -0.25,
            0,
            0.01,
            0.05,
            0.1,
            0.2,
            0.5,
            1,
            2,
            5,
            10,
            100,
            xirrUpperBound,
        ]
        sampleRates.reserveCapacity(sampleRates.count + xirrScanIntervals + 1)
        for index in 0...xirrScanIntervals {
            let progress = Double(index) / Double(xirrScanIntervals)
            let logGrowth = lowerLogGrowth + (upperLogGrowth - lowerLogGrowth) * progress
            sampleRates.append(expm1(logGrowth))
        }

        var uniqueRates: [Double] = []
        uniqueRates.reserveCapacity(sampleRates.count)
        for rate in sampleRates.sorted() where uniqueRates.last != rate {
            uniqueRates.append(rate)
        }

        var candidates: [XIRRRootCandidate] = []
        var previous: (rate: Double, value: Double)?
        for rate in uniqueRates {
            let value = netPresentValue(rate)
            guard value.isFinite else {
                previous = nil
                continue
            }

            if abs(value) <= xirrTolerance {
                candidates.append(.exact(rate: rate, residual: abs(value)))
                previous = nil
                continue
            }

            if let previous, previous.value.sign != value.sign {
                candidates.append(
                    .bracket(
                        lower: previous.rate,
                        upper: rate,
                        lowerValue: previous.value
                    )
                )
            }
            previous = (rate, value)
        }
        return candidates
    }

    private static func aggregateByUTCDay(
        _ cashFlows: [DatedCashFlow],
        currency: Currency
    ) -> [DatedCashFlow]? {
        var amountsByDate: [Date: Decimal] = [:]
        for cashFlow in cashFlows {
            guard let date = utcStartOfDay(cashFlow.date),
                  let amount = add(amountsByDate[date] ?? .zero, cashFlow.amount.amount) else {
                return nil
            }
            amountsByDate[date] = amount
        }

        var result: [DatedCashFlow] = []
        result.reserveCapacity(amountsByDate.count)
        for date in amountsByDate.keys.sorted() {
            guard let amount = amountsByDate[date],
                  let money = try? Money(amount, currency: currency),
                  let cashFlow = try? DatedCashFlow(date: date, amount: money) else {
                return nil
            }
            result.append(cashFlow)
        }
        return result
    }

    private static func utcStartOfDay(_ date: Date) -> Date? {
        let calendar = BusinessDateValidator.utcGregorianCalendar()
        guard let components = BusinessDateValidator.supportedComponents(
            for: date,
            calendar: calendar
        ) else {
            return nil
        }
        return BusinessDateValidator.startOfDay(
            year: components.year,
            month: components.month,
            day: components.day,
            calendar: calendar
        )
    }

    private static func utcDayDistance(from start: Date, to end: Date) -> Int {
        BusinessDateValidator.utcGregorianCalendar().dateComponents(
            [.day],
            from: start,
            to: end
        ).day ?? -1
    }

    private static func scaledDoubleAmounts(_ amounts: [Decimal]) -> [Double]? {
        guard let scale = amounts.map({ $0 < .zero ? -$0 : $0 }).max(),
              scale > .zero else {
            return nil
        }

        var result: [Double] = []
        result.reserveCapacity(amounts.count)
        for amount in amounts {
            guard let scaled = divide(amount, scale) else {
                return nil
            }
            let doubleValue = NSDecimalNumber(decimal: scaled).doubleValue
            guard doubleValue.isFinite else {
                return nil
            }
            result.append(doubleValue)
        }
        return result
    }

    private static func moneyWeightedAvailable(
        orderedCashFlows: [DatedCashFlow],
        currency: Currency,
        rate: Double,
        iterations: Int,
        residual: Double
    ) -> MoneyWeightedReturnResult {
        guard rate.isFinite, residual.isFinite else {
            return moneyWeightedUnavailable(
                orderedCashFlows: orderedCashFlows,
                currency: currency,
                reason: .nonFiniteCalculation
            )
        }
        return MoneyWeightedReturnResult(
            orderedCashFlows: orderedCashFlows,
            rate: .available(Decimal(rate)),
            currency: currency,
            formulaVersion: moneyWeightedFormulaVersion,
            iterations: iterations,
            residual: Decimal(residual)
        )
    }

    private static func moneyWeightedUnavailable(
        orderedCashFlows: [DatedCashFlow],
        currency: Currency?,
        reason: ReturnUnavailableReason
    ) -> MoneyWeightedReturnResult {
        MoneyWeightedReturnResult(
            orderedCashFlows: orderedCashFlows,
            rate: .unavailable(reason: reason),
            currency: currency,
            formulaVersion: moneyWeightedFormulaVersion,
            iterations: 0,
            residual: nil
        )
    }

    private static func add(_ lhs: Decimal, _ rhs: Decimal) -> Decimal? {
        calculate(lhs, rhs, using: NSDecimalAdd, acceptsLossOfPrecision: false)
    }

    private static func subtract(_ lhs: Decimal, _ rhs: Decimal) -> Decimal? {
        calculate(lhs, rhs, using: NSDecimalSubtract, acceptsLossOfPrecision: false)
    }

    private static func multiply(_ lhs: Decimal, _ rhs: Decimal) -> Decimal? {
        calculate(lhs, rhs, using: NSDecimalMultiply, acceptsLossOfPrecision: true)
    }

    private static func divide(_ lhs: Decimal, _ rhs: Decimal) -> Decimal? {
        calculate(lhs, rhs, using: NSDecimalDivide, acceptsLossOfPrecision: true)
    }

    private static func calculate(
        _ lhs: Decimal,
        _ rhs: Decimal,
        using operation: (
            UnsafeMutablePointer<Decimal>,
            UnsafePointer<Decimal>,
            UnsafePointer<Decimal>,
            Decimal.RoundingMode
        ) -> Decimal.CalculationError,
        acceptsLossOfPrecision: Bool
    ) -> Decimal? {
        var lhs = lhs
        var rhs = rhs
        var result = Decimal()
        let error = operation(&result, &lhs, &rhs, .bankers)
        guard error == .noError || (acceptsLossOfPrecision && error == .lossOfPrecision),
              !result.isNaN else {
            return nil
        }
        return result
    }
}
