import Foundation

public enum RiskReturnSeriesBasis: String, CaseIterable, Codable, Hashable, Sendable {
    case marketPrice
    case synchronizedPortfolioValuation
}

public enum RiskContributionValidationError: Error, Equatable, Sendable {
    case invalidWeight
    case invalidAsOf
    case tooManyAssets(maximum: Int, actual: Int)
    case tooManyWeights(maximum: Int, actual: Int)
    case tooManySamples(assetID: UUID, maximum: Int, actual: Int)
    case workLimitExceeded(maximum: Int, actual: Int)
    case invalidCovarianceMatrix
    case invalidCovarianceCondition
    case invalidContribution
    case invalidMetrics
}

public struct RiskAssetReturnSeries: Codable, Equatable, Sendable {
    public let assetID: UUID
    public let basis: RiskReturnSeriesBasis
    public let observations: [PeriodReturnObservation]

    public init(
        assetID: UUID,
        basis: RiskReturnSeriesBasis,
        observations: [PeriodReturnObservation]
    ) throws {
        guard observations.count <= RiskContributionEngine.maximumSamplesPerSeries else {
            throw RiskContributionValidationError.tooManySamples(
                assetID: assetID,
                maximum: RiskContributionEngine.maximumSamplesPerSeries,
                actual: observations.count
            )
        }
        self.assetID = assetID
        self.basis = basis
        self.observations = observations
    }

    fileprivate init(
        canonicalAssetID assetID: UUID,
        basis: RiskReturnSeriesBasis,
        observations: [PeriodReturnObservation]
    ) {
        self.assetID = assetID
        self.basis = basis
        self.observations = observations
    }

    private enum CodingKeys: String, CodingKey {
        case assetID
        case basis
        case observations
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let assetID = try container.decode(UUID.self, forKey: .assetID)
        try self.init(
            assetID: assetID,
            basis: container.decode(RiskReturnSeriesBasis.self, forKey: .basis),
            observations: riskContributionDecodeBoundedArray(
                PeriodReturnObservation.self,
                from: container,
                forKey: .observations,
                maximumCount: RiskContributionEngine.maximumSamplesPerSeries
            )
        )
    }
}

public struct RiskAssetWeight: Codable, Equatable, Sendable {
    public let assetID: UUID
    public let weight: Decimal

    public init(assetID: UUID, weight: Decimal) throws {
        guard !weight.isNaN, weight > .zero, weight <= Decimal(1) else {
            throw RiskContributionValidationError.invalidWeight
        }
        self.assetID = assetID
        self.weight = weight
    }

    private enum CodingKeys: String, CodingKey {
        case assetID
        case weight
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            assetID: container.decode(UUID.self, forKey: .assetID),
            weight: container.decode(Decimal.self, forKey: .weight)
        )
    }
}

public struct RiskContributionInput: Codable, Equatable, Sendable {
    public let series: [RiskAssetReturnSeries]
    public let weights: [RiskAssetWeight]
    public let frequency: RiskSamplingFrequency
    public let scope: RiskSeriesScope
    public let asOf: Date

    public init(
        series: [RiskAssetReturnSeries],
        weights: [RiskAssetWeight],
        frequency: RiskSamplingFrequency,
        scope: RiskSeriesScope,
        asOf: Date
    ) throws {
        guard BusinessDateValidator.isSupportedUTCInstant(asOf) else {
            throw RiskContributionValidationError.invalidAsOf
        }
        guard series.count <= RiskContributionEngine.maximumAssetCount else {
            throw RiskContributionValidationError.tooManyAssets(
                maximum: RiskContributionEngine.maximumAssetCount,
                actual: series.count
            )
        }
        guard weights.count <= RiskContributionEngine.maximumWeightCount else {
            throw RiskContributionValidationError.tooManyWeights(
                maximum: RiskContributionEngine.maximumWeightCount,
                actual: weights.count
            )
        }
        for item in series
        where item.observations.count > RiskContributionEngine.maximumSamplesPerSeries {
            throw RiskContributionValidationError.tooManySamples(
                assetID: item.assetID,
                maximum: RiskContributionEngine.maximumSamplesPerSeries,
                actual: item.observations.count
            )
        }
        let maximumSampleCount = series.map { $0.observations.count }.max() ?? 0
        let workUnits = series.count * series.count * maximumSampleCount
        guard workUnits <= RiskContributionEngine.maximumCovarianceWorkUnits else {
            throw RiskContributionValidationError.workLimitExceeded(
                maximum: RiskContributionEngine.maximumCovarianceWorkUnits,
                actual: workUnits
            )
        }
        self.series = RiskContributionEngine.canonicalSeries(series)
        self.weights = RiskContributionEngine.canonicalWeights(weights)
        self.frequency = frequency
        self.scope = scope
        self.asOf = asOf
    }

    private enum CodingKeys: String, CodingKey {
        case series
        case weights
        case frequency
        case scope
        case asOf
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            series: riskContributionDecodeBoundedArray(
                RiskAssetReturnSeries.self,
                from: container,
                forKey: .series,
                maximumCount: RiskContributionEngine.maximumAssetCount
            ),
            weights: riskContributionDecodeBoundedArray(
                RiskAssetWeight.self,
                from: container,
                forKey: .weights,
                maximumCount: RiskContributionEngine.maximumWeightCount
            ),
            frequency: container.decode(RiskSamplingFrequency.self, forKey: .frequency),
            scope: container.decode(RiskSeriesScope.self, forKey: .scope),
            asOf: container.decode(Date.self, forKey: .asOf)
        )
    }
}

public enum RiskContributionUnavailableReason: Codable, Equatable, Sendable {
    case emptyInput
    case duplicateSeriesID(UUID)
    case duplicateWeightID(UUID)
    case missingWeight(UUID)
    case orphanWeight(UUID)
    case weightSumNotOne(actual: Decimal)
    case insufficientSamples(assetID: UUID, required: Int, actual: Int)
    case incompatibleBasis(
        assetID: UUID,
        expected: RiskReturnSeriesBasis,
        actual: RiskReturnSeriesBasis
    )
    case unsupportedScopeFrequency(
        scope: RiskSeriesScope,
        frequency: RiskSamplingFrequency
    )
    case duplicateObservationInterval(assetID: UUID, start: Date, end: Date)
    case nonContiguousObservations(assetID: UUID, previousEnd: Date, nextStart: Date)
    case incompatibleFrequency(assetID: UUID, observationIndex: Int)
    case unalignedObservation(assetID: UUID, observationIndex: Int)
    case futureObservationEnd(Date)
    case staleObservations(lastEnd: Date, asOf: Date, maximumAgeDays: Int)
    case zeroPortfolioVolatility
    case reconciliationFailed(residual: Decimal, tolerance: Decimal)
    case nonFiniteCalculation

    private enum Kind: String, Codable {
        case emptyInput
        case duplicateSeriesID
        case duplicateWeightID
        case missingWeight
        case orphanWeight
        case weightSumNotOne
        case insufficientSamples
        case incompatibleBasis
        case unsupportedScopeFrequency
        case duplicateObservationInterval
        case nonContiguousObservations
        case incompatibleFrequency
        case unalignedObservation
        case futureObservationEnd
        case staleObservations
        case zeroPortfolioVolatility
        case reconciliationFailed
        case nonFiniteCalculation
    }

    private enum CodingKeys: String, CodingKey {
        case kind
        case assetID
        case actualWeight
        case required
        case actualCount
        case expectedBasis
        case actualBasis
        case scope
        case frequency
        case start
        case end
        case previousEnd
        case nextStart
        case observationIndex
        case date
        case lastEnd
        case asOf
        case maximumAgeDays
        case residual
        case tolerance
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let value: Self
        switch try container.decode(Kind.self, forKey: .kind) {
        case .emptyInput:
            value = .emptyInput
        case .duplicateSeriesID:
            value = .duplicateSeriesID(try container.decode(UUID.self, forKey: .assetID))
        case .duplicateWeightID:
            value = .duplicateWeightID(try container.decode(UUID.self, forKey: .assetID))
        case .missingWeight:
            value = .missingWeight(try container.decode(UUID.self, forKey: .assetID))
        case .orphanWeight:
            value = .orphanWeight(try container.decode(UUID.self, forKey: .assetID))
        case .weightSumNotOne:
            value = .weightSumNotOne(
                actual: try container.decode(Decimal.self, forKey: .actualWeight)
            )
        case .insufficientSamples:
            value = .insufficientSamples(
                assetID: try container.decode(UUID.self, forKey: .assetID),
                required: try container.decode(Int.self, forKey: .required),
                actual: try container.decode(Int.self, forKey: .actualCount)
            )
        case .incompatibleBasis:
            value = .incompatibleBasis(
                assetID: try container.decode(UUID.self, forKey: .assetID),
                expected: try container.decode(
                    RiskReturnSeriesBasis.self,
                    forKey: .expectedBasis
                ),
                actual: try container.decode(
                    RiskReturnSeriesBasis.self,
                    forKey: .actualBasis
                )
            )
        case .unsupportedScopeFrequency:
            value = .unsupportedScopeFrequency(
                scope: try container.decode(RiskSeriesScope.self, forKey: .scope),
                frequency: try container.decode(
                    RiskSamplingFrequency.self,
                    forKey: .frequency
                )
            )
        case .duplicateObservationInterval:
            value = .duplicateObservationInterval(
                assetID: try container.decode(UUID.self, forKey: .assetID),
                start: try container.decode(Date.self, forKey: .start),
                end: try container.decode(Date.self, forKey: .end)
            )
        case .nonContiguousObservations:
            value = .nonContiguousObservations(
                assetID: try container.decode(UUID.self, forKey: .assetID),
                previousEnd: try container.decode(Date.self, forKey: .previousEnd),
                nextStart: try container.decode(Date.self, forKey: .nextStart)
            )
        case .incompatibleFrequency:
            value = .incompatibleFrequency(
                assetID: try container.decode(UUID.self, forKey: .assetID),
                observationIndex: try container.decode(Int.self, forKey: .observationIndex)
            )
        case .unalignedObservation:
            value = .unalignedObservation(
                assetID: try container.decode(UUID.self, forKey: .assetID),
                observationIndex: try container.decode(Int.self, forKey: .observationIndex)
            )
        case .futureObservationEnd:
            value = .futureObservationEnd(try container.decode(Date.self, forKey: .date))
        case .staleObservations:
            value = .staleObservations(
                lastEnd: try container.decode(Date.self, forKey: .lastEnd),
                asOf: try container.decode(Date.self, forKey: .asOf),
                maximumAgeDays: try container.decode(Int.self, forKey: .maximumAgeDays)
            )
        case .zeroPortfolioVolatility:
            value = .zeroPortfolioVolatility
        case .reconciliationFailed:
            value = .reconciliationFailed(
                residual: try container.decode(Decimal.self, forKey: .residual),
                tolerance: try container.decode(Decimal.self, forKey: .tolerance)
            )
        case .nonFiniteCalculation:
            value = .nonFiniteCalculation
        }
        guard value.isCoherent else {
            throw DecodingError.dataCorruptedError(
                forKey: .kind,
                in: container,
                debugDescription: "The risk-contribution reason is internally inconsistent."
            )
        }
        self = value
    }

    public func encode(to encoder: Encoder) throws {
        guard isCoherent else {
            throw EncodingError.invalidValue(
                self,
                EncodingError.Context(
                    codingPath: encoder.codingPath,
                    debugDescription: "The risk-contribution reason is internally inconsistent."
                )
            )
        }
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .emptyInput:
            try container.encode(Kind.emptyInput, forKey: .kind)
        case let .duplicateSeriesID(id):
            try container.encode(Kind.duplicateSeriesID, forKey: .kind)
            try container.encode(id, forKey: .assetID)
        case let .duplicateWeightID(id):
            try container.encode(Kind.duplicateWeightID, forKey: .kind)
            try container.encode(id, forKey: .assetID)
        case let .missingWeight(id):
            try container.encode(Kind.missingWeight, forKey: .kind)
            try container.encode(id, forKey: .assetID)
        case let .orphanWeight(id):
            try container.encode(Kind.orphanWeight, forKey: .kind)
            try container.encode(id, forKey: .assetID)
        case let .weightSumNotOne(actual):
            try container.encode(Kind.weightSumNotOne, forKey: .kind)
            try container.encode(actual, forKey: .actualWeight)
        case let .insufficientSamples(id, required, actual):
            try container.encode(Kind.insufficientSamples, forKey: .kind)
            try container.encode(id, forKey: .assetID)
            try container.encode(required, forKey: .required)
            try container.encode(actual, forKey: .actualCount)
        case let .incompatibleBasis(id, expected, actual):
            try container.encode(Kind.incompatibleBasis, forKey: .kind)
            try container.encode(id, forKey: .assetID)
            try container.encode(expected, forKey: .expectedBasis)
            try container.encode(actual, forKey: .actualBasis)
        case let .unsupportedScopeFrequency(scope, frequency):
            try container.encode(Kind.unsupportedScopeFrequency, forKey: .kind)
            try container.encode(scope, forKey: .scope)
            try container.encode(frequency, forKey: .frequency)
        case let .duplicateObservationInterval(id, start, end):
            try container.encode(Kind.duplicateObservationInterval, forKey: .kind)
            try container.encode(id, forKey: .assetID)
            try container.encode(start, forKey: .start)
            try container.encode(end, forKey: .end)
        case let .nonContiguousObservations(id, previousEnd, nextStart):
            try container.encode(Kind.nonContiguousObservations, forKey: .kind)
            try container.encode(id, forKey: .assetID)
            try container.encode(previousEnd, forKey: .previousEnd)
            try container.encode(nextStart, forKey: .nextStart)
        case let .incompatibleFrequency(id, index):
            try container.encode(Kind.incompatibleFrequency, forKey: .kind)
            try container.encode(id, forKey: .assetID)
            try container.encode(index, forKey: .observationIndex)
        case let .unalignedObservation(id, index):
            try container.encode(Kind.unalignedObservation, forKey: .kind)
            try container.encode(id, forKey: .assetID)
            try container.encode(index, forKey: .observationIndex)
        case let .futureObservationEnd(date):
            try container.encode(Kind.futureObservationEnd, forKey: .kind)
            try container.encode(date, forKey: .date)
        case let .staleObservations(lastEnd, asOf, maximumAgeDays):
            try container.encode(Kind.staleObservations, forKey: .kind)
            try container.encode(lastEnd, forKey: .lastEnd)
            try container.encode(asOf, forKey: .asOf)
            try container.encode(maximumAgeDays, forKey: .maximumAgeDays)
        case .zeroPortfolioVolatility:
            try container.encode(Kind.zeroPortfolioVolatility, forKey: .kind)
        case let .reconciliationFailed(residual, tolerance):
            try container.encode(Kind.reconciliationFailed, forKey: .kind)
            try container.encode(residual, forKey: .residual)
            try container.encode(tolerance, forKey: .tolerance)
        case .nonFiniteCalculation:
            try container.encode(Kind.nonFiniteCalculation, forKey: .kind)
        }
    }

    private var isCoherent: Bool {
        switch self {
        case .emptyInput, .duplicateSeriesID, .duplicateWeightID, .missingWeight,
             .orphanWeight, .zeroPortfolioVolatility,
             .nonFiniteCalculation:
            return true
        case let .weightSumNotOne(actual):
            return !actual.isNaN && actual >= .zero && actual != Decimal(1)
        case let .insufficientSamples(_, required, actual):
            return required > 0 && actual >= 0 && actual < required
        case let .incompatibleBasis(_, expected, actual):
            return expected != actual
        case let .unsupportedScopeFrequency(scope, frequency):
            return scope == .wholePortfolioSynchronizedValuations
                && frequency != .monthly
        case let .duplicateObservationInterval(_, start, end):
            return BusinessDateValidator.isSupportedUTCInstant(start)
                && BusinessDateValidator.isSupportedUTCInstant(end)
                && start < end
        case let .nonContiguousObservations(_, previousEnd, nextStart):
            return BusinessDateValidator.isSupportedUTCInstant(previousEnd)
                && BusinessDateValidator.isSupportedUTCInstant(nextStart)
                && previousEnd != nextStart
        case let .incompatibleFrequency(_, observationIndex),
             let .unalignedObservation(_, observationIndex):
            return observationIndex >= 0
        case let .futureObservationEnd(date):
            return BusinessDateValidator.isSupportedUTCInstant(date)
        case let .staleObservations(lastEnd, asOf, maximumAgeDays):
            guard maximumAgeDays > 0,
                  lastEnd <= asOf,
                  let age = RiskContributionEngine.utcDayDistance(
                    from: lastEnd,
                    to: asOf
                  ) else {
                return false
            }
            return age > maximumAgeDays
        case let .reconciliationFailed(residual, tolerance):
            return !residual.isNaN
                && !tolerance.isNaN
                && tolerance >= .zero
                && residual > tolerance
        }
    }
}

public struct RiskCovarianceMatrix: Codable, Equatable, Sendable {
    public let orderedAssetIDs: [UUID]
    public let periodicValues: [Decimal]
    public let sampleCount: Int

    public init(
        orderedAssetIDs: [UUID],
        periodicValues: [Decimal],
        sampleCount: Int
    ) throws {
        let dimension = orderedAssetIDs.count
        guard dimension > 0,
              dimension <= RiskContributionEngine.maximumAssetCount,
              sampleCount >= 2,
              sampleCount <= RiskContributionEngine.maximumSamplesPerSeries,
              Set(orderedAssetIDs).count == dimension,
              periodicValues.count == dimension * dimension,
              periodicValues.allSatisfy({ !$0.isNaN }) else {
            throw RiskContributionValidationError.invalidCovarianceMatrix
        }
        for row in 0..<dimension {
            let diagonal = periodicValues[row * dimension + row]
            guard diagonal >= .zero else {
                throw RiskContributionValidationError.invalidCovarianceMatrix
            }
            if diagonal == .zero {
                for column in 0..<dimension
                where periodicValues[row * dimension + column] != .zero {
                    throw RiskContributionValidationError.invalidCovarianceMatrix
                }
            }
            for column in (row + 1)..<dimension
            where periodicValues[row * dimension + column]
                != periodicValues[column * dimension + row] {
                throw RiskContributionValidationError.invalidCovarianceMatrix
            }
        }
        self.orderedAssetIDs = orderedAssetIDs
        self.periodicValues = periodicValues
        self.sampleCount = sampleCount
    }

    private enum CodingKeys: String, CodingKey {
        case orderedAssetIDs
        case periodicValues
        case sampleCount
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let orderedAssetIDs = try riskContributionDecodeBoundedArray(
            UUID.self,
            from: container,
            forKey: .orderedAssetIDs,
            maximumCount: RiskContributionEngine.maximumAssetCount
        )
        guard !orderedAssetIDs.isEmpty,
              orderedAssetIDs.count <= RiskContributionEngine.maximumAssetCount else {
            throw DecodingError.dataCorruptedError(
                forKey: .orderedAssetIDs,
                in: container,
                debugDescription: "The covariance dimension exceeds the analysis limit."
            )
        }
        let sampleCount = try container.decode(Int.self, forKey: .sampleCount)
        guard (2...RiskContributionEngine.maximumSamplesPerSeries).contains(sampleCount) else {
            throw DecodingError.dataCorruptedError(
                forKey: .sampleCount,
                in: container,
                debugDescription: "The covariance sample count exceeds the analysis limit."
            )
        }

        let expectedValueCount = orderedAssetIDs.count * orderedAssetIDs.count
        let valuesDecoder = try container.superDecoder(forKey: .periodicValues)
        var valuesContainer = try valuesDecoder.unkeyedContainer()
        if let encodedCount = valuesContainer.count,
           encodedCount != expectedValueCount {
            throw DecodingError.dataCorruptedError(
                forKey: .periodicValues,
                in: container,
                debugDescription: "The covariance matrix has an invalid element count."
            )
        }
        var periodicValues: [Decimal] = []
        periodicValues.reserveCapacity(expectedValueCount)
        while !valuesContainer.isAtEnd, periodicValues.count <= expectedValueCount {
            periodicValues.append(try valuesContainer.decode(Decimal.self))
        }
        guard periodicValues.count == expectedValueCount,
              valuesContainer.isAtEnd else {
            throw DecodingError.dataCorruptedError(
                forKey: .periodicValues,
                in: container,
                debugDescription: "The covariance matrix has an invalid element count."
            )
        }

        do {
            try self.init(
                orderedAssetIDs: orderedAssetIDs,
                periodicValues: periodicValues,
                sampleCount: sampleCount
            )
        } catch let error as DecodingError {
            throw error
        } catch {
            throw DecodingError.dataCorruptedError(
                forKey: .periodicValues,
                in: container,
                debugDescription: "The covariance matrix is internally inconsistent."
            )
        }
    }
}

public enum RiskCovarianceCondition: Codable, Equatable, Sendable {
    case fullRank(dimension: Int)
    case singular(rank: Int, dimension: Int)

    private enum Kind: String, Codable {
        case fullRank
        case singular
    }

    private enum CodingKeys: String, CodingKey {
        case kind
        case rank
        case dimension
    }

    fileprivate var dimension: Int {
        switch self {
        case let .fullRank(dimension), let .singular(_, dimension):
            dimension
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let kind = try container.decode(Kind.self, forKey: .kind)
        let dimension = try container.decode(Int.self, forKey: .dimension)
        switch kind {
        case .fullRank:
            guard dimension > 0 else {
                throw RiskContributionValidationError.invalidCovarianceCondition
            }
            self = .fullRank(dimension: dimension)
        case .singular:
            let rank = try container.decode(Int.self, forKey: .rank)
            guard dimension > 0, rank >= 0, rank < dimension else {
                throw RiskContributionValidationError.invalidCovarianceCondition
            }
            self = .singular(rank: rank, dimension: dimension)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case let .fullRank(dimension):
            guard dimension > 0 else {
                throw RiskContributionValidationError.invalidCovarianceCondition
            }
            try container.encode(Kind.fullRank, forKey: .kind)
            try container.encode(dimension, forKey: .dimension)
        case let .singular(rank, dimension):
            guard dimension > 0, rank >= 0, rank < dimension else {
                throw RiskContributionValidationError.invalidCovarianceCondition
            }
            try container.encode(Kind.singular, forKey: .kind)
            try container.encode(rank, forKey: .rank)
            try container.encode(dimension, forKey: .dimension)
        }
    }
}

public struct AssetRiskContribution: Codable, Equatable, Sendable {
    public let assetID: UUID
    public let weight: Decimal
    public let marginalContributionToAnnualizedVolatility: Decimal
    public let componentContributionToAnnualizedVolatility: Decimal
    public let shareOfPortfolioVolatility: Decimal

    public init(
        assetID: UUID,
        weight: Decimal,
        marginalContributionToAnnualizedVolatility: Decimal,
        componentContributionToAnnualizedVolatility: Decimal,
        shareOfPortfolioVolatility: Decimal
    ) throws {
        guard !weight.isNaN,
              weight > .zero,
              weight <= Decimal(1),
              !marginalContributionToAnnualizedVolatility.isNaN,
              !componentContributionToAnnualizedVolatility.isNaN,
              !shareOfPortfolioVolatility.isNaN,
              let expectedComponent = riskContributionMultiply(
                weight,
                marginalContributionToAnnualizedVolatility
              ),
              expectedComponent == componentContributionToAnnualizedVolatility else {
            throw RiskContributionValidationError.invalidContribution
        }
        self.assetID = assetID
        self.weight = weight
        self.marginalContributionToAnnualizedVolatility =
            marginalContributionToAnnualizedVolatility
        self.componentContributionToAnnualizedVolatility =
            componentContributionToAnnualizedVolatility
        self.shareOfPortfolioVolatility = shareOfPortfolioVolatility
    }

    private enum CodingKeys: String, CodingKey {
        case assetID
        case weight
        case marginalContributionToAnnualizedVolatility
        case componentContributionToAnnualizedVolatility
        case shareOfPortfolioVolatility
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        do {
            try self.init(
                assetID: container.decode(UUID.self, forKey: .assetID),
                weight: container.decode(Decimal.self, forKey: .weight),
                marginalContributionToAnnualizedVolatility: container.decode(
                    Decimal.self,
                    forKey: .marginalContributionToAnnualizedVolatility
                ),
                componentContributionToAnnualizedVolatility: container.decode(
                    Decimal.self,
                    forKey: .componentContributionToAnnualizedVolatility
                ),
                shareOfPortfolioVolatility: container.decode(
                    Decimal.self,
                    forKey: .shareOfPortfolioVolatility
                )
            )
        } catch let error as DecodingError {
            throw error
        } catch {
            throw DecodingError.dataCorruptedError(
                forKey: .componentContributionToAnnualizedVolatility,
                in: container,
                debugDescription: "The encoded asset contribution is inconsistent."
            )
        }
    }
}

public struct RiskContributionMetrics: Codable, Equatable, Sendable {
    public let periodicSampleCovariance: RiskCovarianceMatrix
    public let covarianceCondition: RiskCovarianceCondition
    public let annualizedPortfolioVolatility: Decimal
    public let contributions: [AssetRiskContribution]
    public let componentSum: Decimal
    public let reconciliationResidual: Decimal

    public init(
        periodicSampleCovariance: RiskCovarianceMatrix,
        covarianceCondition: RiskCovarianceCondition,
        annualizedPortfolioVolatility: Decimal,
        contributions: [AssetRiskContribution],
        componentSum: Decimal,
        reconciliationResidual: Decimal
    ) throws {
        let ids = periodicSampleCovariance.orderedAssetIDs
        guard covarianceCondition.dimension == ids.count,
              !annualizedPortfolioVolatility.isNaN,
              annualizedPortfolioVolatility > .zero,
              contributions.map(\.assetID) == ids,
              !componentSum.isNaN,
              !reconciliationResidual.isNaN,
              reconciliationResidual >= .zero,
              let calculatedWeight = riskContributionSum(
                contributions.map(\.weight)
              ),
              calculatedWeight == Decimal(1),
              let calculatedComponentSum = riskContributionSum(
                contributions.map(\.componentContributionToAnnualizedVolatility)
              ),
              calculatedComponentSum == componentSum,
              let signedDifference = riskContributionSubtract(
                componentSum,
                annualizedPortfolioVolatility
              ),
              riskContributionAbsolute(signedDifference) == reconciliationResidual,
              reconciliationResidual <= RiskContributionEngine.reconciliationTolerance(
                for: annualizedPortfolioVolatility
              ),
              covarianceCondition == RiskContributionEngine.covarianceCondition(
                periodicSampleCovariance.periodicValues,
                dimension: ids.count
              ) else {
            throw RiskContributionValidationError.invalidMetrics
        }

        for contribution in contributions {
            guard let calculatedShare = riskContributionDivide(
                contribution.componentContributionToAnnualizedVolatility,
                annualizedPortfolioVolatility
            ),
            calculatedShare == contribution.shareOfPortfolioVolatility else {
                throw RiskContributionValidationError.invalidMetrics
            }
        }

        switch covarianceCondition {
        case let .fullRank(dimension):
            guard dimension == ids.count else {
                throw RiskContributionValidationError.invalidMetrics
            }
        case let .singular(rank, dimension):
            guard dimension == ids.count, rank >= 0, rank < dimension else {
                throw RiskContributionValidationError.invalidMetrics
            }
        }

        self.periodicSampleCovariance = periodicSampleCovariance
        self.covarianceCondition = covarianceCondition
        self.annualizedPortfolioVolatility = annualizedPortfolioVolatility
        self.contributions = contributions
        self.componentSum = componentSum
        self.reconciliationResidual = reconciliationResidual
    }

    private enum CodingKeys: String, CodingKey {
        case periodicSampleCovariance
        case covarianceCondition
        case annualizedPortfolioVolatility
        case contributions
        case componentSum
        case reconciliationResidual
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let periodicSampleCovariance = try container.decode(
            RiskCovarianceMatrix.self,
            forKey: .periodicSampleCovariance
        )
        try self.init(
            periodicSampleCovariance: periodicSampleCovariance,
            covarianceCondition: container.decode(
                RiskCovarianceCondition.self,
                forKey: .covarianceCondition
            ),
            annualizedPortfolioVolatility: container.decode(
                Decimal.self,
                forKey: .annualizedPortfolioVolatility
            ),
            contributions: riskContributionDecodeBoundedArray(
                AssetRiskContribution.self,
                from: container,
                forKey: .contributions,
                maximumCount: periodicSampleCovariance.orderedAssetIDs.count
            ),
            componentSum: container.decode(Decimal.self, forKey: .componentSum),
            reconciliationResidual: container.decode(
                Decimal.self,
                forKey: .reconciliationResidual
            )
        )
    }
}

public enum RiskContributionOutcome: Codable, Equatable, Sendable {
    case available(RiskContributionMetrics)
    case unavailable(reason: RiskContributionUnavailableReason)

    private enum Kind: String, Codable {
        case available
        case unavailable
    }

    private enum CodingKeys: String, CodingKey {
        case kind
        case metrics
        case reason
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(Kind.self, forKey: .kind) {
        case .available:
            self = .available(
                try container.decode(RiskContributionMetrics.self, forKey: .metrics)
            )
        case .unavailable:
            self = .unavailable(
                reason: try container.decode(
                    RiskContributionUnavailableReason.self,
                    forKey: .reason
                )
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case let .available(metrics):
            try container.encode(Kind.available, forKey: .kind)
            try container.encode(metrics, forKey: .metrics)
        case let .unavailable(reason):
            try container.encode(Kind.unavailable, forKey: .kind)
            try container.encode(reason, forKey: .reason)
        }
    }
}

public struct RiskContributionResult: Codable, Equatable, Sendable {
    public let orderedSeries: [RiskAssetReturnSeries]
    public let orderedWeights: [RiskAssetWeight]
    public let frequency: RiskSamplingFrequency
    public let scope: RiskSeriesScope
    public let asOf: Date
    public let observationWindow: RiskObservationWindow?
    public let effectiveSampleCount: Int?
    public let outcome: RiskContributionOutcome
    public let formulaVersion: String
    public let alignmentPolicyVersion: String

    fileprivate init(
        orderedSeries: [RiskAssetReturnSeries],
        orderedWeights: [RiskAssetWeight],
        frequency: RiskSamplingFrequency,
        scope: RiskSeriesScope,
        asOf: Date,
        observationWindow: RiskObservationWindow?,
        effectiveSampleCount: Int?,
        outcome: RiskContributionOutcome,
        formulaVersion: String,
        alignmentPolicyVersion: String
    ) {
        self.orderedSeries = orderedSeries
        self.orderedWeights = orderedWeights
        self.frequency = frequency
        self.scope = scope
        self.asOf = asOf
        self.observationWindow = observationWindow
        self.effectiveSampleCount = effectiveSampleCount
        self.outcome = outcome
        self.formulaVersion = formulaVersion
        self.alignmentPolicyVersion = alignmentPolicyVersion
    }

    private enum CodingKeys: String, CodingKey {
        case orderedSeries
        case orderedWeights
        case frequency
        case scope
        case asOf
        case observationWindow
        case effectiveSampleCount
        case outcome
        case formulaVersion
        case alignmentPolicyVersion
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let encoded = Self(
            orderedSeries: try riskContributionDecodeBoundedArray(
                RiskAssetReturnSeries.self,
                from: container,
                forKey: .orderedSeries,
                maximumCount: RiskContributionEngine.maximumAssetCount
            ),
            orderedWeights: try riskContributionDecodeBoundedArray(
                RiskAssetWeight.self,
                from: container,
                forKey: .orderedWeights,
                maximumCount: RiskContributionEngine.maximumWeightCount
            ),
            frequency: try container.decode(RiskSamplingFrequency.self, forKey: .frequency),
            scope: try container.decode(RiskSeriesScope.self, forKey: .scope),
            asOf: try container.decode(Date.self, forKey: .asOf),
            observationWindow: try container.decodeIfPresent(
                RiskObservationWindow.self,
                forKey: .observationWindow
            ),
            effectiveSampleCount: try container.decodeIfPresent(
                Int.self,
                forKey: .effectiveSampleCount
            ),
            outcome: try container.decode(RiskContributionOutcome.self, forKey: .outcome),
            formulaVersion: try container.decode(String.self, forKey: .formulaVersion),
            alignmentPolicyVersion: try container.decode(
                String.self,
                forKey: .alignmentPolicyVersion
            )
        )
        let input = try RiskContributionInput(
            series: encoded.orderedSeries,
            weights: encoded.orderedWeights,
            frequency: encoded.frequency,
            scope: encoded.scope,
            asOf: encoded.asOf
        )
        let derived = RiskContributionEngine().analyze(input)
        guard encoded == derived else {
            throw DecodingError.dataCorruptedError(
                forKey: .outcome,
                in: container,
                debugDescription: "The encoded risk contribution does not match its evidence."
            )
        }
        self = derived
    }

    public func encode(to encoder: Encoder) throws {
        let input = try RiskContributionInput(
            series: orderedSeries,
            weights: orderedWeights,
            frequency: frequency,
            scope: scope,
            asOf: asOf
        )
        let derived = RiskContributionEngine().analyze(input)
        guard self == derived else {
            throw EncodingError.invalidValue(
                self,
                EncodingError.Context(
                    codingPath: encoder.codingPath,
                    debugDescription: "Risk contribution must match its evidence."
                )
            )
        }
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(orderedSeries, forKey: .orderedSeries)
        try container.encode(orderedWeights, forKey: .orderedWeights)
        try container.encode(frequency, forKey: .frequency)
        try container.encode(scope, forKey: .scope)
        try container.encode(asOf, forKey: .asOf)
        try container.encodeIfPresent(observationWindow, forKey: .observationWindow)
        try container.encodeIfPresent(effectiveSampleCount, forKey: .effectiveSampleCount)
        try container.encode(outcome, forKey: .outcome)
        try container.encode(formulaVersion, forKey: .formulaVersion)
        try container.encode(alignmentPolicyVersion, forKey: .alignmentPolicyVersion)
    }
}

public struct RiskContributionEngine: Sendable {
    public static let formulaVersion = "asset-risk-contribution-v1"
    public static let alignmentPolicyVersion = "risk-series-alignment-v1"
    public static let maximumAssetCount = 128
    public static let maximumWeightCount = 128
    public static let maximumSamplesPerSeries = 4_096
    public static let maximumCovarianceWorkUnits = 50_000_000
    public static let minimumReconciliationTolerance = Decimal(
        string: "0.000000000001",
        locale: Locale(identifier: "en_US_POSIX")
    )!
    public static let relativeReconciliationTolerance = Decimal(
        string: "0.000000000001",
        locale: Locale(identifier: "en_US_POSIX")
    )!

    public init() {}

    public static func reconciliationTolerance(for volatility: Decimal) -> Decimal {
        guard !volatility.isNaN,
              let relative = riskContributionMultiply(
                riskContributionAbsolute(volatility),
                relativeReconciliationTolerance
              ) else {
            return minimumReconciliationTolerance
        }
        return max(minimumReconciliationTolerance, relative)
    }

    public func analyze(_ input: RiskContributionInput) -> RiskContributionResult {
        let series = Self.canonicalSeries(input.series)
        let weights = Self.canonicalWeights(input.weights)

        guard !series.isEmpty else {
            return Self.unavailable(
                series: series,
                weights: weights,
                input: input,
                reason: .emptyInput
            )
        }

        if input.scope == .wholePortfolioSynchronizedValuations,
           input.frequency != .monthly {
            return Self.unavailable(
                series: series,
                weights: weights,
                input: input,
                reason: .unsupportedScopeFrequency(
                    scope: input.scope,
                    frequency: input.frequency
                )
            )
        }

        for (previous, current) in zip(series, series.dropFirst())
        where previous.assetID == current.assetID {
            return Self.unavailable(
                series: series,
                weights: weights,
                input: input,
                reason: .duplicateSeriesID(current.assetID)
            )
        }

        for (previous, current) in zip(weights, weights.dropFirst())
        where previous.assetID == current.assetID {
            return Self.unavailable(
                series: series,
                weights: weights,
                input: input,
                reason: .duplicateWeightID(current.assetID)
            )
        }

        let seriesIDs = Set(series.map(\.assetID))
        let weightIDs = Set(weights.map(\.assetID))
        if let missing = series.first(where: { !weightIDs.contains($0.assetID) }) {
            return Self.unavailable(
                series: series,
                weights: weights,
                input: input,
                reason: .missingWeight(missing.assetID)
            )
        }
        if let orphan = weights.first(where: { !seriesIDs.contains($0.assetID) }) {
            return Self.unavailable(
                series: series,
                weights: weights,
                input: input,
                reason: .orphanWeight(orphan.assetID)
            )
        }

        guard let weightSum = riskContributionSum(weights.map(\.weight)) else {
            return Self.unavailable(
                series: series,
                weights: weights,
                input: input,
                reason: .nonFiniteCalculation
            )
        }
        guard weightSum == Decimal(1) else {
            return Self.unavailable(
                series: series,
                weights: weights,
                input: input,
                reason: .weightSumNotOne(actual: weightSum)
            )
        }

        let expectedBasis: RiskReturnSeriesBasis = switch input.scope {
        case .marketPricedAssets:
            .marketPrice
        case .wholePortfolioSynchronizedValuations:
            .synchronizedPortfolioValuation
        }
        for item in series where item.basis != expectedBasis {
            return Self.unavailable(
                series: series,
                weights: weights,
                input: input,
                reason: .incompatibleBasis(
                    assetID: item.assetID,
                    expected: expectedBasis,
                    actual: item.basis
                )
            )
        }

        for item in series where item.observations.count < 2 {
            return Self.unavailable(
                series: series,
                weights: weights,
                input: input,
                reason: .insufficientSamples(
                    assetID: item.assetID,
                    required: 2,
                    actual: item.observations.count
                )
            )
        }

        for item in series {
            for (previous, current) in zip(
                item.observations,
                item.observations.dropFirst()
            ) {
                if previous.start == current.start, previous.end == current.end {
                    return Self.unavailable(
                        series: series,
                        weights: weights,
                        input: input,
                        reason: .duplicateObservationInterval(
                            assetID: item.assetID,
                            start: current.start,
                            end: current.end
                        )
                    )
                }
                if previous.end != current.start {
                    return Self.unavailable(
                        series: series,
                        weights: weights,
                        input: input,
                        reason: .nonContiguousObservations(
                            assetID: item.assetID,
                            previousEnd: previous.end,
                            nextStart: current.start
                        )
                    )
                }
            }
            for (index, observation) in item.observations.enumerated()
            where !Self.isCompatible(observation, with: input.frequency) {
                return Self.unavailable(
                    series: series,
                    weights: weights,
                    input: input,
                    reason: .incompatibleFrequency(
                        assetID: item.assetID,
                        observationIndex: index
                    )
                )
            }
        }

        guard let reference = series.first else {
            return Self.unavailable(
                series: series,
                weights: weights,
                input: input,
                reason: .nonFiniteCalculation
            )
        }
        for item in series.dropFirst() {
            let commonCount = min(reference.observations.count, item.observations.count)
            for index in 0..<commonCount
            where reference.observations[index].start != item.observations[index].start
                || reference.observations[index].end != item.observations[index].end {
                return Self.unavailable(
                    series: series,
                    weights: weights,
                    input: input,
                    reason: .unalignedObservation(
                        assetID: item.assetID,
                        observationIndex: index
                    )
                )
            }
            if item.observations.count != reference.observations.count {
                return Self.unavailable(
                    series: series,
                    weights: weights,
                    input: input,
                    reason: .unalignedObservation(
                        assetID: item.assetID,
                        observationIndex: commonCount
                    )
                )
            }
        }

        guard let firstObservation = reference.observations.first,
              let lastObservation = reference.observations.last,
              let window = try? RiskObservationWindow(
                start: firstObservation.start,
                end: lastObservation.end
              ) else {
            return Self.unavailable(
                series: series,
                weights: weights,
                input: input,
                reason: .nonFiniteCalculation
            )
        }
        let sampleCount = reference.observations.count

        if lastObservation.end > input.asOf {
            return Self.unavailable(
                series: series,
                weights: weights,
                input: input,
                window: window,
                sampleCount: sampleCount,
                reason: .futureObservationEnd(lastObservation.end)
            )
        }

        let maximumAgeDays = Self.maximumAgeDays(for: input.frequency)
        guard let age = Self.utcDayDistance(from: lastObservation.end, to: input.asOf) else {
            return Self.unavailable(
                series: series,
                weights: weights,
                input: input,
                window: window,
                sampleCount: sampleCount,
                reason: .nonFiniteCalculation
            )
        }
        if age > maximumAgeDays {
            return Self.unavailable(
                series: series,
                weights: weights,
                input: input,
                window: window,
                sampleCount: sampleCount,
                reason: .staleObservations(
                    lastEnd: lastObservation.end,
                    asOf: input.asOf,
                    maximumAgeDays: maximumAgeDays
                )
            )
        }

        guard let periodicValues = Self.sampleCovariance(for: series),
              let covariance = try? RiskCovarianceMatrix(
                orderedAssetIDs: series.map(\.assetID),
                periodicValues: periodicValues,
                sampleCount: sampleCount
              ) else {
            return Self.unavailable(
                series: series,
                weights: weights,
                input: input,
                window: window,
                sampleCount: sampleCount,
                reason: .nonFiniteCalculation
            )
        }

        let dimension = series.count
        let condition = Self.covarianceCondition(
            periodicValues,
            dimension: dimension
        )
        let weightValues = weights.map(\.weight)
        guard let annualizedCovariance = Self.annualize(
            periodicValues,
            periodsPerYear: input.frequency.periodsPerYear
        ),
        let portfolioVariance = Self.quadraticForm(
            matrix: annualizedCovariance,
            weights: weightValues
        ),
        portfolioVariance >= .zero,
        let volatility = riskContributionSquareRoot(portfolioVariance) else {
            return Self.unavailable(
                series: series,
                weights: weights,
                input: input,
                window: window,
                sampleCount: sampleCount,
                reason: .nonFiniteCalculation
            )
        }
        guard volatility > .zero else {
            return Self.unavailable(
                series: series,
                weights: weights,
                input: input,
                window: window,
                sampleCount: sampleCount,
                reason: .zeroPortfolioVolatility
            )
        }

        guard let covarianceTimesWeights = Self.multiply(
            matrix: annualizedCovariance,
            vector: weightValues
        ) else {
            return Self.unavailable(
                series: series,
                weights: weights,
                input: input,
                window: window,
                sampleCount: sampleCount,
                reason: .nonFiniteCalculation
            )
        }

        var contributions: [AssetRiskContribution] = []
        contributions.reserveCapacity(dimension)
        for index in 0..<dimension {
            guard let marginal = riskContributionDivide(
                covarianceTimesWeights[index],
                volatility
            ),
            let component = riskContributionMultiply(weightValues[index], marginal),
            let share = riskContributionDivide(component, volatility),
            let contribution = try? AssetRiskContribution(
                assetID: series[index].assetID,
                weight: weightValues[index],
                marginalContributionToAnnualizedVolatility: marginal,
                componentContributionToAnnualizedVolatility: component,
                shareOfPortfolioVolatility: share
            ) else {
                return Self.unavailable(
                    series: series,
                    weights: weights,
                    input: input,
                    window: window,
                    sampleCount: sampleCount,
                    reason: .nonFiniteCalculation
                )
            }
            contributions.append(contribution)
        }

        guard let componentSum = riskContributionSum(
            contributions.map(\.componentContributionToAnnualizedVolatility)
        ),
        let signedResidual = riskContributionSubtract(componentSum, volatility) else {
            return Self.unavailable(
                series: series,
                weights: weights,
                input: input,
                window: window,
                sampleCount: sampleCount,
                reason: .nonFiniteCalculation
            )
        }
        let residual = riskContributionAbsolute(signedResidual)
        let reconciliationTolerance = Self.reconciliationTolerance(for: volatility)
        guard residual <= reconciliationTolerance else {
            return Self.unavailable(
                series: series,
                weights: weights,
                input: input,
                window: window,
                sampleCount: sampleCount,
                reason: .reconciliationFailed(
                    residual: residual,
                    tolerance: reconciliationTolerance
                )
            )
        }

        guard let metrics = try? RiskContributionMetrics(
            periodicSampleCovariance: covariance,
            covarianceCondition: condition,
            annualizedPortfolioVolatility: volatility,
            contributions: contributions,
            componentSum: componentSum,
            reconciliationResidual: residual
        ) else {
            return Self.unavailable(
                series: series,
                weights: weights,
                input: input,
                window: window,
                sampleCount: sampleCount,
                reason: .nonFiniteCalculation
            )
        }

        return Self.result(
            series: series,
            weights: weights,
            input: input,
            window: window,
            sampleCount: sampleCount,
            outcome: .available(metrics)
        )
    }

    fileprivate static func utcDayDistance(from start: Date, to end: Date) -> Int? {
        guard let startDay = utcStartOfDay(start),
              let endDay = utcStartOfDay(end) else {
            return nil
        }
        return BusinessDateValidator.utcGregorianCalendar().dateComponents(
            [.day],
            from: startDay,
            to: endDay
        ).day
    }

    private static func maximumAgeDays(for frequency: RiskSamplingFrequency) -> Int {
        switch frequency {
        case .tradingDaily:
            7
        case .weekly:
            14
        case .monthly:
            45
        }
    }

    fileprivate static func canonicalSeries(
        _ input: [RiskAssetReturnSeries]
    ) -> [RiskAssetReturnSeries] {
        input.map { item in
            RiskAssetReturnSeries(
                canonicalAssetID: item.assetID,
                basis: item.basis,
                observations: item.observations.sorted(by: observationPrecedes)
            )
        }.sorted(by: seriesPrecedes)
    }

    fileprivate static func canonicalWeights(
        _ input: [RiskAssetWeight]
    ) -> [RiskAssetWeight] {
        input.sorted { lhs, rhs in
            let lhsID = lhs.assetID.uuidString
            let rhsID = rhs.assetID.uuidString
            if lhsID != rhsID {
                return lhsID < rhsID
            }
            return lhs.weight < rhs.weight
        }
    }

    private static func observationPrecedes(
        _ lhs: PeriodReturnObservation,
        _ rhs: PeriodReturnObservation
    ) -> Bool {
        if lhs.start != rhs.start {
            return lhs.start < rhs.start
        }
        if lhs.end != rhs.end {
            return lhs.end < rhs.end
        }
        return lhs.returnRate < rhs.returnRate
    }

    private static func seriesPrecedes(
        _ lhs: RiskAssetReturnSeries,
        _ rhs: RiskAssetReturnSeries
    ) -> Bool {
        let lhsID = lhs.assetID.uuidString
        let rhsID = rhs.assetID.uuidString
        if lhsID != rhsID {
            return lhsID < rhsID
        }
        if lhs.basis != rhs.basis {
            return lhs.basis.rawValue < rhs.basis.rawValue
        }
        for (left, right) in zip(lhs.observations, rhs.observations) {
            if left != right {
                return observationPrecedes(left, right)
            }
        }
        return lhs.observations.count < rhs.observations.count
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
        guard let days = utcDayDistance(from: observation.start, to: observation.end) else {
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

    private static func sampleCovariance(
        for series: [RiskAssetReturnSeries]
    ) -> [Decimal]? {
        guard let sampleCount = series.first?.observations.count,
              sampleCount >= 2 else {
            return nil
        }
        var centered: [[Decimal]] = []
        centered.reserveCapacity(series.count)
        for item in series {
            guard item.observations.count == sampleCount,
                  let reference = item.observations.first?.returnRate else {
                return nil
            }
            var shifted: [Decimal] = []
            shifted.reserveCapacity(sampleCount)
            for observation in item.observations {
                guard let value = riskContributionSubtract(
                    observation.returnRate,
                    reference
                ) else {
                    return nil
                }
                shifted.append(value)
            }
            guard let shiftedSum = riskContributionSum(shifted),
                  let mean = riskContributionDivide(
                    shiftedSum,
                    Decimal(sampleCount)
                  ) else {
                return nil
            }
            var deviations: [Decimal] = []
            deviations.reserveCapacity(sampleCount)
            for value in shifted {
                guard let deviation = riskContributionSubtract(value, mean) else {
                    return nil
                }
                deviations.append(deviation)
            }
            centered.append(deviations)
        }

        let dimension = series.count
        var values = Array(
            repeating: Decimal.zero,
            count: dimension * dimension
        )
        for row in 0..<dimension {
            for column in row..<dimension {
                var products: [Decimal] = []
                products.reserveCapacity(sampleCount)
                for index in 0..<sampleCount {
                    guard let product = riskContributionMultiply(
                        centered[row][index],
                        centered[column][index]
                    ) else {
                        return nil
                    }
                    products.append(product)
                }
                guard let productSum = riskContributionSum(products),
                      let covariance = riskContributionDivide(
                        productSum,
                        Decimal(sampleCount - 1)
                      ) else {
                    return nil
                }
                values[row * dimension + column] = covariance
                values[column * dimension + row] = covariance
            }
        }
        return values
    }

    private static func annualize(
        _ periodicValues: [Decimal],
        periodsPerYear: Int
    ) -> [Decimal]? {
        var values: [Decimal] = []
        values.reserveCapacity(periodicValues.count)
        for value in periodicValues {
            guard let annualized = riskContributionMultiply(
                value,
                Decimal(periodsPerYear)
            ) else {
                return nil
            }
            values.append(annualized)
        }
        return values
    }

    private static func quadraticForm(
        matrix: [Decimal],
        weights: [Decimal]
    ) -> Decimal? {
        guard let product = multiply(matrix: matrix, vector: weights),
              product.count == weights.count else {
            return nil
        }
        var terms: [Decimal] = []
        terms.reserveCapacity(weights.count)
        for index in weights.indices {
            guard let term = riskContributionMultiply(weights[index], product[index]) else {
                return nil
            }
            terms.append(term)
        }
        return riskContributionSum(terms)
    }

    private static func multiply(
        matrix: [Decimal],
        vector: [Decimal]
    ) -> [Decimal]? {
        let dimension = vector.count
        guard dimension > 0, matrix.count == dimension * dimension else {
            return nil
        }
        var result: [Decimal] = []
        result.reserveCapacity(dimension)
        for row in 0..<dimension {
            var terms: [Decimal] = []
            terms.reserveCapacity(dimension)
            for column in 0..<dimension {
                guard let term = riskContributionMultiply(
                    matrix[row * dimension + column],
                    vector[column]
                ) else {
                    return nil
                }
                terms.append(term)
            }
            guard let sum = riskContributionSum(terms) else {
                return nil
            }
            result.append(sum)
        }
        return result
    }

    fileprivate static func covarianceCondition(
        _ values: [Decimal],
        dimension: Int
    ) -> RiskCovarianceCondition {
        let rank = matrixRank(values, dimension: dimension)
        if rank == dimension {
            return .fullRank(dimension: dimension)
        }
        return .singular(rank: rank, dimension: dimension)
    }

    private static func matrixRank(_ values: [Decimal], dimension: Int) -> Int {
        guard dimension > 0, values.count == dimension * dimension else {
            return 0
        }

        var scales = Array(repeating: Double.zero, count: dimension)
        var activeIndices: [Int] = []
        activeIndices.reserveCapacity(dimension)
        for index in 0..<dimension {
            let variance = NSDecimalNumber(
                decimal: values[index * dimension + index]
            ).doubleValue
            guard variance.isFinite, variance >= .zero else {
                return 0
            }
            if variance > .zero {
                let scale = Foundation.sqrt(variance)
                guard scale.isFinite, scale > .zero else {
                    return 0
                }
                scales[index] = scale
                activeIndices.append(index)
            }
        }
        guard !activeIndices.isEmpty else {
            return 0
        }

        let activeDimension = activeIndices.count
        var matrix: [[Double]] = []
        matrix.reserveCapacity(activeDimension)
        var largestMagnitude = Double.zero
        for sourceRow in activeIndices {
            var converted: [Double] = []
            converted.reserveCapacity(activeDimension)
            for sourceColumn in activeIndices {
                let covariance = NSDecimalNumber(
                    decimal: values[sourceRow * dimension + sourceColumn]
                ).doubleValue
                let standardized = covariance
                    / scales[sourceRow]
                    / scales[sourceColumn]
                guard covariance.isFinite, standardized.isFinite else {
                    return 0
                }
                converted.append(standardized)
                largestMagnitude = max(largestMagnitude, abs(standardized))
            }
            matrix.append(converted)
        }
        guard largestMagnitude > .zero else {
            return 0
        }
        let tolerance = largestMagnitude
            * Double(activeDimension)
            * Double.ulpOfOne
            * 64
        var rank = 0
        var pivotRow = 0
        for column in 0..<activeDimension where pivotRow < activeDimension {
            var selected = pivotRow
            for row in pivotRow..<activeDimension
            where abs(matrix[row][column]) > abs(matrix[selected][column]) {
                selected = row
            }
            guard abs(matrix[selected][column]) > tolerance else {
                continue
            }
            if selected != pivotRow {
                matrix.swapAt(selected, pivotRow)
            }
            let pivot = matrix[pivotRow][column]
            for row in (pivotRow + 1)..<activeDimension {
                let factor = matrix[row][column] / pivot
                guard factor.isFinite else {
                    continue
                }
                for remainingColumn in column..<activeDimension {
                    matrix[row][remainingColumn] -= factor * matrix[pivotRow][remainingColumn]
                }
            }
            rank += 1
            pivotRow += 1
        }
        return rank
    }

    private static func unavailable(
        series: [RiskAssetReturnSeries],
        weights: [RiskAssetWeight],
        input: RiskContributionInput,
        window: RiskObservationWindow? = nil,
        sampleCount: Int? = nil,
        reason: RiskContributionUnavailableReason
    ) -> RiskContributionResult {
        result(
            series: series,
            weights: weights,
            input: input,
            window: window,
            sampleCount: sampleCount,
            outcome: .unavailable(reason: reason)
        )
    }

    private static func result(
        series: [RiskAssetReturnSeries],
        weights: [RiskAssetWeight],
        input: RiskContributionInput,
        window: RiskObservationWindow?,
        sampleCount: Int?,
        outcome: RiskContributionOutcome
    ) -> RiskContributionResult {
        RiskContributionResult(
            orderedSeries: series,
            orderedWeights: weights,
            frequency: input.frequency,
            scope: input.scope,
            asOf: input.asOf,
            observationWindow: window,
            effectiveSampleCount: sampleCount,
            outcome: outcome,
            formulaVersion: formulaVersion,
            alignmentPolicyVersion: alignmentPolicyVersion
        )
    }
}

private func riskContributionSum(_ values: [Decimal]) -> Decimal? {
    var result = Decimal.zero
    for value in values {
        guard let next = riskContributionCalculate(result, value, using: NSDecimalAdd) else {
            return nil
        }
        result = next
    }
    return result
}

private func riskContributionSubtract(_ lhs: Decimal, _ rhs: Decimal) -> Decimal? {
    riskContributionCalculate(lhs, rhs, using: NSDecimalSubtract)
}

private func riskContributionMultiply(_ lhs: Decimal, _ rhs: Decimal) -> Decimal? {
    riskContributionCalculate(lhs, rhs, using: NSDecimalMultiply)
}

private func riskContributionDivide(_ lhs: Decimal, _ rhs: Decimal) -> Decimal? {
    guard rhs != .zero else {
        return nil
    }
    return riskContributionCalculate(lhs, rhs, using: NSDecimalDivide)
}

private func riskContributionAbsolute(_ value: Decimal) -> Decimal {
    value < .zero ? -value : value
}

private func riskContributionSquareRoot(_ value: Decimal) -> Decimal? {
    let doubleValue = NSDecimalNumber(decimal: value).doubleValue
    guard doubleValue.isFinite, doubleValue >= .zero else {
        return nil
    }
    let root = Foundation.sqrt(doubleValue)
    guard root.isFinite else {
        return nil
    }
    return Decimal(
        string: String(root),
        locale: Locale(identifier: "en_US_POSIX")
    )
}

private func riskContributionCalculate(
    _ lhs: Decimal,
    _ rhs: Decimal,
    using operation: (
        UnsafeMutablePointer<Decimal>,
        UnsafePointer<Decimal>,
        UnsafePointer<Decimal>,
        Decimal.RoundingMode
    ) -> Decimal.CalculationError
) -> Decimal? {
    var lhs = lhs
    var rhs = rhs
    var result = Decimal()
    let error = operation(&result, &lhs, &rhs, .bankers)
    guard error == .noError || error == .lossOfPrecision,
          !result.isNaN else {
        return nil
    }
    return result
}

private func riskContributionDecodeBoundedArray<Element: Decodable, Key: CodingKey>(
    _ elementType: Element.Type,
    from container: KeyedDecodingContainer<Key>,
    forKey key: Key,
    maximumCount: Int
) throws -> [Element] {
    guard maximumCount >= 0 else {
        throw DecodingError.dataCorruptedError(
            forKey: key,
            in: container,
            debugDescription: "The collection limit is invalid."
        )
    }
    let nestedDecoder = try container.superDecoder(forKey: key)
    var nested = try nestedDecoder.unkeyedContainer()
    if let encodedCount = nested.count, encodedCount > maximumCount {
        throw DecodingError.dataCorruptedError(
            forKey: key,
            in: container,
            debugDescription: "The collection exceeds the analysis limit."
        )
    }

    var values: [Element] = []
    values.reserveCapacity(min(nested.count ?? 0, maximumCount))
    while !nested.isAtEnd, values.count <= maximumCount {
        values.append(try nested.decode(elementType))
    }
    guard values.count <= maximumCount, nested.isAtEnd else {
        throw DecodingError.dataCorruptedError(
            forKey: key,
            in: container,
            debugDescription: "The collection exceeds the analysis limit."
        )
    }
    return values
}
