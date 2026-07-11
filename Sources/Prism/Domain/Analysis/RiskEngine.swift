import Foundation

public enum RiskSamplingFrequency: String, CaseIterable, Codable, Hashable, Sendable {
    case tradingDaily
    case weekly
    case monthly

    public var periodsPerYear: Int {
        switch self {
        case .tradingDaily:
            252
        case .weekly:
            52
        case .monthly:
            12
        }
    }
}

public enum RiskSeriesScope: String, CaseIterable, Codable, Hashable, Sendable {
    case marketPricedAssets
    case wholePortfolioSynchronizedValuations
}

public enum PeriodReturnObservationError: Error, Equatable, Sendable {
    case invalidStart
    case invalidEnd
    case invalidInterval
    case invalidReturnRate
}

public struct PeriodReturnObservation: Codable, Equatable, Hashable, Sendable {
    public let start: Date
    public let end: Date
    public let returnRate: Decimal

    public init(start: Date, end: Date, returnRate: Decimal) throws {
        guard BusinessDateValidator.isSupportedUTCInstant(start) else {
            throw PeriodReturnObservationError.invalidStart
        }
        guard BusinessDateValidator.isSupportedUTCInstant(end) else {
            throw PeriodReturnObservationError.invalidEnd
        }
        guard start < end else {
            throw PeriodReturnObservationError.invalidInterval
        }
        guard !returnRate.isNaN, returnRate >= Decimal(-1) else {
            throw PeriodReturnObservationError.invalidReturnRate
        }
        self.start = start
        self.end = end
        self.returnRate = returnRate
    }

    private enum CodingKeys: String, CodingKey {
        case start
        case end
        case returnRate
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            start: container.decode(Date.self, forKey: .start),
            end: container.decode(Date.self, forKey: .end),
            returnRate: container.decode(Decimal.self, forKey: .returnRate)
        )
    }
}

public enum PortfolioNetValueObservationError: Error, Equatable, Sendable {
    case invalidDate
    case invalidNetValue
}

public struct PortfolioNetValueObservation: Codable, Equatable, Hashable, Sendable {
    public let date: Date
    public let netValue: Decimal

    public init(date: Date, netValue: Decimal) throws {
        guard BusinessDateValidator.isSupportedUTCInstant(date) else {
            throw PortfolioNetValueObservationError.invalidDate
        }
        guard !netValue.isNaN, netValue >= .zero else {
            throw PortfolioNetValueObservationError.invalidNetValue
        }
        self.date = date
        self.netValue = netValue
    }

    private enum CodingKeys: String, CodingKey {
        case date
        case netValue
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            date: container.decode(Date.self, forKey: .date),
            netValue: container.decode(Decimal.self, forKey: .netValue)
        )
    }
}

public enum ConcentrationExposureError: Error, Equatable, Sendable {
    case invalidValue
}

public struct ConcentrationExposure: Codable, Equatable, Hashable, Sendable {
    public let id: UUID
    public let value: Money

    public init(id: UUID, value: Money) throws {
        guard value.amount >= .zero else {
            throw ConcentrationExposureError.invalidValue
        }
        self.id = id
        self.value = value
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case value
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            id: container.decode(UUID.self, forKey: .id),
            value: container.decode(Money.self, forKey: .value)
        )
    }
}

public enum RiskObservationWindowError: Error, Equatable, Sendable {
    case invalidStart
    case invalidEnd
    case invalidInterval
}

public struct RiskObservationWindow: Codable, Equatable, Hashable, Sendable {
    public let start: Date
    public let end: Date

    public init(start: Date, end: Date) throws {
        guard BusinessDateValidator.isSupportedUTCInstant(start) else {
            throw RiskObservationWindowError.invalidStart
        }
        guard BusinessDateValidator.isSupportedUTCInstant(end) else {
            throw RiskObservationWindowError.invalidEnd
        }
        guard start <= end else {
            throw RiskObservationWindowError.invalidInterval
        }
        self.start = start
        self.end = end
    }

    private enum CodingKeys: String, CodingKey {
        case start
        case end
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            start: container.decode(Date.self, forKey: .start),
            end: container.decode(Date.self, forKey: .end)
        )
    }
}

public enum RiskUnavailableReason: Codable, Equatable, Sendable {
    case emptyInput
    case insufficientSamples(required: Int, actual: Int)
    case duplicateObservationDate(Date)
    case duplicateExposureID(UUID)
    case invalidSequence
    case nonPositiveInitialNetValue
    case currencyMismatch(expected: Currency, actual: Currency)
    case zeroTotalExposure
    case nonFiniteCalculation

    private enum Kind: String, Codable {
        case emptyInput
        case insufficientSamples
        case duplicateObservationDate
        case duplicateExposureID
        case invalidSequence
        case nonPositiveInitialNetValue
        case currencyMismatch
        case zeroTotalExposure
        case nonFiniteCalculation
    }

    private enum CodingKeys: String, CodingKey {
        case kind
        case required
        case actual
        case date
        case exposureID
        case expectedCurrency
        case actualCurrency
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(Kind.self, forKey: .kind) {
        case .emptyInput:
            self = .emptyInput
        case .insufficientSamples:
            let required = try container.decode(Int.self, forKey: .required)
            let actual = try container.decode(Int.self, forKey: .actual)
            guard required > 0, actual >= 0, actual < required else {
                throw DecodingError.dataCorruptedError(
                    forKey: .actual,
                    in: container,
                    debugDescription: "An insufficient-sample reason must contain valid counts."
                )
            }
            self = .insufficientSamples(required: required, actual: actual)
        case .duplicateObservationDate:
            let date = try container.decode(Date.self, forKey: .date)
            guard BusinessDateValidator.isSupportedUTCInstant(date) else {
                throw DecodingError.dataCorruptedError(
                    forKey: .date,
                    in: container,
                    debugDescription: "A duplicate observation date must be supported."
                )
            }
            self = .duplicateObservationDate(date)
        case .duplicateExposureID:
            self = .duplicateExposureID(
                try container.decode(UUID.self, forKey: .exposureID)
            )
        case .invalidSequence:
            self = .invalidSequence
        case .nonPositiveInitialNetValue:
            self = .nonPositiveInitialNetValue
        case .currencyMismatch:
            let expected = try container.decode(Currency.self, forKey: .expectedCurrency)
            let actual = try container.decode(Currency.self, forKey: .actualCurrency)
            guard expected != actual else {
                throw DecodingError.dataCorruptedError(
                    forKey: .actualCurrency,
                    in: container,
                    debugDescription: "A currency mismatch must contain distinct currencies."
                )
            }
            self = .currencyMismatch(expected: expected, actual: actual)
        case .zeroTotalExposure:
            self = .zeroTotalExposure
        case .nonFiniteCalculation:
            self = .nonFiniteCalculation
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .emptyInput:
            try container.encode(Kind.emptyInput, forKey: .kind)
        case let .insufficientSamples(required, actual):
            guard required > 0, actual >= 0, actual < required else {
                throw EncodingError.invalidValue(
                    self,
                    EncodingError.Context(
                        codingPath: encoder.codingPath,
                        debugDescription: "An insufficient-sample reason must contain valid counts."
                    )
                )
            }
            try container.encode(Kind.insufficientSamples, forKey: .kind)
            try container.encode(required, forKey: .required)
            try container.encode(actual, forKey: .actual)
        case let .duplicateObservationDate(date):
            guard BusinessDateValidator.isSupportedUTCInstant(date) else {
                throw EncodingError.invalidValue(
                    date,
                    EncodingError.Context(
                        codingPath: encoder.codingPath,
                        debugDescription: "A duplicate observation date must be supported."
                    )
                )
            }
            try container.encode(Kind.duplicateObservationDate, forKey: .kind)
            try container.encode(date, forKey: .date)
        case let .duplicateExposureID(id):
            try container.encode(Kind.duplicateExposureID, forKey: .kind)
            try container.encode(id, forKey: .exposureID)
        case .invalidSequence:
            try container.encode(Kind.invalidSequence, forKey: .kind)
        case .nonPositiveInitialNetValue:
            try container.encode(Kind.nonPositiveInitialNetValue, forKey: .kind)
        case let .currencyMismatch(expected, actual):
            guard expected != actual else {
                throw EncodingError.invalidValue(
                    self,
                    EncodingError.Context(
                        codingPath: encoder.codingPath,
                        debugDescription: "A currency mismatch must contain distinct currencies."
                    )
                )
            }
            try container.encode(Kind.currencyMismatch, forKey: .kind)
            try container.encode(expected, forKey: .expectedCurrency)
            try container.encode(actual, forKey: .actualCurrency)
        case .zeroTotalExposure:
            try container.encode(Kind.zeroTotalExposure, forKey: .kind)
        case .nonFiniteCalculation:
            try container.encode(Kind.nonFiniteCalculation, forKey: .kind)
        }
    }
}

public enum RiskValue: Codable, Equatable, Sendable {
    case available(Decimal)
    case unavailable(reason: RiskUnavailableReason)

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
            guard !value.isNaN, value >= .zero else {
                throw DecodingError.dataCorruptedError(
                    forKey: .value,
                    in: container,
                    debugDescription: "An available risk value must be finite and nonnegative."
                )
            }
            self = .available(value)
        case .unavailable:
            self = .unavailable(
                reason: try container.decode(RiskUnavailableReason.self, forKey: .reason)
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case let .available(value):
            guard !value.isNaN, value >= .zero else {
                throw EncodingError.invalidValue(
                    value,
                    EncodingError.Context(
                        codingPath: encoder.codingPath,
                        debugDescription: "An available risk value must be finite and nonnegative."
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

public enum DrawdownRecoveryStatus: Codable, Equatable, Sendable {
    case notApplicable
    case recovered(on: Date)
    case unrecovered(asOf: Date)

    private enum Kind: String, Codable {
        case notApplicable
        case recovered
        case unrecovered
    }

    private enum CodingKeys: String, CodingKey {
        case kind
        case date
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(Kind.self, forKey: .kind) {
        case .notApplicable:
            self = .notApplicable
        case .recovered:
            self = .recovered(on: try Self.decodeDate(from: container))
        case .unrecovered:
            self = .unrecovered(asOf: try Self.decodeDate(from: container))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .notApplicable:
            try container.encode(Kind.notApplicable, forKey: .kind)
        case let .recovered(date):
            try Self.encodeDate(date, kind: .recovered, to: &container, encoder: encoder)
        case let .unrecovered(date):
            try Self.encodeDate(date, kind: .unrecovered, to: &container, encoder: encoder)
        }
    }

    private static func decodeDate(
        from container: KeyedDecodingContainer<CodingKeys>
    ) throws -> Date {
        let date = try container.decode(Date.self, forKey: .date)
        guard BusinessDateValidator.isSupportedUTCInstant(date) else {
            throw DecodingError.dataCorruptedError(
                forKey: .date,
                in: container,
                debugDescription: "A recovery date must be supported."
            )
        }
        return date
    }

    private static func encodeDate(
        _ date: Date,
        kind: Kind,
        to container: inout KeyedEncodingContainer<CodingKeys>,
        encoder: Encoder
    ) throws {
        guard BusinessDateValidator.isSupportedUTCInstant(date) else {
            throw EncodingError.invalidValue(
                date,
                EncodingError.Context(
                    codingPath: encoder.codingPath,
                    debugDescription: "A recovery date must be supported."
                )
            )
        }
        try container.encode(kind, forKey: .kind)
        try container.encode(date, forKey: .date)
    }
}

public enum ConcentrationWeightError: Error, Equatable, Sendable {
    case invalidShare
}

public struct ConcentrationWeight: Codable, Equatable, Sendable {
    public let exposureID: UUID
    public let share: Decimal

    public init(exposureID: UUID, share: Decimal) throws {
        guard !share.isNaN, share >= .zero, share <= Decimal(1) else {
            throw ConcentrationWeightError.invalidShare
        }
        self.exposureID = exposureID
        self.share = share
    }

    private enum CodingKeys: String, CodingKey {
        case exposureID
        case share
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            exposureID: container.decode(UUID.self, forKey: .exposureID),
            share: container.decode(Decimal.self, forKey: .share)
        )
    }
}

public struct AnnualizedVolatilityResult: Codable, Equatable, Sendable {
    public let orderedReturns: [PeriodReturnObservation]
    public let frequency: RiskSamplingFrequency
    public let scope: RiskSeriesScope
    public let observationWindow: RiskObservationWindow?
    public let sampleCount: Int
    public let annualizedVolatility: RiskValue
    public let formulaVersion: String

    fileprivate init(
        orderedReturns: [PeriodReturnObservation],
        frequency: RiskSamplingFrequency,
        scope: RiskSeriesScope,
        observationWindow: RiskObservationWindow?,
        sampleCount: Int,
        annualizedVolatility: RiskValue,
        formulaVersion: String
    ) {
        self.orderedReturns = orderedReturns
        self.frequency = frequency
        self.scope = scope
        self.observationWindow = observationWindow
        self.sampleCount = sampleCount
        self.annualizedVolatility = annualizedVolatility
        self.formulaVersion = formulaVersion
    }

    private enum CodingKeys: String, CodingKey {
        case orderedReturns
        case frequency
        case scope
        case observationWindow
        case sampleCount
        case annualizedVolatility
        case formulaVersion
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let encoded = Self(
            orderedReturns: try prismDecodeBoundedArray(
                PeriodReturnObservation.self,
                from: container,
                forKey: .orderedReturns,
                maximumCount: RiskEngine.maximumObservationCount,
                description: "The volatility observation collection exceeds its limit."
            ),
            frequency: try container.decode(RiskSamplingFrequency.self, forKey: .frequency),
            scope: try container.decode(RiskSeriesScope.self, forKey: .scope),
            observationWindow: try container.decodeIfPresent(
                RiskObservationWindow.self,
                forKey: .observationWindow
            ),
            sampleCount: try container.decode(Int.self, forKey: .sampleCount),
            annualizedVolatility: try container.decode(
                RiskValue.self,
                forKey: .annualizedVolatility
            ),
            formulaVersion: try container.decode(String.self, forKey: .formulaVersion)
        )
        let derived = RiskEngine().annualizedVolatility(
            for: encoded.orderedReturns,
            frequency: encoded.frequency,
            scope: encoded.scope
        )
        guard encoded == derived else {
            throw DecodingError.dataCorruptedError(
                forKey: .annualizedVolatility,
                in: container,
                debugDescription: "The encoded volatility result does not match its observations."
            )
        }
        self = derived
    }

    public func encode(to encoder: Encoder) throws {
        let derived = RiskEngine().annualizedVolatility(
            for: orderedReturns,
            frequency: frequency,
            scope: scope
        )
        guard self == derived else {
            throw EncodingError.invalidValue(
                self,
                EncodingError.Context(
                    codingPath: encoder.codingPath,
                    debugDescription: "A volatility result must match its observations."
                )
            )
        }
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(orderedReturns, forKey: .orderedReturns)
        try container.encode(frequency, forKey: .frequency)
        try container.encode(scope, forKey: .scope)
        try container.encodeIfPresent(observationWindow, forKey: .observationWindow)
        try container.encode(sampleCount, forKey: .sampleCount)
        try container.encode(annualizedVolatility, forKey: .annualizedVolatility)
        try container.encode(formulaVersion, forKey: .formulaVersion)
    }
}

public struct MaximumDrawdownResult: Codable, Equatable, Sendable {
    public let orderedObservations: [PortfolioNetValueObservation]
    public let scope: RiskSeriesScope
    public let observationWindow: RiskObservationWindow?
    public let observationCount: Int
    public let maximumDrawdown: RiskValue
    public let peak: PortfolioNetValueObservation?
    public let trough: PortfolioNetValueObservation?
    public let recoveryStatus: DrawdownRecoveryStatus?
    public let formulaVersion: String

    fileprivate init(
        orderedObservations: [PortfolioNetValueObservation],
        scope: RiskSeriesScope,
        observationWindow: RiskObservationWindow?,
        observationCount: Int,
        maximumDrawdown: RiskValue,
        peak: PortfolioNetValueObservation?,
        trough: PortfolioNetValueObservation?,
        recoveryStatus: DrawdownRecoveryStatus?,
        formulaVersion: String
    ) {
        self.orderedObservations = orderedObservations
        self.scope = scope
        self.observationWindow = observationWindow
        self.observationCount = observationCount
        self.maximumDrawdown = maximumDrawdown
        self.peak = peak
        self.trough = trough
        self.recoveryStatus = recoveryStatus
        self.formulaVersion = formulaVersion
    }

    private enum CodingKeys: String, CodingKey {
        case orderedObservations
        case scope
        case observationWindow
        case observationCount
        case maximumDrawdown
        case peak
        case trough
        case recoveryStatus
        case formulaVersion
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let encoded = Self(
            orderedObservations: try prismDecodeBoundedArray(
                PortfolioNetValueObservation.self,
                from: container,
                forKey: .orderedObservations,
                maximumCount: RiskEngine.maximumObservationCount,
                description: "The drawdown observation collection exceeds its limit."
            ),
            scope: try container.decode(RiskSeriesScope.self, forKey: .scope),
            observationWindow: try container.decodeIfPresent(
                RiskObservationWindow.self,
                forKey: .observationWindow
            ),
            observationCount: try container.decode(Int.self, forKey: .observationCount),
            maximumDrawdown: try container.decode(RiskValue.self, forKey: .maximumDrawdown),
            peak: try container.decodeIfPresent(
                PortfolioNetValueObservation.self,
                forKey: .peak
            ),
            trough: try container.decodeIfPresent(
                PortfolioNetValueObservation.self,
                forKey: .trough
            ),
            recoveryStatus: try container.decodeIfPresent(
                DrawdownRecoveryStatus.self,
                forKey: .recoveryStatus
            ),
            formulaVersion: try container.decode(String.self, forKey: .formulaVersion)
        )
        let derived = RiskEngine().maximumDrawdown(
            for: encoded.orderedObservations,
            scope: encoded.scope
        )
        guard encoded == derived else {
            throw DecodingError.dataCorruptedError(
                forKey: .maximumDrawdown,
                in: container,
                debugDescription: "The encoded drawdown result does not match its observations."
            )
        }
        self = derived
    }

    public func encode(to encoder: Encoder) throws {
        let derived = RiskEngine().maximumDrawdown(
            for: orderedObservations,
            scope: scope
        )
        guard self == derived else {
            throw EncodingError.invalidValue(
                self,
                EncodingError.Context(
                    codingPath: encoder.codingPath,
                    debugDescription: "A drawdown result must match its observations."
                )
            )
        }
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(orderedObservations, forKey: .orderedObservations)
        try container.encode(scope, forKey: .scope)
        try container.encodeIfPresent(observationWindow, forKey: .observationWindow)
        try container.encode(observationCount, forKey: .observationCount)
        try container.encode(maximumDrawdown, forKey: .maximumDrawdown)
        try container.encodeIfPresent(peak, forKey: .peak)
        try container.encodeIfPresent(trough, forKey: .trough)
        try container.encodeIfPresent(recoveryStatus, forKey: .recoveryStatus)
        try container.encode(formulaVersion, forKey: .formulaVersion)
    }
}

public struct ConcentrationResult: Codable, Equatable, Sendable {
    public let orderedExposures: [ConcentrationExposure]
    public let weights: [ConcentrationWeight]
    public let totalExposure: Money?
    public let positiveExposureCount: Int
    public let largestExposureID: UUID?
    public let largestItemShare: RiskValue
    public let hhi: RiskValue
    public let formulaVersion: String

    fileprivate init(
        orderedExposures: [ConcentrationExposure],
        weights: [ConcentrationWeight],
        totalExposure: Money?,
        positiveExposureCount: Int,
        largestExposureID: UUID?,
        largestItemShare: RiskValue,
        hhi: RiskValue,
        formulaVersion: String
    ) {
        self.orderedExposures = orderedExposures
        self.weights = weights
        self.totalExposure = totalExposure
        self.positiveExposureCount = positiveExposureCount
        self.largestExposureID = largestExposureID
        self.largestItemShare = largestItemShare
        self.hhi = hhi
        self.formulaVersion = formulaVersion
    }

    private enum CodingKeys: String, CodingKey {
        case orderedExposures
        case weights
        case totalExposure
        case positiveExposureCount
        case largestExposureID
        case largestItemShare
        case hhi
        case formulaVersion
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let orderedExposures = try prismDecodeBoundedArray(
            ConcentrationExposure.self,
            from: container,
            forKey: .orderedExposures,
            maximumCount: RiskEngine.maximumConcentrationExposureCount,
            description: "The concentration exposure collection exceeds its limit."
        )
        let encoded = Self(
            orderedExposures: orderedExposures,
            weights: try prismDecodeBoundedArray(
                ConcentrationWeight.self,
                from: container,
                forKey: .weights,
                maximumCount: orderedExposures.count,
                description: "The concentration weight collection exceeds its input limit."
            ),
            totalExposure: try container.decodeIfPresent(Money.self, forKey: .totalExposure),
            positiveExposureCount: try container.decode(
                Int.self,
                forKey: .positiveExposureCount
            ),
            largestExposureID: try container.decodeIfPresent(
                UUID.self,
                forKey: .largestExposureID
            ),
            largestItemShare: try container.decode(RiskValue.self, forKey: .largestItemShare),
            hhi: try container.decode(RiskValue.self, forKey: .hhi),
            formulaVersion: try container.decode(String.self, forKey: .formulaVersion)
        )
        let derived = RiskEngine().concentration(for: encoded.orderedExposures)
        guard encoded == derived else {
            throw DecodingError.dataCorruptedError(
                forKey: .hhi,
                in: container,
                debugDescription: "The encoded concentration result does not match its exposures."
            )
        }
        self = derived
    }

    public func encode(to encoder: Encoder) throws {
        let derived = RiskEngine().concentration(for: orderedExposures)
        guard self == derived else {
            throw EncodingError.invalidValue(
                self,
                EncodingError.Context(
                    codingPath: encoder.codingPath,
                    debugDescription: "A concentration result must match its exposures."
                )
            )
        }
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(orderedExposures, forKey: .orderedExposures)
        try container.encode(weights, forKey: .weights)
        try container.encodeIfPresent(totalExposure, forKey: .totalExposure)
        try container.encode(positiveExposureCount, forKey: .positiveExposureCount)
        try container.encodeIfPresent(largestExposureID, forKey: .largestExposureID)
        try container.encode(largestItemShare, forKey: .largestItemShare)
        try container.encode(hhi, forKey: .hhi)
        try container.encode(formulaVersion, forKey: .formulaVersion)
    }
}

public struct RiskEngine: Sendable {
    public static let maximumObservationCount = 10_000
    public static let maximumConcentrationExposureCount = 10_000
    public static let volatilityFormulaVersion = "annualized-volatility-v1"
    public static let drawdownFormulaVersion = "maximum-drawdown-v1"
    public static let concentrationFormulaVersion = "concentration-v1"

    public init() {}

    public func annualizedVolatility<S: Sequence>(
        for returns: S,
        frequency: RiskSamplingFrequency,
        scope: RiskSeriesScope
    ) -> AnnualizedVolatilityResult where S.Element == PeriodReturnObservation {
        let ordered = Self.canonicalReturns(Array(returns))
        let window = Self.returnWindow(ordered)

        guard !ordered.isEmpty else {
            return Self.volatilityResult(
                ordered: ordered,
                frequency: frequency,
                scope: scope,
                window: nil,
                value: .unavailable(reason: .emptyInput)
            )
        }

        var sampledEndDays = Set<Date>()
        for observation in ordered {
            guard Self.isCompatible(observation, with: frequency),
                  let endDay = Self.utcStartOfDay(observation.end),
                  sampledEndDays.insert(endDay).inserted else {
                return Self.volatilityResult(
                    ordered: ordered,
                    frequency: frequency,
                    scope: scope,
                    window: window,
                    value: .unavailable(reason: .invalidSequence)
                )
            }
        }

        for (previous, current) in zip(ordered, ordered.dropFirst())
        where previous.end > current.start {
            return Self.volatilityResult(
                ordered: ordered,
                frequency: frequency,
                scope: scope,
                window: window,
                value: .unavailable(reason: .invalidSequence)
            )
        }

        guard ordered.count >= 2 else {
            return Self.volatilityResult(
                ordered: ordered,
                frequency: frequency,
                scope: scope,
                window: window,
                value: .unavailable(
                    reason: .insufficientSamples(required: 2, actual: ordered.count)
                )
            )
        }

        guard let reference = ordered.first?.returnRate else {
            return Self.volatilityResult(
                ordered: ordered,
                frequency: frequency,
                scope: scope,
                window: window,
                value: .unavailable(reason: .nonFiniteCalculation)
            )
        }

        var shiftedReturns: [Decimal] = []
        shiftedReturns.reserveCapacity(ordered.count)
        for observation in ordered {
            guard let shifted = Self.subtract(observation.returnRate, reference) else {
                return Self.volatilityResult(
                    ordered: ordered,
                    frequency: frequency,
                    scope: scope,
                    window: window,
                    value: .unavailable(reason: .nonFiniteCalculation)
                )
            }
            shiftedReturns.append(shifted)
        }
        guard let shiftedSum = Self.sum(shiftedReturns),
              let shiftedMean = Self.divide(shiftedSum, Decimal(ordered.count)) else {
            return Self.volatilityResult(
                ordered: ordered,
                frequency: frequency,
                scope: scope,
                window: window,
                value: .unavailable(reason: .nonFiniteCalculation)
            )
        }

        var squaredDeviations: [Decimal] = []
        squaredDeviations.reserveCapacity(ordered.count)
        for shiftedReturn in shiftedReturns {
            guard let deviation = Self.subtract(shiftedReturn, shiftedMean),
                  let squared = Self.multiply(deviation, deviation) else {
                return Self.volatilityResult(
                    ordered: ordered,
                    frequency: frequency,
                    scope: scope,
                    window: window,
                    value: .unavailable(reason: .nonFiniteCalculation)
                )
            }
            squaredDeviations.append(squared)
        }

        guard let squaredSum = Self.sum(squaredDeviations),
              let sampleVariance = Self.divide(squaredSum, Decimal(ordered.count - 1)),
              sampleVariance >= .zero,
              let annualizedVariance = Self.multiply(
                sampleVariance,
                Decimal(frequency.periodsPerYear)
              ),
              annualizedVariance >= .zero,
              let volatility = Self.squareRoot(annualizedVariance) else {
            return Self.volatilityResult(
                ordered: ordered,
                frequency: frequency,
                scope: scope,
                window: window,
                value: .unavailable(reason: .nonFiniteCalculation)
            )
        }

        return Self.volatilityResult(
            ordered: ordered,
            frequency: frequency,
            scope: scope,
            window: window,
            value: .available(volatility)
        )
    }

    public func maximumDrawdown<S: Sequence>(
        for observations: S,
        scope: RiskSeriesScope
    ) -> MaximumDrawdownResult where S.Element == PortfolioNetValueObservation {
        let ordered = Self.canonicalNetValues(Array(observations))
        let window = Self.netValueWindow(ordered)

        guard !ordered.isEmpty else {
            return Self.drawdownUnavailable(
                ordered: ordered,
                scope: scope,
                window: nil,
                reason: .emptyInput
            )
        }

        var previousDay: Date?
        for observation in ordered {
            guard let day = Self.utcStartOfDay(observation.date) else {
                return Self.drawdownUnavailable(
                    ordered: ordered,
                    scope: scope,
                    window: window,
                    reason: .nonFiniteCalculation
                )
            }
            if day == previousDay {
                return Self.drawdownUnavailable(
                    ordered: ordered,
                    scope: scope,
                    window: window,
                    reason: .duplicateObservationDate(day)
                )
            }
            previousDay = day
        }

        guard ordered.count >= 2 else {
            return Self.drawdownUnavailable(
                ordered: ordered,
                scope: scope,
                window: window,
                reason: .insufficientSamples(required: 2, actual: ordered.count)
            )
        }
        guard let first = ordered.first, first.netValue > .zero else {
            return Self.drawdownUnavailable(
                ordered: ordered,
                scope: scope,
                window: window,
                reason: .nonPositiveInitialNetValue
            )
        }

        var currentPeak = first
        var selectedPeak = first
        var selectedTrough = first
        var selectedTroughIndex = 0
        var maximum = Decimal.zero

        for (index, observation) in ordered.enumerated().dropFirst() {
            if observation.netValue >= currentPeak.netValue {
                currentPeak = observation
                continue
            }
            guard let decline = Self.subtract(currentPeak.netValue, observation.netValue),
                  let drawdown = Self.divide(decline, currentPeak.netValue) else {
                return Self.drawdownUnavailable(
                    ordered: ordered,
                    scope: scope,
                    window: window,
                    reason: .nonFiniteCalculation
                )
            }
            if drawdown > maximum || (drawdown == maximum && drawdown > .zero) {
                maximum = drawdown
                selectedPeak = currentPeak
                selectedTrough = observation
                selectedTroughIndex = index
            }
        }

        let recoveryStatus: DrawdownRecoveryStatus
        if maximum == .zero {
            recoveryStatus = .notApplicable
        } else if let recovery = ordered.dropFirst(selectedTroughIndex + 1).first(where: {
            $0.netValue >= selectedPeak.netValue
        }) {
            recoveryStatus = .recovered(on: recovery.date)
        } else if let last = ordered.last {
            recoveryStatus = .unrecovered(asOf: last.date)
        } else {
            return Self.drawdownUnavailable(
                ordered: ordered,
                scope: scope,
                window: window,
                reason: .nonFiniteCalculation
            )
        }

        return MaximumDrawdownResult(
            orderedObservations: ordered,
            scope: scope,
            observationWindow: window,
            observationCount: ordered.count,
            maximumDrawdown: .available(maximum),
            peak: selectedPeak,
            trough: selectedTrough,
            recoveryStatus: recoveryStatus,
            formulaVersion: Self.drawdownFormulaVersion
        )
    }

    public func concentration<S: Sequence>(
        for exposures: S
    ) -> ConcentrationResult where S.Element == ConcentrationExposure {
        let ordered = Self.canonicalExposures(Array(exposures))
        let positiveCount = ordered.count(where: { $0.value.amount > .zero })

        guard let first = ordered.first else {
            return Self.concentrationUnavailable(
                ordered: ordered,
                positiveCount: 0,
                total: nil,
                reason: .emptyInput
            )
        }

        for (previous, current) in zip(ordered, ordered.dropFirst())
        where previous.id == current.id {
            return Self.concentrationUnavailable(
                ordered: ordered,
                positiveCount: positiveCount,
                total: nil,
                reason: .duplicateExposureID(current.id)
            )
        }

        let currency = first.value.currency
        for exposure in ordered where exposure.value.currency != currency {
            return Self.concentrationUnavailable(
                ordered: ordered,
                positiveCount: positiveCount,
                total: nil,
                reason: .currencyMismatch(
                    expected: currency,
                    actual: exposure.value.currency
                )
            )
        }

        guard let totalAmount = Self.sum(
            ordered.map { $0.value.amount },
            acceptsLossOfPrecision: false
        ),
        let total = try? Money(totalAmount, currency: currency) else {
            return Self.concentrationUnavailable(
                ordered: ordered,
                positiveCount: positiveCount,
                total: nil,
                reason: .nonFiniteCalculation
            )
        }

        guard totalAmount > .zero else {
            return Self.concentrationUnavailable(
                ordered: ordered,
                positiveCount: positiveCount,
                total: total,
                reason: .zeroTotalExposure
            )
        }

        var weights: [ConcentrationWeight] = []
        weights.reserveCapacity(ordered.count)
        var hhi = Decimal.zero
        var largestShare: Decimal?
        var largestID: UUID?

        for exposure in ordered {
            guard let share = Self.divide(exposure.value.amount, totalAmount),
                  let weight = try? ConcentrationWeight(
                    exposureID: exposure.id,
                    share: share
                  ),
                  let square = Self.multiply(share, share),
                  let nextHHI = Self.add(hhi, square) else {
                return Self.concentrationUnavailable(
                    ordered: ordered,
                    positiveCount: positiveCount,
                    total: total,
                    reason: .nonFiniteCalculation
                )
            }
            weights.append(weight)
            hhi = nextHHI
            if largestShare == nil || share > largestShare ?? .zero {
                largestShare = share
                largestID = exposure.id
            }
        }

        guard let largestShare, let largestID, !hhi.isNaN else {
            return Self.concentrationUnavailable(
                ordered: ordered,
                positiveCount: positiveCount,
                total: total,
                reason: .nonFiniteCalculation
            )
        }

        return ConcentrationResult(
            orderedExposures: ordered,
            weights: weights,
            totalExposure: total,
            positiveExposureCount: positiveCount,
            largestExposureID: largestID,
            largestItemShare: .available(largestShare),
            hhi: .available(hhi),
            formulaVersion: Self.concentrationFormulaVersion
        )
    }

    private static func canonicalReturns(
        _ observations: [PeriodReturnObservation]
    ) -> [PeriodReturnObservation] {
        observations.sorted { lhs, rhs in
            if lhs.start != rhs.start {
                return lhs.start < rhs.start
            }
            if lhs.end != rhs.end {
                return lhs.end < rhs.end
            }
            return lhs.returnRate < rhs.returnRate
        }
    }

    private static func canonicalNetValues(
        _ observations: [PortfolioNetValueObservation]
    ) -> [PortfolioNetValueObservation] {
        observations.sorted { lhs, rhs in
            if lhs.date != rhs.date {
                return lhs.date < rhs.date
            }
            return lhs.netValue < rhs.netValue
        }
    }

    private static func canonicalExposures(
        _ exposures: [ConcentrationExposure]
    ) -> [ConcentrationExposure] {
        exposures.sorted { lhs, rhs in
            let lhsID = lhs.id.uuidString
            let rhsID = rhs.id.uuidString
            if lhsID != rhsID {
                return lhsID < rhsID
            }
            if lhs.value.currency != rhs.value.currency {
                return lhs.value.currency.rawValue < rhs.value.currency.rawValue
            }
            return lhs.value.amount < rhs.value.amount
        }
    }

    private static func returnWindow(
        _ observations: [PeriodReturnObservation]
    ) -> RiskObservationWindow? {
        guard let first = observations.first, let last = observations.last else {
            return nil
        }
        return try? RiskObservationWindow(start: first.start, end: last.end)
    }

    private static func netValueWindow(
        _ observations: [PortfolioNetValueObservation]
    ) -> RiskObservationWindow? {
        guard let first = observations.first, let last = observations.last else {
            return nil
        }
        return try? RiskObservationWindow(start: first.date, end: last.date)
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

    private static func isCompatible(
        _ observation: PeriodReturnObservation,
        with frequency: RiskSamplingFrequency
    ) -> Bool {
        guard let startDay = utcStartOfDay(observation.start),
              let endDay = utcStartOfDay(observation.end),
              let days = BusinessDateValidator.utcGregorianCalendar().dateComponents(
                [.day],
                from: startDay,
                to: endDay
              ).day else {
            return false
        }

        switch frequency {
        case .tradingDaily:
            return (1...7).contains(days)
        case .weekly:
            return (4...10).contains(days)
        case .monthly:
            return (20...35).contains(days)
        }
    }

    private static func volatilityResult(
        ordered: [PeriodReturnObservation],
        frequency: RiskSamplingFrequency,
        scope: RiskSeriesScope,
        window: RiskObservationWindow?,
        value: RiskValue
    ) -> AnnualizedVolatilityResult {
        AnnualizedVolatilityResult(
            orderedReturns: ordered,
            frequency: frequency,
            scope: scope,
            observationWindow: window,
            sampleCount: ordered.count,
            annualizedVolatility: value,
            formulaVersion: volatilityFormulaVersion
        )
    }

    private static func drawdownUnavailable(
        ordered: [PortfolioNetValueObservation],
        scope: RiskSeriesScope,
        window: RiskObservationWindow?,
        reason: RiskUnavailableReason
    ) -> MaximumDrawdownResult {
        MaximumDrawdownResult(
            orderedObservations: ordered,
            scope: scope,
            observationWindow: window,
            observationCount: ordered.count,
            maximumDrawdown: .unavailable(reason: reason),
            peak: nil,
            trough: nil,
            recoveryStatus: nil,
            formulaVersion: drawdownFormulaVersion
        )
    }

    private static func concentrationUnavailable(
        ordered: [ConcentrationExposure],
        positiveCount: Int,
        total: Money?,
        reason: RiskUnavailableReason
    ) -> ConcentrationResult {
        ConcentrationResult(
            orderedExposures: ordered,
            weights: [],
            totalExposure: total,
            positiveExposureCount: positiveCount,
            largestExposureID: nil,
            largestItemShare: .unavailable(reason: reason),
            hhi: .unavailable(reason: reason),
            formulaVersion: concentrationFormulaVersion
        )
    }

    private static func squareRoot(_ value: Decimal) -> Decimal? {
        let doubleValue = NSDecimalNumber(decimal: value).doubleValue
        guard doubleValue.isFinite, doubleValue >= 0 else {
            return nil
        }
        let result = Foundation.sqrt(doubleValue)
        guard result.isFinite else {
            return nil
        }
        return Decimal(
            string: String(result),
            locale: Locale(identifier: "en_US_POSIX")
        )
    }

    private static func sum(
        _ values: [Decimal],
        acceptsLossOfPrecision: Bool = true
    ) -> Decimal? {
        var result = Decimal.zero
        for value in values {
            guard let next = calculate(
                result,
                value,
                using: NSDecimalAdd,
                acceptsLossOfPrecision: acceptsLossOfPrecision
            ) else {
                return nil
            }
            result = next
        }
        return result
    }

    private static func add(_ lhs: Decimal, _ rhs: Decimal) -> Decimal? {
        calculate(lhs, rhs, using: NSDecimalAdd, acceptsLossOfPrecision: true)
    }

    private static func subtract(_ lhs: Decimal, _ rhs: Decimal) -> Decimal? {
        calculate(lhs, rhs, using: NSDecimalSubtract, acceptsLossOfPrecision: true)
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
